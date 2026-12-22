"""Read historical packages against a trusted asset index, without running apps."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'tool'))
import verify_windows_installer as win
import verify_macos_dmg as mac
import verify_linux_packages as linux


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def sha(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def trusted_file(path, asset):
    require(not path.is_symlink() and path.is_file() and path.stat().st_size == asset['size']
            and asset['digest'] == 'sha256:' + sha(path), 'archive_digest_mismatch')


def windows(path, c, identity, msys):
    exe = win.trusted_extractor(msys)
    win.check_setup(path, c)
    with tempfile.TemporaryDirectory(prefix='replay-inno-') as tmp:
        work = Path(tmp).resolve()
        shutil.copyfile(path, work/'setup.exe')
        require(sha(work/'setup.exe') == sha(path), 'installer_copy_changed')
        version = win.invoke(exe, work, '--data-version').strip()
        win.check_data_version(version)
        sizes = win.listing_sizes(win.invoke(exe, work, '--dump', '--list-sizes'))
        require(win.EXTRAS.keys() <= sizes.keys() and sum(sizes.values()) < 2**31, 'inno_inventory')
        files = win.extract_payload(exe, work)
        require({name: f.stat().st_size for name, f in files.items()} == sizes, 'inno_listing_mismatch')
        require(all(name.startswith('app/') or name in win.EXTRAS for name in files), 'extra_temporary_file')
        app = work/'payload/app'
        win.verify_runtime(app, c, identity)
        vc = json.loads((ROOT/'tool/windows/vc_runtime.json').read_bytes())
        require(sha(files['tmp/xb_vc_redist.x64.exe']) == vc['sha256'], 'vc_payload_mismatch')
        return {'files': len(files), 'inno': version}


def macos(path, c, identity):
    with mac.mounted(path) as volume:
        app = mac.one_app(volume, image=True)
        result = mac.inspect_app(app, c, identity['id'])
    return {'modules': len(result['modules']), 'signature': result['signature'],
            'image_signature': mac.signature(path)}


def rpm(path, c, identity, deb):
    app = identity['slug']
    prefix = 'usr/share/' + app + '/'
    linux.verify_archive_architecture(deb, 'deb', c['arch'])
    linux.verify_deb_launcher(deb, app)
    expected, fallback, display = {}, None, None
    with tempfile.TemporaryFile() as stream:
        subprocess.run(['dpkg-deb', '--fsys-tarfile', deb], stdout=stream, check=True, timeout=100)
        stream.seek(0)
        with tarfile.open(fileobj=stream, mode='r|') as tar:
            for entry in tar:
                if not entry.isfile():
                    continue
                name = linux.safe_name(entry.name)
                if name == linux.APPLICATIONS + app + '.desktop':
                    data = tar.extractfile(entry).read()
                    linux.verify_desktop(data, app, wm_class=identity['id'])
                    display = next(s[5:] for s in data.decode().splitlines() if s.startswith('Name='))
                if not name.startswith(prefix):
                    continue
                relative = name[len(prefix):]
                data = tar.extractfile(entry).read()
                if data.startswith(b'\x7fELF') or relative == linux.MANIFEST:
                    expected[relative] = hashlib.sha256(data).hexdigest()
                if relative == f"data/flutter_assets/flavors/{c['flavor']}/assets/fallback.bin":
                    fallback = relative, data
    require(linux.RUNNERS <= expected.keys() and linux.MANIFEST in expected and display and fallback,
            'incomplete_deb_reference')
    linux.verify_archive_architecture(path, 'rpm', c['arch'])
    meta = linux.run(['rpm', '-qp', '--qf', '%{NAME}:%{EPOCH}:%{VERSION}-%{RELEASE}', path],
                     stdout=subprocess.PIPE).stdout.decode()
    require(meta.split('-', 1)[0] == f"{app}:1:{c['product_version']}" and
            meta.split('-', 1)[1].split('.')[0] == str(c['build_number']), 'rpm_version_mismatch')
    members = linux.archive_members(path, 'rpm', prefix, fallback, native=True)
    linux.verify_members(members, prefix, expected, ('usr/bin/'+app, '/'+prefix+'FlClash'),
                         rpm_modes=linux.rpm_helper_modes(path, prefix), fallback=fallback,
                         desktop=(app, identity['id']), display_name=display)
    return {'modules': len(expected)-1}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--index', type=Path, required=True)
    parser.add_argument('--directory', type=Path, required=True)
    parser.add_argument('--platform', choices=['windows', 'macos', 'linux'], required=True)
    parser.add_argument('--msys2-root', type=Path)
    args = parser.parse_args()
    if args.platform == 'windows' and not args.msys2_root:
        parser.error('Windows needs --msys2-root')
    identities = json.loads((ROOT/'tool/identity/brands.json').read_bytes())
    catalog = json.loads(args.index.read_bytes())['runs']
    for flavor, build, prefix, run in [('brand_a', 62, 'omo', 49883117923), ('brand_b', 63, 'ds', 49863558575)]:
        batch, = [r for r in catalog if r['id'] == run]
        def find(name):
            asset, = [a for a in batch['assets'] if a['name'] == name]
            path = args.directory/name
            trusted_file(path, asset)
            return path
        for arch in (['amd64'] if args.platform == 'linux' else ['amd64', 'arm64']):
            context = dict(flavor=flavor, arch=arch, build_number=build, base_version='0.9.5',
                           product_version='0.0.1', package_app_name=identities[flavor]['name'])
            stem = f'{prefix}-0.0.1-{args.platform}-{arch}'
            identity = identities[flavor]
            if args.platform == 'windows':
                result = windows(find(stem+'-setup.exe'), context, identity, args.msys2_root)
            elif args.platform == 'macos':
                result = macos(find(stem+'.dmg'), context, identity)
            else:
                result = rpm(find(stem+'.rpm'), context, identity, find(stem+'.deb'))
            print('REPLAY_OK', flavor, build, args.platform, arch, result, flush=True)


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        code = str(error) if isinstance(error, (win.AuditError, mac.VerificationError, linux.PackageError)) else type(error).__name__
        print('REPLAY_FAILED', code, 'line', error.__traceback__.tb_next.tb_lineno if error.__traceback__.tb_next else 0,
              file=sys.stderr)
        sys.exit(1)
