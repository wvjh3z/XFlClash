"""Local, unsigned release evidence. No secrets or raw compiler logs."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import zipfile

from release_pipeline import read_context, require_native_builds, verified_files, write_json
from release_plan import check_context, target_key, PINNED_REVISION

BUILD = Path('build')
MANIFEST = BUILD / 'release-artifacts.json'
START = BUILD / 'release-inputs.json'


def digest(path):
    if path.is_symlink() or not path.is_file() or path.resolve() != path.absolute():
        raise ValueError('Unsafe release input')
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def git(root, *args):
    return subprocess.check_output(['git', '-C', root, *args], timeout=60, stderr=subprocess.PIPE)


def source_digest(directory, paths):
    names = git(directory, 'ls-files', '-z', '--', *paths).split(b'\0')
    inputs = []
    for raw in sorted(filter(None, names)):
        if raw == b'core/Clash.Meta':
            continue
        path = Path(directory) / os.fsdecode(raw)
        if path.is_symlink():
            value = os.readlink(path)
        else:
            value = digest(path)
        inputs.append((raw.hex(), value))
    if not inputs:
        raise ValueError('Missing tracked native inputs')
    return hashlib.sha256(json.dumps(inputs).encode()).hexdigest()


def snapshot(c):
    require_native_builds(Path.cwd())
    check_context(c)
    sdk = git('../Xboard_sdk', 'rev-parse', 'HEAD').decode().strip()
    core = git('core/Clash.Meta', 'rev-parse', 'HEAD').decode().strip()
    head = git('.', 'rev-parse', 'HEAD').decode().strip()
    settings = json.loads(Path('tool/release-config.json').read_bytes())
    pins = json.loads(Path('tool/native_toolchain.json').read_bytes())
    ref = settings['sdk_ref']
    expected_sdk = (git('../Xboard_sdk', 'rev-parse', 'FETCH_HEAD^{commit}').decode().strip()
                    if ref.startswith('refs/tags/') else ref)
    if (head != c['source_revision'] or head != os.environ['BUILD_SOURCE_SHA']
            or sdk != expected_sdk or core != git('.', 'rev-parse', 'HEAD:core/Clash.Meta').decode().strip()
            or digest(Path('core/Clash.Meta/component/ca/ca-certificates.crt')) != pins['ca_sha256']):
        raise ValueError('Release revision or CA mismatch')
    if not all(re.fullmatch('[a-f0-9]{40}', value) for value in (head, sdk, core)):
        raise ValueError('Expected immutable source revisions')
    return dict(client=head, sdk=sdk, sdk_ref=ref, core=core, distributor=PINNED_REVISION,
                workflow=hashlib.sha256(git('.', 'show', 'HEAD:.github/workflows/release-package.yml')).hexdigest(),
                native=source_digest('.', ['core', 'services/helper', 'plugins/setup', 'plugins/rust_api',
                                           'build_config.yaml', 'android/core', 'pubspec.lock']),
                core_tree=source_digest('core/Clash.Meta', ['.']),
                context=digest(BUILD/'release-context.json'), pins=pins)


def products(c):
    platform = c['platform']
    if platform == 'android':
        return [BUILD/'core/gomobile/core.aar']
    stem = 'FlClash' if platform != 'windows' else c['package_app_name']
    suffix = '.exe' if platform == 'windows' else ''
    return [Path('libclash')/platform/(stem + component + suffix)
            for component in (['Core'] if platform == 'macos' else ['Core', 'HelperService'])]


def start(c):
    # Release runners use fresh checkouts. Never delete an unexpected output.
    if any(p.exists() or p.is_symlink() for p in products(c)):
        raise ValueError('Pre-existing native output in release workspace')
    write_json(START, snapshot(c))


def compare_linux_helper(source, installed, arch):
    # linux/CMakeLists.txt strips debug sections only on the installed copy.
    from sentry_elf import inspect_elf
    expected, actual = inspect_elf(source), inspect_elf(installed)
    if (expected['architecture'] != {'amd64': 'x86_64', 'arm64': 'aarch64'}[arch]
            or not expected['build_id'] or set(expected['code_sections']) != {'.text', '.rodata'}
            or not expected['has_executable_text']
            or any(expected[k] != actual[k] for k in
                   ('architecture', 'build_id', 'code_sections', 'has_executable_text', 'unwind_sections'))):
        raise ValueError('Linux Helper code differs from unstripped output')


def native_outputs(c, files):
    paths = products(c)
    platform = c['platform']
    result = {}
    for path in paths:
        if not path.stat().st_size:
            raise ValueError('Empty native output')
        result[path.name] = {'sha256': digest(path), 'size': path.stat().st_size}
    if platform == 'android':
        from build_android_local import elf_code
        with zipfile.ZipFile(paths[0]) as aar:
            for file in files:
                abi = 'arm64-v8a' if file.endswith('-arm64-v8a.apk') else 'armeabi-v7a'
                machine = 183 if abi == 'arm64-v8a' else 40
                with zipfile.ZipFile(file) as apk:
                    go = apk.read(f'lib/{abi}/libclash.so')
                    if elf_code(go, machine) != elf_code(aar.read(f'jni/{abi}/libgojni.so'), machine):
                        raise ValueError('APK core differs from gomobile AAR')
                    for lib in ('libclash.so', 'librust_api.so', 'libapp.so'):
                        data = apk.read(f'lib/{abi}/{lib}')
                        result[abi+'/'+lib] = dict(size=len(data), sha256=hashlib.sha256(data).hexdigest())
    elif platform == 'macos':
        from sentry_macho import inspect_macho
        installed, = (BUILD/'macos/Build/Products/Release').glob('*.app/Contents/MacOS/FlClashCore')
        def ids(path):
            return {(v['architecture'], v['uuid']) for v in inspect_macho(path)['variants']}
        installed_ids = ids(installed)
        if not installed_ids or not installed_ids <= ids(paths[0]):
            raise ValueError('Copied macOS Core UUID differs from this build')
        result['installed_core'] = dict(size=installed.stat().st_size, sha256=digest(installed))
    else:
        arch = 'x64' if c['arch'] == 'amd64' else c['arch']
        bundle = BUILD/platform/arch/('runner/Release' if platform == 'windows' else 'release/bundle')
        for path in paths:
            installed = bundle/path.name
            installed_digest = digest(installed)
            if platform == 'linux' and path.name == 'FlClashHelperService':
                compare_linux_helper(path, installed, c['arch'])
                result['installed_helper'] = dict(size=installed.stat().st_size, sha256=installed_digest)
            elif installed_digest != result[path.name]['sha256']:
                raise ValueError('Desktop runtime differs from this build')
    return result


def symbols(c, evidence):
    if any(evidence.get(k) != c[k] for k in ('platform', 'flavor')):
        raise ValueError('Symbol evidence from another target')
    if evidence.get('status') == 'skipped' and evidence.get('reason') == 'not_configured':
        return 'not_configured'
    if (evidence.get('status') != 'uploaded_and_processed' or
            any(str(evidence.get(k)) != str(c[k]) for k in ('product_version', 'build_number', 'source_revision'))):
        raise ValueError('Missing matching symbol confirmation')
    return evidence['status']


def finish(c):
    inputs = json.loads(START.read_bytes())
    if inputs != snapshot(c):
        raise ValueError('Native inputs changed during packaging')
    files = verified_files(c, 'dist', MANIFEST)
    report = json.loads(MANIFEST.read_bytes())
    from release_review import sizes
    report['size_review'] = sizes(c['flavor'], c['product_version'], report['artifacts'])
    evidence = BUILD/'sentry-symbols-evidence.json'
    proof = dict(kind='local-unsigned-v1', inputs=inputs, outputs=native_outputs(c, files),
                 target=target_key(c), run=int(os.environ['GITHUB_RUN_ID']),
                 attempt=int(os.environ['GITHUB_RUN_ATTEMPT']),
                 tools=digest(BUILD/'toolchain-versions.json'), symbol_evidence=digest(evidence),
                 symbols=symbols(c, json.loads(evidence.read_bytes())))
    report['proof'] = proof
    write_json(MANIFEST, report)
    print('Verified local build evidence:', proof['target'], proof['symbols'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=['start', 'finish'])
    args = parser.parse_args()
    context = read_context(BUILD/'release-context.json')
    (start if args.stage == 'start' else finish)(context)


if __name__ == '__main__':
    main()
