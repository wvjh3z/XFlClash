"""Line coverage for exercised Xboard sources; exclude generated Dart files."""
import json
import os
from pathlib import Path
import re
import sys

from release_pipeline import write_json

AREAS = {
    'account': r'auth_|login_|session_',
    'subscription': r'subscription|profile_',
    'update': r'update_|_update\.|apk_downloader|appimage_restart',
    'configuration': r'^config/|brand_|migration|endpoint_',
    'connection': r'connect|vpn|proxy_|tunnel|start_guard',
}


def collect(lines):
    coverage = {}
    source = None
    for raw in lines:
        line = raw.strip()
        if line.startswith('SF:'):
            name = line[3:].replace('\\', '/')
            matched = re.search(r'(?:^|/)lib/xboard/(.+\.dart)$', name)
            source = matched[1] if matched else None
            if source and (source.startswith('generated/') or source.endswith(('.g.dart', '.freezed.dart'))):
                source = None
        elif line == 'end_of_record':
            source = None
        elif source and line.startswith('DA:'):
            number, count, *_ = line[3:].split(',')
            if int(number) < 1 or int(count) < 0:
                raise ValueError('Invalid LCOV record')
            key = source, int(number)
            coverage[key] = coverage.get(key, False) or int(count) > 0
    result = {}
    for group, pattern in {'all': '.', **AREAS}.items():
        hits = [hit for (name, _), hit in coverage.items() if re.search(pattern, name)]
        result[group] = dict(lines=len(hits), covered=sum(hits),
                             percent=round(100 * sum(hits)/len(hits), 2) if hits else None)
    return result


def evaluate(report, floors):
    if report.keys() != floors.keys():
        raise ValueError('Missing coverage policy')
    return [key for key, row in report.items()
            if not row['covered'] or row['covered'] * 100 < floors[key] * row['lines']]


def main():
    with Path(sys.argv[1]).open(encoding='utf-8') as stream:
        report = collect(stream)
    floors = json.loads(Path(__file__).with_name('brand_coverage.json').read_bytes())
    failed = evaluate(report, floors)
    write_json('build/brand-coverage.json', dict(groups=report, minimum=floors, failed=failed))
    lines = ['| Xboard | Hit / instrumented | % | Minimum % |', '|---|---:|---:|---:|']
    for name, row in report.items():
        lines.append(f"| {name} | {row['covered']} / {row['lines']} | {row['percent']} | {floors[name]} |")
    print('\n'.join(lines))
    if os.environ.get('GITHUB_STEP_SUMMARY'):
        with Path(os.environ['GITHUB_STEP_SUMMARY']).open('a', encoding='utf-8') as stream:
            stream.write('\n'.join(lines) + '\n')
    if failed:
        sys.exit('Missing or insufficient coverage: ' + ', '.join(failed))


if __name__ == '__main__':
    main()
