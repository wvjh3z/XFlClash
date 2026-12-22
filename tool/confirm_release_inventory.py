"""Reconcile a draft with the exact selected matrix before advancing its counter."""
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

from release_draft_retention import identify
from release_pipeline import _draft_package_names
from release_request import REPOSITORY
from release_review import review, markdown
from release_pipeline import write_json


def verify(release, env, receipts, *, reports=None):
    draft = identify(release)
    if (draft is None or not draft.assets or draft.brand != env['FLAVOR']
            or str(draft.id) != env['DRAFT_ID'] or release['tag_name'] != env['TAG']
            or str(draft.run) != env['GITHUB_RUN_ID'] or draft.sha != env['BUILD_SOURCE_SHA']
            or str(draft.build) != env['BUILD_NUMBER']):
        raise ValueError('Draft no longer matches this run')
    expected = set()
    targets = set()
    suffixes = _draft_package_names('')
    for row in json.loads(env['TARGETS']):
        platform, arch = row['platform'], row.get('arch', '')
        if (platform, arch) not in {('android', ''), ('windows', 'amd64'), ('windows', 'arm64'),
                                    ('linux', 'amd64'), ('linux', 'arm64'),
                                    ('macos', 'amd64'), ('macos', 'arm64')}:
            raise ValueError('Invalid target')
        prefix = '-android-' if platform == 'android' else f'-{platform}-{arch}'
        match = {suffix for suffix in suffixes if suffix.startswith(prefix)}
        if not match or expected & match:
            raise ValueError('Duplicate or empty target')
        targets.add((platform, arch))
        expected.update(match)
    # identify already checked the common stem, asset state, size, uploader,
    # digest and unique names. A successful subset must not pass for all.
    actual = {suffix for suffix in suffixes if any(a[1].endswith(suffix) for a in draft.assets)}
    if actual != expected:
        raise ValueError('Draft assets do not match selected targets')
    remote = {name:(size, digest) for _, name, size, digest in draft.assets}
    confirmed = {}
    seen = set()
    for folder in Path(receipts).iterdir():
        match = re.fullmatch(rf'package-receipt-{draft.id}-(android|linux|macos|windows)-(default|amd64|arm64)-a([1-9]\d*)', folder.name)
        if (not match or not draft.attempt <= int(match[3]) <= int(env['GITHUB_RUN_ATTEMPT'])
                or folder.is_symlink() or not folder.is_dir()):
            raise ValueError('Unexpected receipt source')
        key = match[1], '' if match[2] == 'default' else match[2]
        path = folder / 'release-artifacts.json'
        if key not in targets or path.is_symlink() or path.stat().st_size > 65536:
            raise ValueError('Unexpected receipt target')
        receipt = json.loads(path.read_bytes())
        if (receipt['passed'] is not True or receipt['schema_version'] != 1
                or (receipt['platform'], receipt['arch']) != key
                or receipt['flavor'] != draft.brand or receipt['build_number'] != draft.build
                or receipt['source_revision'] != draft.sha):
            raise ValueError('Wrong receipt identity')
        prefix = '-android-' if key[0] == 'android' else f'-{key[0]}-{key[1]}'
        wanted = {s for s in suffixes if s.startswith(prefix)}
        rows = receipt['artifacts']
        if len(rows) != len(wanted):
            raise ValueError('Incomplete receipt')
        for row in rows:
            name = row['file']
            slot = next((s for s in wanted if name.endswith(s)), None)
            if (not slot or not name.endswith('-' + receipt['product_version'] + slot)
                    or type(row['size']) is not int
                    or remote.get(name) != (row['size'], 'sha256:' + row['sha256'])):
                raise ValueError('Remote asset differs from the verified upload receipt')
            wanted.remove(slot)
            confirmed[name] = remote[name]
        seen.add(key)
        if reports is not None:
            reports.append((int(match[3]), receipt))
    if seen != targets or confirmed != remote:
        raise ValueError('Missing verified upload receipts')
    return draft


def download_receipts(env, root):
    """Fetch only manifests of this run and draft. Never extract archive paths."""
    run = env['GITHUB_RUN_ID']
    if not re.fullmatch('[1-9][0-9]*', run):
        raise ValueError('Invalid run')
    prefix = 'package-receipt-' + env['DRAFT_ID'] + '-'
    for page in range(1, 101):
        url = f'repos/{REPOSITORY}/actions/runs/{run}/artifacts?per_page=100&page={page}'
        batch = json.loads(subprocess.check_output(['gh', 'api', url], timeout=30))['artifacts']
        for item in batch:
            name = item['name']
            if not name.startswith(prefix):
                continue
            if (not re.fullmatch(r'[a-z0-9-]{1,120}', name) or item['expired']
                    or type(item['id']) is not int or item['id'] <= 0
                    or not 0 < item['size_in_bytes'] <= 131072):
                raise ValueError('Invalid or expired receipt')
            endpoint = f"repos/{REPOSITORY}/actions/artifacts/{item['id']}/zip"
            payload = subprocess.check_output(['gh', 'api', endpoint], timeout=30)
            with zipfile.ZipFile(io.BytesIO(payload)) as archive:
                if (archive.namelist() != ['release-artifacts.json'] or
                        archive.infolist()[0].file_size > 65536):
                    raise ValueError('Invalid receipt archive')
                directory = root / name
                directory.mkdir()
                (directory / 'release-artifacts.json').write_bytes(archive.read('release-artifacts.json'))
        if len(batch) < 100:
            return
    raise ValueError('Incomplete receipt listing')


def main():
    repo = os.environ['GITHUB_REPOSITORY']
    number = os.environ['DRAFT_ID']
    if repo != REPOSITORY or not re.fullmatch('[1-9][0-9]*', number):
        raise ValueError('Invalid repository or release ID')
    with tempfile.TemporaryDirectory(prefix='release-receipts-') as tmp:
        download_receipts(os.environ, Path(tmp))
        release = json.loads(subprocess.check_output(
            ['gh', 'api', f'repos/{repo}/releases/{number}'], timeout=60))
        reports = []
        result = verify(release, os.environ, tmp, reports=reports)
        report = review(result, reports, os.environ)
        write_json(Path('build/release-review.json'), report)
    text = (f'Confirmed draft {result.id}: {result.brand} build {result.build}, '
            f'{len(result.assets)} files, source {result.sha}.')
    print(text)
    with Path(os.environ['GITHUB_STEP_SUMMARY']).open('a', encoding='utf-8') as summary:
        summary.write(text + '\n')
        summary.write(markdown(report))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        sys.exit(f'Final draft verification failed ({type(error).__name__}); counter unchanged')
