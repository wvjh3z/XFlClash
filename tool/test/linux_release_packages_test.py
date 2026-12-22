"""Real DEB/RPM makers, package payloads and uninstall scripts; never install apps."""
from pathlib import Path
import io
import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest import mock
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'tool'))
from distributor_graph import resolved_packages
from verify_linux_packages import verify, PackageError, cpio_members, expected_modules, verify_members
from prepare_appimagetool import OUTPUT as APPIMAGE_TOOLS


def write_manifest(bundle):
    digest = hashlib.sha256((bundle/'FlClashCore').read_bytes()).hexdigest()
    (bundle/'manifest.json').write_text('{"coreSha256":"' + digest + '"}\n', encoding='utf-8')


def desktop_entry(app):
    display = 'OmoFly' if app == 'omofly' else '袋鼠加速'
    return (f'[Desktop Entry]\nType=Application\nVersion=1.0\nName={display}\n'
            f'Icon={app}\nExec={app} %U\nStartupWMClass=com.cloud.app.{app}').encode()


def postinst(app):
    return (f'#!/usr/bin/env sh\nln -sfn /usr/share/{app}/FlClash /usr/bin/{app}\n'
            f'chmod +x /usr/bin/{app}\nexit 0').encode()


class ArchiveSafetyTests(unittest.TestCase):
    def bundle(self, root, arch='amd64'):
        bundle = root/'build/linux'/('x64' if arch == 'amd64' else arch)/'release/bundle'
        bundle.mkdir(parents=True)
        for name in ('FlClash', 'FlClashCore', 'FlClashHelperService'):
            (bundle/name).write_bytes(b'\x7fELF'+name.encode())
        write_manifest(bundle)
        return bundle

    def test_bundle_requires_unlinked_manifest_matching_actual_core(self):
        with tempfile.TemporaryDirectory() as tmp:
            bundle = self.bundle(Path(tmp))
            manifest = bundle/'manifest.json'
            valid = manifest.read_bytes()
            manifest.unlink()
            with self.assertRaisesRegex(PackageError, 'invalid_bundle_manifest'):
                expected_modules(bundle)
            for bad in (b'{', b'[]', b'{}', b'\xff', b'{"coreSha256":42}',
                        b'{"coreSha256":"' + b'0'*64 + b'"}', b'{"coreSha256":"wrong",' + valid[1:]):
                manifest.write_bytes(bad)
                with self.assertRaisesRegex(PackageError, 'invalid_bundle_manifest'):
                    expected_modules(bundle)
            target = bundle/'other'
            target.write_bytes(valid)
            manifest.unlink()
            manifest.symlink_to(target)
            with self.assertRaisesRegex(PackageError, 'invalid_bundle_manifest'):
                expected_modules(bundle)

    def test_archive_manifest_location_type_bytes_and_runner_permissions(self):
        with tempfile.TemporaryDirectory() as tmp:
            bundle = self.bundle(Path(tmp))
            expected = expected_modules(bundle)
            prefix = 'usr/share/app/'
            runners = [(prefix, 0o40755, b'')]
            runners.extend((prefix+p.name, 0o100755, p.read_bytes()) for p in bundle.iterdir()
                           if p.name != 'manifest.json')
            path = prefix+'manifest.json'
            data = (bundle/'manifest.json').read_bytes()
            manifest = (path, 0o100644, data)
            verify_members(runners+[manifest], prefix, expected)
            for bad in ([], [('usr/share/other/manifest.json', 0o100644, data)],
                        [(path, 0o100600, data)], [(path, 0o100666, data)],
                        [(path, 0o120777, data)], [manifest, manifest], [(path, 0o100644, b'{}')],
                        [(path, 0o100644, data+b' ')]):
                with self.assertRaisesRegex(PackageError, 'invalid_packaged_manifest'):
                    verify_members(runners+bad, prefix, expected)
            for runner in ('FlClashCore', 'FlClashHelperService'):
                for mode in (0o100644, 0o100700, 0o100777):
                    changed = [(p, mode if p == prefix+runner else m, d) for p, m, d in runners]
                    with self.assertRaisesRegex(PackageError, 'packaged_runner_not_executable'):
                        verify_members(changed+[manifest], prefix, expected)

    def test_helper_and_install_directory_must_be_protected(self):
        with tempfile.TemporaryDirectory() as tmp:
            bundle = self.bundle(Path(tmp))
            expected = expected_modules(bundle)
            prefix = 'usr/share/app/'
            directory = (prefix, 0o40755, b'')
            files = [(prefix+p.name, 0o100755, p.read_bytes()) for p in bundle.iterdir()]
            verify_members(files+[directory], prefix, expected)
            for dirs in ([], [directory, directory], [(prefix, 0o40775, b'')],
                         [(prefix, 0o40757, b'')], [(prefix, 0o40700, b'')],
                         [(prefix, 0o120755, b'elsewhere')]):
                with self.subTest(dirs=dirs), self.assertRaisesRegex(PackageError, 'unsafe_helper_directory'):
                    verify_members(files+dirs, prefix, expected)
            changed = [(p, 0o100775 if p == prefix+'FlClashHelperService' else m, d)
                       for p, m, d in files]
            with self.assertRaisesRegex(PackageError, 'packaged_runner_not_executable'):
                verify_members(changed+[directory], prefix, expected)

    def test_native_only_probe_can_omit_assets_but_release_requires_selected_brand(self):
        from verify_linux_packages import bundle_fallback
        with tempfile.TemporaryDirectory() as tmp:
            bundle = self.bundle(Path(tmp))
            release = {'schema_version': 1, 'flavor': 'brand_b'}
            self.assertIsNone(bundle_fallback(bundle, {'flavor': 'brand_b'}))
            with self.assertRaisesRegex(PackageError, 'invalid_bundle_fallback'):
                bundle_fallback(bundle, release)
            path = bundle/'data/flutter_assets/flavors/brand_a/assets/fallback.bin'
            path.parent.mkdir(parents=True)
            path.write_bytes(b'fixture')
            self.assertEqual(bundle_fallback(bundle, {}), (path.relative_to(bundle).as_posix(), b'fixture'))
            with self.assertRaisesRegex(PackageError, 'invalid_bundle_fallback'):
                bundle_fallback(bundle, release)

    def test_selected_fallback_is_unique_regular_readable_and_byte_exact(self):
        with tempfile.TemporaryDirectory() as tmp:
            bundle = self.bundle(Path(tmp))
            expected = expected_modules(bundle)
            prefix = 'usr/share/app/'
            files = [(prefix, 0o40755, b'')]
            files.extend((prefix+p.name, 0o100755, p.read_bytes()) for p in bundle.iterdir())
            for brand in ('brand_a', 'brand_b'):
                data = b'fixture-' + brand.encode()
                path = f'data/flutter_assets/flavors/{brand}/assets/fallback.bin'
                wanted = (prefix+path, 0o100644, data)
                other = (prefix+path.replace(brand, 'other'), 0o100644, data)
                fallback = (path, data)
                verify_members(files+[wanted], prefix, expected, fallback=fallback)
                for bad in ([], [other], [wanted, other], [wanted, wanted],
                            [wanted, ('./'+prefix+path, 0o100644, data)],
                            [('usr/share/elsewhere/'+path, 0o100644, data)],
                            [(prefix+path, 0o100644, data+b' ')],
                            [(prefix+path, 0o120777, data)], [(prefix+path, 0o100600, data)],
                            [(prefix+path, 0o100666, data)]):
                    with self.subTest(brand=brand, bad=bad), self.assertRaisesRegex(
                            PackageError, 'invalid_packaged_fallback'):
                        verify_members(files+bad, prefix, expected, fallback=fallback)

    def test_rpm_install_attributes_must_cover_and_match_payload(self):
        from verify_linux_packages import rpm_helper_modes
        prefix = 'usr/share/app/'
        parent = b'/usr/share/app\t16877\troot\n'
        helper = b'/usr/share/app/FlClashHelperService\t33261\troot\n'
        for header in (parent, helper, parent+helper+helper, parent+helper+b'bad\n'):
            with self.subTest(header=header), mock.patch('verify_linux_packages.run') as read:
                read.return_value.stdout = header
                with self.assertRaisesRegex(PackageError, 'invalid_rpm_helper_metadata'):
                    rpm_helper_modes('app.rpm', prefix)
        with mock.patch('verify_linux_packages.run') as read:
            read.return_value.stdout = parent+helper.replace(b'33261', b'33277')
            modes = rpm_helper_modes('app.rpm', prefix)
        with self.assertRaisesRegex(PackageError, 'invalid_rpm_helper_metadata'):
            verify_members([(prefix+'FlClashHelperService', 0o100755, b'')], prefix, {}, rpm_modes=modes)

    def test_deb_and_rpm_metadata_and_launcher_failures_reach_audit(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = self.bundle(root)
            prefix = 'usr/share/omofly'
            helper = prefix+'/FlClashHelperService'
            files = [(prefix, 0o40755, b'')]
            files.extend((prefix+'/'+p.name, 0o100755, p.read_bytes()) for p in bundle.iterdir())
            context = dict(arch='amd64', package_app_name='omofly', flavor='brand_a',
                           product_version='1.2.3-rc.2+ignored', build_number=30)
            for kind in ('deb', 'rpm'):
                package = root/('app.'+kind)
                package.touch()
                cases = {'valid': None, prefix: 'invalid_helper_owner', helper: 'invalid_helper_owner',
                         'package': 'linux_package_identity_mismatch',
                         'version': kind+'_version_mismatch', 'exec': 'invalid_packaged_desktop',
                         'target': 'invalid_packaged_launcher'}
                for mutation, code in cases.items():
                    app = 'daishu' if mutation == 'package' else 'omofly'
                    number = '31' if mutation == 'version' else '30'
                    desktop = desktop_entry('omofly')
                    if mutation == 'exec':
                        desktop = desktop.replace(b'omofly %U', b'FlClash %U')
                    entries = files+[('usr/share/applications/omofly.desktop', 0o100644, desktop)]
                    script = postinst('omofly')
                    target = b'/usr/share/omofly/FlClash'
                    if mutation == 'target':
                        script = script.replace(target, b'/usr/share/daishu/FlClash')
                        target = b'/usr/share/daishu/FlClash'

                    def read(args, stdout):
                        if args[0] == 'dpkg-deb' and args[1] in ('--fsys-tarfile', '--ctrl-tarfile'):
                            members = (entries if args[1] == '--fsys-tarfile' else
                                       [('postinst', 0o100755, script)])
                            with tarfile.open(fileobj=stdout, mode='w') as archive:
                                for name, mode, data in members:
                                    entry = tarfile.TarInfo('./'+name)
                                    entry.uid = 1002 if name == mutation else 0
                                    entry.type = tarfile.DIRTYPE if name == prefix else tarfile.REGTYPE
                                    entry.mode = mode & 0o777
                                    entry.size = len(data)
                                    archive.addfile(entry, io.BytesIO(data))
                            return
                        if args[0] == 'rpm2cpio':
                            return
                        field = args[-1] if kind == 'deb' else args[3]
                        if 'FILENAMES' in field:
                            data = ''.join(f'/{name}\t{mode}\t{"builder" if name == mutation else "root"}\n'
                                           for name, mode, _ in entries).encode()
                        else:
                            data = {'Version': f'1:1.2.3~rc.2+{number}', 'Architecture': 'amd64',
                                    'Package': app, '%{NAME}': app, '%{ARCH}': 'x86_64',
                                    '%{EPOCH}:%{VERSION}-%{RELEASE}': f'1:1.2.3~rc.2-{number}.fc42'}[field].encode()
                        return subprocess.CompletedProcess(args, 0, stdout=data)

                    payload = entries+[('usr/bin/omofly', 0o120777, target)]
                    with self.subTest(kind=kind, mutation=mutation), \
                            mock.patch('verify_linux_packages.run', side_effect=read), \
                            mock.patch('verify_linux_packages.cpio_members', return_value=payload):
                        if code is None:
                            verify(dict(context, targets=[kind]), root, root/'build')
                        else:
                            with self.assertRaisesRegex(PackageError, code):
                                verify(dict(context, targets=[kind]), root, root/'build')
                            audit = json.loads((root/'build/linux-package-audit.json').read_text())
                            self.assertFalse(audit['passed'])
                            self.assertEqual((audit['format'], audit['error']['code']), (kind, code))

    def test_archive_desktop_must_be_unique_and_launch_the_selected_brand(self):
        for app, other in [('omofly', 'daishu'), ('daishu', 'omofly')]:
            with self.subTest(app=app), tempfile.TemporaryDirectory() as tmp:
                bundle = self.bundle(Path(tmp))
                prefix = f'usr/share/{app}/'
                files = [(prefix[:-1], 0o40755, b'')]
                files.extend((prefix+p.name, 0o100755, p.read_bytes()) for p in bundle.iterdir())
                path = f'usr/share/applications/{app}.desktop'
                text = desktop_entry(app)
                item = (path, 0o100644, text)
                expected = expected_modules(bundle)

                def check(entries):
                    verify_members(files+entries, prefix, expected,
                                   desktop=(app, 'com.cloud.app.'+app),
                                   display_name='OmoFly' if app == 'omofly' else '袋鼠加速')

                check([item])
                for entries in ([], [item, item], [item, (path.replace(app+'.', other+'.'), *item[1:])],
                                [(path, 0o120777, text)], [(path, 0o100666, text)]):
                    with self.assertRaisesRegex(PackageError, 'invalid_packaged_desktop'):
                        check(entries)
                for bad in (text.replace(b'Name=', b'Name=WrongBrand'),
                            text.replace(b'%U', b'%u'), text.replace(b'%U', b'--extra %U'),
                            text.replace(b'1.0', b'1.2.3'), text.replace(b'Icon='+app.encode(), b'Icon=FlClash'),
                            text.replace(b'com.cloud.app.'+app.encode(), b'com.cloud.app.'+other.encode()),
                            text+b'\nExec=FlClash %U', text+b'\n Exec=FlClash %U',
                            text+b'\n[Desktop Action open]\nExec=FlClash %U',
                            text+b'\nMimeType=x-scheme-handler/clash;', text+b'\nDBusActivatable=true',
                            text+b'\x00', text+b'\xff'):
                    with self.subTest(bad=bad), self.assertRaisesRegex(PackageError, 'invalid_packaged_desktop'):
                        check([(path, 0o100644, bad)])
                with self.assertRaisesRegex(PackageError, 'invalid_packaged_launcher'):
                    check([item, ('usr/bin/'+app, 0o120777, b'/other')])

    def test_deb_link_requires_complete_executable_postinst_without_early_exit(self):
        from verify_linux_packages import verify_deb_launcher
        valid = postinst('daishu')
        for scripts, mode in [([], 0o755), ([valid, valid], 0o755), ([valid], 0o644),
                              ([valid.replace(b'ln -sfn', b'exit 0\nln -sfn')], 0o755),
                              ([valid.replace(b'/usr/bin/daishu', b'/usr/bin/omofly')], 0o755)]:
            def read(args, stdout):
                with tarfile.open(fileobj=stdout, mode='w') as archive:
                    for data in scripts:
                        member = tarfile.TarInfo('./postinst')
                        member.mode = mode
                        member.size = len(data)
                        archive.addfile(member, io.BytesIO(data))

            with self.subTest(mode=mode, scripts=scripts), mock.patch('verify_linux_packages.run', side_effect=read), \
                    self.assertRaisesRegex(PackageError, '(invalid|missing)_packaged_launcher'):
                verify_deb_launcher('unused.deb', 'daishu')

    def test_context_cannot_select_another_brands_entry(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.bundle(root)
            with self.assertRaisesRegex(PackageError, 'linux_package_identity_mismatch'):
                verify(dict(arch='amd64', flavor='brand_b', package_app_name='omofly',
                            product_version='1.2.3', build_number=30, targets=['appimage']), root, root/'build')

    def test_header_architecture_failure_precedes_payload_and_identifies_format(self):
        for kind, arch, wrong in [('deb', 'amd64', b'arm64\n'), ('deb', 'arm64', b'amd64\n'),
                                  ('rpm', 'amd64', b'aarch64')]:
            with self.subTest(kind=kind, arch=arch), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                self.bundle(root, arch)
                package = root/('app.'+kind)
                package.touch()
                context = {'arch':arch, 'package_app_name':'omofly', 'product_version':'0.0.1',
                           'build_number':30, 'targets':[kind]}
                metadata = {('dpkg-deb', '-f', package, 'Version'): b'1:0.0.1+30\n',
                            ('dpkg-deb', '-f', package, 'Architecture'): wrong,
                            ('rpm', '-qp', '--qf', '%{EPOCH}:%{VERSION}-%{RELEASE}', package): b'1:0.0.1-30.fc42',
                            ('rpm', '-qp', '--qf', '%{ARCH}', package): wrong}
                def read(args, stdout):
                    return subprocess.CompletedProcess(args, 0, stdout=metadata[tuple(args)])
                code = kind+'_architecture_mismatch'
                with mock.patch('verify_linux_packages.run', side_effect=read), self.assertRaisesRegex(PackageError, code):
                    verify(context, root, root/'build')
                audit = json.loads((root/'build/linux-package-audit.json').read_text())
                self.assertFalse(audit['passed'])
                self.assertEqual((audit['stage'], audit['format'], audit['error']['code']), ('metadata', kind, code))

    def test_truncated_cpio_and_mutated_native_are_rejected(self):
        with self.assertRaises(PackageError): list(cpio_members(io.BytesIO(b'070701')))
        with self.assertRaisesRegex(PackageError,'bytes_changed'):
            verify_members([('usr/share/app/FlClash',0o100755,b'wrong')],'usr/share/app/',{'FlClash':'0'*64})
        with self.assertRaises(PackageError):
            verify_members([('../FlClash',0o100755,b'x')],'usr/share/app/',{'FlClash':'0'*64})
        with self.assertRaises(PackageError):
            verify_members([('usr/share/app/FlClash',0o120777,b'x')],'usr/share/app/',{'FlClash':'0'*64})
        expected={'FlClash':hashlib.sha256(b'runner').hexdigest()}
        records=[('usr/share/app/FlClash',0o100755,b'runner')]
        launcher=('usr/bin/app','/usr/share/app/FlClash')
        with self.assertRaisesRegex(PackageError,'missing_packaged_launcher'):
            verify_members(records,'usr/share/app/',expected,launcher)
        with self.assertRaisesRegex(PackageError,'invalid_packaged_launcher'):
            verify_members(records+[('usr/bin/app',0o120777,b'/usr/share/app/app')],
                           'usr/share/app/',expected,launcher)


@unittest.skipUnless(sys.platform=='linux','Linux package tools required')
class RealLinuxReleaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.has_rpm=platform.machine() in ('x86_64','amd64')
        cls.arch='amd64' if cls.has_rpm else 'arm64'
        cls.build_arch='x64' if cls.has_rpm else 'arm64'
        cls.appimagetool=Path(os.environ.get('APPIMAGETOOL_DIRECTORY', str(APPIMAGE_TOOLS)))/'bin/appimagetool'
        if not cls.appimagetool.is_file():raise RuntimeError('Pinned real appimagetool required')
        for tool in ('dpkg-deb','cc','mksquashfs','unsquashfs',*(('rpm','rpm2cpio','rpmbuild') if cls.has_rpm else ())):
            if not shutil.which(tool): raise RuntimeError('Required real package tool missing: '+tool)
        cls.temp=tempfile.TemporaryDirectory(prefix='linux-release-')
        cls.addClassCleanup(cls.temp.cleanup)
        cls.root=Path(cls.temp.name)
        graph=cls.root/'packages.json'
        graph.write_text(json.dumps({'configVersion':2,'packages':list(resolved_packages().values())}), encoding='utf-8')
        cls.dart=Path(os.environ['FLUTTER_ROOT'])/'bin/cache/dart-sdk/bin/dart'
        cls.graph=graph
        cls.probe=cls.root/'make.dart'
        cls.probe.write_text("""import 'dart:io';
import 'package:flutter_app_packager/src/makers/appimage/app_package_maker_appimage.dart';
import 'package:flutter_app_packager/src/makers/appimage/make_appimage_config.dart';
import 'package:flutter_app_packager/src/makers/deb/app_package_maker_deb.dart';
import 'package:flutter_app_packager/src/makers/rpm/app_package_maker_rpm.dart';
import 'package:shell_executor/shell_executor.dart';
import 'package:flutter_distributor/src/utils/default_shell_executor.dart';
Future<void> main(List<String> args) async {
 ShellExecutor.global=DefaultShellExecutor();
 if (args[0]=='appimage') {
   final config=AppPackageMakerAppImage().configLoader.load(
     {'arch':args[1],'build_mode':'release'},Directory('dist'),
     buildOutputDirectory:Directory('public.AppDir'),buildOutputFiles:[]) as MakeAppImageConfig;
   File('public.AppDir/AppRun').writeAsStringSync(config.appRunContent);
   File('public.AppDir/${config.appName}.desktop').writeAsStringSync(config.desktopFileContent);
   return;
 }
 final maker=args[0]=='rpm' ? AppPackageMakerRPM() : AppPackageMakerDeb();
 final config=maker.configLoader.load({'arch':args[1],'build_mode':'release'},Directory('dist'),buildOutputDirectory:Directory('build/linux/${args[1]}/release/bundle'),buildOutputFiles:[]);
 await maker.make(config);
}
""", encoding='utf-8')
        source=cls.root/'fixture.c';source.write_text('int main(void) { return 0; }\n', encoding='utf-8')
        cls.elf=cls.root/'runner';subprocess.run(['cc','-g',str(source),'-o',str(cls.elf)],check=True)

    def test_both_brands_real_packages_versions_links_cleanup_and_native_bytes(self):
        old_versions={}
        for brand,app,display in [('brand_a','omofly','OmoFly'),('brand_b','daishu','袋鼠加速')]:
            for number in (26,27):
                with self.subTest(brand=brand,number=number):
                    case=self.root/(brand+str(number));bundle=case/f'build/linux/{self.build_arch}/release/bundle'
                    (bundle/'lib').mkdir(parents=True)
                    for name in ('FlClash','FlClashCore','FlClashHelperService','lib/test.so'):
                        shutil.copyfile(self.elf,bundle/name);(bundle/name).chmod(0o700 if '/' not in name else 0o600)
                    write_manifest(bundle)
                    fallback = bundle/f'data/flutter_assets/flavors/{brand}/assets/fallback.bin'
                    fallback.parent.mkdir(parents=True)
                    fallback.write_bytes(b'fixture-'+brand.encode())
                    fallback.chmod(0o644)
                    (case/'assets/images').mkdir(parents=True)
                    (case/'assets/images/icon.png').write_bytes(b'public icon')
                    (case/'pubspec.yaml').write_text('name: fl_clash\nversion: 0.9.1+2026101702\ndescription: public fixture\n', encoding='utf-8')
                    (case/'distribute_options.yaml').write_text(f'app_name: {app}\nlinux_package_version: 0.0.1+{number}\n', encoding='utf-8')
                    (case/'linux').mkdir(exist_ok=True)
                    (case/'linux/CMakeLists.txt').write_text('set(BINARY_NAME "FlClash")\n', encoding='utf-8')
                    identity_result=subprocess.run([str(self.dart),'--packages='+str(self.graph),str(ROOT/'tool/test/linux_identity_fixture.dart'),str(ROOT),brand],cwd=case,capture_output=True,text=True)
                    self.assertEqual(identity_result.returncode,0,identity_result.stderr)
                    formats=['deb',*(['rpm'] if self.has_rpm else [])]
                    for kind in formats:
                        result=subprocess.run([str(self.dart),'--packages='+str(self.graph),str(self.probe),kind,self.build_arch],cwd=case,umask=0o077,capture_output=True,text=True,timeout=90)
                        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                    context={'arch':self.arch,'product_version':'0.0.1','build_number':number,'package_app_name':app,'targets':formats}
                    self.assertEqual(len(verify(context,case/'dist',case/'build')),len(formats))
                    deb=next((case/'dist').glob('*.deb'))
                    version=subprocess.check_output(['dpkg-deb','-f',str(deb),'Version']).decode().strip()
                    self.assertEqual(version,f'1:0.0.1+{number}')
                    self.assertEqual(subprocess.run(['dpkg','--compare-versions',version,'gt',old_versions.get(brand,'0.9.1+2026101702')]).returncode,0)
                    old_versions[brand]=version
                    with tarfile.open(fileobj=io.BytesIO(subprocess.check_output(['dpkg-deb','--ctrl-tarfile',str(deb)]))) as archive:
                        script=archive.extractfile('./postrm').read().decode()
                        self.assertEqual(archive.extractfile('./postinst').read().removesuffix(b'\n'),postinst(app))
                    self.check_cleanup(case,script,'/usr/share/'+app+'/FlClashHelperService','remove','upgrade')
                    with tarfile.open(fileobj=io.BytesIO(subprocess.check_output(['dpkg-deb','--fsys-tarfile',str(deb)]))) as archive:
                        entry=archive.getmember('./usr/share/applications/'+app+'.desktop')
                        text=archive.extractfile(entry).read().decode()
                    self.assertIn('Exec='+app+' %U',text.splitlines())
                    self.assertIn('Version=1.0',text.splitlines())
                    self.assertIn('StartupWMClass=com.cloud.app.'+app,text)
                    self.assertNotIn('x-scheme-handler/',text)
                    if self.has_rpm:
                        rpm=next((case/'dist').glob('*.rpm'))
                        meta=subprocess.check_output(['rpm','-qp','--qf','%{EPOCH}:%{VERSION}-%{RELEASE}',str(rpm)]).decode()
                        self.assertEqual(meta,f'1:0.0.1-{number}')
                        payload=subprocess.check_output(['rpm2cpio',str(rpm)])
                        entries={n:(m,d) for n,m,d in cpio_members(io.BytesIO(payload))}
                        desktop=entries['usr/share/applications/'+app+'.desktop'][1].decode().splitlines()
                        self.assertIn('Exec='+app+' %U',desktop)
                        self.assertIn('Version=1.0',desktop)
                        self.assertIn('StartupWMClass=com.cloud.app.'+app,desktop)
                        self.assertEqual(entries['usr/bin/'+app][1].decode(),'/usr/share/'+app+'/FlClash')
                        self.assertIn('usr/share/'+app+'/FlClash',entries)
                        post=subprocess.check_output(['rpm','-qp','--qf','%{POSTUN}',str(rpm)]).decode()
                        self.check_cleanup(case,post,'/usr/share/'+app+'/FlClashHelperService','0','1')
                    if self.has_rpm and number == 26:
                        # Real rpmbuild negative: enable an actual strip postprocessor.
                        config_path=case/'linux/packaging/rpm/make_config.yaml'
                        original=config_path.read_text(encoding='utf-8')
                        config_path.write_text(original.replace('%global __os_install_post %{nil}',
                            '%global __os_install_post /usr/bin/strip --strip-debug %{buildroot}%{_datadir}/%{name}/FlClashCore'), encoding='utf-8')
                        result=subprocess.run([str(self.dart),'--packages='+str(self.graph),str(self.probe),'rpm',self.build_arch],cwd=case,capture_output=True,text=True,timeout=90)
                        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                        with self.assertRaisesRegex(PackageError,'bytes_changed'):
                            verify(context,case/'dist',case/'build')
                        config_path.write_text(original, encoding='utf-8')
                        result=subprocess.run([str(self.dart),'--packages='+str(self.graph),str(self.probe),'rpm',self.build_arch],cwd=case,capture_output=True,text=True,timeout=90)
                        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                    # Existing success evidence cannot mask a repackaged/changed native binary.
                    (bundle/'FlClashCore').write_bytes(b'\x7fELFchanged')
                    write_manifest(bundle)
                    with self.assertRaisesRegex(PackageError,'bytes_changed'):
                        verify(context,case/'dist',case/'build')
                    # Legacy fixed version is rejected independently of byte comparisons.
                    shutil.copyfile(self.elf,bundle/'FlClashCore')
                    write_manifest(bundle)
                    wrong={**context,'build_number':number+1}
                    with self.assertRaisesRegex(PackageError,'version_mismatch'):
                        verify(wrong,case/'dist',case/'build')
                    # Execute the formal CLI entry, including normalized names and fail-closed evidence.
                    # Use the real pinned type-2 writer: raw SquashFS is not an AppImage.
                    appdir=case/'public.AppDir';shutil.copytree(bundle,appdir)
                    result=subprocess.run([str(self.dart),'--packages='+str(self.graph),str(self.probe),
                                           'appimage',self.build_arch],cwd=case,capture_output=True,text=True,timeout=30)
                    self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                    for name in ('AppRun','FlClash','FlClashCore','FlClashHelperService'):
                        (appdir/name).chmod(0o755)
                    (appdir/'manifest.json').chmod(0o644)
                    (appdir/(app+'.svg')).write_text('<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16"/></svg>',encoding='utf-8')
                    image=case/'dist/fixture.AppImage'
                    env={k:v for k,v in os.environ.items() if k not in ('APPIMAGE','APPDIR','VERSION','SOURCE_DATE_EPOCH')}
                    env['ARCH']='x86_64' if self.has_rpm else 'arm_aarch64'
                    made=subprocess.run([str(self.appimagetool),'--no-appstream','--mksquashfs-opt=-processors',
                        '--mksquashfs-opt=1',str(appdir),str(image)],env=env,capture_output=True,timeout=90)
                    self.assertEqual(made.returncode,0,made.stderr)
                    old=subprocess.run(['unsquashfs','-cat',str(image),'FlClash'],capture_output=True,timeout=30)
                    self.assertNotEqual(old.returncode,0,'Old offset-free reader must reject real AppImage')
                    full={**context,'targets':['deb','appimage',*(['rpm'] if self.has_rpm else [])],'schema_version':1,'platform':'linux','flavor':brand,
                          'base_version':'0.9.1','source_revision':'a'*40,'build_tag':'202610230503',
                          'package_prefix':'omo' if brand=='brand_a' else 'ds'}
                    # Keep every ELF and the decoded digest identical. Each real
                    # package must still match the exact manifest from the bundle.
                    manifest = bundle/'manifest.json'
                    original = manifest.read_bytes()
                    manifest.write_bytes(original+b' ')
                    for kind in full['targets']:
                        with self.subTest(format=kind), self.assertRaisesRegex(PackageError, 'invalid_packaged_manifest'):
                            verify({**full, 'targets':[kind]}, case/'dist', case/'build')
                    manifest.write_bytes(original)
                    fallback.write_bytes(b'changed')
                    for kind in full['targets']:
                        with self.subTest(format=kind), self.assertRaisesRegex(PackageError, 'invalid_packaged_fallback'):
                            verify({**full, 'targets':[kind]}, case/'dist', case/'build')
                    fallback.write_bytes(b'fixture-'+brand.encode())
                    (case/'build/release-context.json').write_text(json.dumps(full), encoding='utf-8')
                    for action in ('normalize','verify'):
                        result=subprocess.run([sys.executable,str(ROOT/'tool/release_pipeline.py'),action],cwd=case,capture_output=True,text=True)
                        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                    (bundle/'FlClashCore').write_bytes(b'\x7fELFchanged')
                    write_manifest(bundle)
                    result=subprocess.run([sys.executable,str(ROOT/'tool/release_pipeline.py'),'normalize'],cwd=case,capture_output=True,text=True)
                    self.assertNotEqual(result.returncode,0)
                    self.assertFalse(json.loads((case/'build/release-artifacts.json').read_text(encoding='utf-8'))['passed'])

    def check_cleanup(self,case,script,helper,remove,upgrade):
        unit=case/'unit.service';link=case/'client-link';commands=case/'commands'
        commands.mkdir(exist_ok=True)
        systemctl=commands/'systemctl';systemctl.write_text('#!/bin/sh\nexit 0\n', encoding='utf-8');systemctl.chmod(0o755)
        script=script.replace('/etc/systemd/system/'+Path(helper).parent.name+'-helper.service',str(unit)).replace('/usr/bin/'+Path(helper).parent.name,str(link))
        path=case/'postrm-test';path.write_text(script, encoding='utf-8')
        env={**os.environ,'PATH':str(commands)+':'+os.environ['PATH']}
        for owned,arg in [(True,upgrade),(False,remove),(True,remove)]:
            unit.write_text('ExecStart="'+(helper if owned else '/other/FlClashHelperService')+'"\n', encoding='utf-8');link.write_text('fixture', encoding='utf-8')
            result=subprocess.run(['sh',str(path),arg],env=env,capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            self.assertEqual(unit.exists(),not(owned and arg==remove))
            if arg==upgrade:self.assertTrue(link.exists())


if __name__=='__main__': unittest.main()
