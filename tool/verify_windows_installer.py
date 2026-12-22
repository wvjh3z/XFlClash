#!/usr/bin/env python3
"""Audit the normalized Windows installer without running Setup or its payload.

On both Windows runners use msys2/setup-msys2 (release: true, msystem: UCRT64,
cache: false, signed pinned package installed by the workflow). Pass its absolute
msys2-location output as --msys2-root. Windows 11 ARM64 runs this x64 *tool*
under emulation; the release bundle still has to be native ARM64.

Upstream 1.9 does not read ISCC 6.7. MSYS2 carries dscharrer/innoextract#210.
The pin is the unpacked ucrt64/bin/innoextract.exe, from the official package
https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-innoextract
archive SHA256 8f24a56eec40c92f6867c62aead4ca143b307034af873af7ef95f149170595f0.
Review the MSYS2 patches and refresh both hashes before changing the version.
"""
import argparse
import hashlib
import json
import ntpath
import os
from pathlib import Path, PureWindowsPath
import re
import shutil
import stat
import struct
import subprocess
import tempfile

from release_pipeline import read_context, verified_files, write_json
from windows_architecture import pe_machine, verify_bundle


PACKAGE = 'mingw-w64-ucrt-x86_64-innoextract'
VERSION = '1.9.r82.6e9e34e-5'
EXE_SHA256 = '23c713f5c38390d59f50c96400218f98e06255f6ebead45d8e54c51055faff0b'
REPORT = 'build/windows-package-audit.json'
EXTRAS = {
    'app/maintenance/remove_brand_user_data.ps1': 'tool/windows/remove_brand_user_data.ps1',
    'tmp/xb_proxy_cleanup.exe': 'build/windows-prerequisites/xb_proxy_cleanup.exe',
    'tmp/xb_vc_redist.x64.exe': 'build/windows-prerequisites/vc_redist.x64.exe',
    'tmp/xb_vc_runtime.ps1': 'tool/windows/vc_runtime.ps1',
    'tmp/xb_vc_runtime.json': 'build/windows-prerequisites/vc_runtime.json',
}


class AuditError(Exception):
    """Only fixed short codes may enter the public report."""


def require(condition, code):
    if not condition:
        raise AuditError(code)


def digest(path):
    result = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            result.update(block)
    return result.hexdigest()


def checked(path, directory=False):
    # Check every component, including Windows junctions, before following it.
    for item in (*reversed(path.parents), path):
        info = item.lstat()
        require(not stat.S_ISLNK(info.st_mode) and not
                getattr(info, 'st_file_attributes', 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT,
                'unsafe_path')
    require(stat.S_ISDIR(info.st_mode) if directory else
            stat.S_ISREG(info.st_mode) and info.st_nlink == 1, 'unsafe_file_type')
    return path


def trusted_extractor(msys):
    require(msys.is_absolute() and '..' not in msys.parts and
            not str(msys).startswith('\\\\'), 'invalid_msys2_root')
    desc = checked(msys / 'var/lib/pacman/local' / f'{PACKAGE}-{VERSION}' / 'desc')
    fields = {}
    for entry in desc.read_text(encoding='utf-8').strip().split('\n\n'):
        key, *values = entry.splitlines()
        require(key not in fields, 'invalid_package_record')
        fields[key] = values
    require(fields.get('%NAME%') == [PACKAGE] and fields.get('%VERSION%') == [VERSION]
            and 'pgp' in fields.get('%VALIDATION%', []), 'untrusted_package')
    exe = checked(msys / 'ucrt64/bin/innoextract.exe')
    require(digest(exe) == EXE_SHA256, 'untrusted_extractor')
    return exe


def built_reader(official):
    expected = os.environ.get('XF_INNO_READER_SHA256', '')
    require(re.fullmatch(r'[0-9a-f]{64}', expected), 'missing_reader_build_digest')
    reader = checked(official.with_name('xf-innoextract.exe'))
    require(digest(reader) == expected, 'reader_build_changed')
    return reader


def pe_resources(path):
    """Read the PE resource section as data; the ISCC 6 bootstrapper is x86."""
    machine = pe_machine(path)
    size = path.stat().st_size
    with path.open('rb') as stream:
        stream.seek(60)
        offset, = struct.unpack('<I', stream.read(4))
        stream.seek(offset + 6)
        count, optional, flags = struct.unpack('<H12xHH', stream.read(18))
        require(0 < count <= 96 and optional >= 96 and flags & 2 and
                not flags & 0x2000 and offset + 24 + optional + count * 40 <= size,
                'invalid_pe')
        magic, = struct.unpack('<H', stream.read(2))
        require(magic == (0x10b if machine == 0x14c else 0x20b), 'invalid_pe_magic')
        stream.seek(offset + 24 + optional)
        resources = []
        for _ in range(count):
            name, length, start = struct.unpack('<8s8xII16x', stream.read(40))
            require(start + length <= size, 'truncated_pe')
            if name.rstrip(b'\0') == b'.rsrc':
                resources.append((start, length))
        require(len(resources) == 1 and 0 < resources[0][1] <= 32 << 20, 'invalid_resources')
        start, length = resources[0]
        stream.seek(start)
        return machine, stream.read(length)


def resource_string(data, key, value):
    # StringFileInfo values are DWORD-aligned UTF-16 strings.
    # Inno's stub reserves 50 UTF-16 units for ProductVersion (A62/B63).
    # Keep the NUL and exact number; never trim arbitrary whitespace or accept prefixes.
    accepted = [(value + '\0').encode('utf-16le')]
    if key == 'ProductVersion' and len(value) < 50:
        accepted.append((value.ljust(50, ' ') + '\0').encode('utf-16le'))
    encoded = (key + '\0').encode('utf-16le')
    offsets = [m.end() for m in re.finditer(re.escape(encoded), data)]
    require(offsets and all(data.startswith(tuple(accepted), (end + 3) & ~3) for end in offsets),
            'wrong_version_resource')


def check_setup(path, context):
    machine, resources = pe_resources(path)
    require(machine == 0x14c, 'wrong_setup_stub')
    product, build = context['product_version'], context['build_number']
    resource_string(resources, 'ProductVersion', f'{product} (build {build})')
    major, minor, patch = map(int, re.split('[-+]', product)[0].split('.'))
    fixed = struct.pack('<IIII', 0xfeef04bd, 0x10000, major << 16 | minor, patch << 16 | build)
    require(fixed in resources, 'wrong_setup_build')


def validate_name(name):
    for part in name.split('/'):
        reserved = (ntpath.isreserved(part) if hasattr(ntpath, 'isreserved')
                    else PureWindowsPath(part).is_reserved())
        require(part and not part.endswith(('.', ' ')) and
                not re.search(r'[\x00-\x1f<>:"\\|?*]', part) and
                not reserved, 'unsafe_member')


def inventory(root):
    checked(root, directory=True)
    result = {}
    seen = set()
    for path in root.rglob('*'):
        checked(path, directory=path.is_dir())
        name = path.relative_to(root).as_posix()
        validate_name(name)
        require(name.casefold() not in seen, 'duplicate_member')
        seen.add(name.casefold())
        if path.is_file():
            result[name] = path
    return result


def expected_files(root, context):
    flavor, arch = context['flavor'], context['arch']
    brand = json.loads((Path(__file__).parent / 'identity/brands.json').read_text('utf-8'))[flavor]
    name = brand['name']
    require(context['package_app_name'] == name, 'wrong_context_brand')
    bundle = root / 'build/windows' / ('x64' if arch == 'amd64' else arch) / 'runner/Release'
    files = verify_runtime(bundle, context, brand)
    for key, source in ((f'data/flutter_assets/flavors/{flavor}/assets/fallback.bin', 'fallback.bin'),
                        ('data/flutter_assets/assets/images/icon.png', f'icons/{flavor}.png')):
        require(digest(files[key]) == digest(checked(root / 'flavors' / flavor / 'assets' / source)),
                'wrong_brand_asset')
    expected = {'app/' + key: path for key, path in files.items()}
    for key, source in EXTRAS.items():
        require(key not in expected, 'duplicate_component')
        expected[key] = checked(root / source)
        require(expected[key].stat().st_size, 'empty_component')
    return expected


def verify_runtime(bundle, context, brand):
    flavor, arch, name = context['flavor'], context['arch'], brand['name']
    files = inventory(bundle)
    runner, core, helper = name + '.exe', name + 'Core.exe', brand['windowsService'] + '.exe'
    fallback = f'data/flutter_assets/flavors/{flavor}/assets/fallback.bin'
    icon = 'data/flutter_assets/assets/images/icon.png'
    required = (runner, core, helper, 'manifest.json', 'flutter_windows.dll',
                'data/app.so', 'data/icudtl.dat', fallback, icon)
    require(all(key in files and files[key].stat().st_size for key in required), 'missing_component')
    executables = {key for key in files if re.fullmatch(
        r'(?:Daishu|OmoFly|FlClash)(?:Core|HelperService)?\.exe', Path(key).name, re.I)}
    require(executables == {runner, core, helper}, 'mixed_brand')
    require([key for key in files if key.lower().endswith('/fallback.bin')] == [fallback],
            'mixed_fallback')
    resource_string(pe_resources(files[runner])[1], 'ProductName', brand['slug'])
    fields = json.loads(files['manifest.json'].read_text('utf-8'), object_pairs_hook=tuple)
    require(fields == (('coreSha256', digest(files[core])),), 'wrong_core_manifest')
    verify_bundle(bundle, arch)
    return files


def check_data_version(version):
    require(re.fullmatch(r'6\.[4-7]\.[0-9]+(?: \(unicode\))?', version),
            'unsupported_inno_format')


def invoke(exe, work, *options):
    # Never inherit deployment credentials, search the checkout for DLLs, or
    # send extractor output (which may contain arbitrary filenames) to CI.
    env = {key: os.environ[key] for key in ('SystemRoot', 'WINDIR') if key in os.environ}
    env.update(PATH=str(exe.parent), TEMP=str(work), TMP=str(work))
    stage = ('version' if '--data-version' in options else 'listing' if '--list-sizes' in options
             else 'extract' if '--extract' in options else 'integrity')
    budget = {'version': 30, 'listing': 60, 'integrity': 300, 'extract': 300}[stage]
    try:
        result = subprocess.run(
            [str(exe), '--silent', '--no-extract-unknown', '--no-gog-galaxy',
             '--collisions=error', *options, '--', 'setup.exe'],
            stdin=subprocess.DEVNULL, capture_output=True, timeout=budget, cwd=work, env=env)
    except subprocess.TimeoutExpired:
        raise AuditError(f'innoextract_{stage}_timeout') from None
    require(result.returncode == 0 and not result.stderr.strip(), f'innoextract_{stage}_failed')
    return result.stdout.decode('utf-8')


def listing_sizes(text):
    sizes = {}
    directories = set()
    for line in text.splitlines():
        # ISCC createallsubdirs can retain explicit empty directories.
        # In --silent --dump mode these have a trailing slash and no size.
        directory_line = re.fullmatch(r'\{app\}\\(.+)\\', line)
        if directory_line:
            relative = directory_line[1]
            require('/' not in relative and '{' not in relative.replace('{{', ''), 'unsafe_member')
            key = 'app/' + relative.replace('\\', '/').replace('{{', '{')
            validate_name(key)
            require(key.casefold() not in directories, 'duplicate_member')
            directories.add(key.casefold())
            continue
        match = re.fullmatch(r'([0-9]+) \{(app|tmp)\}\\(.+)', line)
        require(match, 'invalid_inno_listing')
        size, directory, path = match.groups()
        require('/' not in path and '{' not in path.replace('{{', ''), 'unsafe_member')
        name = directory + '/' + path.replace('\\', '/').replace('{{', '{')
        validate_name(name)
        require(name not in sizes, 'duplicate_member')
        sizes[name] = int(size)
    folded = {name.casefold() for name in sizes}
    require(len(folded) == len(sizes) and not directories.intersection(folded), 'duplicate_member')
    return sizes


def check_listing(text, expected):
    require(listing_sizes(text) == {key: path.stat().st_size for key, path in expected.items()},
            'wrong_member_inventory')


def extract_payload(official, work):
    # Test the original archive with the signed tool, independently of the
    # source-built reader's verification while writing the actual files.
    reader = built_reader(official)
    invoke(official, work, '--test')
    payload = work/'payload'
    payload.mkdir()
    invoke(reader, work, '--extract', '--test', '--output-dir', 'payload')
    return inventory(payload)


def verify(root, msys):
    context = read_context(checked(root / 'build/release-context.json'))
    require(context['platform'] == 'windows', 'wrong_platform')
    manifest = checked(root / 'build/release-artifacts.json')
    dist = checked(root / 'dist', directory=True)
    data = json.loads(manifest.read_text('utf-8'))
    require(type(data['schema_version']) is int and data['schema_version'] == 1 and
            type(data['build_number']) is int, 'invalid_manifest')
    for row in data['artifacts']:
        validate_name(row['file'])
        require('/' not in row['file'], 'invalid_artifact_name')
        checked(dist / row['file'])
    files = verified_files(context, dist, manifest)
    installer, = [Path(p) for p in files if p.endswith('-setup.exe')]
    record, = [row for row in data['artifacts'] if row['file'] == installer.name]
    exe = trusted_extractor(msys)
    expected = expected_files(root, context)
    with tempfile.TemporaryDirectory(prefix='xf-inno-') as tmp:
        work = Path(tmp).resolve()
        candidate = work / 'setup.exe'
        shutil.copyfile(installer, candidate)
        require(digest(candidate) == record['sha256'], 'installer_changed')
        check_setup(candidate, context)
        version = invoke(exe, work, '--data-version').strip()
        check_data_version(version)
        # --dump disables path sanitization: only use it for the read-only list.
        # Don't rely on --list-checksums: some builds print truncated SHA256.
        check_listing(invoke(exe, work, '--dump', '--list-sizes'), expected)
        actual = extract_payload(exe, work)
        require(actual.keys() == expected.keys(), 'wrong_extracted_inventory')
        for key, path in expected.items():
            require(digest(actual[key]) == digest(path), 'wrong_member_bytes')
    require(digest(installer) == record['sha256'], 'installer_changed')
    return {'schema_version': 1, 'passed': True, 'installer_execution': False,
            'extractor': {'package': PACKAGE, 'version': VERSION, 'sha256': EXE_SHA256},
            'reader_build_sha256': os.environ['XF_INNO_READER_SHA256'],
            'inno_data_version': version, 'checked_files': len(expected),
            'installer': {k: record[k] for k in ('file', 'size', 'sha256')},
            **{k: context[k] for k in ('flavor', 'arch', 'product_version',
                                       'build_number', 'source_revision')}}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--msys2-root', type=Path)
    parser.add_argument('--check-tool', action='store_true')
    args = parser.parse_args(argv)
    root = Path.cwd()
    report = root / REPORT
    failure = {'schema_version': 1, 'passed': False, 'installer_execution': False}
    try:
        if args.check_tool:
            require(args.msys2_root, 'missing_msys2_root')
            exe = trusted_extractor(args.msys2_root)
            with tempfile.TemporaryDirectory(prefix='xf-reader-') as tmp:
                # Check that all runtime DLLs can actually load on this CPU.
                for tool in (exe, built_reader(exe)):
                    result = subprocess.run([str(tool), '--version'], cwd=tmp, capture_output=True,
                                            stdin=subprocess.DEVNULL, timeout=30)
                    require(result.returncode == 0 and b'innoextract' in result.stdout.lower(),
                            'extractor_start_failed')
            print('Checked installer reader:', PACKAGE, VERSION)
            return 0
        checked(report.parent, directory=True)
        write_json(report, failure)
        require(args.msys2_root, 'missing_msys2_root')
        result = verify(root, args.msys2_root)
        write_json(report, result)
    except Exception as error:
        code = str(error) if isinstance(error, AuditError) else 'windows_installer_audit_failed'
        print('FAIL Windows installer:', code)
        if not args.check_tool and isinstance(error, AuditError) and code.startswith('innoextract_'):
            try:
                checked(report.parent, directory=True)
                write_json(report, dict(failure, error=code))
            except (AuditError, OSError):
                print('Failed to preserve reader diagnostics')
        return 1
    print('PASS Windows installer:', result['checked_files'], 'files')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
