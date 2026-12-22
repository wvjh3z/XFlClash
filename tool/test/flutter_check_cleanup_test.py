"""Use disposable pubspecs and Python children only. Never invoke Flutter."""
from contextlib import chdir
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

TOOL = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOL))
import flutter_check as checks

ORIGINAL = (b'hooks:\r\n  user_defines:\r\n    setup:\r\n      build_assets: true\r\n'
            b'    rust_api:\r\n      build_assets: true\r\n')
CHILD = '''
import signal, subprocess, sys, time
from pathlib import Path
assert Path('pubspec.yaml').read_bytes().count(b'build_assets: false') == 2
signal.signal(signal.SIGTERM, signal.SIG_IGN)
subprocess.Popen([sys.executable, '-c', """
import signal, time
from pathlib import Path
signal.signal(signal.SIGTERM, signal.SIG_IGN)
for i in range(500):
    Path('heartbeat').write_text(str(i))
    time.sleep(.02)
"""])
time.sleep(10)
'''
WRAPPER = '''
import sys
sys.path.insert(0, sys.argv[1])
import flutter_check
flutter_check.command = lambda args: [sys.executable, '-c', sys.argv[2]]
raise SystemExit(flutter_check.main(['--no-pub']))
'''


class CleanupTests(unittest.TestCase):
    @unittest.skipUnless(os.name == 'posix', 'POSIX external signal delivery')
    def test_signals_stop_process_group_and_respect_concurrent_change(self):
        for sig, changed in ((signal.SIGTERM, False), (signal.SIGINT, False), (signal.SIGTERM, True)):
            with self.subTest(sig=sig, changed=changed), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                path = root/'pubspec.yaml'
                path.write_bytes(ORIGINAL)
                heartbeat = root/'heartbeat'
                wrapper = subprocess.Popen([sys.executable, '-B', '-c', WRAPPER, str(TOOL), CHILD],
                                           cwd=root, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                try:
                    deadline = time.monotonic() + 5
                    while not heartbeat.exists() and wrapper.poll() is None and time.monotonic() < deadline:
                        time.sleep(.02)
                    self.assertTrue(heartbeat.exists())
                    if changed:
                        path.write_bytes(b'concurrent edit')
                    wrapper.send_signal(sig)
                    self.assertEqual(wrapper.wait(timeout=6), 128 + sig)
                    self.assertEqual(path.read_bytes(), b'concurrent edit' if changed else ORIGINAL)
                    last = heartbeat.read_bytes()
                    time.sleep(.15)
                    self.assertEqual(heartbeat.read_bytes(), last, 'descendant still running')
                finally:
                    if wrapper.poll() is None:
                        wrapper.kill()
                        wrapper.wait(timeout=3)

    def test_cancel_during_launch_restores_handlers_and_hooks(self):
        with tempfile.TemporaryDirectory() as tmp, chdir(tmp):
            path = Path('pubspec.yaml')
            path.write_bytes(ORIGINAL)
            handlers = {sig: signal.getsignal(sig) for sig in (signal.SIGTERM, signal.SIGINT)}
            launch = subprocess.Popen

            def cancel_on_launch(*args, **kwargs):
                child = launch(*args, **kwargs)
                signal.raise_signal(signal.SIGINT)
                return child

            with mock.patch.object(checks, 'command', return_value=[sys.executable, '-c', 'import time; time.sleep(8)']), \
                 mock.patch.object(checks.subprocess, 'Popen', side_effect=cancel_on_launch):
                self.assertEqual(checks.main(['test.dart']), 130)
            self.assertEqual(path.read_bytes(), ORIGINAL)
            self.assertEqual({sig: signal.getsignal(sig) for sig in handlers}, handlers)

    def test_windows_gate_only_opens_after_job_assignment(self):
        import pub_get_retry
        for assigned in (True, False):
            with self.subTest(assigned=assigned), mock.patch.object(checks, 'os') as host, \
                 mock.patch.object(checks.subprocess, 'CREATE_NEW_PROCESS_GROUP', 512, create=True), \
                 mock.patch.object(checks.subprocess, 'Popen') as launch, \
                 mock.patch.object(pub_get_retry, 'WindowsJob') as job_type:
                host.name = 'nt'
                child = launch.return_value
                child.returncode = None
                job = job_type.return_value
                state = []
                def assign(process):
                    self.assertIs(process, child)
                    child.stdin.write.assert_not_called()
                    if not assigned:
                        raise OSError('fixture: assignment failed')
                    state.append('assigned')
                job.assign.side_effect = assign
                child.stdin.write.side_effect = lambda _: state.append('released')
                if assigned:
                    self.assertEqual(checks.run_owned(['fake'], lambda: 15 if 'released' in state else 0), 143)
                    self.assertEqual(state, ['assigned', 'released'])
                else:
                    with self.assertRaisesRegex(OSError, 'assignment failed'):
                        checks.run_owned(['fake'], lambda: 0)
                    child.stdin.write.assert_not_called()
                job.stop.assert_called_once()
                job.close.assert_called_once()
                child.wait.assert_called_once_with(timeout=3)

    def test_concurrent_edit_never_overwritten_on_success_or_failure(self):
        for code in (0, 37):
            with self.subTest(code=code), tempfile.TemporaryDirectory() as tmp, chdir(tmp):
                path = Path('pubspec.yaml')
                path.write_bytes(ORIGINAL)
                edit = f"from pathlib import Path; Path('pubspec.yaml').write_bytes(b'editor'); exit({code})"
                with mock.patch.object(checks, 'command', return_value=[sys.executable, '-c', edit]):
                    self.assertEqual(checks.main(['test.dart']), code or 1)
                self.assertEqual(path.read_bytes(), b'editor')


if __name__ == '__main__':
    unittest.main()
