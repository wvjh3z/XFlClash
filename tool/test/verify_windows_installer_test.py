"""Offline synthetic Windows release controls. No executable is launched."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import verify_windows_installer as audit
from release_pipeline import normalize
from sentry_symbols_test import elf_fixture


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return path


def pe(machine, key='ProductName', value='omofly'):
    header = bytearray(512)
    header[:2] = b'MZ'
    struct.pack_into('<I', header, 60, 64)
    struct.pack_into('<4sHH12xHHH', header, 64, b'PE\0\0', machine, 1, 224, 2,
                     0x10b if machine == 0x14c else 0x20b)
    resource = struct.pack('<IIII', 0xfeef04bd, 0x10000, 0x10002, 0x30004)
    resource += (key + '\0').encode('utf-16le')
    resource += b'\0' * (-len(resource) % 4) + (value + '\0').encode('utf-16le')
    struct.pack_into('<8s8xII', header, 88 + 224, b'.rsrc', len(resource), len(header))
    return bytes(header) + resource


class WindowsInstallerTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.root = self.home / 'work'
        self.msys = self.home / 'msys64'
        self.exe = put(self.msys / 'ucrt64/bin/innoextract.exe', b'trusted fixture')
        self.reader = put(self.exe.with_name('xf-innoextract.exe'), b'source-built fixture')
        reader_env = mock.patch.dict(os.environ, XF_INNO_READER_SHA256=audit.digest(self.reader))
        reader_env.start()
        self.addCleanup(reader_env.stop)
        self.desc = put(self.msys / 'var/lib/pacman/local' / f'{audit.PACKAGE}-{audit.VERSION}/desc',
                        f'%NAME%\n{audit.PACKAGE}\n\n%VERSION%\n{audit.VERSION}\n\n%VALIDATION%\npgp\n'.encode())
        pin = mock.patch.object(audit, 'EXE_SHA256', hashlib.sha256(self.exe.read_bytes()).hexdigest())
        pin.start()
        self.addCleanup(pin.stop)
        self.version = b'6.7.0 (unicode)\r\n'
        self.extra_listing = ''
        self.payload = {}
        self.fail_extract = False
        self.extractions = 0
        proc = mock.patch.object(audit.subprocess, 'run', side_effect=self.extractor)
        self.run_tool = proc.start()
        self.addCleanup(proc.stop)

    def fixture(self, flavor='brand_a', arch='amd64'):
        name = 'OmoFly' if flavor == 'brand_a' else 'Daishu'
        machine = 0x8664 if arch == 'amd64' else 0xaa64
        self.context = dict(schema_version=1, platform='windows', arch=arch, flavor=flavor,
                            product_version='1.2.3', base_version='0.9.5', build_number=4,
                            source_revision='1' * 40, build_tag='202612221234',
                            package_prefix=name, package_app_name=name, targets=['exe'])
        self.build = self.root / 'build'
        put(self.build / 'release-context.json', json.dumps(self.context).encode())
        self.bundle = self.build / 'windows' / ('x64' if arch == 'amd64' else arch) / 'runner/Release'
        core = pe(machine) + b'core'
        files = {
            name + '.exe': pe(machine, value=name.lower()),
            name + 'Core.exe': core, name + 'HelperService.exe': pe(machine) + b'helper',
            'manifest.json': json.dumps({'coreSha256': hashlib.sha256(core).hexdigest()}).encode(),
            'flutter_windows.dll': pe(machine), 'data/icudtl.dat': b'icu',
            'data/app.so': elf_fixture(architecture='x86_64' if arch == 'amd64' else 'aarch64',
                                       executable=True),
            'data/flutter_assets/assets/images/icon.png': name.encode(),
            f'data/flutter_assets/flavors/{flavor}/assets/fallback.bin': flavor.encode(),
            'data/flutter_assets/assets/with spaces.txt': b'fixture',
        }
        source = self.root / 'flavors' / flavor / 'assets'
        put(source / f'icons/{flavor}.png', name.encode())
        put(source / 'fallback.bin', flavor.encode())
        for key, data in files.items():
            put(self.bundle / key, data)
            self.payload['app/' + key] = data
        for key, path in audit.EXTRAS.items():
            self.payload[key] = put(self.root / path, key.encode()).read_bytes()
        self.dist = self.root / 'dist'
        put(self.dist / 'setup.exe', pe(0x14c, 'ProductVersion', '1.2.3 (build 4)') + b'archive')
        self.manifest = self.build / 'release-artifacts.json'
        normalize(self.context, self.dist, self.manifest)
        self.installer, = self.dist.iterdir()

    def extractor(self, argv, **kwargs):
        self.assertEqual(argv[0], str(self.reader if '--extract' in argv else self.exe))
        self.assertEqual(argv[-2:], ['--', 'setup.exe'])
        self.assertNotIn('SENTRY_AUTH_TOKEN', kwargs['env'])
        self.assertNotIn('GITHUB_TOKEN', kwargs['env'])
        self.assertNotIn('shell', kwargs)
        self.assertIn('--no-extract-unknown', argv)
        self.assertIn('--collisions=error', argv)
        work = kwargs['cwd']
        self.assertNotEqual(work, self.dist)
        self.assertEqual((work / 'setup.exe').read_bytes(), self.installer.read_bytes())
        if '--data-version' in argv:
            output = self.version
        elif '--list-sizes' in argv:
            self.assertIn('--dump', argv)
            self.assertNotIn('--extract', argv)
            rows = []
            for key, data in self.payload.items():
                folder, name = key.split('/', 1)
                rows.append(f'{len(data)} {{{folder}}}\\' + name.replace('/', '\\') + '\r\n')
            output = (''.join(rows) + self.extra_listing).encode()
        elif '--test' in argv and '--extract' not in argv:
            output = b''
        else:
            self.assertNotIn('--dump', argv)
            self.assertIn('--extract', argv)
            self.assertIn('--test', argv)
            self.assertEqual(argv[argv.index('--output-dir') + 1], 'payload')
            self.extractions += 1
            if self.fail_extract:
                return subprocess.CompletedProcess(argv, 1, b'', b'sensitive archive diagnostics')
            for key, data in self.payload.items():
                put(work / 'payload' / key, data)
            output = b''
        return subprocess.CompletedProcess(argv, 0, output, b'')

    def test_both_brands_both_targets_no_program_execution_or_secret_forwarding(self):
        for flavor in ('brand_a', 'brand_b'):
            for arch in ('amd64', 'arm64'):
                with self.subTest(flavor=flavor, arch=arch), mock.patch.dict(
                        os.environ, {'SENTRY_AUTH_TOKEN': 'fake', 'GITHUB_TOKEN': 'fake'}):
                    self.root = self.home / (flavor + arch)
                    self.payload.clear()
                    self.fixture(flavor, arch)
                    report = audit.verify(self.root, self.msys)
                    self.assertTrue(report['passed'])
                    self.assertFalse(report['installer_execution'])
                    self.assertEqual(report['arch'], arch)
                    self.assertEqual(report['flavor'], flavor)
                    self.assertEqual(report['checked_files'], len(self.payload))
                    self.assertNotIn(str(self.root), json.dumps(report))
                    self.assertFalse(self.run_tool.call_args.kwargs['cwd'].exists())
        self.assertEqual(self.extractions, 4)

    def test_changed_artifact_and_rehashed_truncated_pe(self):
        self.fixture()
        self.installer.write_bytes(self.installer.read_bytes()[:512])
        with self.assertRaisesRegex(RuntimeError, 'final_artifact_changed'):
            audit.verify(self.root, self.msys)
        normalize(self.context, self.dist, self.manifest)
        with self.assertRaisesRegex(audit.AuditError, 'truncated_pe'):
            audit.verify(self.root, self.msys)
        self.run_tool.assert_not_called()

    def test_inno_product_version_padding_is_specific_and_bounded(self):
        self.fixture()
        version = '1.2.3 (build 4)'
        for value in (version, version.ljust(50)):
            self.installer.write_bytes(pe(0x14c, 'ProductVersion', value))
            audit.check_setup(self.installer, self.context)
        for bad in (version + '\t', version + '\u00a0', version.ljust(51),
                    ' ' + version, version + ' extra', '1.2.3 (build 5)'.ljust(50)):
            self.installer.write_bytes(pe(0x14c, 'ProductVersion', bad))
            with self.subTest(value=bad), self.assertRaisesRegex(audit.AuditError, 'wrong_version_resource'):
                audit.check_setup(self.installer, self.context)
        with self.assertRaisesRegex(audit.AuditError, 'wrong_version_resource'):
            audit.resource_string(pe(0x8664, 'ProductName', 'omofly'.ljust(50)), 'ProductName', 'omofly')
        data = pe(0x14c, 'ProductVersion', version.ljust(50))
        with self.assertRaisesRegex(audit.AuditError, 'wrong_version_resource'):
            audit.resource_string(data[:-2], 'ProductVersion', version)
        self.installer.write_bytes(data.replace(struct.pack('<I', 0x30004), struct.pack('<I', 0x30005)))
        with self.assertRaisesRegex(audit.AuditError, 'wrong_setup_build'):
            audit.check_setup(self.installer, self.context)

    def test_valid_pe_wrong_setup_build_and_unsupported_inno(self):
        self.fixture()
        good = self.installer.read_bytes()
        self.installer.write_bytes(pe(0x14c, 'ProductVersion', '1.2.3 (build 5)'))
        normalize(self.context, self.dist, self.manifest)
        with self.assertRaisesRegex(audit.AuditError, 'wrong_version_resource'):
            audit.verify(self.root, self.msys)
        self.installer.write_bytes(good)
        normalize(self.context, self.dist, self.manifest)
        self.version = b'unknown'
        with self.assertRaisesRegex(audit.AuditError, 'unsupported_inno_format'):
            audit.verify(self.root, self.msys)
        self.assertEqual(self.extractions, 0)

    def test_wrong_architecture_even_if_build_and_payload_agree(self):
        self.fixture()
        wrong = pe(0xaa64)
        put(self.bundle / 'OmoFlyHelperService.exe', wrong)
        self.payload['app/OmoFlyHelperService.exe'] = wrong
        with self.assertRaisesRegex(ValueError, 'Wrong PE architecture'):
            audit.verify(self.root, self.msys)
        self.run_tool.assert_not_called()

    def test_swapped_brand_even_when_names_match_and_duplicate_fallback(self):
        self.fixture()
        runner = self.bundle / 'OmoFly.exe'
        put(runner, pe(0x8664, value='daishu'))
        with self.assertRaisesRegex(audit.AuditError, 'wrong_version_resource'):
            audit.verify(self.root, self.msys)
        put(runner, self.payload['app/OmoFly.exe'])
        put(self.bundle / 'data/flutter_assets/flavors/brand_b/assets/fallback.bin', b'other')
        with self.assertRaisesRegex(audit.AuditError, 'mixed_fallback'):
            audit.verify(self.root, self.msys)
        self.run_tool.assert_not_called()

    def test_incomplete_or_renamed_payload(self):
        self.fixture()
        helper = self.payload.pop('app/OmoFlyHelperService.exe')
        with self.assertRaisesRegex(audit.AuditError, 'wrong_member_inventory'):
            audit.verify(self.root, self.msys)
        self.payload['app/DaishuHelperService.exe'] = helper
        with self.assertRaisesRegex(audit.AuditError, 'wrong_member_inventory'):
            audit.verify(self.root, self.msys)
        self.assertEqual(self.extractions, 0)

    def test_manifest_identity_and_unexpected_distribution(self):
        self.fixture()
        report = json.loads(self.manifest.read_bytes())
        report['flavor'] = 'brand_b'
        self.manifest.write_text(json.dumps(report), encoding='utf-8')
        with self.assertRaisesRegex(RuntimeError, 'manifest_identity_mismatch'):
            audit.verify(self.root, self.msys)
        normalize(self.context, self.dist, self.manifest)
        put(self.dist / 'other-setup.exe', b'other')
        with self.assertRaisesRegex(RuntimeError, 'unexpected_final_artifact'):
            audit.verify(self.root, self.msys)
        self.run_tool.assert_not_called()

    def test_conflicting_core_manifest_and_wrong_source_icon(self):
        self.fixture()
        manifest = self.bundle / 'manifest.json'
        put(manifest, b'{"coreSha256":"wrong"}')
        with self.assertRaisesRegex(audit.AuditError, 'wrong_core_manifest'):
            audit.verify(self.root, self.msys)
        put(manifest, self.payload['app/manifest.json'])
        put(self.root / 'flavors/brand_a/assets/icons/brand_a.png', b'other')
        with self.assertRaisesRegex(audit.AuditError, 'wrong_brand_asset'):
            audit.verify(self.root, self.msys)
        self.run_tool.assert_not_called()

    def test_same_size_wrong_package_components(self):
        self.fixture()
        for key in ('app/OmoFlyCore.exe', 'app/data/app.so', 'app/manifest.json',
                    'app/data/flutter_assets/assets/images/icon.png',
                    'app/data/flutter_assets/flavors/brand_a/assets/fallback.bin',
                    'tmp/xb_vc_redist.x64.exe'):
            with self.subTest(key=key):
                original = self.payload[key]
                self.payload[key] = b'X' * len(original)
                with self.assertRaisesRegex(audit.AuditError, 'wrong_member_bytes'):
                    audit.verify(self.root, self.msys)
                self.payload[key] = original

    def test_reject_unsafe_paths_before_extraction(self):
        self.fixture()
        for name in ('..\\escape', 'C:\\file', '\\\\host\\x', 'bad:stream',
                     'x.\\file', 'nul.txt', 'OmoFly.exe', 'omofly.exe', '{app}\\file'):
            with self.subTest(name=name):
                self.extra_listing = '1 {app}\\' + name + '\r\n'
                with self.assertRaises(audit.AuditError):
                    audit.verify(self.root, self.msys)
        self.assertEqual(self.extractions, 0)

    @unittest.skipIf(os.name == 'nt', 'synthetic symlink requires Windows developer mode')
    def test_linked_inputs_are_not_followed(self):
        self.fixture()
        target = self.bundle / 'manifest.json'
        outside = self.home / 'outside'
        target.rename(outside)
        target.symlink_to(outside)
        with self.assertRaisesRegex(audit.AuditError, 'unsafe_path'):
            audit.verify(self.root, self.msys)
        self.run_tool.assert_not_called()

    def test_createallsubdirs_lists_explicit_empty_directories(self):
        self.fixture()
        self.extra_listing = '{app}\\data\\empty\\\r\n'
        self.assertTrue(audit.verify(self.root, self.msys)['passed'])
        for path in ('..', 'nul', '.', 'a:stream', 'unsafe.'):
            self.extra_listing = '{app}\\data\\' + path + '\\\r\n'
            with self.assertRaises(audit.AuditError):
                audit.verify(self.root, self.msys)

    def test_no_path_fallback_untrusted_executable_or_unsigned_package(self):
        self.fixture()
        with self.assertRaisesRegex(audit.AuditError, 'invalid_msys2_root'):
            audit.verify(self.root, Path('relative'))
        self.exe.write_bytes(b'other executable')
        with self.assertRaisesRegex(audit.AuditError, 'untrusted_extractor'):
            audit.verify(self.root, self.msys)
        self.desc.write_bytes(self.desc.read_bytes().replace(b'pgp', b'none'))
        with self.assertRaisesRegex(audit.AuditError, 'untrusted_package'):
            audit.verify(self.root, self.msys)
        self.run_tool.assert_not_called()

    def test_built_reader_replacement_or_missing_receipt_fails_closed(self):
        self.fixture()
        with mock.patch.dict(os.environ, XF_INNO_READER_SHA256=''), \
                self.assertRaisesRegex(audit.AuditError, 'missing_reader_build_digest'):
            audit.verify(self.root, self.msys)
        self.reader.write_bytes(b'changed')
        with self.assertRaisesRegex(audit.AuditError, 'reader_build_changed'):
            audit.verify(self.root, self.msys)
        self.assertEqual(self.extractions, 0)

    def test_integrity_failure_invalidates_previous_success_without_leaking_output(self):
        self.fixture()
        args = ['--msys2-root', str(self.msys)]
        report = self.root / audit.REPORT
        output = io.StringIO()
        with mock.patch.object(Path, 'cwd', return_value=self.root), contextlib.redirect_stdout(output):
            self.assertEqual(audit.main(args), 0)
            self.assertTrue(json.loads(report.read_bytes())['passed'])
            self.fail_extract = True
            self.assertEqual(audit.main(args), 1)
            self.assertFalse(json.loads(report.read_bytes())['passed'])
        self.assertNotIn('sensitive', output.getvalue() + report.read_text())
        self.assertFalse(self.run_tool.call_args.kwargs['cwd'].exists())

    def test_official_integrity_failure_stops_before_writing_files(self):
        self.fixture()
        def damaged(argv, **kwargs):
            if '--test' in argv and '--extract' not in argv:
                self.assertEqual(argv[0], str(self.exe))
                self.assertFalse((kwargs['cwd']/'payload').exists())
                return subprocess.CompletedProcess(argv, 1, b'', b'private diagnostic')
            return self.extractor(argv, **kwargs)
        self.run_tool.side_effect = damaged
        with self.assertRaisesRegex(audit.AuditError, 'innoextract_integrity_failed'):
            audit.verify(self.root, self.msys)
        self.assertEqual(self.extractions, 0)

    def test_timeout_identifies_stage_without_exposing_process_data(self):
        self.fixture()
        args = ['--msys2-root', str(self.msys)]
        for flag, stage in [('--data-version', 'version'), ('--list-sizes','listing'),
                            ('--test', 'integrity'), ('--extract','extract')]:
            def timeout(argv, **kwargs):
                if flag in argv:
                    raise subprocess.TimeoutExpired(['private-fixture'], 300, output=b'private-path')
                return self.extractor(argv, **kwargs)
            self.run_tool.side_effect = timeout
            stream = io.StringIO()
            with self.subTest(stage=stage), mock.patch.object(Path, 'cwd', return_value=self.root), \
                    contextlib.redirect_stdout(stream):
                self.assertEqual(audit.main(args), 1)
                result = json.loads((self.root/audit.REPORT).read_bytes())
                self.assertFalse(result['passed'])
                self.assertEqual(result['error'], 'innoextract_' + stage + '_timeout')
                self.assertNotIn('private-', json.dumps(result) + stream.getvalue())


if __name__ == '__main__':
    unittest.main()
