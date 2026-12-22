#!/usr/bin/env python3
"""Read final Linux packages without installing/executing them; bind native and fallback bytes to bundle."""
from __future__ import annotations
import argparse
import configparser
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import stat
import struct
import sys
import subprocess
import tarfile
import tempfile


HELPER = 'FlClashHelperService'
RUNNERS = {'FlClash', 'FlClashCore', HELPER}
MANIFEST = 'manifest.json'
ASSETS = 'data/flutter_assets/'
APPLICATIONS = 'usr/share/applications/'


class PackageError(RuntimeError):
    pass


def safe_name(raw):
    name = raw.removeprefix('./')
    p = PurePosixPath(name)
    if p.is_absolute() or '..' in p.parts or '\\' in name or '\x00' in name:
        raise PackageError('unsafe_package_path')
    return p.as_posix()


def cpio_members(stream, *, manifest=None, fallback=None):
    """Read newc records; never materialize archive links or execute scriptlets."""
    def exact(size):
        if not 0 <= size <= 512 * 1024 * 1024:
            raise PackageError('unsafe_cpio_size')
        data = stream.read(size)
        if len(data) != size:
            raise PackageError('truncated_cpio')
        return data
    while True:
        header = exact(110)
        if header[:6] not in (b'070701', b'070702'):
            raise PackageError('unsupported_cpio')
        try:
            values = [int(header[i:i+8], 16) for i in range(6, 110, 8)]
        except ValueError as error:
            raise PackageError('invalid_cpio_header') from error
        size, namesize = values[6], values[11]
        if not 1 <= namesize <= 4096:
            raise PackageError('unsafe_cpio_name')
        name = exact(namesize)
        if name[-1:] != b'\0':
            raise PackageError('invalid_cpio_name')
        name = safe_name(name[:-1].decode('utf-8'))
        exact(-(110 + namesize) % 4)
        data = exact(size)
        exact(-size % 4)
        if name == 'TRAILER!!!':
            return
        # A newc hard link can carry the full contents on the last record.
        if name == manifest and values[4] != 1:
            raise PackageError('invalid_packaged_manifest')
        if name == fallback and values[4] != 1:
            raise PackageError('invalid_packaged_fallback')
        if (manifest is not None and name.startswith(APPLICATIONS)
                and name.endswith('.desktop') and values[4] != 1):
            raise PackageError('invalid_packaged_desktop')
        yield name, values[1], data


def run(command, **kwargs):
    result = subprocess.run([str(v) for v in command], stderr=subprocess.PIPE,
                            timeout=180, check=False, **kwargs)
    if result.returncode:
        error = PackageError('package_reader_failed:' + Path(command[0]).name)
        error.exit_code = result.returncode
        raise error
    return result


def expected_modules(bundle):
    """Include the validated manifest in the byte inventory, not the ELF count."""
    result = {}
    for path in sorted(bundle.rglob('*')):
        if not path.is_file() or path.is_symlink():
            continue
        with path.open('rb') as stream:
            if stream.read(4) != b'\x7fELF':
                continue
        result[path.relative_to(bundle).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    if not RUNNERS <= result.keys():
        raise PackageError('missing_bundle_runners')
    manifest = bundle / MANIFEST
    if manifest.is_symlink() or not manifest.is_file() or manifest.stat().st_nlink != 1:
        raise PackageError('invalid_bundle_manifest')
    data = manifest.read_bytes()
    try:
        # The setup hook writes one field. Keep pairs so duplicate keys cannot
        # hide a second digest; decode UTF-8 just like the desktop reader.
        fields = json.loads(data.decode('utf-8'), object_pairs_hook=tuple)
    except (ValueError, RecursionError) as error:
        raise PackageError('invalid_bundle_manifest') from error
    if fields != (('coreSha256', result['FlClashCore']),):
        raise PackageError('invalid_bundle_manifest')
    result[MANIFEST] = hashlib.sha256(data).hexdigest()
    return result


def rpm_helper_modes(package, prefix):
    # RPM installs the owner named in its header, not the numeric uid in
    # rpm2cpio's newc stream. Bind those header records to the payload modes.
    paths = {prefix.rstrip('/'), prefix + HELPER}
    query = r'[%{FILENAMES}\t%{FILEMODES}\t%{FILEUSERNAME}\n]'
    output = run(['rpm', '-qp', '--qf', query, package], stdout=subprocess.PIPE).stdout
    modes = {}
    for row in output.rstrip(b'\n').split(b'\n'):
        fields = row.split(b'\t')
        if len(fields) != 3 or not fields[0].startswith(b'/') or not fields[1].isdigit():
            raise PackageError('invalid_rpm_helper_metadata')
        name = safe_name(fields[0][1:].decode('utf-8'))
        if name not in paths:
            continue
        if name in modes:
            raise PackageError('invalid_rpm_helper_metadata')
        if fields[2] != b'root':
            raise PackageError('invalid_helper_owner')
        modes[name] = int(fields[1])
    if modes.keys() != paths:
        raise PackageError('invalid_rpm_helper_metadata')
    return modes


def bundle_fallback(bundle, context):
    flavors = bundle / ASSETS / 'flavors'
    paths = list(flavors.rglob('fallback.bin'))
    # Native-only probes use partial contexts and may have no Flutter assets.
    # A release context always requires the explicitly selected brand.
    if not paths and 'schema_version' not in context:
        return None
    if len(paths) != 1:
        raise PackageError('invalid_bundle_fallback')
    path = paths[0]
    flavor = context.get('flavor')
    if 'schema_version' not in context and 'flavor' not in context:
        flavor = path.relative_to(flavors).parts[0]
    relative = f'{ASSETS}flavors/{flavor}/assets/fallback.bin'
    if (flavor not in ('brand_a', 'brand_b') or path != bundle / relative
            or not path.is_file() or path.is_symlink()
            or not path.resolve().is_relative_to(bundle.resolve()) or not path.stat().st_size):
        raise PackageError('invalid_bundle_fallback')
    return relative, path.read_bytes()


def checked_fallback_members(members, prefix, fallback):
    relative, expected = fallback
    found = False
    for name, mode, data in members:
        name = safe_name(name)
        if PurePosixPath(name).name == 'fallback.bin':
            if (found or name != prefix + relative or not stat.S_ISREG(mode)
                    or mode & 0o444 != 0o444 or mode & 0o002 or data != expected):
                raise PackageError('invalid_packaged_fallback')
            found = True
        yield name, mode, data
    if not found:
        raise PackageError('invalid_packaged_fallback')


def verify_members(members, prefix, expected, launcher=None, *, rpm_modes=None, fallback=None,
                   desktop=None, display_name=None):
    if fallback is not None:
        members = checked_fallback_members(members, prefix, fallback)
    seen = set()
    launcher_seen = False
    desktop_seen = False
    directory_seen = False
    manifest_digest = None
    for name, mode, data in members:
        name = safe_name(name)
        if rpm_modes is not None and name in rpm_modes and mode != rpm_modes[name]:
            raise PackageError('invalid_rpm_helper_metadata')
        # Linux ensure_root_owned checks the executable and its immediate parent.
        if name == prefix.rstrip('/'):
            if directory_seen or not stat.S_ISDIR(mode) or mode & 0o022 or mode & 0o111 != 0o111:
                raise PackageError('unsafe_helper_directory')
            directory_seen = True
            continue
        if desktop is not None:
            app, wm_class = desktop
            if name.startswith(APPLICATIONS) and name.endswith('.desktop'):
                if (desktop_seen or name != APPLICATIONS + app + '.desktop'
                        or not stat.S_ISREG(mode) or not mode & 0o400 or mode & 0o002):
                    raise PackageError('invalid_packaged_desktop')
                verify_desktop(data, app, wm_class=wm_class, display_name=display_name)
                desktop_seen = True
            # The DEB creates this link in postinst, never in the data tar.
            if launcher is None and name == 'usr/bin/' + app:
                raise PackageError('invalid_packaged_launcher')
        if launcher is not None and name == launcher[0]:
            if launcher_seen or not stat.S_ISLNK(mode) or data != launcher[1].encode():
                raise PackageError('invalid_packaged_launcher')
            launcher_seen = True
        if not name.startswith(prefix):
            continue
        relative = name[len(prefix):]
        if relative == MANIFEST:
            if (manifest_digest is not None or not stat.S_ISREG(mode)
                    or mode & 0o444 != 0o444 or mode & 0o002):
                raise PackageError('invalid_packaged_manifest')
            manifest_digest = hashlib.sha256(data).hexdigest()
            continue
        if relative not in expected:
            if stat.S_ISREG(mode) and data.startswith(b'\x7fELF'):
                raise PackageError('unexpected_packaged_native_module')
            continue
        if relative in seen or not stat.S_ISREG(mode):
            raise PackageError('duplicate_or_linked_native_module')
        seen.add(relative)
        if hashlib.sha256(data).hexdigest() != expected[relative]:
            raise PackageError('packaged_native_bytes_changed:' + relative)
        executable = mode & 0o111
        forbidden_write = 0o022 if relative == HELPER else 0o002
        if (relative in RUNNERS and (executable != 0o111 or mode & forbidden_write)) or ('/' not in relative and not executable):
            raise PackageError('packaged_runner_not_executable')
    if HELPER in expected and not directory_seen:
        raise PackageError('unsafe_helper_directory')
    if launcher is not None and not launcher_seen:
        raise PackageError('missing_packaged_launcher')
    if desktop is not None and not desktop_seen:
        raise PackageError('invalid_packaged_desktop')
    if seen != expected.keys() - {MANIFEST}:
        raise PackageError('missing_packaged_native_module')
    if manifest_digest is None or manifest_digest != expected.get(MANIFEST):
        raise PackageError('invalid_packaged_manifest')


def appimage_payload_offset(package, architecture):
    """Read the pinned type-2 ELF/SquashFS boundary without executing the image."""
    with Path(package).open('rb') as stream:
        header = stream.read(64)
        if (len(header) != 64 or header[:7] != b'\x7fELF\x02\x01\x01'
                or header[8:11] != b'AI\x02'):
            raise PackageError('invalid_appimage_container')
        machine = struct.unpack_from('<H', header, 18)[0]
        if machine != {'amd64': 62, 'arm64': 183}[architecture]:
            raise PackageError('appimage_architecture_mismatch')
        section_offset = struct.unpack_from('<Q', header, 40)[0]
        header_size = struct.unpack_from('<H', header, 52)[0]
        entry_size, count = struct.unpack_from('<HH', header, 58)
        offset = section_offset + entry_size * count
        stream.seek(0, 2)
        size = stream.tell()
        if header_size != 64 or section_offset < 64 or entry_size != 64 or not count or offset + 96 > size:
            raise PackageError('invalid_appimage_boundary')
        stream.seek(offset)
        if stream.read(4) != b'hsqs':
            raise PackageError('invalid_appimage_squashfs')
    return offset


# Match the entire pinned launcher, not isolated strings that can occur in
# comments or after an early exit. Never source the script from an artifact.
APPIMAGE_APPRUN = b"""#!/bin/bash
set -e
# Preserve the environment before changing cwd/library search paths.
if [ "${XBOARD_APPIMAGE_ENV_SAVED:-}" != "1" ]; then
  export XBOARD_APPIMAGE_ORIGINAL_CWD="$(pwd -P)"
  export XBOARD_APPIMAGE_ORIGINAL_LD_SET="${LD_LIBRARY_PATH+x}"
  export XBOARD_APPIMAGE_ORIGINAL_LD="${LD_LIBRARY_PATH-}"
  export XBOARD_APPIMAGE_ENV_SAVED=1
fi
export APPDIR="$(CDPATH= cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd -P)"
export XBOARD_APPIMAGE_ROOT="$APPDIR"
export XBOARD_APPIMAGE_EXECUTABLE="$APPDIR"/'FlClash'
cd -- "$APPDIR"
export LD_LIBRARY_PATH="$APPDIR/usr/lib"
exec "$XBOARD_APPIMAGE_EXECUTABLE" "$@"
"""


def verify_desktop(data, app_name, *, wm_class=None, appimage=False, display_name=None):
    code = 'invalid_appimage_desktop' if appimage else 'invalid_packaged_desktop'
    desktop = configparser.ConfigParser(interpolation=None, delimiters=('=',))
    desktop.optionxform = str
    try:
        text = data.decode('utf-8')
        # Desktop entries have no INI continuation lines. An indented second
        # Exec must not disappear into an unrelated value in ConfigParser.
        if '\x00' in text or any(line[:1].isspace() for line in text.splitlines()):
            raise PackageError(code)
        desktop.read_string(text)
    except (UnicodeError, configparser.Error) as error:
        raise PackageError(code) from error
    if desktop.defaults() or desktop.sections()[:1] != ['Desktop Entry']:
        raise PackageError(code)
    entry = desktop['Desktop Entry']
    if (entry.get('Type') != 'Application' or not entry.get('Name')
            or (display_name is not None and entry.get('Name') != display_name)
            or entry.get('Icon') != app_name
            or entry.get('Exec') != ('AppRun %u' if appimage else app_name + ' %U')
            or 'x-scheme-handler/' in entry.get('MimeType', '').lower()
            or any(key in entry for key in ('DBusActivatable', 'TryExec', 'Hidden', 'NoDisplay'))):
        raise PackageError(code)
    if not appimage:
        # The pinned DEB/RPM makers emit the desktop spec version here.
        # Product versions belong to package headers, never to this field.
        if (entry.get('Version') != '1.0' or entry.get('StartupWMClass') != wm_class
                or 'Actions' in entry or len(desktop.sections()) != 1):
            raise PackageError(code)
        return
    for section in desktop.sections()[1:]:
        if not section.startswith('Desktop Action ') or not re.fullmatch(
                r'AppRun .* %u', desktop[section].get('Exec', '')):
            raise PackageError(code)


def verify_appimage_desktop(data, app_name):
    # This maker emits neither StartupWMClass nor a desktop Version.
    verify_desktop(data, app_name, appimage=True)


def verify_deb_launcher(package, app):
    # Match the entire pinned postinst without sourcing any package code.
    expected = (f'#!/usr/bin/env sh\nln -sfn /usr/share/{app}/FlClash /usr/bin/{app}\n'
                f'chmod +x /usr/bin/{app}\nexit 0').encode()
    found = False
    with tempfile.TemporaryFile() as control:
        run(['dpkg-deb', '--ctrl-tarfile', package], stdout=control)
        control.seek(0)
        with tarfile.open(fileobj=control, mode='r|') as archive:
            for member in archive:
                if safe_name(member.name) != 'postinst':
                    continue
                if (found or not member.isfile() or member.uid != 0
                        or not member.mode & 0o100 or member.mode & 0o022
                        or member.size > len(expected) + 1
                        or archive.extractfile(member).read().removesuffix(b'\n') != expected):
                    raise PackageError('invalid_packaged_launcher')
                found = True
    if not found:
        raise PackageError('missing_packaged_launcher')


def verify_appimage_fallback(package, offset, fallback):
    relative, expected = fallback
    reader = ['unsquashfs', '-offset', str(offset), '-no-wildcards']
    # Listing just the selected file would hide a second brand. A symlink's
    # displayed name includes its target; never treat it as a regular asset.
    listing = run([*reader, '-lln', package], stdout=subprocess.PIPE).stdout
    found = False
    for line in listing.splitlines():
        mode, _, rest = line.partition(b' ')
        name = rest.partition(b' squashfs-root/')[2]
        if mode.startswith(b'l'):
            name = name.partition(b' -> ')[0]
        if name.rsplit(b'/', 1)[-1] != b'fallback.bin':
            continue
        if (found or name != relative.encode() or not mode.startswith(b'-')
                or mode[1::3] != b'rrr' or mode[8:9] == b'w'):
            raise PackageError('invalid_packaged_fallback')
        found = True
    if not found or run([*reader, '-cat', package, relative], stdout=subprocess.PIPE).stdout != expected:
        raise PackageError('invalid_packaged_fallback')


def verify_appimage(package, expected, architecture, app_name, *, fallback=None, display_name=None):
    offset = appimage_payload_offset(package, architecture)
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', app_name) or not RUNNERS <= expected.keys():
        raise PackageError('invalid_appimage_launcher')
    if MANIFEST not in expected:
        raise PackageError('invalid_bundle_manifest')
    desktop = app_name + '.desktop'
    reader = ['unsquashfs', '-offset', str(offset), '-no-wildcards']
    # -cat alone cannot establish file type or execute permission. Numeric
    # listings avoid user/group names and do not materialize any archive links.
    executables = RUNNERS | {'AppRun'}
    required = executables | {desktop, MANIFEST}
    seen = set()
    listing = run([*reader, '-lln', package, *sorted(required)], stdout=subprocess.PIPE).stdout
    for line in listing.splitlines():
        mode, _, rest = line.partition(b' ')
        name = rest.partition(b' squashfs-root/')[2].decode('utf-8')
        if name in required:
            if name in seen or not mode.startswith(b'-'):
                if name == MANIFEST:
                    raise PackageError('invalid_packaged_manifest')
                raise PackageError('invalid_appimage_launcher')
            if name == MANIFEST and (mode[1::3] != b'rrr' or mode[8:9] == b'w'):
                raise PackageError('invalid_packaged_manifest')
            if name in executables and (mode[3::3] != b'xxx' or mode[8:9] == b'w'):
                if name in ('FlClashCore', 'FlClashHelperService'):
                    raise PackageError('packaged_runner_not_executable')
                raise PackageError('invalid_appimage_launcher')
            seen.add(name)
    if MANIFEST not in seen:
        raise PackageError('invalid_packaged_manifest')
    if seen != required:
        raise PackageError('invalid_appimage_launcher')

    def read(name):
        return run([*reader, '-cat', package, name], stdout=subprocess.PIPE).stdout

    if read('AppRun') != APPIMAGE_APPRUN:
        raise PackageError('invalid_appimage_launcher')
    verify_desktop(read(desktop), app_name, appimage=True, display_name=display_name)
    for name, digest in expected.items():
        data = read(name)
        if hashlib.sha256(data).hexdigest() != digest:
            if name == MANIFEST:
                raise PackageError('invalid_packaged_manifest')
            raise PackageError('packaged_native_bytes_changed:' + name)
    if fallback is not None:
        verify_appimage_fallback(package, offset, fallback)
    return offset


def verify_archive_architecture(package, kind, arch):
    if kind == 'rpm':
        machine = run(['rpm','-qp','--qf','%{ARCH}',package], stdout=subprocess.PIPE).stdout.strip()
        if machine != {'amd64': b'x86_64', 'arm64': b'aarch64'}[arch]:
            raise PackageError('rpm_architecture_mismatch')
    else:
        machine = run(['dpkg-deb','-f',package,'Architecture'], stdout=subprocess.PIPE).stdout.strip()
        if machine != arch.encode('ascii'):
            raise PackageError('deb_architecture_mismatch')


def archive_members(package, kind, prefix, fallback, *, native):
    with tempfile.TemporaryFile() as payload:
        if kind == 'rpm':
            run(['rpm2cpio', package], stdout=payload)
            payload.seek(0)
            yield from cpio_members(payload, manifest=prefix + MANIFEST if native else None,
                                    fallback=prefix + fallback[0] if fallback else None)
            return
        run(['dpkg-deb','--fsys-tarfile',package], stdout=payload)
        payload.seek(0)
        with tarfile.open(fileobj=payload, mode='r|') as archive:
            for member in archive:
                if native and member.uid != 0 and safe_name(member.name) in (prefix.rstrip('/'), prefix + HELPER):
                    raise PackageError('invalid_helper_owner')
                if member.isfile():
                    if member.size > 512 * 1024 * 1024:
                        raise PackageError('unsafe_tar_size')
                    yield member.name, stat.S_IFREG | stat.S_IMODE(member.mode), archive.extractfile(member).read()
                elif member.isdir():
                    yield member.name, stat.S_IFDIR | stat.S_IMODE(member.mode), b''
                else:
                    yield member.name, 0, b''


def verify_package_fallback(package, context, expected):
    """Independent asset audit: compare to the selected source, without requiring native inputs."""
    fallback = (f"{ASSETS}flavors/{context['flavor']}/assets/fallback.bin", expected)
    if package.suffix == '.AppImage':
        verify_appimage_fallback(package, appimage_payload_offset(package, context['arch']), fallback)
        return
    if package.suffix not in ('.deb', '.rpm'):
        raise PackageError('invalid_packaged_fallback')
    kind = package.suffix[1:]
    verify_archive_architecture(package, kind, context['arch'])
    prefix = 'usr/share/' + context['package_app_name'] + '/'
    members = archive_members(package, kind, prefix, fallback, native=False)
    for _ in checked_fallback_members(members, prefix, fallback):
        pass


def verify(context, dist=Path('dist'), build=Path('build'), *, report_path=None):
    # Write a fresh, bounded diagnostic even if failure precedes the first package.
    from release_pipeline import write_json
    build, dist = Path(build), Path(dist)
    report_path = Path(report_path) if report_path is not None else build/'linux-package-audit.json'
    audit = {'schema_version': 1, 'passed': False, 'stage': 'bundle', 'format': None, 'packages': []}
    write_json(report_path, audit)
    try:
        records = _verify(context, dist, build, audit)
    except Exception as error:
        codes = {
            'unsafe_package_path', 'unsafe_cpio_size', 'truncated_cpio', 'unsupported_cpio',
            'invalid_cpio_header', 'unsafe_cpio_name', 'invalid_cpio_name', 'package_reader_failed',
            'missing_bundle_runners', 'invalid_packaged_launcher', 'unexpected_packaged_native_module',
            'duplicate_or_linked_native_module', 'packaged_native_bytes_changed',
            'packaged_runner_not_executable', 'missing_packaged_launcher', 'missing_packaged_native_module',
            'unsafe_helper_directory', 'invalid_helper_owner', 'invalid_rpm_helper_metadata',
            'ambiguous_linux_package', 'rpm_version_mismatch', 'deb_version_mismatch', 'unsafe_tar_size',
            'invalid_bundle_manifest', 'invalid_packaged_manifest',
            'invalid_bundle_fallback', 'invalid_packaged_fallback',
            'rpm_architecture_mismatch', 'deb_architecture_mismatch',
            'invalid_appimage_container', 'appimage_architecture_mismatch',
            'invalid_appimage_boundary', 'invalid_appimage_squashfs',
            'invalid_appimage_launcher', 'invalid_appimage_desktop',
            'invalid_packaged_desktop', 'linux_package_identity_mismatch',
        }
        code, _, detail = str(error).partition(':') if isinstance(error, PackageError) else ('', '', '')
        audit['error'] = {'code': code if code in codes else 'package_verification_failed',
                          'exception_type': type(error).__name__}
        if code == 'package_reader_failed' and detail in {'rpm', 'rpm2cpio', 'dpkg-deb', 'unsquashfs'}:
            audit['error']['reader'] = detail
            if type(getattr(error, 'exit_code', None)) is int:
                audit['error']['exit_code'] = error.exit_code
        if code == 'packaged_native_bytes_changed' and re.fullmatch(r'[A-Za-z0-9_./-]{1,200}', detail):
            audit['error']['module'] = detail
        write_json(report_path, audit)
        print('Linux package audit failed: ' + json.dumps(audit['error'], ensure_ascii=True)
              + ' format=' + str(audit['format']) + ' stage=' + audit['stage'], file=sys.stderr)
        if isinstance(error, PackageError):
            raise
        raise PackageError('package_verification_failed') from error
    audit.update(passed=True, stage='complete')
    write_json(report_path, audit)
    return records


def _verify(context, dist, build, audit):
    arch = 'x64' if context['arch'] == 'amd64' else 'arm64'
    bundle = build/'linux'/arch/'release/bundle'
    expected = expected_modules(bundle)
    fallback = bundle_fallback(bundle, context)
    app = context['package_app_name']
    identities = json.loads((Path(__file__).parent/'identity/brands.json').read_text(encoding='utf-8'))
    # Native-only probes may omit flavor. Releases must bind the app to the
    # selected brand, even if all package metadata agrees on a different one.
    identity = next((item for flavor, item in identities.items()
                     if item['slug'] == app and context.get('flavor', flavor) == flavor), None)
    if identity is None:
        raise PackageError('linux_package_identity_mismatch')
    product = context['product_version'].split('+')[0].replace('-', '~', 1)
    number = str(context['build_number'])
    records = audit['packages']
    for kind in context['targets']:
        audit.update(format=kind, stage='package_selection')
        # Production packaging uses the injected display name, which may be
        # localized and is not the ASCII install slug. Native-only test
        # bundles do not include the distributor configuration.
        display_name = None
        if build == Path('build') or (build.parent/'linux/packaging').exists():
            config = build.parent/'linux/packaging'/kind/'make_config.yaml'
            labels = re.findall(r'^display_name:[ \t]*(.+)$', config.read_text(encoding='utf-8'), re.M)
            if len(labels) != 1 or not labels[0].strip():
                raise PackageError('linux_package_identity_mismatch')
            display_name = labels[0].strip()
        suffix = {'deb':'.deb', 'rpm':'.rpm', 'appimage':'.AppImage'}[kind]
        files = list(dist.glob('*' + suffix))
        if len(files) != 1 or files[0].is_symlink():
            raise PackageError('ambiguous_linux_package')
        package = files[0]
        audit['stage'] = 'metadata'
        if kind in ('deb', 'rpm'):
            prefix = 'usr/share/' + app + '/'
            if kind == 'rpm':
                meta = run(['rpm','-qp','--qf','%{EPOCH}:%{VERSION}-%{RELEASE}',package], stdout=subprocess.PIPE).stdout.decode()
                if not re.fullmatch(re.escape('1:' + product + '-' + number) + r'(?:\.[A-Za-z0-9._]+)?', meta):
                    raise PackageError('rpm_version_mismatch')
            else:
                meta = run(['dpkg-deb','-f',package,'Version'], stdout=subprocess.PIPE).stdout.decode().strip()
                if meta != '1:' + product + '+' + number:
                    raise PackageError('deb_version_mismatch')
            verify_archive_architecture(package, kind, context['arch'])
            query = (['rpm', '-qp', '--qf', '%{NAME}', package] if kind == 'rpm'
                     else ['dpkg-deb', '-f', package, 'Package'])
            if run(query, stdout=subprocess.PIPE).stdout.strip() != app.encode():
                raise PackageError('linux_package_identity_mismatch')
            if kind == 'deb':
                verify_deb_launcher(package, app)
            rpm_modes = rpm_helper_modes(package, prefix) if kind == 'rpm' else None
            launcher = ('usr/bin/'+app, '/'+prefix+'FlClash') if kind == 'rpm' else None
            audit['stage'] = 'payload'
            members = archive_members(package, kind, prefix, fallback, native=True)
            verify_members(members, prefix, expected, launcher, rpm_modes=rpm_modes, fallback=fallback,
                           desktop=(app, identity['id']), display_name=display_name)
        else:
            audit['stage'] = 'appimage_readback'
            verify_appimage(package, expected, context['arch'], app, fallback=fallback, display_name=display_name)
        records.append({'format':kind, 'modules':len(expected.keys() - {MANIFEST})})
    return records


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--context', type=Path, default=Path('build/release-context.json'))
    p.add_argument('--dist', type=Path, default=Path('dist'))
    args = p.parse_args()
    from release_pipeline import read_context
    context = read_context(args.context)
    if context['platform'] != 'linux':
        raise PackageError('linux_context_required')
    print(json.dumps({'passed': True, 'packages':verify(context,args.dist)}))


if __name__ == '__main__':
    main()
