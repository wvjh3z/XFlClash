"""Reconcile local build evidence and generate an operator review, never publish."""
import argparse
import hashlib
import json
from pathlib import Path
import re
from urllib.parse import unquote, urlsplit
from release_plan import distribution, target_key, PREFIX, HOSTS, PINNED_REVISION

ROOT = Path(__file__).resolve().parent


def sizes(flavor, version, rows, *, notify=True):
    baseline = json.loads((ROOT/'release_sizes.json').read_bytes())[flavor]
    prefix = f'{PREFIX[flavor]}-{version}-'
    result = {}
    for row in rows:
        name, size = row['file'], row['size']
        ref = baseline['bytes'][name.removeprefix(prefix)]
        change = (size / ref - 1) * 100
        warn = abs(size-ref) * 100 >= 20 * ref
        if warn and notify:
            print(f'::warning::{name}: {change:+.1f}% versus accepted build {baseline["build"]}')
        result[name] = dict(bytes=size, baseline_bytes=ref, change_percent=round(change, 2), warning=warn)
    return {'baseline_build': baseline['build'], 'baseline_run': baseline['run'], 'packages': result}


def evidence(receipt, draft, attempt, sdk):
    proof = receipt['proof']
    inputs = proof['inputs']
    if (proof['kind'] != 'local-unsigned-v1' or proof['target'] != target_key(receipt)
            or proof['run'] != draft.run or proof['attempt'] != attempt
            or inputs['client'] != draft.sha or inputs['sdk_ref'] != sdk
            or not re.fullmatch('[a-f0-9]{40}', inputs['sdk'])
            or (not sdk.startswith('refs/tags/') and inputs['sdk'] != sdk)
            or inputs['distributor'] != PINNED_REVISION
            or not re.fullmatch('[a-f0-9]{40}', inputs['core'])
            or inputs['pins'] != json.loads((ROOT/'native_toolchain.json').read_bytes())
            or proof['symbols'] not in ('uploaded_and_processed', 'not_configured')
            or not proof['outputs']):
        raise ValueError('Wrong local build provenance')
    digests = [inputs[k] for k in ('workflow', 'native', 'core_tree', 'context')]
    digests.extend([proof['tools'], proof['symbol_evidence']])
    for output in proof['outputs'].values():
        if type(output['size']) != int or output['size'] <= 0:
            raise ValueError('Empty native output')
        digests.append(output['sha256'])
    if not all(re.fullmatch('[a-f0-9]{64}', value) for value in digests):
        raise ValueError('Missing provenance digest')
    return proof


def review(draft, receipts, env):
    targets = [target_key(row) for row in json.loads(env['TARGETS'])]
    versions = {r['product_version'] for _, r in receipts}
    if len(versions) != 1:
        raise ValueError('Mixed product versions')
    version = versions.pop()
    routes = distribution(draft.brand, version, targets)
    if set(routes) != {name for _, name, _, _ in draft.assets}:
        raise ValueError('AppVersion consumer inventory differs from uploaded files')
    records, revisions = {}, set()
    for attempt, receipt in receipts:
        proof = evidence(receipt, draft, attempt, env['SDK_REF'])
        inputs = proof['inputs']
        revisions.add((inputs['core'], inputs['workflow'], inputs['sdk']))
        target = proof['target']
        if target not in records or records[target]['attempt'] < attempt:
            records[target] = dict(attempt=attempt, symbols=proof['symbols'], tools_sha256=proof['tools'],
                                   native_input_sha256=inputs['native'], native_outputs=proof['outputs'])
    if len(revisions) != 1 or set(records) != set(targets):
        raise ValueError('Mixed or missing build evidence')
    core, workflow, sdk = revisions.pop()
    files = [dict(file=name, size=size, id=aid, sha256=digest[7:], **routes[name])
             for aid, name, size, digest in draft.assets]
    return dict(schema_version=1, review_only=True, public_release=False, flavor=draft.brand,
                build_number=draft.build, product_version=version, source_revision=draft.sha,
                run=draft.run, draft=draft.id, sdk=sdk, sdk_ref=env['SDK_REF'], core=core, workflow_sha256=workflow,
                full_matrix=set(targets) == set(HOSTS), targets=records, files=files,
                size_review=sizes(draft.brand, version, files, notify=False),
                manual_checks=['recovery archive', 'mirror and guest API', 'device install and upgrade',
                               'publication approval'])


def markdown(report):
    lines = [f"### {report['flavor']} · build {report['build_number']} · draft {report['draft']}",
             f"Selected targets: {len(report['targets'])}/7 · assets: {len(report['files'])}/11",
             f"Source `{report['source_revision']}` · SDK `{report['sdk']}` · Core `{report['core']}`",
             '', '| Target | Attempt | Symbols |', '|---|---:|---|']
    for target, row in report['targets'].items():
        lines.append(f"| {target} | {row['attempt']} | {row['symbols']} |")
    lines += ['', '| AppVersion file | Bytes | Size change |', '|---|---:|---:|']
    for name, row in report['size_review']['packages'].items():
        lines.append(f"| `{name}` | {row['bytes']} | {row['change_percent']:+.2f}% |")
    lines += ['', 'Unsigned local evidence. Manual checks pending: ' + ', '.join(report['manual_checks'])]
    return '\n'.join(lines) + '\n'


def audit_files(report, directory=None, guest=None):
    """Recheck an archived review against downloaded files or saved guest responses."""
    routes = distribution(report['flavor'], report['product_version'], list(report['targets']))
    rows = report['files']
    if not rows or len(rows) != len(routes) or {r['file'] for r in rows} != set(routes):
        raise ValueError('Missing or unexpected AppVersion files')
    if directory is not None:
        packaged = {p.name for p in directory.iterdir() if p.suffix.lower() in
                    ('.apk', '.exe', '.dmg', '.appimage', '.deb', '.rpm', '.zip')}
        if packaged != set(routes):
            raise ValueError('Local artifact inventory differs from review')
    for row in rows:
        name = row['file']
        if any(row[key] != value for key, value in routes[name].items()):
            raise ValueError('AppVersion route changed')
        if directory is not None:
            path = directory/name
            if not path.is_file() or path.is_symlink() or path.stat().st_size != row['size']:
                raise ValueError('Local package changed')
            with path.open('rb') as stream:
                if hashlib.file_digest(stream, 'sha256').hexdigest() != row['sha256']:
                    raise ValueError('Local package digest changed')
        if guest is None:
            continue
        response = guest[row['digest_field']]
        data = response.get('data')
        if (response.get('status') != 'success' or not isinstance(data, dict)
                or type(data.get('version_code')) is not int or data['version_code'] != report['build_number']
                or data.get('version_name') != report['product_version'] or data.get('sha256') != row['sha256']
                or not isinstance(data.get('downloads'), list) or not data['downloads']):
            raise ValueError('Guest data differs from verified release')
        for item in data['downloads']:
            url = urlsplit(item['url'])
            if (url.scheme != 'https' or not url.hostname or url.username is not None
                    or item.get('region') not in ('cn', 'overseas')
                    or unquote(url.path.split('/')[-1]) != name):
                raise ValueError('Wrong mirror URL, region or file')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path)
    parser.add_argument('--dist', type=Path)
    parser.add_argument('--guest', type=Path, help='JSON map of digest_field to guest response')
    args = parser.parse_args()
    if not (args.dist or args.guest):
        parser.error('Supply --dist and/or --guest')
    try:
        audit_files(json.loads(args.report.read_bytes()), args.dist,
                    json.loads(args.guest.read_bytes()) if args.guest else None)
    except (ValueError, KeyError, TypeError, OSError, AttributeError) as error:
        raise SystemExit(f'Local release comparison failed ({type(error).__name__})') from None
    print('Selected local evidence matches the review')
