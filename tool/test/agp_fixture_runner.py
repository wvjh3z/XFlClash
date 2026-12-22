"""Run Android Gradle preflights; recover once from Maven Central throttling."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time

from pub_get_retry import execute_cancellable


MIRROR_INIT = Path(__file__).resolve().with_name('maven_central_mirror.init.gradle')
CENTRAL_429 = re.compile(
    r"Could not (?:GET|HEAD) 'https://repo\.maven\.apache\.org/maven2/(?P<path>[^'\s]+)'\."
    r"(?:[ \t]*\r?\n(?:\[pub-get output\])?)?[ \t>]*Received status code 429\b", re.I)
PERMANENT = re.compile(
    r'dependency verification failed|checksum|PKIX path building failed|SSLHandshakeException|'
    r'Received status code (?:401|403|404|407)\b|compilation failed|assertion failed', re.I)


def throttled_versions(output):
    """Only exact, literal Maven versions; never turn log text into Groovy or a selector."""
    versions = set()
    for match in CENTRAL_429.finditer(output):
        parts = match['path'].split('/')
        if len(parts) < 4:
            continue
        *group, module, version, name = parts
        if not all(re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_-]*', part) for part in group):
            continue
        if not all(re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]*', part) for part in (module, version)):
            continue
        if module.endswith('.gradle.plugin') or version.startswith('latest.'):
            continue
        if name in (f'{module}-{version}.{ext}' for ext in ('pom', 'module', 'jar', 'aar')):
            versions.add(('.'.join(group), module, version))
    return sorted(versions)


def job_mirror():
    runner_temp = os.environ.get('RUNNER_TEMP')
    if not runner_temp or os.environ.get('GITHUB_ACTIONS') != 'true':
        return None
    home = Path(runner_temp) / 'xflclash-android-gradle'
    script = home / 'init.d' / MIRROR_INIT.name
    if (not home.is_absolute() or os.environ.get('GRADLE_USER_HOME') != str(home)
            or home.is_symlink() or script.parent.is_symlink() or script.is_symlink()):
        return None
    return script


def recovery_script(output, folder):
    versions = set(throttled_versions(output))
    # Each successful fallback must retain earlier confirmed coordinates too.
    # Re-validate values as literals rather than copying executable script text.
    previous = job_mirror()
    if previous and previous.is_file():
        line = next(l for l in previous.read_text(encoding='utf-8').splitlines()
                    if l.startswith('def throttled = '))
        for group, module, version in json.loads(line.split(' = ', 1)[1]):
            if not (re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_][A-Za-z0-9_-]*)*', group)
                    and all(re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]*', v) for v in (module, version))
                    and not module.endswith('.gradle.plugin') and not version.startswith('latest.')):
                raise ValueError('Invalid retained Maven coordinate')
            versions.add((group, module, version))
    if not versions:
        return MIRROR_INIT
    script = folder / MIRROR_INIT.name
    template = MIRROR_INIT.read_text(encoding='utf-8')
    script.write_text(template.replace('def throttled = []', 'def throttled = ' + json.dumps(sorted(versions))),
                      encoding='utf-8')
    return script


def run_agp_fixture(command, project, timeout):
    argv = list(map(str, command))
    deadline = time.monotonic() + timeout

    def attempt(args, budget):
        lines = []
        code, report = execute_cancellable(args, project, os.environ, attempts=1, attempt_timeout=budget,
                                           total_timeout=budget, emit=lines.append)
        return code, '\n'.join(lines), report

    code, output, report = attempt(argv, timeout)
    if (not code or report['outcome'] != 'failed' or report['attempts'][-1]['reason'] != 'exit'
            or report['attempts'][-1]['permanent'] or not throttled_versions(output)
            or PERMANENT.search(output)):
        return code, output
    with tempfile.TemporaryDirectory(prefix='gradle-mirror-') as tmp:
        script = recovery_script(output, Path(tmp))
        remaining = deadline - time.monotonic()
        if remaining < 1:
            return code, output
        print('Gradle: Maven Central HTTP 429; using its HTTPS mirror once within the original timeout',
              flush=True)
        try:
            retry_code, retry_output, _ = attempt([argv[0], '--init-script', str(script), *argv[1:]], remaining)
        except (OSError, subprocess.SubprocessError) as error:
            return code, f'{output}\nGradle mirror failed: {type(error).__name__} (original exit {code})'
        if retry_code:
            return code, (f'Gradle original exit {code}\n{output}\n'
                          f'Gradle mirror exit {retry_code}\n{retry_output}')
        retain_working_mirror(script)
        return 0, retry_output


def retain_working_mirror(script=MIRROR_INIT):
    # Only the release job's private cache: never change a developer's Gradle
    # config. Packaging should reuse the repository which actually recovered.
    destination = job_mirror()
    if destination is None:
        return
    folder = destination.parent
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=folder, delete=False) as staged:
        staged.write(script.read_bytes())
    os.replace(staged.name, destination)
