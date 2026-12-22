"""Secret-free previews, multi-platform proofs, negative controls and CI contracts."""
import contextlib
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'tool'))
import brand_coverage as coverage
import check_native_tests as native
import release_host
import release_plan as plan
import release_proof as proof
import release_review as review
from release_pipeline import require_native_builds
from tool.test.android_installer_fixture import minimal_aot
from tool.test import release_host_test


class ReviewTests(unittest.TestCase):
    def setUp(self):
        area = tempfile.TemporaryDirectory()
        self.addCleanup(area.cleanup)
        self.root = Path(area.name).resolve()

    def test_native_switches_fail_closed(self):
        path = self.root/'pubspec.yaml'
        original = (ROOT/'pubspec.yaml').read_text(encoding='utf-8')
        path.write_bytes(original.replace('\n', '\r\n').encode())
        require_native_builds(self.root)
        for source in [original.replace('build_assets: true', 'build_assets: false', 1),
                       original.replace('rust_api:\n      build_assets: true', 'rust_api:\n      build_assets: false'),
                       original.replace('hooks:', 'disabled:'), original + '\nhooks: {}\n',
                       original.replace('build_assets: true', 'build_assets: "true"')]:
            path.write_text(source, encoding='utf-8')
            with self.assertRaises(ValueError):
                require_native_builds(self.root)

    def test_both_brands_plan_seven_targets_without_writes(self):
        for flavor in plan.PREFIX:
            with mock.patch.object(plan, 'GitHub', side_effect=AssertionError), \
                    mock.patch.object(plan, 'read_ledger', side_effect=AssertionError), \
                    mock.patch.object(plan.subprocess, 'check_output', return_value=b'a'*40):
                result = plan.plan(flavor, '1.0.2', list(plan.HOSTS), upload=True)
            self.assertFalse(result['reservation'])
            self.assertGreater(result['candidate'], plan.LAST_USED[flavor])
            self.assertEqual(len(result['jobs']), 7)
            routes = result['appversion']
            self.assertEqual(len(routes), 11)
            self.assertEqual(len({r['digest_field'] for r in routes.values()}), 11)
            self.assertEqual(sum(r['format'] == 'default' for r in routes.values()), 8)
            self.assertFalse(any(n.endswith('arm64.rpm') for n in routes))
            self.assertEqual(set(routes), {name for j in result['jobs'] for name in j['files']})
            self.assertEqual(len(review.sizes(flavor, '1.0.2', [
                dict(file=n, size=json.loads((ROOT/'tool/release_sizes.json').read_bytes())[flavor]['bytes']
                     [n.split('-1.0.2-')[1]]) for n in routes])['packages']), 11)
        with self.assertRaises(ValueError):
            plan.distribution('brand_a', '1.0.1', ['windows-x86'])
        with self.assertRaises(ValueError):
            plan.check_context(dict(flavor='brand_a', platform='android', arch='',
                                    product_version='1.0.1', package_prefix='ds'))

    def test_source_freeze_and_preexisting_outputs(self):
        with contextlib.chdir(self.root):
            stale = Path('libclash/linux/FlClashCore')
            stale.parent.mkdir(parents=True)
            stale.write_bytes(b'old')
            with self.assertRaisesRegex(ValueError, 'Pre-existing'):
                proof.start({'platform': 'linux'})
            proof.START.parent.mkdir()
            proof.START.write_text('{"native":"before"}')
            with mock.patch.object(proof, 'snapshot', return_value={'native':'after'}), \
                    self.assertRaisesRegex(ValueError, 'changed during packaging'):
                proof.finish({})

    def test_android_actual_abi_sections_must_match_generator(self):
        with contextlib.chdir(self.root):
            c = {'platform':'android'}
            aar, = proof.products(c)
            aar.parent.mkdir(parents=True)
            files = []
            with zipfile.ZipFile(aar, 'w') as archive:
                for abi, machine in [('armeabi-v7a', 40), ('arm64-v8a', 183)]:
                    archive.writestr(f'jni/{abi}/libgojni.so', minimal_aot(machine))
                    files.append(f'brand-{abi}.apk')
                    with zipfile.ZipFile(files[-1], 'w') as apk:
                        for name in ('libapp.so', 'librust_api.so', 'libclash.so'):
                            apk.writestr(f'lib/{abi}/{name}', minimal_aot(machine))
            self.assertEqual(len(proof.native_outputs(c, files)), 7)
            with zipfile.ZipFile(aar, 'w') as archive:
                archive.writestr('jni/armeabi-v7a/libgojni.so', minimal_aot(40, text=b'old'))
            with self.assertRaisesRegex(ValueError, 'differs'):
                proof.native_outputs(c, files)

    def test_mixed_or_missing_symbol_identity_fails(self):
        c = dict(platform='linux', flavor='brand_b', product_version='1.2.3', build_number=66,
                 source_revision='f'*40)
        good = dict(c, status='uploaded_and_processed', build_number='66')
        self.assertEqual(proof.symbols(c, good), good['status'])
        for wrong in [dict(good, build_number=67), dict(good, status='failed'),
                      dict(good, flavor='brand_a'), dict(good, status='skipped', reason='explicit_diagnostic')]:
            with self.assertRaises(ValueError):
                proof.symbols(c, wrong)

    def test_windows_both_brands_helper_swap_rejected_before_handoff(self):
        with contextlib.chdir(self.root):
            for name in ('OmoFly', 'Daishu'):
                for arch in ('amd64', 'arm64'):
                    c = dict(platform='windows', arch=arch, package_app_name=name)
                    installed = Path('build/windows')/('x64' if arch == 'amd64' else arch)/'runner/Release'
                    installed.mkdir(parents=True, exist_ok=True)
                    core, helper = proof.products(c)
                    core.parent.mkdir(parents=True, exist_ok=True)
                    for path in (core, helper):
                        path.write_bytes(path.name.encode())
                        (installed/path.name).write_bytes(path.read_bytes())
                    self.assertEqual(len(proof.native_outputs(c, [])), 2)
                    (installed/helper.name).write_bytes(b'old')
                    with self.assertRaisesRegex(ValueError, 'runtime differs'):
                        proof.native_outputs(c, [])

    def test_linux_helper_can_lose_debug_sections_but_not_runtime_code(self):
        source = dict(architecture='aarch64', build_id='aabbccdd', has_executable_text=True,
                      code_sections={'.text':'first', '.rodata':'second'}, unwind_sections=['.eh_frame'],
                      has_debug_info=True)
        installed = dict(source, has_debug_info=False)
        with mock.patch('sentry_elf.inspect_elf', side_effect=[source, installed]):
            proof.compare_linux_helper('before', 'after', 'arm64')
        for change in [dict(build_id=''), dict(architecture='x86_64'), dict(unwind_sections=[]),
                       dict(code_sections={'.text':'changed', '.rodata':'second'})]:
            with mock.patch('sentry_elf.inspect_elf', side_effect=[source, dict(installed, **change)]), \
                    self.assertRaises(ValueError):
                proof.compare_linux_helper('before', 'after', 'arm64')

    def test_end_to_end_review_and_negative_controls(self):
        fixture = release_host_test.FinalInventoryTests()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        fixture.env['SDK_REF'] = 'b'*40
        for a in fixture.release['assets']:
            a['name'] = a['name'].replace('client-', 'omo-')
        from confirm_release_inventory import verify
        for path in fixture.root.glob('*/release-artifacts.json'):
            r = json.loads(path.read_text().replace('client-', 'omo-'))
            r['proof'] = dict(kind='local-unsigned-v1', target=plan.target_key(r), run=1001, attempt=1,
                              inputs=dict(client='a'*40, sdk='b'*40, sdk_ref='b'*40, core='c'*40, workflow='f'*64,
                                          native='e'*64, core_tree='0'*64, context='a'*64,
                                          pins=json.loads((ROOT/'tool/native_toolchain.json').read_bytes()),
                                          distributor=plan.PINNED_REVISION),
                              tools='1'*64, symbol_evidence='2'*64, symbols='uploaded_and_processed',
                              outputs={'core':dict(size=24, sha256='d'*64)})
            path.write_text(json.dumps(r))
        reports = []
        draft = verify(fixture.release, fixture.env, fixture.root, reports=reports)
        report = review.review(draft, reports, fixture.env)
        with mock.patch('builtins.print') as warn:
            review.sizes(draft.brand, '1.0.0', report['files'])
        self.assertEqual(warn.call_count, 11)
        self.assertIn('11/11', review.markdown(report))
        self.assertFalse(report['public_release'])
        with self.assertRaises(ValueError):
            review.review(draft, reports[1:], fixture.env)
        for item in reports:
            self.assertIn('proof', item[1])
        for changes in [dict(run=111), dict(attempt=2), dict(outputs={}), dict(symbols='failed')]:
            with mock.patch.dict(reports[0][1]['proof'], changes), self.assertRaises(ValueError):
                review.review(draft, reports, fixture.env)
        with mock.patch.dict(reports[0][1], product_version='0.0.1'), self.assertRaises(ValueError):
            review.review(draft, reports, fixture.env)
        fixture.env['SDK_REF'] = 'refs/tags/v1.0.0'
        for _, receipt in reports:
            receipt['proof']['inputs']['sdk_ref'] = fixture.env['SDK_REF']
        with mock.patch('builtins.print'):
            self.assertEqual(review.review(draft, reports, fixture.env)['sdk'], 'b'*40)
        reports[0][1]['proof']['inputs']['sdk'] = 'a'*40
        with self.assertRaisesRegex(ValueError, 'Mixed'):
            review.review(draft, reports, fixture.env)

    def test_timings_never_expose_step_labels(self):
        start, end = '2026-12-22T11:00:00Z', '2026-12-22T11:01:14Z'
        row, = release_host.timings([dict(id=12, runner_id=5, name='android (brand_a, build 64)',
            created_at=start, started_at=end, steps=[
                dict(name='Package (flutter_distributor)', started_at=start, completed_at=end),
                dict(name='private=fixture', started_at=start, completed_at=end)])])
        self.assertEqual(row['queue_seconds'], 74)
        self.assertEqual(row['phases']['package'], 74)
        self.assertNotIn('private', json.dumps(row))
        self.assertIsNone(row['total_seconds'])

    def test_guest_and_local_files_match_only_one_brand(self):
        routes = plan.distribution('brand_b', '1.2.3', ['linux-arm64'])
        data = b'package'
        digest = hashlib.sha256(data).hexdigest()
        files = [dict(file=name, size=len(data), sha256=digest, **route) for name, route in routes.items()]
        report = dict(flavor='brand_b', product_version='1.2.3', build_number=71,
                      targets={'linux-arm64': {}}, files=files)
        guest = {}
        for row in files:
            (self.root/row['file']).write_bytes(data)
            guest[row['digest_field']] = dict(status='success', data=dict(
                version_code=71, version_name='1.2.3', sha256=digest,
                downloads=[dict(url='https://example.invalid/'+row['file'], region='cn')]))
        review.audit_files(report, self.root, guest)
        with mock.patch.dict(guest['linux_arm64_sha256']['data'], version_code=70), self.assertRaises(ValueError):
            review.audit_files(report, self.root, guest)
        guest['linux_arm64_sha256']['data']['downloads'][0]['url'] = 'https://example.invalid/omo-1.2.3-linux-arm64.AppImage'
        with self.assertRaises(ValueError):
            review.audit_files(report, self.root, guest)
        (self.root/files[0]['file']).write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'digest'):
            review.audit_files(report, self.root)

    def test_coverage_counts_unique_lines_and_ignores_generated(self):
        result = coverage.collect(['SF:lib/xboard/services/xb_update_service.dart', 'DA:1,0',
                                   'DA:1,1', 'DA:2,0', 'SF:lib/xboard/unused.g.dart', 'DA:1,1'])
        self.assertEqual(result['all'], dict(lines=2, covered=1, percent=50))
        self.assertIn('update', coverage.evaluate(result, dict.fromkeys(result, 51)))
        self.assertNotIn('update', coverage.evaluate(result, dict.fromkeys(result, 50)))
        self.assertIn('account', coverage.evaluate(result, dict.fromkeys(result, 0)))
        with self.assertRaises(ValueError):
            coverage.evaluate(result, {'all': 50})

    def test_workflow_names_and_release_completion_triggers(self):
        workflows = ROOT/'.github/workflows'
        names = {
            'release-package': '多平台正式构建',
            'release-runner-recovery': '构建任务自动恢复',
            'release-draft-retention': '构建草稿自动维护',
            'sentry-maintenance': 'Sentry 日志维护',
            'xboard-ci': '客户端质量检查',
        }
        for file, name in names.items():
            with self.subTest(file=file):
                lines = (workflows/f'{file}.yml').read_text(encoding='utf-8').splitlines()
                self.assertEqual([s for s in lines if s.startswith('name:')], ['name: ' + name])
                if file in ('release-runner-recovery', 'release-draft-retention'):
                    start = lines.index('  workflow_run:')
                    self.assertEqual(lines[start+1:start+3], [
                        '    workflows: ' + json.dumps([names['release-package']], ensure_ascii=False),
                        '    types: [completed]'])

    def test_proof_and_review_are_required_before_writes(self):
        source = (ROOT/'.github/workflows/release-package.yml').read_text(encoding='utf-8')
        chain = ['tool/release_plan.py', 'tool/release_build_number.py reserve',
                 'tool/release_proof.py start', 'tool/release_pipeline.py package',
                 'tool/release_pipeline.py verify', 'tool/release_proof.py finish',
                 'tool/release_pipeline.py upload', 'tool/confirm_release_inventory.py',
                 'path: build/release-review.json', 'Increment build_number for flavor']
        positions = [source.index(step) for step in chain]
        self.assertEqual(positions, sorted(positions))
        self.assertNotIn('actions/attest', source)
        for upload in source.split('uses: actions/upload-artifact@')[1:]:
            self.assertNotIn('dist/', upload.split('\n\n')[0])

    def test_native_empty_or_failed_suites_cannot_pass(self):
        path = self.root/'log'
        for kind, good, empty in [('rust', 'test result: ok. 1 passed; 0 failed;', 'test result: ok. 0 passed; 0 failed;'),
                                  ('go', '{"Action":"pass","Test":"TestCore"}', '{"Action":"pass"}')]:
            path.write_text(good)
            self.assertEqual(native.count(kind, path), 1)
            path.write_text(empty)
            with self.assertRaises(ValueError):
                native.check(kind, path)
        xml = self.root/'TEST-example.xml'
        xml.write_text('<testsuite><testcase/><testcase><skipped/></testcase></testsuite>')
        self.assertEqual(native.count('jvm', self.root), 1)
        xml.write_text('<testsuite><testcase><failure/></testcase></testsuite>')
        with self.assertRaises(ValueError):
            native.check('jvm', self.root)


if __name__ == '__main__':
    unittest.main()
