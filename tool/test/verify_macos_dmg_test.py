"""Offline DMG gate tests: real manifest, plist, Mach-O and bundle bytes."""
import contextlib
import io
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import uuid

sys.path[:0] = [str(Path(__file__).resolve().parents[1]), str(Path(__file__).resolve().parent)]
import release_pipeline as pipeline
import verify_macos_dmg as gate
from release_pipeline_test import context
from sentry_macos_symbols_test import macho, universal


class DmgTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.dist = self.root / 'dist'
        self.dist.mkdir()
        self.context_file = self.root / 'build/release-context.json'
        self.manifest = self.root / 'build/release-artifacts.json'
        brands = self.root / 'tool/identity/brands.json'
        shutil.copyfile(Path(gate.__file__).parent / 'identity/brands.json',
                        self.make_parent(brands))
        self.brands = json.loads(brands.read_text(encoding='utf-8'))
        self.mode = ''
        self.events = []
        self.mutate = lambda app: None
        self.volume = None
        self.readonly_mount = gate.readonly_mount
        if os.name == 'nt':
            # Windows chmod cannot set the POSIX execution bits in our fixture.
            physical_entries = gate.entries

            def entries(path):
                for entry, mode in physical_entries(path):
                    yield entry, mode | (0o111 if entry.parent.name == 'MacOS' else 0)

            patch = mock.patch.object(gate, 'entries', entries)
            patch.start()
            self.addCleanup(patch.stop)
        for patch in (mock.patch.object(gate, 'run', side_effect=self.command),
                      mock.patch.object(gate, 'readonly_mount', side_effect=lambda p: p == self.volume
                                        and self.mode != 'writable')):
            patch.start()
            self.addCleanup(patch.stop)
        self.fixture()

    def make_parent(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        return path

    def fixture(self, arch='amd64', flavor='brand_a'):
        self.c = context('macos', arch, flavor=flavor)
        pipeline.write_json(self.context_file, self.c)
        for old in self.dist.iterdir():
            old.unlink()
        (self.dist / 'input.dmg').write_bytes(b'fixture')
        pipeline.normalize(self.c, self.dist, self.manifest)
        self.dmg, = self.dist.iterdir()
        products = self.root / gate.PRODUCTS
        if products.exists():
            shutil.rmtree(products)
        name = 'OmoFly' if flavor == 'brand_a' else '袋鼠加速'
        self.source = products / (name + '.app')
        self.runner = Path('Contents/MacOS') / name
        self.core = Path('Contents/MacOS/FlClashCore')
        self.framework = Path('Contents/Frameworks/App.framework')
        version = self.framework / 'Versions/A' if os.name != 'nt' else self.framework
        self.dart = version / 'App'
        self.fallback = version / 'Resources/flutter_assets/flavors' / flavor / 'assets/fallback.bin'
        self.make_parent(self.source / self.fallback).write_bytes(b'fallback')
        self.make_parent(self.source / 'Contents/Resources/icon.icns').write_bytes(b'icon')
        self.plist = Path('Contents/Info.plist')
        self.info = dict(CFBundleExecutable=name, CFBundleIdentifier=self.brands[flavor]['id'],
                         CFBundlePackageType='APPL', CFBundleShortVersionString=self.c['base_version'],
                         CFBundleVersion=str(self.c['build_number']))
        (self.source / self.plist).write_bytes(plistlib.dumps(self.info, fmt=plistlib.FMT_BINARY))
        cpu = 'x86_64' if arch == 'amd64' else arch
        for index, path in enumerate((self.runner, self.core, self.dart), 1):
            binary = self.make_parent(self.source / path)
            binary.write_bytes(macho(str(uuid.UUID(int=index)), cpu, filetype=6 if index == 3 else 2))
            binary.chmod(0o755)
        if os.name != 'nt':
            framework = self.source / self.framework
            (framework / 'Versions/Current').symlink_to('A')
            (framework / 'Resources').symlink_to('Versions/Current/Resources')
            (framework / 'App').symlink_to('Versions/Current/App')

    def command(self, tool, action, *argv):
        self.events.append(action)
        mode = self.mode
        if tool == gate.CODESIGN:
            path = argv[-1]
            if action == '--verify':
                return subprocess.CompletedProcess([], int(mode == 'invalid_signature'))
            self.assertEqual(action, '--display')
            if mode == 'codesign_error':
                return subprocess.CompletedProcess([], 1, stderr=b'private-path: unexpected error')
            if path == self.dmg or mode == 'unsigned' or (mode == 'resigned' and path != self.source):
                return subprocess.CompletedProcess([], 1, stderr=b'fixture: code object is not signed at all\n')
            return subprocess.CompletedProcess([], 0, stderr=b'Signature=adhoc\n')
        self.assertEqual(tool, '/usr/bin/hdiutil')
        if action == 'verify':
            self.assertEqual(argv, (self.dmg,))
            return subprocess.CompletedProcess([], int(mode == 'corrupt'))
        if action == 'attach':
            self.assertIn('-readonly', argv)
            self.assertIn('-nobrowse', argv)
            self.assertIn('-plist', argv)
            self.assertEqual(argv[-1], self.dmg)
            self.volume = argv[argv.index('-mountpoint') + 1]
            if os.name != 'nt':
                self.assertEqual(self.volume.parent.stat().st_mode & 0o077, 0)
            if mode == 'attach_failed':
                return subprocess.CompletedProcess([], 1)
            shutil.copytree(self.source, self.volume / self.source.name, symlinks=True)
            if os.name != 'nt':
                (self.volume / 'Applications').symlink_to('/Applications')
            self.mutate(self.volume / self.source.name)
            entities = [{'dev-entry': '/dev/disk45'}, {'mount-point': str(self.volume)}]
            if mode == 'other_mount':
                entities[1]['mount-point'] = '/untrusted'
            if mode == 'extra_mount':
                entities.append({'mount-point': '/untrusted'})
            data = plistlib.dumps({'system-entities': entities})
            return subprocess.CompletedProcess([], 0, stdout=b'broken' if mode == 'bad_plist' else data)
        self.assertEqual(action, 'detach')
        self.assertEqual(argv, ('/dev/disk45' if mode in ('other_mount', 'extra_mount') else self.volume,))
        # Simulate the OS removing a private mount, even on a reported detach error.
        shutil.rmtree(self.volume)
        if mode == 'detach_failed':
            self.volume.parent.rmdir()
        return subprocess.CompletedProcess([], int(mode == 'detach_failed'))

    def check_rejected(self, reason):
        self.events.clear()
        with self.assertRaisesRegex(gate.VerificationError, reason):
            gate.verify(self.root)
        if 'attach' in self.events and self.mode != 'attach_failed':
            self.assertEqual(self.events.count('detach'), 1)

    def test_both_brands_architectures_and_existing_signing_modes(self):
        for arch, flavor, mode in [('amd64', 'brand_a', 'unsigned'), ('arm64', 'brand_b', 'adhoc')]:
            with self.subTest(arch=arch):
                self.fixture(arch, flavor)
                self.mode = mode
                self.events.clear()
                result = gate.verify(self.root)
                self.assertTrue(result['passed'])
                self.assertEqual(result['app']['bundle_id'], self.brands[flavor]['id'])
                self.assertEqual(result['app']['signature'], mode)
                self.assertEqual(result['dmg_signature'], 'unsigned')
                self.assertEqual(len(result['app']['modules']), 3)
                self.assertEqual(result['artifacts'][0]['sha256'], gate.sha256(self.dmg))
                self.assertLess(self.events.index('verify'), self.events.index('attach'))
                self.assertEqual(self.events.count('detach'), 1)
                self.assertFalse(self.volume.parent.exists())

    def test_manifest_and_dist_checked_before_native_tools(self):
        original = self.manifest.read_bytes()
        for field, value in [('passed', False), ('flavor', 'brand_b'), ('arch', 'arm64'),
                             ('product_version', '9.9.9'), ('artifacts', [])]:
            with self.subTest(field=field), self.assertRaises(pipeline.PipelineError):
                pipeline.write_json(self.manifest, {**json.loads(original), field: value})
                gate.verify(self.root)
        self.manifest.write_bytes(original)
        self.dmg.write_bytes(b'changed')
        with self.assertRaisesRegex(pipeline.PipelineError, 'final_artifact_changed'):
            gate.verify(self.root)
        self.assertFalse(self.events)

    def test_artifact_changed_while_attached(self):
        self.mutate = lambda app: self.dmg.write_bytes(b'changed')
        with self.assertRaisesRegex(pipeline.PipelineError, 'final_artifact_changed'):
            gate.verify(self.root)
        self.assertEqual(self.events.count('detach'), 1)

    @unittest.skipIf(os.name == 'nt', 'requires statvfs and POSIX symlinks')
    def test_versioned_framework_without_aliases_and_readonly_mount_flag(self):
        for alias in ('App', 'Resources', 'Versions/Current'):
            (self.source / self.framework / alias).unlink()
        self.assertTrue(gate.verify(self.root)['passed'])
        with mock.patch.object(Path, 'is_mount', return_value=True) as mounted, \
                mock.patch.object(os, 'statvfs') as statvfs:
            statvfs.return_value.f_flag = 0
            self.assertFalse(self.readonly_mount(self.root))
            statvfs.return_value.f_flag = os.ST_RDONLY
            self.assertTrue(self.readonly_mount(self.root))
            mounted.return_value = False
            self.assertFalse(self.readonly_mount(self.root))

    def test_damage_mount_and_signature_failures(self):
        for mode, reason in [('corrupt', 'dmg_verify_failed'), ('attach_failed', 'dmg_attach_failed'),
                             ('other_mount', 'unexpected_mount'), ('extra_mount', 'unexpected_mount'),
                             ('writable', 'unsafe_mount'), ('detach_failed', 'dmg_detach_failed'),
                             ('codesign_error', 'signature_inspection_failed'),
                             ('invalid_signature', 'invalid_signature'), ('resigned', 'packaged_app_changed')]:
            with self.subTest(mode=mode):
                self.mode = mode
                self.check_rejected(reason)
                if mode == 'corrupt':
                    self.assertNotIn('attach', self.events)
        self.mode = 'bad_plist'
        with self.assertRaises(plistlib.InvalidFileException):
            gate.verify(self.root)
        self.assertEqual(self.events[-1], 'detach')

    def test_even_matching_products_must_fit_context(self):
        for field, wrong in [('CFBundleIdentifier', 'wrong.id'), ('CFBundleVersion', '999'),
                             ('CFBundleShortVersionString', self.c['product_version'])]:
            with self.subTest(field=field):
                (self.source / self.plist).write_bytes(plistlib.dumps({**self.info, field: wrong}))
                self.check_rejected('bundle_identity_mismatch')
        (self.source / self.plist).write_bytes(plistlib.dumps(self.info))
        binary = self.source / self.runner
        arm = macho(str(uuid.UUID(int=42)), 'arm64')
        binary.write_bytes(universal([('x86_64', binary.read_bytes()), ('arm64', arm)]))
        self.check_rejected('unexpected_runner_slice')
        binary.write_bytes(arm)
        self.check_rejected('invalid_architecture_or_uuid')
        self.assertNotIn('attach', self.events)

    def test_mutated_image_bytes_and_architecture(self):
        for path in (self.core, self.runner, self.dart, self.fallback, Path('Contents/Resources/icon.icns')):
            with self.subTest(path=path):
                self.mutate = lambda app: (app / path).write_bytes((app / path).read_bytes() + b'x')
                self.check_rejected('packaged_app_changed')
        self.mutate = lambda app: (app / self.runner).write_bytes(macho(str(uuid.UUID(int=42))))
        self.check_rejected('packaged_app_changed')
        self.mutate = lambda app: (app / self.runner).write_bytes(macho(str(uuid.UUID(int=0))))
        self.check_rejected('invalid_architecture_or_uuid')
        self.mutate = lambda app: (app / self.core).write_bytes(macho(str(uuid.UUID(int=2)), 'arm64'))
        self.check_rejected('invalid_architecture_or_uuid')
        self.mutate = lambda app: (app / self.core).unlink()
        self.check_rejected('missing_runtime')
        self.mutate = lambda app: self.make_parent(app / self.fallback.parents[2] /
                                                  'brand_b/assets/fallback.bin').write_bytes(b'x')
        self.check_rejected('invalid_fallback')

    def test_unique_application(self):
        self.mutate = lambda app: (app.parent / 'extra.APP').mkdir()
        self.check_rejected('one_app_required')

    @unittest.skipIf(os.name == 'nt', 'requires unprivileged symlinks')
    def test_install_link_and_core_privileges(self):
        self.mutate = lambda app: (app.parent / 'Applications').unlink()
        self.check_rejected('missing_applications_link')
        self.mutate = lambda app: (app / self.core).chmod(0o4755)
        self.check_rejected('packaged_app_changed')
        self.mutate = lambda app: (app.parent / 'hidden/other.app').mkdir(parents=True)
        self.check_rejected('unexpected_volume_entry')
        self.mutate = lambda app: (app / 'Contents/other.app').mkdir()
        self.check_rejected('ambiguous_bundle_entry')

    @unittest.skipIf(os.name == 'nt', 'requires unprivileged symlinks')
    def test_mount_escape(self):
        def substitute(app):
            shutil.rmtree(app)
            app.symlink_to(self.source)
        self.mutate = substitute
        self.check_rejected('invalid_app')
        self.mutate = lambda app: (app / 'escape').symlink_to(self.source)
        self.check_rejected('unsafe_bundle_link')
        self.mutate = lambda app: (app / 'escape').symlink_to('../outside')
        self.check_rejected('unsafe_bundle_link')
        self.mutate = lambda app: (app.parent / 'alias').symlink_to(self.source)
        self.check_rejected('unexpected_volume_link')

    def test_cli_invalidates_stale_success_and_redacts_errors(self):
        previous = Path.cwd()
        os.chdir(self.root)
        self.addCleanup(os.chdir, previous)
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(gate.main([]), 0)
        self.assertTrue(json.loads(gate.REPORT.read_bytes())['passed'])
        self.mode = 'codesign_error'
        with contextlib.redirect_stderr(io.StringIO()) as errors:
            self.assertEqual(gate.main([]), 1)
        self.assertNotIn('private-path', errors.getvalue())
        self.assertEqual(json.loads(gate.REPORT.read_bytes()), {
            'passed': False, 'error': 'signature_inspection_failed', 'cleanup_error': None})

    def test_detach_failure_preserves_original_rejection(self):
        previous = Path.cwd()
        os.chdir(self.root)
        self.addCleanup(os.chdir, previous)
        self.mode = 'detach_failed'
        self.mutate = lambda app: (app / self.fallback).write_bytes(b'changed')
        with contextlib.redirect_stderr(io.StringIO()) as errors:
            self.assertEqual(gate.main([]), 1)
        self.assertEqual(self.events.count('detach'), 1)
        self.assertLess(errors.getvalue().index('packaged_app_changed'),
                        errors.getvalue().index('dmg_detach_failed'))
        self.assertEqual(json.loads(gate.REPORT.read_bytes()), {
            'passed': False, 'error': 'packaged_app_changed', 'cleanup_error': 'dmg_detach_failed'})


if __name__ == '__main__':
    unittest.main()
