"""Recover a completed package run only when hosted runners never took its jobs."""
import http.client
import json
import os
from pathlib import Path
import re
import time

from tool.release_draft_retention import (
    MAX_EVENT_AGE, MAX_RERUNS, RECOVERY_WINDOW, completion_age, recoverable_run,
)

PACKAGE = re.compile(r'(?:android|(?:windows|linux|macos)-(?:amd64|arm64)) \(brand_[ab], build [1-9]\d*\)')
NOT_ACQUIRED = 'the job was not acquired by runner of type hosted even after multiple attempts'
INTERVAL = 30


class APIError(Exception):
    def __init__(self, status, headers, message):
        super().__init__(f'GitHub API status {status}')
        self.status, self.headers, self.message = status, headers, message

    def retry_delay(self, backoff):
        h = self.headers
        if self.status == 429 or (self.status == 403 and (
                'retry-after' in h or h.get('x-ratelimit-remaining') == '0'
                or 'rate limit' in self.message.lower())):
            delay = int(h['retry-after']) if 'retry-after' in h else backoff
            if h.get('x-ratelimit-remaining') == '0':
                delay = max(delay, int(h['x-ratelimit-reset']) - time.time() + 1)
            return max(INTERVAL, delay)
        if self.status in (408, 500, 502, 503, 504):
            return max(INTERVAL, int(h.get('retry-after', 0)))
        return None


def request(method, path):
    conn = http.client.HTTPSConnection('api.github.com', timeout=15)
    try:
        conn.request(method, f"/repos/{os.environ['GITHUB_REPOSITORY']}/{path}", headers={
            'Authorization': 'Bearer ' + os.environ['GH_TOKEN'],
            'User-Agent': 'release-runner-recovery',
            'Accept': 'application/vnd.github+json',
        })
        response = conn.getresponse()
        body = response.read()
        if method == 'POST' and response.status == 201:
            return
        if method == 'GET' and response.status == 200:
            return json.loads(body)
        raise APIError(response.status, {k.lower(): v for k, v in response.getheaders()},
                       body.decode(errors='replace'))
    finally:
        conn.close()


def unassigned(job, get):
    if (not PACKAGE.fullmatch(job['name']) or job['conclusion'] not in ('failure', 'cancelled')
            or job['runner_id'] not in (0, None) or job['steps'] != []):
        return False
    check = int(job['check_run_url'].rsplit('/', 1)[1])
    notes = get(f'check-runs/{check}/annotations?per_page=100')
    messages = [note['message'].strip().lower().rstrip('.') for note in notes]
    return (len(notes) < 100 and NOT_ACQUIRED in messages and
            all(m == NOT_ACQUIRED or m.startswith('due to capacity constraints,') for m in messages))


def rerun_target(run, get, selected=None):
    """Use one request per run, never race two architecture-specific POSTs."""
    path = f"actions/runs/{run['id']}"
    page = get(f'{path}/jobs?filter=latest&per_page=100')
    jobs = page['jobs']
    if page['total_count'] != len(jobs):
        return None
    if selected is not None:
        # A mixed run may contain real failures. An operator can select ONE
        # unassigned package job, never replay a failed build or a whole matrix.
        if any(j['status'] != 'completed' for j in jobs):
            return None
        chosen = [j for j in jobs if j['id'] == selected]
        if (len(chosen) == 1 and chosen[0]['run_attempt'] == run['run_attempt']
                and unassigned(chosen[0], get)):
            return f'actions/jobs/{selected}/rerun'
        return None
    missed = []
    for job in jobs:
        if job['status'] != 'completed':
            return None
        if job['conclusion'] == 'success':
            continue
        if job['name'] == 'Bump versionCode (next release)' and job['conclusion'] in ('skipped', 'cancelled'):
            if job['steps'] or job['runner_id']:
                return None
            continue
        if job['run_attempt'] != run['run_attempt'] or not unassigned(job, get):
            return None
        missed.append(job['id'])
    if len(missed) == 1:
        return f'actions/jobs/{missed[0]}/rerun'
    if missed:
        return f'{path}/rerun-failed-jobs'
    return None


def inherited_job(old, new):
    # GitHub copies untouched jobs into later attempts with a fresh check ID.
    # An actual execution cannot have finished before its record was created.
    fields = ('name', 'run_id', 'head_sha', 'labels', 'status', 'conclusion',
              'started_at', 'completed_at', 'runner_id', 'runner_name', 'steps')
    return (old is not None and old['status'] == 'completed'
            and all(k in old and old[k] == new.get(k) and k in new for k in fields)
            and bool(new['started_at'] and new['completed_at'] and new.get('created_at'))
            and new['started_at'] <= new['completed_at'] < new['created_at'])


def batch_remaining(get, path, original, approved, submitted):
    """Prove that every later attempt was ours and no untouched target was replaced."""
    jobs = []
    for page in range(1, 21):
        query = f'{path}/jobs?filter=all&per_page=100' + (f'&page={page}' if page > 1 else '')
        data = get(query)
        if page == 1:
            total = data['total_count']
        if total != data['total_count']:
            raise ValueError('Job history changed')
        jobs.extend(data['jobs'])
        if len(jobs) >= total or not data['jobs']:
            break
    if len(jobs) != total or len({j['id'] for j in jobs}) != total:
        raise ValueError('Incomplete job history')
    initial = [j for j in jobs if j['run_attempt'] == original]
    latest = {j['name']: j for j in initial}
    if len(latest) != len(initial) or any(
            latest.get(name, {}).get('id') != job_id for job_id, name in approved.items()):
        raise ValueError('Ambiguous or changed original jobs')
    for index, name in enumerate(submitted, 1):
        attempt = [j for j in jobs if j['run_attempt'] == original + index]
        if len({j['name'] for j in attempt}) != len(attempt):
            raise ValueError('Duplicate attempt job')
        changed = [j for j in attempt if not inherited_job(latest.get(j['name']), j)]
        latest.update((j['name'], j) for j in attempt)
        executed = [j for j in changed if j['name'] != 'Bump versionCode (next release)']
        if (len(executed) != 1 or executed[0]['name'] != name
                or executed[0]['status'] != 'completed' or executed[0]['conclusion'] != 'success'
                or any(j['steps'] or j['runner_id'] for j in changed if j not in executed)):
            raise ValueError('Unexpected or unsuccessful intervening attempt')
    remaining = {}
    for job_id, name in approved.items():
        if name in submitted:
            continue
        current = latest[name]
        if current['status'] != 'completed' or not unassigned(current, get):
            raise ValueError('An approved target changed')
        remaining[name] = current['id']
    return remaining


def manual(event, api=request, clock=time.monotonic, sleep=time.sleep):
    # Bind approval to the old source and attempt. Never use a fresh dispatch
    # as a substitute for a job rerun or guess what to repeat after a timeout.
    inputs = event['inputs']
    repo = event['repository']
    if event['ref'] != 'refs/heads/' + repo['default_branch']:
        raise ValueError('Manual recovery requires the default branch')
    for key in ('run_id', 'attempt'):
        if not re.fullmatch(r'[1-9]\d{0,18}', inputs[key]):
            raise ValueError('Expected positive run, attempt and job IDs')
    if not re.fullmatch('[a-f0-9]{40}', inputs['source_sha']):
        raise ValueError('Expected the original full source SHA')
    if not re.fullmatch(r'[1-9][0-9]{0,18}(?:, *[1-9][0-9]{0,18}){0,6}', inputs['job_id']):
        raise ValueError('Supply one to seven comma-separated job IDs')
    ids = list(map(int, inputs['job_id'].split(',')))
    original = int(inputs['attempt'])
    if len(set(ids)) != len(ids) or original + len(ids) - 1 > MAX_RERUNS:
        raise ValueError('Duplicate ID or rerun limit exceeded')
    path = 'actions/runs/' + inputs['run_id']
    def get(endpoint):
        return api('GET', endpoint)
    def checked_run(attempt, *, waiting=False):
        run = get(path)
        if (run['id'] != int(inputs['run_id'])
                or run['head_branch'] != repo['default_branch']
                or run['head_repository']['full_name'] != repo['full_name']
                or run['head_sha'] != inputs['source_sha']):
            raise ValueError('Run changed or is not eligible for recovery')
        if waiting and (run['run_attempt'] == attempt - 1 or
                        run['run_attempt'] == attempt and run['status'] != 'completed'):
            return None
        if run['run_attempt'] != attempt or not recoverable_run(run):
            raise ValueError('Run changed or is not eligible for recovery')
        return run
    run = checked_run(original)
    page = get(f'{path}/jobs?filter=latest&per_page=100')
    jobs = page['jobs']
    if page['total_count'] != len(jobs) or any(j['status'] != 'completed' for j in jobs):
        raise ValueError('Incomplete job list')
    approved = {}
    for job_id in ids:
        chosen = [j for j in jobs if j['id'] == job_id]
        if (len(chosen) != 1 or chosen[0]['run_attempt'] != original or not unassigned(chosen[0], get)
                or chosen[0]['name'] in approved.values()):
            raise ValueError('Job not confirmed unassigned in this run')
        approved[job_id] = chosen[0]['name']
    if inputs.get('apply') != 'true':
        return 'Preview only: ' + ', '.join(f'{i}: {name}' for i, name in approved.items())
    submitted = []
    deadline = clock() + 240 * 60
    for job_id, name in approved.items():
        attempt = original + len(submitted)
        if submitted:
            while checked_run(attempt, waiting=True) is None:
                if clock() + INTERVAL >= deadline:
                    raise TimeoutError('Previous rerun not confirmed; remaining jobs not sent')
                sleep(INTERVAL)
            job_id = batch_remaining(get, path, original, approved, submitted)[name]
        elif not all(rerun_target(run, get, i) for i in ids):
            raise ValueError('Selected job changed before submission')
        checked_run(attempt)
        if clock() >= deadline:
            raise TimeoutError('Recovery approval expired')
        api('POST', f'actions/jobs/{job_id}/rerun')
        submitted.append(name)
        print(f'GitHub accepted job {job_id} ({len(submitted)}/{len(ids)})', flush=True)
    return 'GitHub accepted selected job reruns'


def recover(event, api=request, clock=time.monotonic, sleep=time.sleep):
    run = event['workflow_run']
    repo = event['repository']
    if (not recoverable_run(run) or run['head_branch'] != repo['default_branch']
            or run['head_repository']['full_name'] != repo['full_name']
            or completion_age(run) > MAX_EVENT_AGE):
        return 'ineligible or expired event'
    deadline = clock() + RECOVERY_WINDOW
    backoff = 60
    path = f"actions/runs/{run['id']}"

    def unchanged():
        current = api('GET', path)
        return (recoverable_run(current) and current['run_attempt'] == run['run_attempt']
                and current['head_sha'] == run['head_sha'] and current['id'] == run['id']
                and current['conclusion'] == run['conclusion'])

    for attempt in range(1, RECOVERY_WINDOW // INTERVAL + 2):
        if clock() > deadline:
            break
        try:
            if not unchanged():
                return 'run changed or already requeued'
            target = rerun_target(run, lambda url: api('GET', url))
            if not target:
                return 'no isolated hosted runner acquisition failure'
            if not unchanged():
                return 'run changed during check'
            if clock() > deadline:
                break
            print(f"Run {run['id']} attempt {run['run_attempt']}: POST {target} (try {attempt})")
            api('POST', target)
            return 'GitHub accepted rerun'
        except APIError as error:
            delay = error.retry_delay(backoff)
            if delay is None:
                raise
            if error.status in (403, 429):
                backoff *= 2
        except (OSError, http.client.HTTPException):
            # A POST may already have succeeded. Refresh the run before retrying.
            delay = INTERVAL
        if clock() + delay > deadline:
            break
        print(f'Rechecking run after {delay:.0f}s')
        sleep(delay)
    raise RuntimeError('Recovery window exhausted or server delay exceeds remaining budget')


if __name__ == '__main__':
    event = json.loads(Path(os.environ['GITHUB_EVENT_PATH']).read_text(encoding='utf-8'))
    print(manual(event) if os.environ.get('GITHUB_EVENT_NAME') == 'workflow_dispatch' else recover(event))
