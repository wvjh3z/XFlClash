"""Run real Android Gradle fixtures; recover once from Maven Central throttling."""
import os
from pathlib import Path
import re
import tempfile
import time

from pub_get_retry import execute_cancellable


MIRROR_INIT = Path(__file__).resolve().with_name('maven_central_mirror.init.gradle')
CENTRAL_429 = re.compile(
    r"Could not (?:GET|HEAD) 'https://repo\.maven\.apache\.org/maven2/[^'\s]+'\."
    r"(?:[ \t]*\n\[pub-get output\])?[ \t>]*Received status code 429\b", re.I)
PERMANENT = re.compile(
    r'dependency verification failed|checksum|PKIX path building failed|'
    r'Received status code (?:401|403|404)\b|compilation failed|assertion failed', re.I)


def run_agp_fixture(command, project, timeout):
    argv = list(map(str, command))
    deadline = time.monotonic() + timeout

    def attempt(args, budget):
        lines = []
        code, report = execute_cancellable(args, project, os.environ, attempts=1, attempt_timeout=budget,
                                           total_timeout=budget, emit=lines.append)
        return code, '\n'.join(lines), report

    code, output, report = attempt(argv, timeout)
    remaining = deadline - time.monotonic()
    if (code and report['outcome'] == 'failed' and report['attempts'][-1]['reason'] == 'exit'
            and not report['attempts'][-1]['permanent'] and remaining >= 1
            and CENTRAL_429.search(output) and not PERMANENT.search(output)):
        print('Gradle fixture: Maven Central HTTP 429; using its HTTPS mirror once within the original timeout',
              flush=True)
        code, output, _ = attempt([argv[0], '--init-script', str(MIRROR_INIT), *argv[1:]], remaining)
        if code == 0:
            retain_working_mirror()
    return code, output


def retain_working_mirror():
    # Only the release job's private cache: never change a developer's Gradle
    # config. Packaging should reuse the repository which actually recovered.
    runner_temp = os.environ.get('RUNNER_TEMP')
    if not runner_temp or os.environ.get('GITHUB_ACTIONS') != 'true':
        return
    home = Path(runner_temp) / 'xflclash-android-gradle'
    if os.environ.get('GRADLE_USER_HOME') != str(home):
        return
    folder = home / 'init.d'
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=folder, delete=False) as staged:
        staged.write(MIRROR_INIT.read_bytes())
    os.replace(staged.name, folder / MIRROR_INIT.name)
