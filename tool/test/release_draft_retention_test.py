"""Offline GitHub draft retention scenarios; no API writes."""
import copy
import unittest

from tool.release_draft_retention import WORKFLOW, prune


class DraftRetentionTests(unittest.TestCase):
    def setUp(self):
        self.api = {'releases?per_page=100&page=1': []}
        self.deleted = []

    def add(self, number, brand='brand_a', result='success', *, run=None, attempt=1):
        page = self.api['releases?per_page=100&page=1']
        rid = len(page) + 1
        run = run or (1000 + rid)
        path = f'actions/runs/{run}'
        sha = 'a' * 40
        self.api[path] = dict(id=run, path=WORKFLOW, head_sha=sha, event='workflow_dispatch',
                              status='completed', conclusion=result, run_attempt=attempt)
        bot = {'login': 'github-actions[bot]'}
        release = dict(id=rid, draft=True, author=bot, target_commitish=sha,
                       name=f'{brand} (build {number}) · run {run}',
                       tag_name=f'pkg-{brand}-b{number}-r{run}-a{attempt}',
                       body=f'构建草稿，仅协作者可见。flavor={brand} build={number} source={sha}。以对应 Actions 运行结果为准。',
                       assets=[dict(id=rid, name='client.apk', size=100, state='uploaded', uploader=bot)])
        page.append(release)
        endpoint = f'releases/{rid}'
        self.api[endpoint] = release
        return endpoint

    def test_numeric_top_three_per_brand_across_pages_only_counts_nonempty_success(self):
        old = self.add(9)
        for n in (100, 10, 10, 12):
            self.add(n)
        self.add(1, 'brand_b')
        failed = self.add(101, result='failure')
        cancelled = self.add(100, result='cancelled')
        empty = self.add(102)
        self.api[empty]['assets'] = []
        page = self.api['releases?per_page=100&page=1']
        self.api['releases?per_page=100&page=2'] = page[1:]
        page[1:] = [{'draft': False}] * 99
        prune(self.api.__getitem__, self.deleted.append)
        self.assertCountEqual(self.deleted, [old, failed, cancelled, empty])

    def test_foreign_published_active_and_changed_drafts_are_protected(self):
        for change in (dict(draft=False), dict(name='manual'), dict(body='edited'),
                       dict(author={'login': 'human'}), dict(target_commitish='f' * 40)):
            self.api[self.add(5, result='failure')].update(change)
        self.api[self.add(6, result='failure')]['assets'][0]['uploader'] = {'login': 'human'}
        for status in ('in_progress', 'queued'):
            self.add(7, result='failure', run=100)
            self.api['actions/runs/100']['status'] = status
            prune(self.api.__getitem__, self.deleted.append)
        self.add(8, result='failure', run=200)
        self.api['actions/runs/200']['path'] = 'another.yml'
        for change in (dict(draft=False), dict(assets=[]), dict(id=999)):
            path = self.add(9, result='failure')
            self.api[path] = dict(self.api[path], **change)
        prune(self.api.__getitem__, self.deleted.append)
        self.assertFalse(self.deleted)

    def test_full_rerun_and_failed_jobs_rerun_have_different_draft_owners(self):
        first = self.add(8, run=99, result='failure')
        self.add(8, run=99, attempt=2)
        path = 'actions/runs/99'
        self.api[path]['run_attempt'] = 3
        self.api[path + '/attempts/1'] = dict(self.api[path], run_attempt=1, conclusion='failure')
        jobs = [dict(name='draft', run_attempt=n, conclusion='success') for n in (1, 2)]
        self.api[path + '/jobs?filter=all&per_page=100'] = dict(total_count=2, jobs=jobs)
        prune(self.api.__getitem__, self.deleted.append)
        self.assertEqual(self.deleted, [first])

    def test_preview_is_read_only_and_rerun_during_cleanup_blocks_deletion(self):
        self.add(10, run=77, result='failure')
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
