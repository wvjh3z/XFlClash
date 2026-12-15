#!/usr/bin/env python3
"""Run the Linux leak probe from a prepared, isolated XFlclash checkout."""

import argparse
from datetime import datetime, timezone, timedelta
import json
from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
CONTRACT = json.loads((ROOT / 'tool/resource_probe.json').read_text(encoding='utf-8'))
FINDINGS = CONTRACT['findings']
CONTROLS = {
    FINDINGS['retained'].format(key='launch'),
    FINDINGS['descriptor'],
    FINDINGS['growth'].format(key='heapBytes'),
    FINDINGS['growth'].format(key='sockets'),
}


def check(folder, rounds, batch, negative=False, scenario='mixed', diagnose=False):
    report = folder / ('negative.json' if negative else 'resources.json')
    command = [
        sys.executable, '-B', 'tool/flutter_check.py', '--no-pub',
        '--enable-vmservice', '--reporter', 'expanded',
        f'--dart-define=XB_LEAK_ROUNDS={rounds}',
        f'--dart-define=XB_LEAK_BATCH={batch}',
        f'--dart-define=XB_LEAK_REPORT={report}',
        f'--dart-define=XB_LEAK_NEGATIVE={str(negative).lower()}',
        f'--dart-define=XB_LEAK_SCENARIO={scenario}',
        f'--dart-define=XB_RSS_DIAGNOSTICS={str(diagnose).lower()}',
        'tool/test/xb_resource_leak_test.dart',
    ]
    result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, errors='replace')
    if not report.is_file():
        # A failed compile, unavailable VM or skipped test is not a leak result.
        for line in result.stdout.splitlines():
            if '://' not in line and ('Error:' in line or 'Bad state:' in line):
                print(line[:300], file=sys.stderr)
        raise SystemExit('Resource probe did not produce a report; check the test environment.')
    data = json.loads(report.read_text(encoding='utf-8'))
    samples = data['samples']
    if (data['schema'] != CONTRACT['schema'] or data['negativeControl'] != negative
            or data['scenario'] != scenario or ('trimAtEnd' in data) != diagnose
            or len(samples) != rounds + 1 or data['batch'] != batch):
        raise SystemExit('Incomplete or unexpected resource report')
    if negative:
        missing = CONTROLS.difference(data['findings'])
        if (result.returncode != 1 or data['passed'] or missing
                or any(sample.get('live_launch') != 1 for sample in samples)):
            raise SystemExit(f'Detector self-check failed; undetected: {sorted(missing)}')
        print('Self-check passed: retained object, open file, Dart heap and socket detected.')
        return
    print(f"Scenario: {scenario}; samples: {len(samples)}; "
          f"measured cycles: {data['measuredCycles']} (+{data['warmupCycles']} warmup)")
    for key in samples[0]:
        if key.startswith('live_'):
            continue
        values = [sample[key] for sample in samples]
        print(f'{key}: {values[0]} -> {values[-1]} (max {max(values)})')
    if diagnose:
        trim = data['trimAtEnd']
        print('RSS reclaimed by malloc_trim:', trim['beforeBytes'] - trim['afterBytes']
              if trim else 'unavailable')
    watched = [key for key in samples[0] if key.startswith('live_')]
    if watched:
        print('Post-GC survivors (max):', ', '.join(
            f'{key[5:]}={max(sample[key] for sample in samples)}' for key in watched))
    for finding in data['findings']:
        print(finding)
    if result.returncode or not data['passed']:
        raise SystemExit('Resource checks failed; inspect the report and test output.')
    print('Resource checks passed.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key, label in [('rounds', 'post-baseline batches'), ('batch', 'cycles per batch')]:
        limits = CONTRACT[key]
        parser.add_argument('--' + key, type=int, default=limits['default'],
                            metavar=f"{limits['min']}..{limits['max']}", help=label)
    parser.add_argument('--verify-detector', action='store_true', help='run deliberate leaks first')
    parser.add_argument('--scenario', choices=CONTRACT['scenarios'],
                        default='mixed', help='run just one workload for attribution; idle only samples')
    parser.add_argument('--diagnose-rss', action='store_true',
                        help='record Linux/VM breakdown and try malloc_trim once after measurement')
    args = parser.parse_args()
    if not sys.platform.startswith('linux') or not Path('/proc/self/fd').is_dir():
        parser.error('Linux with procfs is required')
    for key in ('rounds', 'batch'):
        limits = CONTRACT[key]
        if not limits['min'] <= getattr(args, key) <= limits['max']:
            parser.error(f"--{key} must be {limits['min']}..{limits['max']}")
    if not (ROOT / '.dart_tool/package_config.json').is_file():
        parser.error('Prepare dependencies and generated sources in the isolated checkout first')
    parent = ROOT / '.local-build/resource-reports'
    parent.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone(timedelta(hours=8))).strftime('%Y%m%d-%H%M%S-CST-')
    folder = Path(tempfile.mkdtemp(dir=parent, prefix=stamp))
    print('Reports:', folder, flush=True)
    if args.verify_detector:
        check(folder, CONTRACT['rounds']['min'], CONTRACT['batch']['min'], negative=True)
    check(folder, args.rounds, args.batch, scenario=args.scenario, diagnose=args.diagnose_rss)


if __name__ == '__main__':
    main()
