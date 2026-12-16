"""Keep three successful build numbers per brand in GitHub draft Releases."""
import argparse
from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime
import json
import os
import re
import subprocess
import time


TAG = re.compile(r'pkg-(brand_[ab])-b([1-9][0-9]*)-r([1-9][0-9]*)-a([1-9][0-9]*)')
WORKFLOW = '.github/workflows/release-package.yml'
MAX_RERUNS = 20
RECOVERY_WINDOW = 600
MAX_EVENT_AGE = 900


def recoverable_run(run):
    return (run.get('path') == WORKFLOW and run.get('event') == 'workflow_dispatch'
            and run.get('status') == 'completed' and run.get('conclusion') in ('failure', 'cancelled')
            and 1 <= run['run_attempt'] <= MAX_RERUNS)


def completion_age(run):
    return time.time() - datetime.fromisoformat(run['updated_at'].replace('Z', '+00:00')).timestamp()


@dataclass(frozen=True)
class Draft:
    id: int
    brand: str
    build: int
    run: int
    attempt: int
    sha: str
    assets: tuple


def identify(release):
    match = TAG.fullmatch(release.get('tag_name') or '')
    sha = release.get('target_commitish') or ''
    if not match or not re.fullmatch('[a-f0-9]{40}', sha):
        return None
    brand, build, run, attempt = match.groups()
    if (release.get('draft') is not True or release.get('author', {}).get('login') != 'github-actions[bot]'
            or release.get('name') != f'{brand} (build {build}) · run {run}'
            or release.get('body') != f'构建草稿，仅协作者可见。flavor={brand} build={build} source={sha}。以对应 Actions 运行结果为准。'
            or type(release.get('id')) is not int or release['id'] <= 0
            or not isinstance(release.get('assets'), list)):
        return None
    assets = []
    for asset in release['assets']:
        if (asset.get('uploader', {}).get('login') != 'github-actions[bot]'
                or asset.get('state') != 'uploaded' or not asset.get('size', 0) > 0
                or not asset.get('name', '').endswith(('.apk', '.exe', '.dmg', '.AppImage', '.deb', '.rpm'))):
            return None
        assets.append((asset['id'], asset['name'], asset['size']))
    return Draft(release['id'], brand, int(build), int(run), int(attempt), sha, tuple(sorted(assets)))


def outcome(draft, get):
    path = f'actions/runs/{draft.run}'
    run = get(path)
    if (run['id'] != draft.run or run['path'] != WORKFLOW or run['event'] != 'workflow_dispatch'
            or run['head_sha'] != draft.sha or run['status'] != 'completed'
            or run['run_attempt'] < draft.attempt):
        return None
    # A failed-jobs rerun can finish the original draft. A full rerun creates
    # a new one. Attribute each result to the draft actually used by that run.
    last = run['run_attempt']
    # Another run's cleanup can race the completion event, including while
    # the rerun POST is being accepted. Leave five minutes for propagation.
    if recoverable_run(run) and completion_age(run) < MAX_EVENT_AGE + RECOVERY_WINDOW + 300:
        return None
    if last > draft.attempt:
        query = f'{path}/jobs?filter=all&per_page=100'
        jobs = get(query)
        history = list(jobs['jobs'])
        for page in range(2, (jobs['total_count'] + 99) // 100 + 1):
            more = get(f'{query}&page={page}')
            if more['total_count'] != jobs['total_count']:
                return None
            history.extend(more['jobs'])
        if jobs['total_count'] != len(history):
            return None
        created = {j['run_attempt'] for j in history
                   if j['name'] == 'draft' and j['conclusion'] == 'success'}
        if draft.attempt not in created:
            return None
        last = min((n for n in created if n > draft.attempt), default=last + 1) - 1
        if last != run['run_attempt']:
            run = get(f'{path}/attempts/{last}')
            if run['run_attempt'] != last or run['status'] != 'completed' or run['head_sha'] != draft.sha:
                return None
    if run['conclusion'] not in ('success', 'failure', 'cancelled', 'timed_out', 'startup_failure'):
        return None
    return last, run['conclusion']


def prune(get, delete=None):
    drafts = {}
    page = 1
    while True:
        releases = get(f'releases?per_page=100&page={page}')
        for release in releases:
            draft = identify(release)
            if draft:
                drafts[draft.id] = draft
        if len(releases) < 100:
            break
        page += 1

    completed = {}
    numbers = defaultdict(set)
    for draft in drafts.values():
        result = outcome(draft, get)
        if result is None:
            continue
        completed[draft] = result
        if result[1] == 'success' and draft.assets:
            numbers[draft.brand].add(draft.build)
    keep = {brand: sorted(builds, reverse=True)[:3] for brand, builds in numbers.items()}
    print('Retained successful build numbers:', keep)
    for draft, result in completed.items():
        if result[1] == 'success' and draft.assets and draft.build in keep[draft.brand]:
            continue
        endpoint = f'releases/{draft.id}'
        # GitHub has no atomic draft-only DELETE. Recheck by numeric ID last.
        if outcome(draft, get) != result or identify(get(endpoint)) != draft:
            print('Changed; skipping', draft.id)
            continue
        print('Delete' if delete else 'Would delete', draft.brand, draft.build, draft.id, result[1])
        if delete:
            delete(endpoint)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    repo = os.environ['GITHUB_REPOSITORY']

    def get(path):
        return json.loads(subprocess.check_output(['gh', 'api', f'repos/{repo}/{path}']))

    def delete(path):
        subprocess.run(['gh', 'api', '--method', 'DELETE', f'repos/{repo}/{path}'], check=True)

    prune(get, delete if args.apply else None)


if __name__ == '__main__':
    main()
