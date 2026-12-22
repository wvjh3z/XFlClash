"""Container/readback regressions; no client compile, image execution or upload."""
from pathlib import Path
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import verify_linux_packages as checker
import release_pipeline
try:
    from .release_pipeline_test import context
    from .linux_release_packages_test import desktop_entry as installed_desktop, postinst
except ImportError:
    from release_pipeline_test import context
    from linux_release_packages_test import desktop_entry as installed_desktop, postinst
ROOT=Path(__file__).resolve().parents[2]


def runtime_header(machine=62):
    # Synthetic non-executable runtime, accurately preserving type-2 layout.
    data=bytearray(128);data[:7]=b'\x7fELF\x02\x01\x01';data[8:11]=b'AI\x02'
    struct.pack_into('<HHI',data,16,2,machine,1)
    struct.pack_into('<Q',data,40,64)
    struct.pack_into('<H',data,52,64)
    struct.pack_into('<HH',data,58,64,1)
    return bytes(data)


def desktop_entry(app):
    display = 'OmoFly' if app == 'omofly' else '袋鼠加速'
    return f'[Desktop Entry]\nType=Application\nName={display}\nExec=AppRun %u\nIcon={app}\n'.encode()


def core_manifest(core):
    return ('{"coreSha256":"' + hashlib.sha256(core).hexdigest() + '"}\n').encode()


def write_core(bundle, data):
    (bundle/'FlClashCore').write_bytes(data)
    (bundle/'manifest.json').write_bytes(core_manifest(data))


def fixture_context(brand, arch):
    app, prefix = ('omofly', 'omo') if brand == 'brand_a' else ('daishu', 'ds')
    return context('linux', arch, flavor=brand, package_prefix=prefix, package_app_name=app,
                   targets=['appimage'])


class ContainerHeaderTests(unittest.TestCase):
    def test_both_architectures_and_corrupt_or_plain_squashfs(self):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'fixture.AppImage'
            for arch,machine in [('amd64',62),('arm64',183)]:
                valid=runtime_header(machine)+b'hsqs'+bytes(92)
                path.write_bytes(valid)
                self.assertEqual(checker.appimage_payload_offset(path,arch),128)
                with self.assertRaisesRegex(checker.PackageError,'architecture_mismatch'):
                    checker.appimage_payload_offset(path,'arm64' if arch=='amd64' else 'amd64')
                mutations=[b'hsqs'+bytes(160), valid[:63],valid[:128]+b'bad!'+bytes(92)]
                for offset,fmt,value in [(40,'<Q',2**63),(58,'<H',0),(60,'<H',0),(52,'<H',32)]:
                    bad=bytearray(valid);struct.pack_into(fmt,bad,offset,value);mutations.append(bytes(bad))
                for bad in mutations:
                    path.write_bytes(bad)
                    with self.assertRaises(checker.PackageError):checker.appimage_payload_offset(path,arch)

    def test_failure_report_is_fresh_bounded_and_does_not_copy_exceptions(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);build=root/'build';build.mkdir();report=build/'linux-package-audit.json'
            report.write_text('{"passed":true}',encoding='utf-8')
            for error in (OSError('PRIVATE_MARKER /private/path'), checker.PackageError('PRIVATE_MARKER'),
                          checker.PackageError('package_reader_failed:unsquashfs')):
                with mock.patch.object(checker,'_verify',side_effect=error),self.assertRaises(checker.PackageError):
                    checker.verify(context('linux'),root/'dist',build)
                data=json.loads(report.read_text(encoding='utf-8'))
                self.assertFalse(data['passed']);self.assertEqual(data['stage'],'bundle')
                self.assertNotIn('PRIVATE_MARKER',report.read_text(encoding='utf-8'))
                self.assertNotIn('/private/path',report.read_text(encoding='utf-8'))

    def test_workflow_preserves_linux_failure_report(self):
        workflow=(ROOT/'.github/workflows/release-package.yml').read_text(encoding='utf-8')
        evidence=workflow.split('- name: Preserve safe Sentry symbol evidence',1)[1].split('\n      - name:',1)[0]
        self.assertIn('if: always()',evidence)
        self.assertIn('build/linux-package-audit.json',evidence)


class LauncherReadbackTests(unittest.TestCase):
    def test_read_only_launcher_contract_and_mutations_with_identical_native_bytes(self):
        for brand in ('brand_a', 'brand_b'):
            for arch, machine in [('amd64', 62), ('arm64', 183)]:
                with self.subTest(brand=brand, arch=arch), tempfile.TemporaryDirectory() as tmp:
                    c = fixture_context(brand, arch)
                    app = c['package_app_name']
                    desktop = app + '.desktop'
                    package = Path(tmp)/'fixture.AppImage'
                    package.write_bytes(runtime_header(machine) + b'hsqs' + bytes(92))
                    files = {name: b'\x7fELF'+name.encode() for name in
                             ('FlClash', 'FlClashCore', 'FlClashHelperService')}
                    files['manifest.json'] = core_manifest(files['FlClashCore'])
                    expected = {name: hashlib.sha256(data).hexdigest() for name, data in files.items()}
                    files.update({'AppRun': checker.APPIMAGE_APPRUN, desktop: desktop_entry(app)})
                    modes = {name: '-rw-r--r--' if name in (desktop, 'manifest.json') else '-rwxr-xr-x'
                             for name in files}

                    def reader(args, stdout):
                        self.assertEqual(args[:4], ['unsquashfs', '-offset', '128', '-no-wildcards'])
                        self.assertEqual(args[5], package)
                        if args[4] == '-lln':
                            self.assertEqual(set(args[6:]), set(files))
                            data = ''.join(f'{mode} 1000/1000 123 2026-01-01 12:00 squashfs-root/{name}\n'
                                           for name, mode in modes.items()).encode()
                        else:
                            self.assertEqual(args[4], '-cat')
                            data = files[args[6]]
                        return subprocess.CompletedProcess(args, 0, stdout=data)

                    with mock.patch.object(checker, 'run', side_effect=reader):
                        self.assertEqual(checker.verify_appimage(package, expected, arch, app), 128)
                        for name in files:
                            for mode in ('lrwxrwxrwx', None, *(['-rw-r--r--', '-rwx------', '-rwxrwxrwx']
                                    if name not in (desktop, 'manifest.json') else
                                    ['-rw-------', '-rw-rw-rw-'] if name == 'manifest.json' else [])):
                                changed = dict(modes)
                                code = 'invalid_appimage_launcher'
                                if name == 'manifest.json':
                                    code = 'invalid_packaged_manifest'
                                elif name in ('FlClashCore', 'FlClashHelperService') and mode and mode.startswith('-'):
                                    code = 'packaged_runner_not_executable'
                                if mode is None:
                                    del changed[name]
                                else:
                                    changed[name] = mode
                                with mock.patch.dict(modes, changed, clear=True), self.assertRaisesRegex(
                                        checker.PackageError, code):
                                    checker.verify_appimage(package, expected, arch, app)
                        for bad in (b'{}', core_manifest(b'wrong'), files['manifest.json'] + b' '):
                            with mock.patch.dict(files, {'manifest.json': bad}), self.assertRaisesRegex(
                                    checker.PackageError, 'invalid_packaged_manifest'):
                                checker.verify_appimage(package, expected, arch, app)
                        for original, wrong in ((b'FlClash', app.encode()), (b' "$@"', b''),
                                                (b'XBOARD_APPIMAGE_ROOT', b'WRONG_ROOT'),
                                                (b'XBOARD_APPIMAGE_ORIGINAL_LD_SET', b'WRONG_LD')):
                            script = checker.APPIMAGE_APPRUN.replace(original, wrong)
                            with mock.patch.dict(files, AppRun=script), self.assertRaisesRegex(
                                    checker.PackageError, 'invalid_appimage_launcher'):
                                checker.verify_appimage(package, expected, arch, app)
                        for entry in (desktop_entry('other'), desktop_entry(app).replace(b'AppRun', app.encode()),
                                      desktop_entry(app).replace(b'%u', b'%U'),
                                      desktop_entry(app) + b'DBusActivatable=true\n',
                                      desktop_entry(app) + b' Exec=FlClash\n',
                                      desktop_entry(app) + b'MimeType=x-scheme-handler/clash;\n',
                                      desktop_entry(app) + b'Exec=FlClash\n',
                                      desktop_entry(app) + b'[Desktop Action open]\nExec=FlClash %u\n'):
                            with mock.patch.dict(files, {desktop: entry}), self.assertRaisesRegex(
                                    checker.PackageError, 'invalid_appimage_desktop'):
                                checker.verify_appimage(package, expected, arch, app)


@unittest.skipUnless(sys.platform=='linux','Real SquashFS reader uses Linux tools')
class RealSquashFSReadbackTests(unittest.TestCase):
    def setUp(self):
        for name in ('mksquashfs','unsquashfs'):
            if not shutil.which(name):raise RuntimeError('Required reader fixture tool missing: '+name)
        self.temp=tempfile.TemporaryDirectory(prefix='appimage-readback-');self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)

    def fixture(self,brand,arch):
        root=self.root/(brand+arch);bundle=root/'build/linux'/('x64' if arch=='amd64' else arch)/'release/bundle'
        bundle.mkdir(parents=True);(root/'dist').mkdir()
        for name in ('FlClash','FlClashCore','FlClashHelperService'):
            (bundle/name).write_bytes(b'\x7fELF'+(brand+arch+name).encode());(bundle/name).chmod(0o755)
        (bundle/'manifest.json').write_bytes(core_manifest((bundle/'FlClashCore').read_bytes()))
        # Both the DEB and AppImage fixtures bypass staging permission normalization.
        (bundle/'manifest.json').chmod(0o644)
        relative = f'flavors/{brand}/assets/fallback.bin'
        for base in (root, bundle/'data/flutter_assets'):
            asset = base/relative
            asset.parent.mkdir(parents=True)
            asset.write_bytes(b'public-fixture-'+brand.encode())
            asset.chmod(0o644)
        c=fixture_context(brand,arch)
        app=c['package_app_name']
        appdir=root/(app+'.AppDir')
        shutil.copytree(bundle,appdir)
        (appdir/'AppRun').write_bytes(checker.APPIMAGE_APPRUN)
        (appdir/'AppRun').chmod(0o755)
        (appdir/(app+'.desktop')).write_bytes(desktop_entry(app))
        payload=root/'payload.squashfs'
        subprocess.run(['mksquashfs',str(appdir),str(payload),'-noappend','-quiet','-processors','1'],
                       check=True,capture_output=True,timeout=30)
        package=root/'dist/fixture.AppImage'
        package.write_bytes(runtime_header(62 if arch=='amd64' else 183)+payload.read_bytes())
        return root,bundle,payload,package,c

    def test_real_reader_both_brands_architectures_and_old_offset_negative(self):
        for brand in ('brand_a','brand_b'):
            for arch in ('amd64','arm64'):
                with self.subTest(brand=brand,arch=arch):
                    root,bundle,payload,package,c=self.fixture(brand,arch)
                    old=subprocess.run(['unsquashfs','-cat',str(package),'FlClash'],capture_output=True,timeout=30)
                    self.assertNotEqual(old.returncode,0)
                    records=checker.verify(c,root/'dist',root/'build')
                    self.assertEqual(records,[{'format':'appimage','modules':3}])
                    self.assertTrue(json.loads((root/'build/linux-package-audit.json').read_text())['passed'])
                    write_core(bundle,b'\x7fELFchanged')
                    with self.assertRaisesRegex(checker.PackageError,'packaged_native_bytes_changed:FlClashCore'):
                        checker.verify(c,root/'dist',root/'build')
                    error=json.loads((root/'build/linux-package-audit.json').read_text())
                    self.assertFalse(error['passed']);self.assertEqual(error['format'],'appimage')
                    self.assertEqual(error['error']['module'],'FlClashCore')
                    # The old full-pipeline fixture was only a renamed raw filesystem.
                    package.write_bytes(payload.read_bytes())
                    with self.assertRaisesRegex(checker.PackageError,'invalid_appimage_container'):
                        checker.verify(c,root/'dist',root/'build')

    def test_real_reader_rejects_old_target_even_when_all_native_bytes_match(self):
        for brand in ('brand_a', 'brand_b'):
            with self.subTest(brand=brand):
                root, _, payload, package, c = self.fixture(brand, 'amd64')
                app = c['package_app_name']
                appdir = root/(app+'.AppDir')
                (appdir/'AppRun').write_bytes(checker.APPIMAGE_APPRUN.replace(b'FlClash', app.encode()))
                subprocess.run(['mksquashfs', str(appdir), str(payload), '-noappend', '-quiet',
                                '-processors', '1'], check=True, capture_output=True, timeout=30)
                package.write_bytes(runtime_header() + payload.read_bytes())
                with self.assertRaisesRegex(checker.PackageError, 'invalid_appimage_launcher'):
                    checker.verify(c, root/'dist', root/'build')
                audit = json.loads((root/'build/linux-package-audit.json').read_text())
                self.assertFalse(audit['passed'])
                self.assertEqual(audit['stage'], 'appimage_readback')
                self.assertEqual(audit['error']['code'], 'invalid_appimage_launcher')

    def test_independent_fallback_check_binds_architecture_without_native_audit(self):
        from check_fallback_assets import verify
        root, bundle, _, package, c = self.fixture('brand_b', 'arm64')
        (bundle/'manifest.json').unlink()
        (bundle/'FlClashCore').unlink()
        report = verify(root, 'brand_b', 'linux', packages=[package], linux_context=c)
        self.assertIn(package.name, report['checked'])
        self.assertFalse((root/'build/linux-package-audit.json').exists())
        with self.assertRaisesRegex(ValueError, 'bundle_architecture_mismatch'):
            verify(root, 'brand_b', 'linux', packages=[package], linux_context=dict(c, arch='amd64'))
        package.write_bytes(runtime_header(62) + package.read_bytes()[128:])
        with self.assertRaisesRegex(ValueError, 'linux_fallback_missing_mixed_or_changed'):
            verify(root, 'brand_b', 'linux', packages=[package], linux_context=c)

    def test_real_squashfs_rejects_missing_mixed_linked_unreadable_or_changed_fallback(self):
        root, bundle, payload, package, c = self.fixture('brand_b', 'arm64')
        appdir = root/(c['package_app_name']+'.AppDir')
        path = 'data/flutter_assets/flavors/brand_b/assets/fallback.bin'
        wanted = appdir/path
        other = appdir/path.replace('brand_b', 'brand_a')
        other.parent.mkdir(parents=True)
        for variant in ('missing', 'changed', 'wrong-brand', 'mixed', 'linked', 'mixed-link', 'unreadable'):
            with self.subTest(variant=variant):
                wanted.unlink(missing_ok=True)
                other.unlink(missing_ok=True)
                if variant in ('wrong-brand', 'mixed', 'linked'):
                    shutil.copy2(bundle/path, other)
                if variant == 'linked':
                    wanted.symlink_to(other)
                elif variant not in ('missing', 'wrong-brand'):
                    shutil.copy2(bundle/path, wanted)
                    if variant == 'changed':
                        wanted.write_bytes(b'changed')
                    if variant == 'mixed-link':
                        other.symlink_to(wanted)
                    if variant == 'unreadable':
                        wanted.chmod(0o600)
                subprocess.run(['mksquashfs', str(appdir), str(payload), '-noappend', '-quiet', '-processors', '1'],
                               check=True, capture_output=True, timeout=30)
                package.write_bytes(runtime_header(183)+payload.read_bytes())
                with self.assertRaisesRegex(checker.PackageError, 'invalid_packaged_fallback'):
                    checker.verify(c, root/'dist', root/'build')
                audit = json.loads((root/'build/linux-package-audit.json').read_text())
                self.assertEqual(audit['error']['code'], 'invalid_packaged_fallback')

    def test_formal_normalize_verify_and_upload_stop_with_diagnostic(self):
        root,bundle,payload,package,c=self.fixture('brand_a','amd64')
        c['targets']=['deb','appimage']
        for kind in c['targets']:
            config = root/'linux/packaging'/kind/'make_config.yaml'
            config.parent.mkdir(parents=True)
            config.write_text('display_name: OmoFly\n', encoding='utf-8')
        debroot=root/'deb-root';control=debroot/'DEBIAN';control.mkdir(parents=True)
        control.chmod(0o755)
        app=c['package_app_name']
        (control/'control').write_text(f'Package: {app}\nVersion: 1:0.0.1+30\nArchitecture: amd64\n'
            'Maintainer: Fixture <fixture@example.invalid>\nDescription: public readback fixture\n',encoding='utf-8')
        (control/'postinst').write_bytes(postinst(app))
        (control/'postinst').chmod(0o755)
        desktop=debroot/'usr/share/applications'/(app+'.desktop')
        desktop.parent.mkdir(parents=True)
        desktop.write_bytes(installed_desktop(app))
        desktop.chmod(0o644)
        install = shutil.copytree(bundle,debroot/'usr/share'/c['package_app_name'])
        install.chmod(0o755)
        subprocess.run(['dpkg-deb','--build','--root-owner-group',str(debroot),str(root/'dist/fixture.deb')],
                       check=True,capture_output=True,timeout=30)
        (root/'build/release-context.json').write_text(json.dumps(c),encoding='utf-8')
        command=[sys.executable,str(ROOT/'tool/release_pipeline.py')]
        good=subprocess.run(command+['normalize'],cwd=root,capture_output=True,text=True,timeout=30)
        self.assertEqual(good.returncode,0,good.stdout+good.stderr)
        manifest=root/'build/release-artifacts.json'
        valid_manifest=manifest.read_bytes()
        for kind in c['targets']:
            config = root/'linux/packaging'/kind/'make_config.yaml'
            expected = config.read_bytes()
            config.write_text('display_name: WrongBrand\n', encoding='utf-8')
            rejected = subprocess.run(command+['verify'], cwd=root, capture_output=True, timeout=30)
            self.assertNotEqual(rejected.returncode, 0)
            self.assertIn(b'invalid_' + (b'appimage' if kind == 'appimage' else b'packaged') + b'_desktop',
                          rejected.stderr)
            self.assertFalse(json.loads(manifest.read_bytes())['passed'])
            config.write_bytes(expected)
            manifest.write_bytes(valid_manifest)
        fallback_command = [sys.executable, str(ROOT/'tool/check_fallback_assets.py')]
        evidence = root/'build/fallback-assets-evidence.json'
        result = subprocess.run(fallback_command, cwd=root, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        checked = json.loads(evidence.read_text())['checked']
        deb = next((root/'dist').glob('*.deb'))
        original = deb.read_bytes()
        (install/'data/flutter_assets/flavors/brand_a/assets/fallback.bin').unlink()
        subprocess.run(['dpkg-deb', '--build', '--root-owner-group', str(debroot), str(deb)],
                       check=True, capture_output=True, timeout=30)
        # Generate a matching inventory so a stale package hash cannot mask the missing asset.
        release_pipeline.normalize(c, root/'dist', manifest)
        result = subprocess.run(fallback_command, cwd=root, capture_output=True, timeout=30)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(json.loads(evidence.read_text())['passed'])
        result = subprocess.run(command+['verify'], cwd=root, capture_output=True, timeout=30)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b'invalid_packaged_fallback', result.stderr)
        self.assertFalse(json.loads(manifest.read_text())['passed'])
        self.assertCountEqual(checked, ['desktop_flutter_bundle', *(p.name for p in (root/'dist').iterdir())])
        deb.write_bytes(original)
        write_core(bundle,b'\x7fELFmodified')
        for action in ('normalize','verify','upload'):
            manifest.write_bytes(valid_manifest)
            result=subprocess.run(command+[action],cwd=root,capture_output=True,text=True,timeout=30)
            self.assertNotEqual(result.returncode,0)
            self.assertIn('packaged_native_bytes_changed',result.stderr)
            self.assertFalse(json.loads(manifest.read_text())['passed'])
            report=json.loads((root/'build/linux-package-audit.json').read_text())
            self.assertEqual(report['error']['module'],'FlClashCore')
            self.assertFalse(report['passed'])


if __name__=='__main__':unittest.main()
