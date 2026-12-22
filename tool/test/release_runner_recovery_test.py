"""Use recorded GitHub response shapes without tokens, network or actual sleeps."""
from datetime import datetime, timezone
import unittest
from unittest.mock import patch

from tool.release_runner_recovery import APIError, manual, recover


MISSED = 'The job was not acquired by Runner of type hosted even after multiple attempts'
CAPACITY = 'Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.'


def job(number, name, result='success'):
    return dict(id=number, name=name, status='completed', conclusion=result,
                run_attempt=1, runner_id=0 if result == 'cancelled' else 42,
                steps=[] if result == 'cancelled' else [{'name': 'checkout'}],
                check_run_url=f'https://api.github.com/repos/example/client/check-runs/{number+100}')


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.run = dict(id=99, run_attempt=1, head_branch='main', head_sha='a'*40,
                        head_repository={'full_name': 'example/client'},
                        path='.github/workflows/release-package.yml', event='workflow_dispatch',
                        conclusion='cancelled', status='completed', updated_at=datetime.now(timezone.utc).isoformat())
        self.event = dict(workflow_run=self.run, repository=dict(default_branch='main', full_name='example/client'))
        self.jobs = [job(1, 'Resolve targets and build number'), job(2, 'draft'),
                     job(3, 'android (brand_a, build 62)'),
                     job(4, 'macos-arm64 (brand_a, build 62)', 'cancelled'),
                     job(5, 'Bump versionCode (next release)', 'cancelled')]
        self.notes = {104: [MISSED, CAPACITY]}
        self.elapsed = 0
        self.posts = []
        self.errors = []

    def api(self, method, path):
        if method == 'POST':
            self.posts.append((self.elapsed, path))
            if self.errors:
                raise self.errors.pop(0)
        elif path == 'actions/runs/99':
            return self.run.copy()
        elif path == 'actions/runs/99/jobs?filter=latest&per_page=100':
            return dict(total_count=len(self.jobs), jobs=self.jobs)
        elif path.startswith('check-runs/'):
            return [{'message': m} for m in self.notes[int(path.split('/')[1])]]
        else:
            self.fail(path)

    def simulate(self, api=None):
        def wait(seconds):
            self.elapsed += seconds
        return recover(self.event, api or self.api, lambda: self.elapsed, wait)

    def test_single_and_multiple_runners_preserve_successful_jobs(self):
        self.simulate()
        self.assertEqual(self.posts, [(0, 'actions/jobs/4/rerun')])
        self.jobs.append(job(6, 'macos-amd64 (brand_a, build 62)', 'cancelled'))
        self.notes[106] = [MISSED]
        self.simulate()
        self.assertEqual(self.posts[1:], [(0, 'actions/runs/99/rerun-failed-jobs')])

    def test_user_cancellation_capacity_warning_and_mixed_failures_are_not_retried(self):
        for messages in ([], [CAPACITY], [CAPACITY, 'The run was canceled by @user.'],
                         [MISSED, 'The run was canceled by @user.'], [MISSED, 'other failure']):
            self.notes[104] = messages
            self.simulate()
        self.notes[104] = [MISSED]
        for changes in (dict(runner_id=42), dict(steps=[{'name':'checkout'}]), dict(status='queued'),
                        dict(name='draft'), dict(run_attempt=2)):
            original = self.jobs[3]
            self.jobs[3] = dict(original, **changes)
            self.simulate()
            self.jobs[3] = original
        self.jobs[2]['conclusion'] = 'failure'
        self.simulate()
        self.assertFalse(self.posts)

    def test_scope_and_twenty_rerun_limit(self):
        for changes in (dict(path='other'), dict(event='pull_request'), dict(head_branch='other'),
                        dict(head_repository={'full_name':'another/repo'}), dict(status='in_progress'),
                        dict(conclusion='success'), dict(updated_at='2025-01-01T00:00:00Z'), dict(run_attempt=21)):
            self.event['workflow_run'] = dict(self.run, **changes)
            self.simulate(lambda *_: self.fail('unexpected API call'))
        self.event['workflow_run'] = self.run
        self.run['run_attempt'] = self.jobs[3]['run_attempt'] = 20
        self.simulate()
        self.assertEqual(len(self.posts), 1)

    def test_manual_mixed_recovery_requires_exact_unassigned_job_and_approval(self):
        self.jobs[2]['conclusion'] = 'failure'
        event = dict(self.event, ref='refs/heads/main',
                     inputs=dict(run_id='99', attempt='1', source_sha='a'*40, job_id='4'))
        self.assertIn('Preview', manual(event, self.api))
        event['inputs']['apply'] = 'true'
        for change in (dict(job_id='3'), dict(job_id='1'), dict(job_id='40'), dict(attempt='2'),
                       dict(source_sha='b'*40), dict(job_id='4/../3')):
            with self.assertRaises(ValueError):
                manual(dict(event, inputs={**event['inputs'], **change}), self.api)
        with self.assertRaises(ValueError):
            manual(dict(event, ref='refs/heads/other'), self.api)
        self.run['run_attempt'] = 2
        with self.assertRaises(ValueError):
            manual(dict(event, inputs={**event['inputs'], 'attempt':'2'}), self.api)
        self.run['run_attempt'] = 1
        self.assertFalse(self.posts)
        manual(event, self.api)
        self.assertEqual(self.posts, [(0, 'actions/jobs/4/rerun')])

    def test_changed_run_and_lost_response_do_not_double_submit(self):
        for threshold in (2, 3):
            reads = 0
            def api(method, path):
                nonlocal reads
                if path == 'actions/runs/99':
                    reads += 1
                    if reads >= threshold:
                        return dict(self.run, status='queued', run_attempt=2)
                return self.api(method, path)
            self.errors = [TimeoutError()]
            self.simulate(api)
            self.assertEqual(len(self.posts), threshold - 2)

    def test_manual_batch_only_replays_approved_unassigned_jobs_in_order(self):
        self.jobs[2]['conclusion'] = 'failure'
        self.jobs.append(job(6, 'macos-amd64 (brand_a, build 62)', 'cancelled'))
        self.notes[106] = [MISSED]
        event = dict(self.event, ref='refs/heads/main',
                     inputs=dict(run_id='99', attempt='1', source_sha='a'*40, job_id='4,6'))
        self.assertIn('Preview', manual(event, self.api))
        event['inputs']['apply'] = 'true'
        for ids in ['4,4', '4,3', '4,8', '4,', '4,6,0', '4,1']:
            with self.assertRaises(ValueError):
                manual(dict(event, inputs={**event['inputs'], 'job_id': ids}), self.api)
        self.assertFalse(self.posts)
        original = [dict(j) for j in self.jobs]
        def replay(method, path):
            if path.endswith('/jobs?filter=all&per_page=100'):
                history = original + [j for j in self.jobs if j['run_attempt'] > 1]
                return dict(total_count=len(history), jobs=history)
            result = self.api(method, path)
            if method == 'POST':
                self.run['run_attempt'] += 1
                self.jobs[3] = dict(self.jobs[3], id=44, run_attempt=2, conclusion='success')
            return result
        manual(event, replay)
        self.assertEqual(self.posts, [(0, 'actions/jobs/4/rerun'), (0, 'actions/jobs/6/rerun')])

    def test_copied_jobs_require_unchanged_execution_and_current_missed_annotation(self):
        for case in ('copy', 'rerun', 'different_steps', 'missing_note', 'duplicate'):
            with self.subTest(case=case):
                self.setUp()
                self.jobs[2]['conclusion'] = 'failure'
                self.jobs.append(job(6, 'macos-amd64 (brand_a, build 62)', 'cancelled'))
                self.notes[106] = [MISSED]
                self.notes[206] = [] if case == 'missing_note' else [MISSED]
                for j in self.jobs:
                    j.update(run_id=99, head_sha='a'*40, labels=['hosted'], runner_name='',
                             started_at='2026-12-22T18:31:29Z', completed_at='2026-12-22T18:34:29Z')
                copies = [dict(j, id=j['id']+100, run_attempt=2,
                               check_run_url=f"https://example/check-runs/{j['id']+200}",
                               created_at='2026-12-22T18:49:01Z') for j in self.jobs]
                copies[3].update(conclusion='success', runner_id=51, steps=[{'name':'checkout'}],
                                 started_at='2026-12-22T18:49:10Z', completed_at='2026-12-22T18:50:01Z')
                if case == 'rerun':
                    copies[2]['completed_at'] = '2026-12-22T18:50:01Z'
                if case == 'different_steps':
                    copies[2]['steps'] = [{'name':'changed'}]
                if case == 'duplicate':
                    copies.append(dict(copies[-1], id=999))
                def replay(method, path):
                    if path.endswith('/jobs?filter=all&per_page=100'):
                        history = self.jobs + copies
                        return dict(total_count=len(history), jobs=history)
                    result = self.api(method, path)
                    if method == 'POST':
                        self.run['run_attempt'] += 1
                    return result
                event = dict(self.event, ref='refs/heads/main', inputs=dict(
                    run_id='99', attempt='1', source_sha='a'*40, job_id='4,6', apply='true'))
                if case == 'copy':
                    manual(event, replay)
                    self.assertEqual(self.posts, [(0, 'actions/jobs/4/rerun'), (0, 'actions/jobs/106/rerun')])
                else:
                    with self.assertRaises(ValueError):
                        manual(event, replay)
                    self.assertEqual(self.posts, [(0, 'actions/jobs/4/rerun')])

    def test_batch_never_continues_after_unrelated_attempt(self):
        self.jobs.append(job(6, 'macos-amd64 (brand_a, build 62)', 'cancelled'))
        self.notes[106] = [MISSED]
        event = dict(self.event, ref='refs/heads/main', inputs=dict(
            run_id='99', attempt='1', source_sha='a'*40, job_id='4,6', apply='true'))
        def changed(method, path):
            result = self.api(method, path)
            if method == 'POST':
                self.run['run_attempt'] = 3
            return result
        with self.assertRaises(ValueError):
            manual(event, changed)
        self.assertEqual(self.posts, [(0, 'actions/jobs/4/rerun')])

    def test_retry_window_and_rate_limit_precedence(self):
        self.errors = [APIError(503, {}, '')] * 21
        with self.assertRaises(RuntimeError):
            self.simulate()
        self.assertEqual([at for at, _ in self.posts], list(range(0, 601, 30)))
        self.posts.clear()
        self.elapsed = 0
        self.errors = [APIError(429, {}, ''), APIError(403, {}, 'secondary rate limit'),
                       APIError(429, {'retry-after': '90'}, '')]
        self.simulate()
        self.assertEqual([at for at, _ in self.posts], [0, 60, 180, 270])
        with patch('tool.release_runner_recovery.time.time', return_value=100):
            self.assertEqual(APIError(403, {'x-ratelimit-remaining':'0',
                                          'x-ratelimit-reset':'200'}, '').retry_delay(60), 101)

    def test_permission_denied_and_excessive_server_delay_stop(self):
        self.errors = [APIError(403, {}, 'permission denied')]
        with self.assertRaises(APIError):
            self.simulate()
        self.errors = [APIError(429, {'retry-after':'901'}, '')]
        with self.assertRaises(RuntimeError):
            self.simulate()
        self.assertEqual(self.elapsed, 0)
