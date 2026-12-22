#!/usr/bin/env python3
"""Run Flutter unit/widget checks without compiling native application assets."""
from contextlib import contextmanager
from pathlib import Path
import re
import os
import shutil
import signal
import subprocess
import sys


def replace_if_unchanged(path, expected, replacement):
    # Check and update the same open file. Reopening for writing could truncate
    # an editor's replacement between the comparison and the write.
    with path.open('r+b') as stream:
        if stream.read() != expected:
            raise RuntimeError('Pubspec changed during checks; refusing to overwrite it')
        stream.seek(0)
        stream.write(replacement)
        stream.truncate()


@contextmanager
def without_native_builds(path):
    original = path.read_bytes()
    pattern = rb'(?m)^(    (?:setup|rust_api):\r?\n      build_assets: )true(\r?)$'
    updated, count = re.subn(pattern, rb'\1false\2', original)
    if count != 2: raise RuntimeError('Expected two enabled native build hooks')
    replace_if_unchanged(path, original, updated)
    try:
        yield
    finally:
        replace_if_unchanged(path, updated, original)


def command(arguments, *, environment=None, windows=None):
    environment = os.environ if environment is None else environment
    windows = os.name == 'nt' if windows is None else windows
    if windows:
        # Run the same prepared Flutter tool using an executable, not a .bat
        # interpreted by cmd.exe. Keep Unicode, spaces and metacharacters as argv.
        root = environment.get('FLUTTER_ROOT')
        if not root:
            launcher = shutil.which('flutter', path=environment.get('PATH'))
            if not launcher:
                raise RuntimeError('Flutter launcher unavailable; prepare the pinned SDK')
            root = str(Path(launcher).parent.parent)
        root = Path(root)
        dart = root/'bin/cache/dart-sdk/bin/dart.exe'
        snapshot = root/'bin/cache/flutter_tools.snapshot'
        if not dart.is_file() or not snapshot.is_file():
            raise RuntimeError('Prepared Flutter Dart executable or tools snapshot missing')
        return [str(dart), str(snapshot), 'test', *arguments]
    launcher = shutil.which('flutter', path=environment.get('PATH'))
    if not launcher:
        raise RuntimeError('Flutter launcher unavailable; prepare the pinned SDK')
    return [launcher, 'test', *arguments]


def run_owned(invocation, cancelled):
    """Keep live Flutter output and limit cancellation to our process tree."""
    job = process = None
    options = {'start_new_session': True}
    if os.name == 'nt':
        from pub_get_retry import WindowsJob
        # Gate the launcher until the kill-on-close Job owns it. A fast child
        # must not escape by spawning Flutter before AssignProcessToJobObject.
        gate = ("import subprocess,sys\n"
                "if sys.stdin.buffer.readline() != b'launch\\n': sys.exit(125)\n"
                "sys.exit(subprocess.call(sys.argv[1:], stdin=subprocess.DEVNULL))")
        invocation = [sys.executable, '-c', gate, *invocation]
        options = {'creationflags': subprocess.CREATE_NEW_PROCESS_GROUP, 'stdin': subprocess.PIPE}
        job = WindowsJob()
    try:
        if cancelled():
            return 128 + cancelled()
        process = subprocess.Popen(invocation, **options)
        if job is not None:
            with process.stdin:
                job.assign(process)
                if not cancelled():
                    process.stdin.write(b'launch\n')
        while not cancelled():
            try:
                return process.wait(timeout=.1)
            except subprocess.TimeoutExpired:
                continue
        return 128 + cancelled()
    finally:
        if job is not None:
            try:
                if process is not None and process.returncode is None:
                    if not job.stop():
                        raise RuntimeError('Failed to terminate Flutter job')
                    process.wait(timeout=3)
            finally:
                job.close()
        elif process is not None and (cancelled() or process.returncode is None):
            # Only the session we started belongs to this check. Kill remaining
            # descendants even if the group leader exited during cancellation.
            for sig in (signal.SIGTERM, signal.SIGKILL):
                try:
                    os.killpg(process.pid, sig)
                except ProcessLookupError:
                    break
                try:
                    process.wait(timeout=.2)
                except subprocess.TimeoutExpired:
                    pass
            process.wait(timeout=3)


def main(argv=None):
    arguments = sys.argv[1:] if argv is None else argv
    if not arguments: raise SystemExit('Pass Flutter test paths/options')
    received = 0
    def cancel(signum, _frame):
        nonlocal received
        received = received or signum

    handlers = {}
    code = 0
    try:
        signals = [signal.SIGINT, signal.SIGTERM]
        if hasattr(signal, 'SIGBREAK'):
            signals.append(signal.SIGBREAK)
        for sig in signals:
            handlers[sig] = signal.signal(sig, cancel)
        invocation = command(arguments)
        with without_native_builds(Path('pubspec.yaml')):
            code = run_owned(invocation, lambda: received)
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print('Flutter checks failed: '+str(error), file=sys.stderr)
        code = code or 1
    finally:
        for sig, previous in handlers.items():
            signal.signal(sig, previous)
    return 128 + received if received else code


if __name__ == '__main__': raise SystemExit(main())
