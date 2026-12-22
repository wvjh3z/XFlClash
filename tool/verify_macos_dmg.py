#!/usr/bin/env python3
"""Verify the normalized release DMG against the final Xcode product, offline."""
from __future__ import annotations

import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import unicodedata

from release_pipeline import read_context, verified_files, write_json
from sentry_macho import inspect_macho, is_macho

REPORT = Path('build/macos-dmg-evidence.json')
PRODUCTS = Path('build/macos/Build/Products/Release')
HDIUTIL = '/usr/bin/hdiutil'
CODESIGN = '/usr/bin/codesign'


class VerificationError(ValueError):
    pass


def require(condition, reason):
    if not condition:
        raise VerificationError(reason)


def run(*args):
    return subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True,
                          env={'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'}, timeout=300)


def signature(path):
    display = run(CODESIGN, '--display', '--verbose=4', path)
    if display.returncode:
        require(display.returncode == 1 and
                display.stderr.rstrip().endswith(b': code object is not signed at all'),
                'signature_inspection_failed')
        return 'unsigned'
    require(run(CODESIGN, '--verify', path).returncode == 0, 'invalid_signature')
    return 'adhoc' if b'Signature=adhoc' in display.stderr.splitlines() else 'signed'


def readonly_mount(path):
    return (not path.is_symlink() and path.is_mount()
            and os.statvfs(path).f_flag & os.ST_RDONLY)


@contextmanager
def mounted(dmg):
    require(run(HDIUTIL, 'verify', dmg).returncode == 0, 'dmg_verify_failed')
    # Never recursively clean up a directory that could still contain a mount.
    private = Path(tempfile.mkdtemp(prefix='verify-dmg-')).resolve()
    volume = private / 'volume'
    attached = False
    detach = volume
    primary = None
    try:
        volume.mkdir(mode=0o700)
        result = run(HDIUTIL, 'attach', '-readonly', '-nobrowse', '-noautoopen',
                     '-mountpoint', volume, '-plist', dmg)
        attached = result.returncode == 0
        require(attached, 'dmg_attach_failed')
        entities = plistlib.loads(result.stdout)['system-entities']
        points = [entry['mount-point'] for entry in entities if 'mount-point' in entry]
        if points != [str(volume)]:
            # Only use a device from this attach result, never a foreign mount path.
            detach = next((entry['dev-entry'] for entry in entities
                           if re.fullmatch(r'/dev/disk[0-9]+', entry.get('dev-entry', ''))), volume)
            raise VerificationError('unexpected_mount')
        require(readonly_mount(volume), 'unsafe_mount')
        yield volume
    except BaseException as error:
        primary = error
        raise
    finally:
        stage = 'dmg_detach_failed'
        try:
            if attached or volume.is_mount():
                require(run(HDIUTIL, 'detach', detach).returncode == 0, stage)
            stage = 'dmg_mount_directory_cleanup_failed'
            if volume.exists():
                volume.rmdir()
            private.rmdir()
        except Exception as cleanup:
            if primary is None:
                raise VerificationError(stage) from cleanup
            # Do not let cleanup hide the reason this package was rejected.
            primary.cleanup_failure = stage


def entries(root):
    """Walk physical directories only, propagating all enumeration errors."""
    device = root.stat().st_dev
    pending = [root]
    while pending:
        for path in pending.pop().iterdir():
            info = path.lstat()
            require(info.st_dev == device, 'nested_mount')
            yield path, info.st_mode
            if stat.S_ISDIR(info.st_mode):
                pending.append(path)


def one_app(root, *, image=False):
    apps = []
    applications_link = False
    device = root.stat().st_dev
    for path in root.iterdir():
        require(path.lstat().st_dev == device, 'nested_mount')
        if path.name.casefold().endswith('.app'):
            require(not path.is_symlink() and path.is_dir(), 'invalid_app')
            apps.append(path)
        elif image:
            if path.name == 'Applications' and path.is_symlink() and os.readlink(path) == '/Applications':
                applications_link = True
                continue
            require(not path.is_symlink(), 'unexpected_volume_link')
            if path.is_dir():
                if path.name in ('.Trashes', '.Spotlight-V100', '.fseventsd'):
                    continue
                for child, mode in entries(path):
                    require(not stat.S_ISLNK(mode) and not child.name.casefold().endswith('.app'),
                            'unexpected_volume_entry')
    require(len(apps) == 1, 'one_app_required')
    if image and os.name != 'nt':
        require(applications_link, 'missing_applications_link')
    return apps[0]


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    return digest.hexdigest()


def inventory(app):
    files, links = {}, []
    for path, mode in entries(app):
        relative = unicodedata.normalize('NFC', path.relative_to(app).as_posix())
        require(relative not in files and not path.name.casefold().endswith('.app'),
                'ambiguous_bundle_entry')
        if stat.S_ISLNK(mode):
            target = Path(os.readlink(path))
            # Standard framework aliases (Versions/Current, Resources, etc.)
            # are relative and never ascend. Validate all links before following any.
            require(not target.is_absolute() and '..' not in target.parts, 'unsafe_bundle_link')
            links.append(path)
            files[relative] = ['link', os.readlink(path)]
        elif stat.S_ISDIR(mode):
            files[relative] = ['directory']
        else:
            require(stat.S_ISREG(mode), 'invalid_bundle_entry')
            files[relative] = ['file', mode & 0o6111, sha256(path)]
    for link in links:
        require(link.resolve(strict=True).is_relative_to(app), 'unsafe_bundle_link')
    return files


def framework_member(framework, relative):
    # Xcode can expose a versioned framework through aliases or directly under A.
    members = {path.resolve(strict=True) for path in
               (framework / relative, framework / 'Versions/A' / relative) if path.exists()}
    require(len(members) == 1, 'missing_or_ambiguous_framework_member')
    return members.pop()


def inspect_app(app, context, bundle_id):
    files = inventory(app)
    contents = app / 'Contents'
    info = plistlib.loads((contents / 'Info.plist').read_bytes())
    runner = info['CFBundleExecutable']
    require(isinstance(runner, str) and runner not in ('', '.', '..', 'FlClashCore')
            and '/' not in runner and '\\' not in runner and runner == app.stem,
            'invalid_executable')
    # Flutter's build-name is the base version. Product version identifies the DMG.
    require(info['CFBundleIdentifier'] == bundle_id and info['CFBundlePackageType'] == 'APPL'
            and info['CFBundleShortVersionString'] == context['base_version']
            and info['CFBundleVersion'] == str(context['build_number']), 'bundle_identity_mismatch')
    framework = contents / 'Frameworks/App.framework'
    assets = framework_member(framework, 'Resources/flutter_assets')
    fallback = assets / 'flavors' / context['flavor'] / 'assets/fallback.bin'
    require([name for name in files if name.endswith('/fallback.bin')] ==
            [fallback.relative_to(app).as_posix()] and not fallback.is_symlink()
            and fallback.is_file() and fallback.stat().st_size, 'invalid_fallback')
    expected = {'amd64': 'x86_64', 'arm64': 'arm64'}[context['arch']]
    required = {contents / 'MacOS' / runner: 2, contents / 'MacOS/FlClashCore': 2,
                framework_member(framework, 'App'): 6}
    modules = {}
    for name, record in files.items():
        path = app / name
        if record[0] != 'file' or not is_macho(path):
            continue
        variants = inspect_macho(path)['variants']
        uuids = {item['architecture']: item['uuid'] for item in variants}
        require(expected in uuids and set(uuids) <= {'x86_64', 'arm64'}
                and all(value and value != '00000000-0000-0000-0000-000000000000'
                        for value in uuids.values()), 'invalid_architecture_or_uuid')
        if path in required:
            kind = required.pop(path)
            require(all(item['filetype'] == kind and item['has_executable_text']
                        for item in variants), 'invalid_runtime')
            if kind == 2:
                require(record[1] & stat.S_IXUSR, 'non_executable_runtime')
            if path.name == runner:
                require(len(variants) == 1, 'unexpected_runner_slice')
        modules[name] = uuids
    require(not required, 'missing_runtime')
    return dict(bundle_id=bundle_id, base_version=info['CFBundleShortVersionString'],
                core_signature=signature(contents / 'MacOS/FlClashCore'),
                framework_signature=signature(framework),
                signature=signature(app), modules=modules,
                core_sha256=files['Contents/MacOS/FlClashCore'][2],
                fallback_sha256=files[fallback.relative_to(app).as_posix()][2],
                bundle_sha256=hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest())


def verify(root):
    root = root.resolve()
    context_path = root / 'build/release-context.json'
    manifest = root / 'build/release-artifacts.json'
    products = root / PRODUCTS
    for path in (context_path, manifest, products):
        require(path.resolve(strict=True) == path, 'unsafe_release_path')
    context = read_context(context_path)
    require(context['platform'] == 'macos', 'expected_macos_context')
    dist = root / 'dist'
    data = json.loads(manifest.read_text(encoding='utf-8'))
    dmg, = map(Path, verified_files(context, dist, manifest))
    require(type(data['schema_version']) is int and data['schema_version'] == 1
            and type(data['build_number']) is int,
            'invalid_artifact_manifest')
    require([p for p in dist.iterdir() if p.suffix.lower() == '.dmg'] == [dmg],
            'one_dmg_required')
    brands = json.loads((root / 'tool/identity/brands.json').read_text(encoding='utf-8'))
    bundle_id = brands[context['flavor']]['id']
    source = one_app(products)
    reference = inspect_app(source, context, bundle_id)
    with mounted(dmg) as volume:
        app = one_app(volume, image=True)
        require(app.name == source.name, 'app_name_mismatch')
        actual = inspect_app(app, context, bundle_id)
        require(actual == reference, 'packaged_app_changed')
    image_signature = signature(dmg)
    verified_files(context, dist, manifest)
    require(read_context(context_path) == context
            and json.loads(manifest.read_text(encoding='utf-8')) == data, 'release_inputs_changed')
    record = data['artifacts'][0]
    return dict(schema_version=1, passed=True, platform='macos', flavor=context['flavor'],
                arch=context['arch'], source_revision=context['source_revision'],
                product_version=context['product_version'], build_number=context['build_number'],
                artifacts=[{key: record[key] for key in ('file', 'sha256', 'size')}],
                dmg_signature=image_signature, app=actual)


def main(argv=None):
    argparse.ArgumentParser(description=__doc__).parse_args(argv)
    try:
        require(not REPORT.parent.is_symlink(), 'unsafe_build_directory')
        write_json(REPORT, {'passed': False})
        report = verify(Path.cwd())
        write_json(REPORT, report)
    except Exception as error:
        # Never include native tool output, private paths or untrusted plist text.
        reason = str(error) if isinstance(error, VerificationError) else type(error).__name__
        print(f'macOS DMG verification failed: {reason}', file=sys.stderr)
        cleanup = getattr(error, 'cleanup_failure', None)
        if cleanup:
            print(f'macOS DMG cleanup also failed: {cleanup}', file=sys.stderr)
        try:
            if not REPORT.parent.is_symlink():
                write_json(REPORT, {'passed': False, 'error': reason, 'cleanup_error': cleanup})
        except OSError:
            print('macOS DMG failure report unavailable', file=sys.stderr)
        return 1
    print(f'macOS DMG verified: {REPORT}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
