"""Early host gate and bounded, allowlisted release diagnostics for Actions."""
from __future__ import annotations

import argparse
from datetime import datetime
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys

from record_build_environment import command_version
from release_pipeline import write_json


HOST = {'linux': 'Linux', 'android': 'Linux', 'windows': 'Windows', 'macos': 'Darwin'}
ARCH = {'x86_64': 'amd64', 'amd64': 'amd64', 'x64': 'amd64',
        'arm64': 'arm64', 'aarch64': 'arm64'}
DIRECTORY = Path('build/release-diagnostics')


def resolve_bash(*, windows=None):
    """Pass an absolute executable to CreateProcess, which checks System32 before PATH."""
    if windows is None:
        windows = os.name == 'nt'
    shell = shutil.which('bash')
    if not windows:
        return shell
    git = shutil.which('git')
    for location in (shell, git):
        if not location or not Path(location).is_absolute():
            continue
        # Git for Windows exposes cmd/git.exe, mingw*/bin/git.exe or bin/bash.exe.
        # Its actual MSYS shell and runtime live together in usr/bin.
        directory = Path(location).parent
        candidates = [directory]
        if directory.name.lower() in ('bin', 'cmd'):
            root = directory.parent
            if root.name.lower() in ('mingw32', 'mingw64', 'clangarm64', 'ucrt64', 'usr'):
                root = root.parent
            candidates.append(root/'usr/bin')
        for folder in candidates:
            bash = folder/'bash.exe'
            if bash.is_file() and (folder/'msys-2.0.dll').is_file():
                return str(bash)
    return None


def snapshot(target, arch, *, ready=False):
    """Run before private inputs, then check installed tools before packaging."""
    meta = {k: os.environ[k] for k in ('ImageOS', 'ImageVersion', 'RUNNER_OS', 'RUNNER_ARCH')
            if re.fullmatch(r'[A-Za-z0-9._-]{1,80}', os.environ.get(k, ''))}
    machine = ARCH.get(meta.get('RUNNER_ARCH', platform.machine()).lower(), 'unknown')
    tools = {}
    errors = []
    free = shutil.disk_usage('.').free // (1024 * 1024)
    if free < 3072:
        errors.append('workspace_space_below_3GiB')
    if platform.system() != HOST[target] or machine != (arch or 'amd64'):
        errors.append('unexpected_runner')
    if sys.version_info[:2] != (3, 12):
        errors.append('unexpected_python')
    required = ['git', 'bash', 'node', 'npm']
    if target == 'linux':
        required += ['/bin/bash', '/bin/dash', 'cmake', 'c++']
        if ready:
            required += ['dpkg-deb', 'mksquashfs', 'unsquashfs', 'patchelf', 'pkg-config']
            if arch == 'amd64':
                required += ['rpm', 'rpmbuild', 'rpm2cpio']
    if target == 'windows':
        required += ['cmake', 'nuget']
        vswhere = Path(os.environ.get('ProgramFiles(x86)', '')) / 'Microsoft Visual Studio/Installer/vswhere.exe'
        if not vswhere.is_file():
            errors.append('missing_vswhere')
        else:
            component = 'Microsoft.VisualStudio.Component.VC.Tools.' + (
                'ARM64' if arch == 'arm64' else 'x86.x64')
            result = subprocess.run([str(vswhere), '-latest', '-products', '*', '-requires',
                                     component, '-property', 'installationVersion'],
                                    capture_output=True, timeout=20)
            version = result.stdout.decode('ascii', 'ignore').strip()
            if result.returncode or not re.fullmatch(r'\d+(?:\.\d+){1,4}', version):
                errors.append('missing_visual_cpp')
            else:
                tools['visual_studio'] = version
    if target == 'macos':
        required += ['xcodebuild', 'hdiutil', 'codesign', 'dwarfdump', 'lipo']
    if ready:
        required += ['go', 'rustc', 'cargo', 'flutter', 'dart']
        if target in ('android', 'windows'):
            required += ['java', 'javac']
            jdk = Path(os.environ.get('JAVA_HOME', ''))
            if not (jdk / 'include/jni.h').is_file():
                errors.append('missing_jni_headers')
        if target == 'android' and not (Path(os.environ.get('ANDROID_NDK_HOME', '')) / 'source.properties').is_file():
            errors.append('missing_ndk')
    for tool in required:
        executable = resolve_bash() if tool == 'bash' else shutil.which(tool)
        if not executable:
            errors.append('missing_' + Path(tool).name)
            continue
        # Never run Flutter before setup or print paths, startup files or tool output.
        if tool in ('bash', '/bin/bash', 'git', 'node', 'cmake', 'rpm', 'rustc', 'cargo',
                    'go', 'javac', 'xcodebuild'):
            arg = {'go': 'version', 'xcodebuild': '-version', 'javac': '-version'}.get(tool, '--version')
            tools[tool] = command_version([executable, arg])
            if tools[tool]['status'] != 'ok':
                errors.append('cannot_run_' + Path(tool).name)
    if target in ('linux', 'android', 'macos'):
        tools['sh'] = Path('/bin/sh').resolve().name
    if target == 'linux':
        info = platform.freedesktop_os_release()
        version = info.get('VERSION_ID')
        if info.get('ID') != 'ubuntu' or version != ('22.04' if arch == 'amd64' else '24.04'):
            errors.append('unexpected_linux_image')
        if ready and arch == 'amd64' and 'rpm' in tools:
            versions = tools['rpm']['versions']
            if not versions or tuple(map(int, versions[0].split('.')[:2])) >= (4, 20):
                errors.append('unsupported_rpm')
    return {'schema_version': 1, 'target': target, 'arch': machine, 'python': platform.python_version(),
            'runner': meta, 'free_mib': free, 'tools': tools, 'errors': errors}


def cold_failure(root):
    """Extract identifiers only. Never copy a traceback, command line or URL."""
    try:
        report = json.loads((root / 'cold.json').read_text(encoding='utf-8'))
        step = next(s for s in report['steps'] if s['exit_code'] != 0)
        name = step['name']
        if not re.fullmatch('[a-z0-9-]{1,64}', name) or type(step['exit_code']) is not int:
            return {}
    except (OSError, ValueError, TypeError, KeyError, StopIteration):
        return {}
    result = {'substep': name, 'exit': step['exit_code']}
    log = root / f'cold-{name}.log'
    if log.is_file() and not log.is_symlink():
        with log.open(encoding='utf-8', errors='replace') as stream:
            for line in stream:
                match = re.match(r'^(?:\[pub-get output\] )?(?:FAIL|ERROR): (test_[A-Za-z0-9_]{1,128})\b', line)
                if match:
                    result['test'] = match[1]
                    break
    return result


def describe_job(job):
    result = job['conclusion'] or job['status']
    if result not in ('failure', 'timed_out', 'cancelled', 'success', 'skipped', 'in_progress'):
        result = 'unknown'
    name = job['name']
    if not re.fullmatch(r'(?:android|(?:windows|macos|linux)-(?:amd64|arm64)) \(brand_[ab], build \d+\)', name):
        name = 'shared job ' + str(int(job['id']))
    first = next((s for s in job.get('steps', []) if s['conclusion'] in ('failure', 'cancelled', 'timed_out')), None)
    if first:
        # GitHub step names are workflow labels. Do not copy dynamic names or logs.
        title = first['name']
        if not re.fullmatch(r'[a-zA-Z0-9 ()/.,_:+-]{1,100}', title):
            title = 'see job log'
        detail = f"step {int(first['number'])}: {title}"
    elif not job.get('runner_id') and not job.get('steps'):
        detail = 'no runner or steps; verify check annotations'
    else:
        detail = 'see job log'
    return f'- {name}: {result}; {detail}'


def duration(record, start='started_at', end='completed_at'):
    if not record.get(start) or not record.get(end):
        return None
    def parse(value):
        return datetime.fromisoformat(value.replace('Z', '+00:00'))
    seconds = (parse(record[end]) - parse(record[start])).total_seconds()
    return int(seconds) if seconds >= 0 else None


def timings(jobs):
    results = []
    for job in jobs:
        match = re.fullmatch(r'(android|(?:windows|linux|macos)-(?:amd64|arm64)) '
                             r'\((brand_[ab]), build (\d+)\)', job['name'])
        row = dict(job=int(job['id']), target=match[1] if match else 'shared',
                   brand=match[2] if match else None, build=int(match[3]) if match else None,
                   queue_seconds=duration(job, 'created_at', 'started_at') if job.get('runner_id') else None,
                   total_seconds=duration(job), phases={})
        for step in job.get('steps', []):
            seconds = duration(step)
            if seconds is None or step.get('conclusion') == 'skipped':
                continue
            name = step['name'].lower()
            phase = next((key for key, pattern in [
                ('package', r'^package \(flutter_distributor\)'),
                ('upload', r'publish to draft|save verified|preserve|retry safe'),
                ('symbols', r'symbol|sentry'),
                ('verify', r'^verify|normalize artifact|bind verified|confirm uploaded'),
                ('dependencies', r'dependenc|pub get|checkout|resolve macos|precache'),
                ('preflight', r'^check|preflight|preview|validate'),
                ('tools', r'^setup|^install|^prepare|toolchain'),
                ('codegen', r'build_runner'),
            ] if re.search(pattern, name)), 'other')
            row['phases'][phase] = row['phases'].get(phase, 0) + seconds
        results.append(row)
    return results


def run_summary(*, timing=False):
    """Runs on the trusted default branch, including when a runner never started."""
    event = json.loads(Path(os.environ['GITHUB_EVENT_PATH']).read_bytes())
    run = event['workflow_run']
    repo = os.environ['GITHUB_REPOSITORY']
    if (run['path'] != '.github/workflows/release-package.yml' or run['event'] != 'workflow_dispatch'
            or run['head_repository']['full_name'] != repo or run['status'] != 'completed'
            or not re.fullmatch('[a-f0-9]{40}', run['head_sha'])):
        raise ValueError('Not a completed release')
    attempt = int(run['run_attempt'])
    number = int(run['id'])
    path = f'repos/{repo}/actions/runs/{number}/attempts/{attempt}/jobs?per_page=100'
    page = json.loads(subprocess.check_output(['gh', 'api', path], timeout=30))
    if len(page['jobs']) != page['total_count']:
        raise ValueError('Incomplete job list')
    lines = [f"### Release #{int(run['run_number'])}, attempt {attempt} · `{run['head_sha']}`", '']
    if timing:
        rows = timings(page['jobs'])
        write_json(DIRECTORY/'timing.json', dict(run=number, attempt=attempt, jobs=rows))
        lines += ['Seconds. Queue is job creation to start; package includes compilation.',
                  '', '| Job | Target | Queue | Total | Measured phases |', '|---|---|---:|---:|---|']
        for row in rows:
            parts = ', '.join(f'{key}: {value}' for key, value in row['phases'].items())
            lines.append(f"| {row['job']} | {row['target']} | {row['queue_seconds']} | "
                         f"{row['total_seconds']} | {parts} |")
        with Path(os.environ['GITHUB_STEP_SUMMARY']).open('a', encoding='utf-8') as stream:
            stream.write('\n'.join(lines) + '\n')
        return
    for job in page['jobs']:
        if job['conclusion'] != 'success':
            lines.append(f"{describe_job(job)} · [job {int(job['id'])}]"
                         f"(https://github.com/{repo}/actions/runs/{number}/job/{int(job['id'])})")
    if len(lines) == 2:
        lines.append('All jobs in this attempt succeeded.')
    with Path(os.environ['GITHUB_STEP_SUMMARY']).open('a', encoding='utf-8') as stream:
        stream.write('\n'.join(lines) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=['early', 'ready', 'failure', 'summary', 'timing'])
    parser.add_argument('--platform', choices=HOST)
    parser.add_argument('--arch', choices=['', 'amd64', 'arm64'], default='')
    args = parser.parse_args()
    if args.stage in ('summary', 'timing'):
        run_summary(timing=args.stage == 'timing')
        return 0
    if not args.platform:
        parser.error('--platform required')
    if args.stage == 'failure':
        report = cold_failure(Path('build/distributor-preflight'))
        if report:
            print('::error::Cold preflight: ' + json.dumps(report))
            write_json(DIRECTORY / 'failure.json', report)
        return 0
    report = snapshot(args.platform, args.arch, ready=args.stage == 'ready')
    write_json(DIRECTORY / (args.stage + '.json'), report)
    print('Release host: ' + json.dumps(report))
    return int(bool(report['errors']))


if __name__ == '__main__':
    raise SystemExit(main())
