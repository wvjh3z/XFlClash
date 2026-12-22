#!/usr/bin/env python3
"""Shared packaging argv, private defines composition and strict final inventory."""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import quote


class PipelineError(RuntimeError):
    pass


def require_native_builds(root):
    """Fail closed on any change to the pinned, two-hook pubspec layout."""
    path = Path(root) / 'pubspec.yaml'
    if path.is_symlink() or not path.is_file():
        raise ValueError('Missing regular pubspec.yaml')
    lines = [line.split('#', 1)[0].rstrip() for line in path.read_text(encoding='utf-8-sig').splitlines()]
    lines = [line for line in lines if line]
    required = ['hooks:', '  user_defines:', '    setup:', '      build_assets: true',
                '    rust_api:', '      build_assets: true']
    keys = [i for i, line in enumerate(lines) if re.match(r"""^['"]?hooks['"]?\s*:""", line)]
    if (len(keys) != 1 or lines[keys[0]:keys[0]+len(required)] != required
            or any(line.startswith(('---', '<<:', '? ', '%YAML')) for line in lines)
            or any(line.startswith(' ') for line in lines[keys[0]+len(required):keys[0]+len(required)+1])):
        raise ValueError('Release requires exactly setup and rust_api with build_assets: true')


def require_native_content_checks(root):
    """Opt the two brand hooks out of hooks_runner's same-size/mtime fast path.

    Missing optional stat hints make the pinned runner compare its stored
    content hashes. Unchanged files still hit the cache; no outputs are removed.
    """
    # Runner temp/workspace prefixes can have aliases (e.g. /var on macOS).
    # Canonicalize only the trusted root; links *inside* the cache cannot
    # redirect a write to another file or hook slot.
    cache = Path(root).resolve() / '.dart_tool' / 'hooks_runner'
    for package in ('setup', 'rust_api'):
        for record in (cache / package).glob('*/dependencies.dependencies_hash_file.json'):
            if record.resolve() != record:
                raise PipelineError('unexpected_native_cache_path')
            data = json.loads(record.read_text(encoding='utf-8'))
            changed = False
            for entry in data['file_system']:
                if 'size' in entry or 'last_modified' in entry:
                    entry.pop('size', None)
                    entry.pop('last_modified', None)
                    changed = True
            if changed:
                write_json(record, data, private=True)


def write_json(path, data, *, private=False):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_symlink():
        raise PipelineError('output_symlink')
    fd, tmp = tempfile.mkstemp(prefix='.release-', dir=path.parent)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            json.dump(data, f, ensure_ascii=True, indent=2)
            f.write('\n')
        if not private:
            os.chmod(tmp, 0o644)
        os.replace(tmp, path)
    finally:
        Path(tmp).unlink(missing_ok=True)


def read_context(path):
    c = json.loads(Path(path).read_text(encoding='utf-8'))
    required = {'schema_version','flavor','platform','arch','product_version','base_version',
                'build_number','source_revision','build_tag','package_prefix','package_app_name','targets'}
    if not isinstance(c,dict) or set(c) != required or type(c['schema_version']) != int or c['schema_version'] != 1 or c['flavor'] not in ('brand_a','brand_b'):
        raise PipelineError('invalid_context')
    for key, pattern in [('product_version', r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*)?(?:\+[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*)?'),
                         ('base_version', r'[0-9]+\.[0-9]+\.[0-9]+'), ('source_revision', r'[a-f0-9]{40}'),
                         ('build_tag', r'[0-9]{12}'), ('package_prefix', r'[A-Za-z0-9][A-Za-z0-9._-]*'),
                         ('package_app_name', r'[A-Za-z0-9][A-Za-z0-9._-]*')]:
        if not isinstance(c[key], str) or not re.fullmatch(pattern, c[key]):
            raise PipelineError('invalid_context_field')
    if type(c['build_number']) != int or not 1 <= c['build_number'] <= 65535:
        raise PipelineError('invalid_build_number')
    if not isinstance(c['platform'],str) or not isinstance(c['arch'],str) or not isinstance(c['targets'],list):
        raise PipelineError('invalid_target_types')
    allowed = {('android',''): (['apk'],), ('windows','amd64'): (['exe'],['exe','zip']),
               ('windows','arm64'): (['exe'],['exe','zip']),
               ('macos','amd64'): (['dmg'],), ('macos','arm64'): (['dmg'],),
               ('linux','amd64'): (['deb','appimage'],['deb','appimage','rpm']),
               ('linux','arm64'): (['deb','appimage'],)}
    if c['targets'] not in allowed.get((c['platform'],c['arch']), ()):
        raise PipelineError('invalid_target_set')
    return c


def record_final_macos_inventory(root):
    """Produce the receipt only after Flutter/Xcode and packaging have finished.

    Prepare/upload never call this producer: their existing receipt validation
    must continue to reject any later runtime mutation instead of rebasing it.
    """
    from sentry_macos_inventory import (collect_inventory, load_inventory, INVENTORY,
                                        RECEIPT, VALIDATION_REPORT)
    root = root.resolve()
    build = root / 'build'
    products = build / 'macos/Build/Products/Release'
    apps = [path for path in products.glob('*.app') if path.is_dir()]
    if len(apps) != 1 or not apps[0].resolve().is_relative_to(products.resolve()):
        raise PipelineError('one_final_macos_app_required_for_inventory')
    # A failed new collection must not leave a usable old success receipt.
    paths = [build / name for name in (INVENTORY, RECEIPT, VALIDATION_REPORT)]
    if any(path.is_symlink() or not path.resolve().is_relative_to(build.resolve()) for path in paths):
        raise PipelineError('unsafe_macos_inventory_destination')
    for path in paths:
        path.unlink(missing_ok=True)
    try:
        collect_inventory(root, build, apps[0], 'Release', pods_root=root/'macos/Pods')
        load_inventory(build, apps[0], 'Release')
    except Exception:
        for path in paths[:2]:
            if not path.is_symlink() and path.resolve().is_relative_to(build.resolve()):
                path.unlink(missing_ok=True)
        raise PipelineError('macos_final_inventory_failed') from None


def package_environment(c, environment=None):
    result = dict(os.environ if environment is None else environment)
    if c['platform'] == 'windows' and c['arch'] == 'arm64':
        # sentry_flutter 9.30.1's CMake uses numeric EQUAL on a string. Its
        # supported override selects the intended ARM64 backend without editing
        # the package cache or changing the existing AMD64 backend.
        result['SENTRY_NATIVE_BACKEND'] = 'breakpad'
    if c['platform'] == 'macos':
        arch = {'amd64': 'x86_64', 'arm64': 'arm64'}[c['arch']]
        # Flutter forwards FLUTTER_XCODE_* as command-line build settings.
        # Each release matrix row ships one architecture, not a universal app.
        result.update(FLUTTER_XCODE_ARCHS=arch,
                      FLUTTER_XCODE_EXCLUDED_ARCHS='arm64' if arch == 'x86_64' else 'x86_64',
                      FLUTTER_XCODE_ONLY_ACTIVE_ARCH='NO',
                      FLUTTER_MACOS_ARM64_ONLY='false')
    return result


def package_arguments(c):
    options = ['dart-define-from-file=env.json', 'build-name='+c['base_version'],
               'build-number='+str(c['build_number']), 'split-debug-info=build/debug-info']
    if c['platform'] == 'android':
        options.append('split-per-abi')
    args = ['pub','global','run','flutter_distributor:main','package','--skip-clean',
            '--platform',c['platform'],'--targets',','.join(c['targets']),
            '--flutter-build-args='+','.join(options)]
    if c['platform'] == 'android':
        args += ['--build-target-platform=android-arm,android-arm64','--build-flavor',c['flavor']]
    else:
        args += ['--description',c['arch']]
    return args


def compose(c, defines_path='flavor_defines.json', core_path='core_sha256.json', output='env.json', app_env='stable'):
    if not isinstance(app_env,str) or not re.fullmatch(r'[A-Za-z][A-Za-z0-9_-]{0,31}',app_env):
        raise PipelineError('invalid_app_environment')
    data = json.loads(Path(defines_path).read_text(encoding='utf-8'))
    if not isinstance(data, dict) or data.get('XB_FLAVOR_ID') != c['flavor']:
        raise PipelineError('defines_flavor_mismatch')
    core = ''
    if Path(core_path).exists():
        core = json.loads(Path(core_path).read_text(encoding='utf-8')).get('CORE_SHA256', '')
        if not isinstance(core, str) or (core and not re.fullmatch(r'[0-9a-fA-F]{64}', core)):
            raise PipelineError('invalid_core_hash')
    data.update(APP_ENV=app_env, CORE_SHA256=core, XB_FORM_A='true', XB_BUILD_TAG=c['build_tag'],
                XB_PRODUCT_VERSION=c['product_version'], XB_BUILD_NUMBER=str(c['build_number']))
    write_json(output, data, private=True)


def expected_artifacts(c):
    stem = c['package_prefix']+'-'+c['product_version']+'-'+c['platform']+'-'
    if c['platform'] == 'android':
        return [('armeabi-v7a.apk',stem+'armeabi-v7a.apk'), ('arm64-v8a.apk',stem+'arm64-v8a.apk')]
    suffix = {'exe':'-setup.exe','zip':'.zip','dmg':'.dmg','deb':'.deb','appimage':'.AppImage','rpm':'.rpm'}
    return [('setup.exe' if t == 'exe' else suffix[t],stem+c['arch']+suffix[t]) for t in c['targets']]


def normalize(c, dist, manifest):
    write_json(manifest, {'schema_version': 1, 'passed': False, 'artifacts': []})
    dist = Path(dist)
    if not dist.is_dir() or dist.is_symlink():
        raise PipelineError('missing_or_unsafe_dist')
    # Nested packaging directories are normal; distribution files must be unique.
    files = [p for p in dist.iterdir() if p.is_file() or p.is_symlink()]
    package_suffixes = ('.apk','.exe','.zip','.dmg','.deb','.AppImage','.rpm')
    packages = [p for p in files if p.name.endswith(package_suffixes)]
    plans = []
    for suffix, target in expected_artifacts(c):
        # Existing final names are accepted for idempotent postbuild verification.
        if c['platform'] == 'android':
            # The pinned APK maker preserves the flavor after the ABI. Its
            # input name uses the distributor app name and base build version;
            # the public output uses the package prefix and product version.
            abi = suffix.removesuffix('.apk')
            original = (c['package_app_name']+'-'+c['base_version']+
                        '-android-'+abi+'-'+c['flavor']+'.apk')
            matches = [p for p in packages if p.name in (original, target)]
        else:
            matches = [p for p in packages if p.name.endswith(suffix)]
        if len(matches) != 1:
            raise PipelineError('missing_or_duplicate_artifact: '+suffix)
        source = matches[0]
        if source.is_symlink() or source.stat().st_size == 0:
            raise PipelineError('empty_or_symlink_artifact')
        destination = dist/target
        if source != destination and destination.exists():
            raise PipelineError('artifact_destination_exists')
        plans.append((source,destination))
    if set(packages) != {p for p,_ in plans}:
        raise PipelineError('unexpected_artifact')
    # Validate the entire set before touching any filename; no silent mv -f loss.
    completed = []
    try:
        for source,destination in plans:
            if source != destination:
                source.rename(destination)
                completed.append((source,destination))
    except OSError:
        for source,destination in reversed(completed):
            destination.rename(source)
        raise
    records = []
    for _,path in plans:
        digest = hashlib.sha256()
        with path.open('rb') as f:
            for block in iter(lambda:f.read(1024*1024), b''):
                digest.update(block)
        records.append({'file':path.name,'size':path.stat().st_size,'sha256':digest.hexdigest()})
    report = {'schema_version':1, 'passed': True, **{k:c[k] for k in ('flavor','platform','arch','product_version','build_number','source_revision')},
              'artifacts':records}
    write_json(manifest,report)
    return report



def verified_files(c, dist, manifest):
    report = json.loads(Path(manifest).read_text(encoding='utf-8'))
    for key in ('flavor','platform','arch','product_version','build_number','source_revision'):
        if report.get(key) != c[key]: raise PipelineError('manifest_identity_mismatch')
    wanted = {target for _,target in expected_artifacts(c)}
    rows = report.get('artifacts',[])
    if report.get('passed') is not True or len(rows) != len(wanted) or {r.get('file') for r in rows} != wanted:
        raise PipelineError('manifest_inventory_mismatch')
    dist = Path(dist)
    if dist.is_symlink(): raise PipelineError('unsafe_dist')
    actual = {p.name for p in dist.iterdir() if p.name.endswith(('.apk','.exe','.zip','.dmg','.deb','.AppImage','.rpm'))}
    if actual != wanted: raise PipelineError('unexpected_final_artifact')
    files=[]
    for row in rows:
        if type(row.get('size')) != int or row['size'] <= 0 or not isinstance(row.get('sha256'),str) or not re.fullmatch(r'[0-9a-f]{64}',row['sha256']):
            raise PipelineError('invalid_manifest_record')
        path=dist/row['file']
        if path.is_symlink() or not path.is_file() or path.stat().st_size != row['size']:
            raise PipelineError('final_artifact_changed')
        digest=hashlib.sha256()
        with path.open('rb') as f:
            for block in iter(lambda:f.read(1024*1024),b''): digest.update(block)
        if digest.hexdigest() != row['sha256']: raise PipelineError('final_artifact_changed')
        files.append(str(path))
    return files


def _draft_metadata_matches(release, brand, build, run, sha):
    author = release.get('author')
    return (release.get('draft') is True and release.get('target_commitish') == sha
            and isinstance(author, dict) and author.get('login') == 'github-actions[bot]'
            and release.get('name') == f'{brand} (build {build}) · run {run}'
            and release.get('body') == f'构建草稿，仅协作者可见。flavor={brand} build={build} source={sha}。以对应 Actions 运行结果为准。')


def _draft_package_names(stem):
    # Only the CI matrix; local ZIPs and optional formats cannot complete a draft.
    return {f'{stem}-{suffix}' for suffix in (
        'android-armeabi-v7a.apk', 'android-arm64-v8a.apk',
        'windows-amd64-setup.exe', 'windows-arm64-setup.exe',
        'macos-amd64.dmg', 'macos-arm64.dmg',
        'linux-amd64.deb', 'linux-amd64.AppImage', 'linux-amd64.rpm',
        'linux-arm64.deb', 'linux-arm64.AppImage',
    )}


def _draft_asset(asset):
    if (not isinstance(asset, dict) or type(asset.get('id')) is not int or asset['id'] <= 0
            or not isinstance(asset.get('name'), str) or not asset['name']
            or not isinstance(asset.get('uploader'), dict)
            or asset['uploader'].get('login') != 'github-actions[bot]'
            or asset.get('state') != 'uploaded'
            or type(asset.get('size')) is not int or asset['size'] <= 0
            or not isinstance(asset.get('digest'), str)
            or not re.fullmatch('sha256:[a-f0-9]{64}', asset['digest'])):
        raise PipelineError('invalid_release_asset')
    return asset['id'], asset['name'], asset['size'], asset['digest']


def _upload_content(path):
    if path.is_symlink() or not path.is_file():
        raise PipelineError('final_artifact_changed')
    digest = hashlib.sha256()
    size = 0
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            size += len(block)
            digest.update(block)
    if not size:
        raise PipelineError('final_artifact_changed')
    return size, 'sha256:' + digest.hexdigest()


def upload_draft(c, files):
    repo = os.environ.get('GITHUB_REPOSITORY', '')
    tag = os.environ.get('TAG', '')
    run = os.environ.get('GITHUB_RUN_ID', '')
    draft_id = os.environ.get('DRAFT_ID', '')
    if (not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', repo)
            or not re.fullmatch(r'[1-9][0-9]*', run)
            or not re.fullmatch(r'[1-9][0-9]*', draft_id)
            or not re.fullmatch(rf"pkg-{c['flavor']}-b{c['build_number']}-r{run}-a[1-9][0-9]*", tag)):
        raise PipelineError('invalid_upload_identity')
    release_id = int(draft_id)
    endpoint = f'repos/{repo}/releases/{release_id}'
    allowed = _draft_package_names(c['package_prefix'] + '-' + c['product_version'])
    wanted = {name for _, name in expected_artifacts(c)}
    paths = {Path(path).name: Path(path) for path in files}
    if len(paths) != len(files) or paths.keys() != wanted or not wanted <= allowed:
        raise PipelineError('invalid_upload_inventory')
    content = {name: _upload_content(path) for name, path in paths.items()}
    confirmed = {}

    def checked_draft():
        result = subprocess.run(['gh', 'api', endpoint], stdout=subprocess.PIPE, check=True)
        release = json.loads(result.stdout)
        if (not isinstance(release, dict) or type(release.get('id')) is not int or
                release['id'] != release_id or release.get('tag_name') != tag or
                not _draft_metadata_matches(release, c['flavor'], c['build_number'],
                                            run, c['source_revision'])):
            raise PipelineError('draft_release_changed')
        assets = release.get('assets')
        if not isinstance(assets, list):
            raise PipelineError('invalid_release_assets')
        names, ids = set(), set()
        for asset in assets:
            if not isinstance(asset, dict):
                raise PipelineError('invalid_release_assets')
            name, aid = asset.get('name'), asset.get('id')
            if (not isinstance(name, str) or name not in allowed or name in names
                    or type(aid) is not int or aid <= 0 or aid in ids):
                raise PipelineError('invalid_release_assets')
            names.add(name)
            ids.add(aid)
            # A sibling matrix job may still be streaming a different package.
            if (name not in wanted and name not in confirmed and asset.get('state') == 'starter'
                    and isinstance(asset.get('uploader'), dict)
                    and asset['uploader'].get('login') == 'github-actions[bot]'):
                continue
            record = _draft_asset(asset)
            if ((name in wanted and record[2:] != content[name])
                    or confirmed.get(name, record) != record):
                raise PipelineError('draft_asset_conflict_preserved_use_new_draft')
            confirmed[name] = record
        if not confirmed.keys() <= names:
            raise PipelineError('draft_asset_disappeared')
        return ids

    # A conflict requires a fresh draft. GitHub has no conditional replace or
    # draft-only POST: never delete, rename, retry a write, or resolve by tag.
    ids = checked_draft()
    if wanted <= confirmed.keys():
        checked_draft()
        return
    for name, path in paths.items():
        if name in confirmed:
            continue
        url = f'https://uploads.github.com/{endpoint}/assets?name={quote(name)}'
        result = subprocess.run(['gh', 'api', url, '--method', 'POST', '--input', str(path),
                                 '-H', 'Content-Type: application/octet-stream'],
                                stdout=subprocess.PIPE, check=True)
        record = _draft_asset(json.loads(result.stdout))
        if record[0] in ids or record[1:] != (name, *content[name]):
            raise PipelineError('uploaded_asset_mismatch')
        confirmed[name] = record
        ids = checked_draft()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['compose','package','normalize','value','verify','upload'])
    parser.add_argument('--context', default='build/release-context.json')
    parser.add_argument('--dist', default='dist')
    parser.add_argument('--manifest', default='build/release-artifacts.json')
    parser.add_argument('--key', choices=['product_version','base_version'])
    args = parser.parse_args(argv)
    try:
        c = read_context(args.context)
        if args.action == 'value':
            if not args.key: raise PipelineError('missing_key')
            print(c[args.key])
        elif args.action == 'compose':
            compose(c, app_env=os.environ.get('APP_ENV','stable'))
            print('Private build defines composed; values not printed')
        elif args.action == 'normalize':
            report = normalize(c,args.dist,args.manifest)
            if c['platform'] == 'linux':
                from verify_linux_packages import verify, PackageError
                try:
                    verify(c, Path(args.dist), report_path=Path(args.manifest).parent/'linux-package-audit.json')
                except (PackageError, OSError, ValueError, subprocess.SubprocessError) as error:
                    write_json(args.manifest, {'schema_version': 1, 'passed': False, 'artifacts': []})
                    raise PipelineError('linux_package_verification_failed') from error
            print('Verified distribution files: '+str(len(report['artifacts'])))
        elif args.action in ('verify','upload'):
            files = verified_files(c,args.dist,args.manifest)
            if c['platform'] == 'linux':
                from verify_linux_packages import verify, PackageError
                try:
                    verify(c, Path(args.dist), report_path=Path(args.manifest).parent/'linux-package-audit.json')
                except (PackageError, OSError, ValueError, subprocess.SubprocessError) as error:
                    write_json(args.manifest, {'schema_version': 1, 'passed': False, 'artifacts': []})
                    raise PipelineError('linux_package_verification_failed') from error
            if args.action == 'upload':
                upload_draft(c, files)
                return 0
            print('Final artifact hashes match the prepared manifest')
        else:
            # CI uses a fresh checkout. Locally stop before compilation if old
            # distributables would make this run ambiguous; never delete them.
            dist = Path(args.dist)
            if dist.is_symlink() or (dist.exists() and any(p.name.endswith(('.apk','.exe','.zip','.dmg','.deb','.AppImage','.rpm')) for p in dist.iterdir())):
                raise PipelineError('dist_contains_existing_packages_use_clean_output_workspace')
            from verify_brand_identity import verify as verify_identity
            require_native_builds(Path.cwd())
            verify_identity(Path.cwd(), c['flavor'], c['platform'])
            native = Path(os.environ.get('FLUTTER_ROOT',''))/'bin/cache/dart-sdk/bin/dart.exe'
            dart = str(native) if os.name == 'nt' and native.is_file() else shutil.which('dart')
            if not dart: raise PipelineError('dart_missing')
            require_native_content_checks(Path.cwd())
            result = subprocess.run([dart,*package_arguments(c)], env=package_environment(c), check=False)
            if result.returncode == 0 and c['platform'] == 'macos':
                record_final_macos_inventory(Path.cwd())
            return result.returncode
        return 0
    except subprocess.CalledProcessError as error:
        return error.returncode
    except (OSError, ValueError, TypeError, KeyError, PipelineError) as error:
        reason = str(error) if isinstance(error, PipelineError) else type(error).__name__
        print('Release pipeline failed: '+reason, file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
