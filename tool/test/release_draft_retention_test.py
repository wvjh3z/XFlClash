"""Offline GitHub draft retention scenarios; no API writes."""
import copy
import io
from contextlib import redirect_stdout
from datetime import datetime, timezone
import unittest
from unittest import mock

from tool.release_draft_retention import WORKFLOW, WARN_BYTES, MissingRun, identify, outcome, prune, read_api


PACKAGES = (
    'android-arm64-v8a.apk', 'android-armeabi-v7a.apk',
    'windows-amd64-setup.exe', 'windows-arm64-setup.exe',
    'macos-amd64.dmg', 'macos-arm64.dmg',
    'linux-amd64.deb', 'linux-amd64.AppImage', 'linux-amd64.rpm',
    'linux-arm64.deb', 'linux-arm64.AppImage',
)


class DraftRetentionTests(unittest.TestCase):
    def test_expired_run_does_not_remove_its_draft_or_block_other_checks(self):
        self.add(60, run=81)
        empty = self.add(61, run=82, result='failure', packages=())
        self.add(62, result='failure', packages=())
        def get(path):
            if path == 'actions/runs/81':
                raise MissingRun
            return self.api[path]
        prune(get, self.deleted.append)
        self.assertEqual(self.deleted, [empty])
        with mock.patch('subprocess.run') as call:
            call.return_value = mock.Mock(returncode=1, stdout=b'{"status":"404"}', stderr=b'')
            with self.assertRaises(MissingRun):
                read_api('fixture/repo', 'actions/runs/81')
            with self.assertRaises(RuntimeError):
                read_api('fixture/repo', 'releases/81')
            call.return_value = mock.Mock(returncode=1, stdout=b'{"status":"403"}', stderr=b'')
            with self.assertRaises(RuntimeError):
                read_api('fixture/repo', 'actions/runs/81')

    def setUp(self):
        self.api = {'releases?per_page=100&page=1': []}
        self.deleted = []

    def add(self, number, brand='brand_a', result='success', *, run=None, attempt=1,
            packages=PACKAGES):
        page = self.api['releases?per_page=100&page=1']
        rid = len(page) + 1
        run = run or (1000 + rid)
        path = f'actions/runs/{run}'
        sha = 'a' * 40
        self.api[path] = dict(id=run, path=WORKFLOW, head_sha=sha, event='workflow_dispatch',
                              status='completed', conclusion=result, run_attempt=attempt,
                              updated_at='2025-01-01T00:00:00Z')
        bot = {'login': 'github-actions[bot]'}
        release = dict(id=rid, draft=True, author=bot, target_commitish=sha,
                       name=f'{brand} (build {number}) · run {run}',
                       tag_name=f'pkg-{brand}-b{number}-r{run}-a{attempt}',
                       body=f'构建草稿，仅协作者可见。flavor={brand} build={number} source={sha}。以对应 Actions 运行结果为准。',
                       assets=[dict(id=rid * 100 + i, name=f'client-1.0.0-{suffix}', size=100,
                                    state='uploaded', uploader=bot.copy(), digest=f'sha256:{i:064x}')
                               for i, suffix in enumerate(packages)])
        page.append(release)
        endpoint = f'releases/{rid}'
        self.api[endpoint] = release
        return endpoint

    def key(self, path):
        draft = identify(self.api[path])
        return draft.fingerprint(outcome(draft, self.api.__getitem__), 'fixture/repo')

    def approve(self, old, new):
        return dict(retire=self.key(old), accepted=self.key(new), repo='fixture/repo')

    def test_recent_empty_failed_draft_survives_concurrent_prune_then_expires(self):
        release = self.add(7, run=101, result='cancelled', packages=())
        self.add(8)
        run = self.api['actions/runs/101']
        run['updated_at'] = datetime.now(timezone.utc).isoformat()
        prune(self.api.__getitem__, self.deleted.append)
        self.assertFalse(self.deleted)
        with mock.patch('tool.release_draft_retention.completion_age', return_value=1799):
            prune(self.api.__getitem__, self.deleted.append)
            self.assertFalse(self.deleted)
        run['updated_at'] = '2025-01-01T00:00:00Z'
        prune(self.api.__getitem__, self.deleted.append)
        self.assertEqual(self.deleted, [release])

    def test_numeric_latest_per_brand_across_pages_even_if_failed_or_empty(self):
        old = self.add(9)
        retained = [self.add(n) for n in (100, 10, 10, 12)]
        other = self.add(1, 'brand_b')
        self.add(2, 'brand_b', result='failure', packages=PACKAGES[:9])
        failed = self.add(101, result='failure')
        cancelled = self.add(100, result='cancelled')
        self.add(102, result='cancelled', run=2048, packages=())
        self.api['actions/runs/2048']['updated_at'] = datetime.now(timezone.utc).isoformat()
        page = self.api['releases?per_page=100&page=1']
        self.api['releases?per_page=100&page=2'] = page[1:]
        page[1:] = [{'draft': False}] * 99
        prune(self.api.__getitem__, self.deleted.append)
        self.assertCountEqual(self.deleted, [old, *retained, other, failed, cancelled])

    def test_all_older_outcomes_expire_and_capacity_does_not_evict_latest(self):
        for result in ('cancelled', 'failure', 'timed_out', 'startup_failure', 'success'):
            self.add(1, result=result, packages=PACKAGES[:1])
        for n in range(2, 6):
            self.add(n)
        huge = self.add(5, 'brand_b')
        self.api[huge]['assets'][0]['size'] = WARN_BYTES + 1
        out = io.StringIO()
        with redirect_stdout(out):
            prune(self.api.__getitem__, self.deleted.append)
        self.assertEqual(self.deleted, [f'releases/{i}' for i in range(1, 9)])
        for brand in ('brand_a', 'brand_b'):
            self.assertIn(f'::warning::{brand}', out.getvalue())

    def test_automatic_cleanup_rechecks_both_inventories_and_latest_run(self):
        old = self.add(1)
        new = self.add(2, run=102)
        for path in (old, new):
            release = self.api[path]
            for change in (dict(draft=False), dict(assets=release['assets'][:-1])):
                self.api[path] = dict(release, **change)
                prune(self.api.__getitem__, self.deleted.append)
            self.api[path] = release
        self.api['actions/runs/102']['status'] = 'queued'
        prune(self.api.__getitem__, self.deleted.append)
        self.assertFalse(self.deleted)

    def test_manual_single_retirement_requires_exact_accepted_newer_success(self):
        old = self.add(5, result='failure', packages=PACKAGES[:10])
        self.add(4, result='cancelled', packages=PACKAGES[:1])
        self.add(1, packages=())
        new = self.add(9)
        approval = self.approve(old, new)
        for invalid in [dict(accepted=self.key(new)), dict(retire=self.key(old)),
                        dict(approval, repo='other/repo'),
                        self.approve(old, self.add(8, 'brand_b')),
                        self.approve(old, self.add(8, result='failure')),
                        self.approve(old, self.add(4)),
                        self.approve(old, self.add(5, result='cancelled'))]:
            with self.assertRaises(ValueError):
                prune(self.api.__getitem__, self.deleted.append, **invalid)
        before = copy.deepcopy(self.api)
        prune(self.api.__getitem__, **approval)
        self.assertEqual(self.api, before)
        prune(self.api.__getitem__, self.deleted.append, **approval)
        self.assertEqual(self.deleted, [old])

    def test_each_of_eleven_slots_is_required_even_on_success(self):
        old = self.add(1, result='failure', packages=PACKAGES[:1])
        for index, suffix in enumerate(PACKAGES):
            with self.subTest(missing=suffix):
                new = self.add(2, packages=PACKAGES[:index] + PACKAGES[index+1:])
                with self.assertRaises(ValueError):
                    prune(self.api.__getitem__, self.deleted.append, **self.approve(old, new))
        self.assertEqual(self.deleted, [])

    def test_newest_partial_success_replaces_complete_build(self):
        old = self.add(1)
        for n in (2, 3, 4):
            self.add(n, packages=PACKAGES[:1])
        prune(self.api.__getitem__, self.deleted.append)
        self.assertEqual(self.deleted, [old, 'releases/2', 'releases/3'])

    def test_equal_build_and_changed_run_cannot_authorize_retirement(self):
        old = self.add(5, run=101, result='cancelled', packages=PACKAGES[:1])
        new = self.add(5, run=102)
        with self.assertRaises(ValueError):
            prune(self.api.__getitem__, self.deleted.append, **self.approve(old, new))
        target = self.add(4, result='failure', run=103)
        approval = self.approve(target, new)
        for path in ('actions/runs/102', 'actions/runs/103'):
            reads = []
            def get(endpoint):
                result = self.api[endpoint].copy()
                if endpoint == path:
                    reads.append(endpoint)
                    if len(reads) == 2:
                        result['status'] = 'queued'
                return result
            with self.assertRaises(ValueError):
                prune(get, self.deleted.append, **approval)
            self.assertEqual(len(reads), 2)
        self.assertFalse(self.deleted)

    def test_manual_approval_uses_preview_fingerprints_and_limits_deletion_to_one(self):
        old = self.add(1, result='failure')
        new = self.add(2)
        out = io.StringIO()
        with redirect_stdout(out):
            prune(self.api.__getitem__, repo='fixture/repo')
        self.assertIn(self.key(old), out.getvalue())
        self.assertIn(self.key(new), out.getvalue())
        self.assertIn('Would delete', out.getvalue())
        self.assertFalse(self.deleted)
        retained = [self.add(n) for n in (3, 4, 5)]
        self.api[retained[0]] = dict(self.api[retained[0]], draft=False)
        with self.assertRaises(ValueError):
            prune(self.api.__getitem__, self.deleted.append, **self.approve(old, new))
        self.assertFalse(self.deleted)

    def test_changed_approval_or_concurrent_mutation_prevents_retirement(self):
        old = self.add(1, result='failure', packages=PACKAGES[:1])
        new = self.add(2)
        approval = self.approve(old, new)
        for path in (old, new):
            release = self.api[path]
            asset = release['assets'][0]
            for change in (dict(id=99), dict(digest='sha256:' + 'f'*64), dict(size=1),
                           dict(name='other-1.0.0-linux-arm64.deb'), dict(state='starter'),
                           dict(uploader={'login': 'manual'}), dict(digest=None),
                           dict(id=True), dict(size=True)):
                self.api[path] = dict(release, assets=[dict(asset, **change), *release['assets'][1:]])
                with self.subTest(path=path, change=change), self.assertRaises(ValueError):
                    prune(self.api.__getitem__, self.deleted.append, **approval)
            self.api[path] = release
            previous = asset['digest']
            asset['digest'] = 'sha256:' + 'e'*64
            with self.assertRaises(ValueError):
                prune(self.api.__getitem__, self.deleted.append, **approval)
            asset['digest'] = previous
            for change in (dict(draft=False), dict(name='manual'),
                           dict(assets=[asset, *release['assets']]),
                           dict(assets=[dict(asset, name='client-1.0.0-linux-arm64.rpm')])):
                self.assertIsNone(identify(dict(release, **change)))
        self.assertFalse(self.deleted)

    def test_foreign_published_active_and_changed_drafts_are_protected(self):
        for change in (dict(draft=False), dict(name='manual'), dict(body='edited'),
                       dict(author={'login': 'human'}), dict(target_commitish='f' * 40)):
            self.api[self.add(5, result='failure', packages=())].update(change)
        self.api[self.add(6, result='failure')]['assets'][0]['uploader'] = {'login': 'human'}
        for status in ('in_progress', 'queued'):
            self.add(7, result='failure', run=100, packages=())
            self.api['actions/runs/100']['status'] = status
            prune(self.api.__getitem__, self.deleted.append)
        self.add(8, result='failure', run=200, packages=())
        self.api['actions/runs/200']['path'] = 'another.yml'
        self.add(10)
        for change in (dict(draft=False), dict(assets=[{'id': 42}]), dict(id=999)):
            path = self.add(9, result='failure', packages=())
            self.api[path] = dict(self.api[path], **change)
        prune(self.api.__getitem__, self.deleted.append)
        self.assertFalse(self.deleted)

    def test_full_rerun_and_failed_jobs_rerun_have_different_draft_owners(self):
        first = self.add(8, run=99, result='failure', packages=())
        self.add(8, run=99, attempt=2)
        path = 'actions/runs/99'
        self.api[path]['run_attempt'] = 3
        self.api[path + '/attempts/1'] = dict(self.api[path], run_attempt=1, conclusion='failure')
        jobs = [dict(name='draft', run_attempt=n, conclusion='success', runner_id=n,
                     started_at='start', completed_at='end') for n in (1, 2)]
        self.api[path + '/jobs?filter=all&per_page=20'] = dict(total_count=2, jobs=jobs)
        prune(self.api.__getitem__, self.deleted.append)
        self.assertEqual(self.deleted, [first])

    def test_copied_draft_jobs_in_failed_job_reruns_belong_to_original_draft(self):
        release = self.add(68, run=99)
        self.api['actions/runs/99']['run_attempt'] = 4
        jobs = [dict(id=n, name='draft', run_attempt=n, conclusion='success', runner_id=9,
                     started_at='start', completed_at='end') for n in (4, 2, 1, 3)]
        self.api['actions/runs/99/jobs?filter=all&per_page=20'] = dict(total_count=4, jobs=jobs)
        draft = identify(self.api[release])
        self.assertEqual(outcome(draft, self.api.__getitem__), (4, 'success'))
        del jobs[0]['runner_id']
        self.assertIsNone(outcome(draft, self.api.__getitem__))

    def test_long_partial_rerun_history_reuses_original_draft(self):
        release = self.add(9, run=99, result='failure', packages=())
        self.add(10)
        self.api['actions/runs/99']['run_attempt'] = 21
        path = 'actions/runs/99/jobs?filter=all&per_page=20'
        for page in range(1, 6):
            key = path if page == 1 else f'{path}&page={page}'
            self.api[key] = dict(total_count=101, jobs=[dict(name='package')] * 20)
        self.api[path + '&page=6'] = dict(total_count=101, jobs=[])
        prune(self.api.__getitem__, self.deleted.append)
        self.assertFalse(self.deleted)
        self.api[path + '&page=6'] = dict(total_count=101, jobs=[
            dict(name='draft', run_attempt=1, conclusion='success', runner_id=1,
                 started_at='start', completed_at='end')])
        prune(self.api.__getitem__, self.deleted.append)
        self.assertEqual(self.deleted, [release])

    def test_preview_is_read_only_and_rerun_during_cleanup_blocks_deletion(self):
        self.add(10, run=77, result='failure', packages=())
        self.add(11)
        before = copy.deepcopy(self.api)
        prune(self.api.__getitem__)
        self.assertEqual(self.api, before)
        def get(path):
            value = self.api[path].copy()
            if path == 'actions/runs/77':
                self.api[path]['status'] = 'queued'
            return value
        prune(get, self.deleted.append)
        self.assertFalse(self.deleted)
