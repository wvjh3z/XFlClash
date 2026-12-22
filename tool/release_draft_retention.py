"""Automatically prune empty drafts only. Preview fingerprints before approving one retirement."""
import argparse
from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime
import hashlib
import json
import os
import re
import subprocess
import time

if __package__:
    from . import release_pipeline as pipeline
else:
    import release_pipeline as pipeline


TAG = re.compile(r'pkg-(brand_[ab])-b([1-9][0-9]*)-r([1-9][0-9]*)-a([1-9][0-9]*)')
WORKFLOW = '.github/workflows/release-package.yml'
MAX_RERUNS = 20
RECOVERY_WINDOW = 600
MAX_EVENT_AGE = 900
KEEP_BUILDS = 3
# GitHub allows manual reruns for 30 days. Leave a day for queued jobs
# and API propagation, measured conservatively from the last update.
EMPTY_DRAFT_GRACE = 31 * 86400
# Allow one retry draft per retained build before asking for a manual review.
WARN_DRAFTS = KEEP_BUILDS * 2
# Also flag unusually large batches even when the draft count stays low.
WARN_BYTES = 20 * 1024**3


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

    def fingerprint(self, result, repo):
        # A rerun, replacement (including same bytes under a new ID), or
        # different repository invalidates the operator's preview.
        data = json.dumps([repo, vars(self), result], sort_keys=True).encode()
        return f'{self.id}:' + hashlib.sha256(data).hexdigest()

    def complete(self):
        # identify() already established a unique subset of one CI inventory.
        return len(self.assets) == len(pipeline._draft_package_names(''))


def identify(release):
    if not isinstance(release, dict):
        return None
    match = TAG.fullmatch(release.get('tag_name') or '')
    sha = release.get('target_commitish') or ''
    if not match or not re.fullmatch('[a-f0-9]{40}', sha):
        return None
    brand, build, run, attempt = match.groups()
    if (not pipeline._draft_metadata_matches(release, brand, build, run, sha)
            or type(release.get('id')) is not int or release['id'] <= 0
            or not isinstance(release.get('assets'), list)):
        return None
    try:
        assets = [pipeline._draft_asset(a) for a in release['assets']]
    except pipeline.PipelineError:
        return None
    names = {a[1] for a in assets}
    if len(names) != len(assets) or len({a[0] for a in assets}) != len(assets):
        return None
    if names:
        # Partial inventories also have to belong to one coherent CI batch.
        first = assets[0][1]
        stem = next((first[:-len(s)] for s in pipeline._draft_package_names('')
                     if first.endswith(s)), '')
        if (not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*-\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.+-]+)?', stem)
                or not names <= pipeline._draft_package_names(stem)):
            return None
    return Draft(release['id'], brand, int(build), int(run), int(attempt), sha, tuple(sorted(assets)))


class MissingRun(Exception):
    """A retained draft may outlive its Actions run or attempt history."""


def outcome(draft, get):
    try:
        return _outcome(draft, get)
    except MissingRun:
        print(f'::warning::Protected draft {draft.id}: run {draft.run} history unavailable')
        return None


def _outcome(draft, get):
    path = f'actions/runs/{draft.run}'
    run = get(path)
    if (run['id'] != draft.run or run['path'] != WORKFLOW or run['event'] != 'workflow_dispatch'
            or run['head_sha'] != draft.sha or run['status'] != 'completed'
            or run['run_attempt'] < draft.attempt):
        return None
    # A failed-jobs rerun can finish the original draft. A full rerun creates
    # a new one. Attribute each result to the draft actually used by that run.
    last = run['run_attempt']
    if not draft.assets and completion_age(run) < EMPTY_DRAFT_GRACE:
        return None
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
            if (run['id'] != draft.run or run['path'] != WORKFLOW or run['event'] != 'workflow_dispatch'
                    or run['run_attempt'] != last or run['status'] != 'completed' or run['head_sha'] != draft.sha):
                return None
    if run['conclusion'] not in ('success', 'failure', 'cancelled', 'timed_out', 'startup_failure'):
        return None
    return last, run['conclusion']


def prune(get, delete=None, *, accepted=None, retire=None, repo=''):
    if (accepted is None) != (retire is None):
        raise ValueError('Specify both the accepted successor and the single draft to retire')
    drafts = {}
    usage = defaultdict(lambda: [0, 0])
    page = 1
    while True:
        releases = get(f'releases?per_page=100&page={page}')
        for release in releases:
            # Include malformed/incomplete bot inventories in capacity warnings.
            tag = TAG.fullmatch(release.get('tag_name') or '')
            if tag and release.get('draft') is True and release.get('assets'):
                totals = usage[tag[1]]
                totals[0] += 1
                totals[1] += sum(a['size'] for a in release['assets'] if isinstance(a, dict)
                                 and type(a.get('size')) is int and a['size'] > 0)
            draft = identify(release)
            if draft:
                if draft.id in drafts:
                    raise ValueError('Draft list changed during pagination')
                drafts[draft.id] = draft
        if len(releases) < 100:
            break
        page += 1

    for brand, (count, size) in usage.items():
        if count > WARN_DRAFTS or size > WARN_BYTES:
            print(f'::warning::{brand}: {count} nonempty drafts, {size} bytes; '
                  f'review retention (limits: {WARN_DRAFTS} drafts or {WARN_BYTES} bytes).')

    completed, fingerprints = {}, {}
    numbers = defaultdict(set)
    complete = defaultdict(dict)
    for draft in drafts.values():
        result = outcome(draft, get)
        if result is None:
            continue
        completed[draft] = result
        if not draft.assets:
            continue
        key = draft.fingerprint(result, repo)
        fingerprints[key] = draft
        if result[1] == 'success':
            numbers[draft.brand].add(draft.build)
            if draft.complete():
                complete[draft.brand][draft.build] = draft
        if not delete:
            print('Protected', draft.brand, draft.build, result[1],
                  'complete' if draft.complete() else 'partial', key)
    keep = {brand: sorted(builds, reverse=True)[:KEEP_BUILDS] for brand, builds in numbers.items()}
    print('Latest successful build numbers:', keep)

    def unchanged(draft):
        return (outcome(draft, get) == completed[draft]
                and identify(get(f'releases/{draft.id}')) == draft)

    if accepted is None:
        candidates = [d for d in completed if not d.assets]
    else:
        successor = fingerprints.get(accepted)
        target = fingerprints.get(retire)
        if (not successor or not target or completed[successor][1] != 'success'
                or not successor.complete() or successor.brand != target.brand
                or successor.build <= target.build):
            raise ValueError('Expected an unchanged, accepted, newer complete success of the same brand')
        # A partial "success" must never displace one of the last three
        # complete builds. Protect all drafts sharing a retained build number.
        brand = target.brand
        newest = sorted(complete[brand], reverse=True)[:KEEP_BUILDS]
        if target.build in numbers[brand] and sum(n > target.build for n in newest) < KEEP_BUILDS:
            raise ValueError('Protected successful build number')
        witnesses = [complete[brand][n] for n in newest if complete[brand][n] != successor]
        if not all(unchanged(d) for d in [*witnesses, successor]):
            raise ValueError('Successor or retained draft changed')
        candidates = [target]

    for draft in candidates:
        endpoint = f'releases/{draft.id}'
        # GitHub has no atomic draft-only DELETE. Recheck by numeric ID last.
        if not unchanged(draft):
            if draft.assets:
                raise ValueError('Retirement target changed')
            print('Changed; skipping', draft.id)
            continue
        print('Delete' if delete else 'Would delete', draft.brand, draft.build, draft.id, completed[draft][1])
        if delete:
            delete(endpoint)


def read_api(repo, path):
    result = subprocess.run(['gh', 'api', f'repos/{repo}/{path}'], capture_output=True, timeout=45)
    if result.returncode:
        if path.startswith('actions/runs/'):
            try:
                body = json.loads(result.stdout)
            except ValueError:
                body = None
            if ((isinstance(body, dict) and str(body.get('status')) == '404')
                    or b'(HTTP 404)' in result.stderr):
                raise MissingRun
        raise RuntimeError('Cannot confirm draft retention inputs')
    return json.loads(result.stdout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true')
    parser.add_argument('--accepted', metavar='ID:SHA256',
                        help='attest that this complete successor was explicitly accepted')
    parser.add_argument('--retire', metavar='ID:SHA256',
                        help='authorize retirement of this exact older inventory only')
    args = parser.parse_args()
    repo = os.environ['GITHUB_REPOSITORY']

    def get(path):
        return read_api(repo, path)

    def delete(path):
        subprocess.run(['gh', 'api', '--method', 'DELETE', f'repos/{repo}/{path}'], check=True)

    prune(get, delete if args.apply else None, accepted=args.accepted, retire=args.retire, repo=repo)


if __name__ == '__main__':
    main()
