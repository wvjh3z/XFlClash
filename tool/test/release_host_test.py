"""Offline runner, postmortem and remote inventory contracts."""
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
import zipfile
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tool'))
import confirm_release_inventory as inventory
import release_host as host
from tool.test import release_draft_retention_test as drafts


class HostTests(unittest.TestCase):
    def test_windows_bash_ignores_system_wsl_even_when_first_on_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            wsl = root/'System32/bash.exe'
            git = root/'Program Files/Git/cmd/git.exe'
            bash = git.parents[1]/'usr/bin/bash.exe'
            for path in (wsl, git, bash):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
            with mock.patch.object(host.shutil, 'which', side_effect={'git': str(git), 'bash': str(wsl)}.get):
                self.assertIsNone(host.resolve_bash(windows=True))
                bash.with_name('msys-2.0.dll').touch()
                self.assertEqual(host.resolve_bash(windows=True), str(bash))
                bash.unlink()
                self.assertIsNone(host.resolve_bash(windows=True))

    def test_isolated_msys_install_requires_a_trusted_local_signature(self):
        source = (ROOT/'.github/workflows/release-package.yml').read_text(encoding='utf-8')
        install = source.split('name: Install pinned signed Inno reader', 1)[1].split('      - ', 1)[0]
        for anchor in ('prepare-msys', 'install-inno', 'build-inno', 'verify-inno'):
            self.assertIn('      - &' + anchor, source.split('  reserve:\n', 1)[0])
            self.assertIn('      - *' + anchor, source.split('  package:\n', 1)[1])
        self.assertNotIn('pacman-key --verify', install)
        self.assertIn('LocalFileSigLevel = Required TrustedOnly', install)
        command = 'pacman --config "$work/pacman.conf" --noconfirm -U "$pkg"'
        self.assertLess(install.index('sha256sum --check'), install.index(command))
        self.assertIn('"$pkg.sig"', install)
        self.assertNotIn('TrustAll', install)
        self.assertNotIn('|| true', install)

    def linux(self, version='22.04', arch='amd64', rpm='4.17.0', free=10):
        def version_of(argv):
            return dict(status='ok', versions=[rpm if argv[0].endswith('rpm') else '1.2'])
        with mock.patch.object(host.platform, 'system', return_value='Linux'), \
                mock.patch.object(host.platform, 'freedesktop_os_release',
                                  return_value={'ID':'ubuntu', 'VERSION_ID':version}, create=True), \
                mock.patch.object(host.sys, 'version_info', (3, 12)), \
                mock.patch.object(host.shutil, 'disk_usage', return_value=mock.Mock(free=free*1024**3)), \
                mock.patch.object(host.shutil, 'which', side_effect=lambda name: name), \
                mock.patch.object(host, 'command_version', side_effect=version_of), \
                mock.patch.dict(os.environ, {'RUNNER_ARCH':arch, 'ImageOS':'unsafe/value', 'SECRET':'hidden'}):
            return host.snapshot('linux', arch, ready=True)

    def test_runner_and_rpm_must_match_matrix(self):
        good = self.linux()
        self.assertFalse(good['errors'])
        self.assertIn('/bin/bash', good['tools'])
        self.assertNotIn('hidden', json.dumps(good))
        self.assertNotIn('unsafe', json.dumps(good))
        self.assertFalse(self.linux('24.04', 'arm64')['errors'])
        self.assertIn('unexpected_linux_image', self.linux('24.04')['errors'])
        self.assertIn('unsupported_rpm', self.linux(rpm='4.20.1')['errors'])
        self.assertIn('workspace_space_below_3GiB', self.linux(free=1)['errors'])

    def test_cold_first_failure_keeps_only_the_test_name(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            report = root / 'cold.json'
            report.write_text(json.dumps({'steps': [
                {'name':'activate', 'exit_code':0}, {'name':'linux-maker','exit_code':1},
                {'name':'cleanup','exit_code':2}]}), encoding='utf-8')
            (root/'cold-linux-maker.log').write_text(
                '[pub-get output] FAIL: test_exec_failure (private fixture)\n'
                '[pub-get output] ERROR: test_other (private)\n', encoding='utf-8')
            self.assertEqual(host.cold_failure(root), {'substep':'linux-maker','exit':1,'test':'test_exec_failure'})
            report.write_text('{"steps":[{"name":"../../other","exit_code":1}]}', encoding='utf-8')
            self.assertFalse(host.cold_failure(root))

    def test_summary_separates_first_error_and_runner_nonassignment(self):
        job = dict(id=45, name='linux-amd64 (brand_b, build 64)', conclusion='failure',
                   steps=[dict(name='Check distributor cold-start entrypoint', number=54, conclusion='failure'),
                          dict(name='cleanup', number=57, conclusion='failure')])
        self.assertIn('step 54:',host.describe_job(job))
        self.assertNotIn('cleanup',host.describe_job(job))
        self.assertIn('no runner', host.describe_job(dict(job, steps=[])))
        job['steps'][0]['name']='private=https://invalid'
        self.assertNotIn('private', host.describe_job(job))

    def test_package_gates_and_evidence_order(self):
        workflow = (ROOT/'.github/workflows/release-package.yml').read_text(encoding='utf-8')
        for earlier, later in (
                ('Select supported Xcode','Setup Sentry CLI'),
                ('tool/release_host.py early','Restore flavor secrets'),
                ('Check AppImage recovery','Prepare native build inputs'),
                ('Verify Windows reader before restoring','Restore flavor secrets'),
                ('tool/android_release_dependencies.py','name: Prepare flavor'),
                ('tool/android_release_dependencies.py','tool/test/android_brand_identity_gradle_test.py'),
                ('tool/android_release_dependencies.py','tool/test/android_version_gradle_test.py'),
                ('tool/release_host.py ready','Package (flutter_distributor)'),
                ('Normalize artifact names','tool/verify_macos_dmg.py'),
                ('Normalize artifact names','Verify extracted Windows installer'),
                ('Verify extracted Windows installer','Prepare, audit and upload matching Sentry symbols'),
                ('tool/verify_macos_dmg.py','Prepare, audit and upload matching Sentry symbols'),
                ('Verify final distribution manifest','Publish to draft Release'),
                ('Confirm uploaded package inventory','Increment build_number')):
            self.assertLess(workflow.index(earlier), workflow.index(later))
        for path in ('build/release-diagnostics/', 'build/macos-dmg-evidence.json', 'build/windows-package-audit.json'):
            self.assertEqual(workflow.count('            '+path+'\n'), 2)


class FinalInventoryTests(unittest.TestCase):
    def setUp(self):
        f = drafts.DraftRetentionTests()
        f.setUp()
        self.release = f.api[f.add(64)]
        targets = [{'platform':'android'}] + [
            {'platform':p,'arch':a} for p in ('linux','windows','macos') for a in ('amd64','arm64')]
        self.env = dict(FLAVOR='brand_a', BUILD_SOURCE_SHA='a'*40, BUILD_NUMBER='64',
                        GITHUB_RUN_ID='1001', DRAFT_ID='1', TAG=self.release['tag_name'],
                        GITHUB_RUN_ATTEMPT='2', TARGETS=json.dumps(targets))
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for target in targets:
            platform, arch = target['platform'], target.get('arch','')
            folder = self.root / f'package-receipt-1-{platform}-{arch or "default"}-a1'
            folder.mkdir()
            files = [dict(file=a['name'], size=a['size'],sha256=a['digest'][7:])
                     for a in self.release['assets'] if '-'+platform+'-'+arch in a['name']]
            report = dict(passed=True,schema_version=1,platform=platform,arch=arch,flavor='brand_a',
                          build_number=64,product_version='1.0.0',source_revision='a'*40,artifacts=files)
            (folder/'release-artifacts.json').write_text(json.dumps(report),encoding='utf-8')

    def test_a_partial_run_cannot_confirm_all_and_vice_versa(self):
        self.assertEqual(len(inventory.verify(self.release,self.env,self.root).assets), 11)
        android = dict(self.env, TARGETS='[{"platform":"android"}]')
        subset = dict(self.release, assets=self.release['assets'][:2])
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        other = Path(tmp.name)
        folder = self.root/'package-receipt-1-android-default-a1'
        (other/folder.name).mkdir()
        (other/folder.name/'release-artifacts.json').write_bytes((folder/'release-artifacts.json').read_bytes())
        self.assertEqual(len(inventory.verify(subset,android,other).assets), 2)
        for release, env in [(self.release,android),(subset,self.env),
                             (self.release,dict(self.env, BUILD_NUMBER='65')),
                             (self.release,dict(self.env, BUILD_SOURCE_SHA='b'*40)),
                             (dict(self.release,draft=False),self.env),
                             (self.release,dict(self.env,TARGETS='[{"platform":"linux"}]'))]:
            with self.assertRaises(ValueError):
                inventory.verify(release, env, self.root)

    def test_receipt_identity_and_bytes_are_required_even_for_complete_drafts(self):
        for key, value in [('digest', 'sha256:'+'f'*64), ('size', 3), ('name','other-1.0.0-android-arm64-v8a.apk')]:
            with mock.patch.dict(self.release['assets'][0], {key:value}), self.assertRaises(ValueError):
                inventory.verify(self.release,self.env,self.root)
        for item in self.release['assets']:
            item['name'] = item['name'].replace('client-1.0.0','other-2.0.0')
        with self.assertRaisesRegex(ValueError,'differs'):
            inventory.verify(self.release,self.env,self.root)

    def test_receipt_download_ignores_other_drafts_and_rejects_foreign_paths(self):
        folder = 'package-receipt-1-android-default-a1'
        listing = json.dumps({'artifacts':[dict(name='package-receipt-2-other'),
            dict(name=folder, id=22, expired=False, size_in_bytes=320)]})
        for name in ('release-artifacts.json', '../manifest.json'):
            data = io.BytesIO()
            with zipfile.ZipFile(data,'w') as archive:
                archive.writestr(name,b'{}')
            with tempfile.TemporaryDirectory() as tmp, mock.patch.object(
                    inventory.subprocess,'check_output',side_effect=[listing,data.getvalue()]) as get:
                if name.startswith('..'):
                    with self.assertRaises(ValueError):
                        inventory.download_receipts(self.env,Path(tmp))
                    self.assertFalse(list(Path(tmp).iterdir()))
                else:
                    inventory.download_receipts(self.env,Path(tmp))
                    self.assertEqual((Path(tmp)/folder/name).read_bytes(),b'{}')
                self.assertEqual(get.call_count,2)
