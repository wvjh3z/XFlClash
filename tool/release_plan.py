"""Read-only brand release preview and independent AppVersion consumer contract."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

from prepare_linux_packager import PINNED_REVISION
from release_build_number import resolve
from release_number_reservation import GitHub, LAST_USED, floor, read_ledger
from release_pipeline import expected_artifacts, package_arguments, require_native_builds, read_context

ROOT = Path(__file__).resolve().parents[1]
PREFIX = {'brand_a': 'omo', 'brand_b': 'ds'}
HOSTS = {
    'android': 'ubuntu-latest', 'windows-amd64': 'windows-2022',
    'windows-arm64': 'windows-11-arm', 'linux-amd64': 'ubuntu-22.04',
    'linux-arm64': 'ubuntu-24.04-arm', 'macos-amd64': 'macos-15-intel',
    'macos-arm64': 'macos-latest',
}
TOOLS = {'android': ['JDK 17', 'NDK r28c', 'Gradle 9.8.0', 'apksigner'],
         'windows': ['MSVC', 'JDK', 'Inno Setup', 'MSYS2 innoextract'],
         'linux': ['dpkg', 'squashfs', 'appimagetool'],
         'macos': ['Xcode', 'appdmg', 'hdiutil', 'codesign']}

# AppVersionController::FILE_MAP and LINUX_PACKAGE_ARCHES, independent of the maker.
FILES = {
    'android': {'arm64': ('arm64-v8a', '.apk'), 'arm32': ('armeabi-v7a', '.apk')},
    'windows': {'x64': ('amd64', '-setup.exe'), 'arm64': ('arm64', '-setup.exe')},
    'macos': {'arm64': ('arm64', '.dmg'), 'x64': ('amd64', '.dmg')},
    'linux': {'x64': ('amd64', '.AppImage'), 'arm64': ('arm64', '.AppImage')},
}
LINUX = {'deb': ['x64', 'arm64'], 'rpm': ['x64']}


def check_plugin(path):
    """Compare the checked-out PHP consumer without booting Xboard or using its database."""
    source = path.read_text(encoding='utf-8')
    for key, expected in [('FILE_MAP', FILES), ('LINUX_PACKAGE_ARCHES', LINUX)]:
        block = re.search(r'private const ' + key + r'\s*=\s*(\[.*?\]);', source, re.S)
        if not block:
            raise ValueError(f'Missing AppVersion {key}')
        actual = re.sub(r'\s+|,(?=\s*\])', '', block[1])
        def php(value):
            if isinstance(value, dict):
                return '[' + ','.join(php(k) + '=>' + php(v) for k, v in value.items()) + ']'
            if isinstance(value, str):
                return repr(value)
            return '[' + ','.join(map(php, value)) + ']'
        if actual != php(expected):
            raise ValueError(f'AppVersion {key} drift')
    if "sprintf('%s-%s-%s-%s%s', $appName, $versionName, $platform, $archToken, $suffix)" not in source:
        raise ValueError('AppVersion filename template drift')


def distribution(flavor, version, targets):
    if not re.fullmatch(r'\d+\.\d+\.\d+(?:-[\w.-]+)?(?:\+[\w.-]+)?', version, re.ASCII):
        raise ValueError('Invalid public product version')
    result = {}
    for target in targets:
        platform, _, arch = target.partition('-')
        if target not in HOSTS:
            raise ValueError('Unknown platform/ABI')
        for abi, (token, suffix) in FILES[platform].items():
            if arch and arch != token:
                continue
            formats = {'': suffix}
            if platform == 'linux':
                formats.update({fmt: '.' + fmt for fmt, arches in LINUX.items() if abi in arches})
            for fmt, ext in formats.items():
                name = f'{PREFIX[flavor]}-{version}-{platform}-{token}{ext}'
                field = f'{platform}_{abi}' + ('_' + fmt if fmt else '') + '_sha256'
                if name in result:
                    raise ValueError('Duplicate AppVersion route')
                result[name] = {'platform': platform, 'abi': token, 'format': fmt or 'default',
                                'digest_field': field}
    if not result:
        raise ValueError('No AppVersion targets')
    return result


def target_key(row):
    return row['platform'] + ('-' + row['arch'] if row.get('arch') else '')


def check_context(c):
    routes = distribution(c['flavor'], c['product_version'], [target_key(c)])
    if {name for _, name in expected_artifacts(c)} != set(routes):
        raise ValueError('Package names conflict with the selected AppVersion brand or format')
    return routes


def plan(flavor, version, targets, requested='', *, upload=False, api=None, ref='refs/heads/main'):
    require_native_builds(ROOT)
    config = json.loads((ROOT/'tool/release-config.json').read_text())
    tools = json.loads((ROOT/'tool/native_toolchain.json').read_text())
    counter = int((ROOT/f'scripts/build_number.{flavor}.txt').read_text().strip())
    if upload:
        counter = max(counter, LAST_USED[flavor] + 1)
        if api:
            _, runs = read_ledger(api, flavor)
            counter = max(counter, floor(api, flavor, ref),
                          max((r['number'] for r in runs.values()), default=0) + 1)
    number = resolve(str(counter), requested)
    base = re.search(r'^version: (\d+\.\d+\.\d+)', (ROOT/'pubspec.yaml').read_text(), re.M)[1]
    routes = distribution(flavor, version, targets)
    jobs = []
    for key in targets:
        platform, _, arch = key.partition('-')
        formats = {'android': ['apk'], 'windows': ['exe'], 'macos': ['dmg'],
                   'linux': ['deb', 'appimage'] + (['rpm'] if arch == 'amd64' else [])}
        c = dict(flavor=flavor, platform=platform, arch=arch, targets=formats[platform],
                 base_version=base, product_version=version, package_prefix=PREFIX[flavor], build_number=number)
        jobs.append({'target': key, 'host': HOSTS[key], 'files': sorted(check_context(c)),
                     'requires': TOOLS[platform] + (['rpm'] if key == 'linux-amd64' else []),
                     'argv': ['dart', *package_arguments(c)]})
    def git(*args):
        return subprocess.check_output(['git', *args], cwd=ROOT, text=True, timeout=15).strip()
    secrets = ['SIBLING_SDK_TOKEN', 'SENTRY_AUTH_TOKEN', flavor.upper() + '_FLAVOR_YAML_B64',
               flavor.upper() + '_FALLBACK_BIN_B64']
    if config['verify_symbolication']:
        secrets.append('SENTRY_MAINTENANCE_TOKEN')
    return dict(preview_only=True, source=git('rev-parse', 'HEAD'), core=git('rev-parse', 'HEAD:core/Clash.Meta'),
                sdk=config['sdk_ref'], distributor=PINNED_REVISION, toolchain=tools,
                flavor=flavor, product_version=version, base_version=base, candidate=number,
                number_source='remote snapshot' if api else 'offline lower bound' if upload else 'test',
                reservation=False, if_dispatched={'draft': upload, 'sentry': True,
                'sign_android': 'android' in targets, 'advance_branch': upload and ref.startswith('refs/heads/')},
                credentials_required=secrets, jobs=jobs, appversion=routes)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--flavor', required=True, choices=PREFIX)
    p.add_argument('--target', choices=['all', *HOSTS], default='all')
    p.add_argument('--version', help='public product version; otherwise use a labelled example')
    p.add_argument('--build-number', default='')
    p.add_argument('--upload', action='store_true', help='preview formal numbering; no writes')
    p.add_argument('--remote', action='store_true', help='GET-only ledger and branch history using GH_TOKEN')
    p.add_argument('--ref', default='refs/heads/main')
    p.add_argument('--plugin', type=Path)
    p.add_argument('--matrix', help='normalized release workflow JSON')
    p.add_argument('--context', type=Path)
    args = p.parse_args()
    if args.plugin:
        check_plugin(args.plugin)
    if args.context:
        c = read_context(args.context)
        if c['flavor'] != args.flavor:
            p.error('Incorrect flavor')
        print(json.dumps(check_context(c), indent=2))
        return
    targets = list(HOSTS) if args.target == 'all' else [args.target]
    if args.matrix:
        rows = json.loads(args.matrix)
        targets = [target_key(row) for row in rows]
        if any(HOSTS.get(target_key(row)) != row['os'] for row in rows):
            p.error('Runner drift')
    if args.remote and not args.upload:
        p.error('--remote requires --upload')
    result = plan(args.flavor, args.version or '0.0.1', targets, args.build_number,
                  upload=args.upload, api=GitHub(os.environ.get('GH_TOKEN')) if args.remote else None,
                  ref=args.ref)
    result['example_version'] = not args.version
    result['plugin_source_checked'] = bool(args.plugin)
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
