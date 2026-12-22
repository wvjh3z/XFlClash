"""Execute the shipped restart script with harmless processes; no app builds."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

ROOT=Path(__file__).resolve().parents[2]
SCRIPT=re.search(r"const xbAppImageRestartScript = r'''(.*?)''';",(ROOT/'lib/xboard/services/xb_appimage_restart.dart').read_text(),re.S)[1]

@unittest.skipUnless(sys.platform=='linux','Linux proc identity')
class AppImageRestartTests(unittest.TestCase):
    def test_bash_exec_return_without_exit_trap(self):
        # Bash 5.1 clears EXIT on a failed exec, even with execfail. Reproduce
        # that loss on newer hosts too, without changing how exec itself runs.
        bash = os.environ.get('XFLCLASH_TEST_BASH', '/bin/bash')
        if not Path(bash).is_file() and 'XFLCLASH_TEST_BASH' not in os.environ:
            self.skipTest('requires Bash')
        self.assertTrue(Path(bash).is_file(), 'XFLCLASH_TEST_BASH must name an installed Bash')
        self.assertEqual(SCRIPT.count('trap recover_launch 0'), 1)
        for lose_trap in (False, True):
            script = SCRIPT.replace('trap recover_launch 0', 'trap - 0') if lose_trap else SCRIPT
            for case in ('truncated', 'missing-interpreter', 'exit126', 'exit127', 'both-invalid'):
                with self.subTest(case=case, lose_trap=lose_trap), tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    control = root / 'control'
                    control.mkdir()
                    (control / 'commit').touch()
                    target = root / 'current image'
                    backup = root / 'old image'
                    marker = root / 'started'
                    broken = b'\x7fELF\x00\x01\x02\x03'
                    old = broken if case == 'both-invalid' else b'#!/bin/sh\nprintf old >> started\n'
                    new = broken
                    if case == 'missing-interpreter':
                        new = b'#!/nonexistent/xb-fixture\n'
                    elif case.startswith('exit'):
                        new = f'#!/bin/sh\nprintf new >> started\nexit {case[4:]}\n'.encode()
                    for path, data in ((target, new), (backup, old)):
                        path.write_bytes(data)
                        path.chmod(0o700)
                    # The sixth argument pins the replacement as in production.
                    result = subprocess.run(
                        ['sh', '-c', script, 'fixture', str(os.getpid()), '0',
                         target, control / 'ready', backup, target],
                        executable=bash, cwd=root, capture_output=True, timeout=10)
                    log = root / 'old image.restart.log'
                    self.assertEqual(backup.read_bytes(), old)
                    if case.startswith('exit'):
                        self.assertEqual(result.returncode, int(case[4:]))
                        self.assertEqual(marker.read_text(), 'new')
                        self.assertEqual(target.read_bytes(), new)
                        self.assertFalse(log.exists())
                    else:
                        self.assertTrue(log.is_file(), result.returncode)
                        events = log.read_text()
                        self.assertEqual(events.count('replacement_exec_failed='), 1)
                        self.assertRegex(events, r'(?m)^replacement_exec_failed=12[67]$')
                        self.assertEqual(events.count('previous_image_restored'), 1)
                        self.assertEqual(target.read_bytes(), old)
                        if case == 'both-invalid':
                            self.assertNotEqual(result.returncode, 0)
                            self.assertFalse(marker.exists())
                        else:
                            self.assertEqual(result.returncode, 0)
                            self.assertEqual(marker.read_text(), 'old')

    def test_exec_failure_is_not_an_application_exit(self):
        # CI and users may have different /bin/sh implementations.
        shells = ['/bin/sh'] + [s for s in ('/bin/bash', '/bin/dash') if Path(s).is_file()]
        if os.environ.get('XFLCLASH_TEST_BASH'):
            shells.append(os.environ['XFLCLASH_TEST_BASH'])
        for shell in shells:
            for case in ('truncated', 'missing', 'blocked', 'exit126', 'exit127'):
                with self.subTest(shell=shell, case=case), tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    control = root / 'control'
                    control.mkdir()
                    (control / 'commit').touch()
                    target = root / "新版 ' app.AppImage"
                    backup = root / 'previous.AppImage'
                    marker = root / 'started'
                    old = b'#!/bin/sh\nprintf old >> started\n'
                    backup.write_bytes(old)
                    backup.chmod(0o700)
                    if case == 'blocked':
                        target.mkdir()
                        (target / 'keep').touch()
                    elif case == 'truncated':
                        target.write_bytes(b'\x7fELF\x00\x01\x02\x03')
                        target.chmod(0o700)
                    elif case.startswith('exit'):
                        new = f'#!/bin/sh\nprintf new >> started\nexit {case[4:]}\n'.encode()
                        target.write_bytes(new)
                        target.chmod(0o700)
                    # Invalidate the parent identity without killing any process.
                    result = subprocess.run(
                        [shell, '-c', SCRIPT, 'fixture', str(os.getpid()), '0',
                         target, control / 'ready', backup], cwd=root, timeout=10,
                        capture_output=True,
                    )
                    self.assertEqual(backup.read_bytes(), old)
                    log = root / 'previous.AppImage.restart.log'
                    if case.startswith('exit'):
                        self.assertEqual(result.returncode, int(case[4:]))
                        self.assertEqual(target.read_bytes(), new)
                        self.assertEqual(marker.read_text(), 'new')
                        self.assertFalse(log.exists())
                    elif case == 'blocked':
                        self.assertNotEqual(result.returncode, 0)
                        self.assertTrue((target / 'keep').exists())
                        self.assertFalse(marker.exists())
                        self.assertTrue(log.is_file(), result.stderr)
                        self.assertIn('restore_failed', log.read_text())
                    else:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertEqual(target.read_bytes(), old)
                        self.assertTrue(os.access(target, os.X_OK))
                        self.assertEqual(marker.read_text(), 'old')
                        self.assertIn('previous_image_restored', log.read_text())

    def test_brand_paths_wait_for_exact_old_process(self):
        for brand in ('OmoFly','袋鼠加速'):
            with self.subTest(brand=brand), tempfile.TemporaryDirectory() as tmp:
                root=Path(tmp); marker=root/'launched'; control=root/'control';control.mkdir();ready=control/'ready'
                target=root/(brand+" ' app.AppImage")
                target.write_text('#!/bin/sh\nprintf launched > "'+str(marker)+'"\n');target.chmod(0o700)
                parent=subprocess.Popen([sys.executable,'-c','import sys; sys.stdin.read()'],stdin=subprocess.PIPE)
                waiter=None
                try:
                    stat=Path(f'/proc/{parent.pid}/stat').read_text().rsplit(') ',1)[1].split()[19]
                    waiter=subprocess.Popen(['/bin/sh','-c',SCRIPT,'fixture',str(parent.pid),stat,str(target),str(ready)])
                    deadline=time.monotonic()+10
                    while not ready.exists():
                        self.assertIsNone(waiter.poll())
                        self.assertLess(time.monotonic(),deadline)
                        time.sleep(.01)
                    self.assertFalse(marker.exists())
                    (control/'commit').write_text('commit')
                    parent.communicate(timeout=10)
                    self.assertEqual(waiter.wait(timeout=10),0)
                    self.assertEqual(marker.read_text(),'launched')
                finally:
                    if parent.poll() is None:parent.kill();parent.wait()
                    if waiter is not None and waiter.poll() is None:waiter.kill();waiter.wait()

    def test_live_parent_timeout_never_launches_or_kills_parent(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);control=root/'control';control.mkdir();(control/'commit').write_text('commit');sleep=root/'sleep';sleep.write_text('#!/bin/sh\nexit 0\n');sleep.chmod(0o700);(root/'rm').symlink_to('/bin/rm')
            marker=root/'bad';target=root/'target';target.write_text('#!/bin/sh\ntouch "'+str(marker)+'"\n');target.chmod(0o700)
            pid=os.getpid();start=Path(f'/proc/{pid}/stat').read_text().rsplit(') ',1)[1].split()[19]
            r=subprocess.run(['/bin/sh','-c',SCRIPT,'fixture',str(pid),start,str(target),str(control/'ready')],env={**os.environ,'PATH':str(root)},timeout=10)
            self.assertEqual(r.returncode,124);self.assertFalse(marker.exists())
            os.kill(pid,0)

    def test_cancelled_waiter_never_launches_even_after_commit(self):
        for committed in (False, True):
            with self.subTest(committed=committed), tempfile.TemporaryDirectory() as tmp:
                root=Path(tmp);control=root/'control';control.mkdir();marker=root/'launched'
                target=root/'target';target.write_text('#!/bin/sh\nprintf launched > "'+str(marker)+'"\n');target.chmod(0o700)
                pid=os.getpid();start=Path(f'/proc/{pid}/stat').read_text().rsplit(') ',1)[1].split()[19]
                waiter=subprocess.Popen(['/bin/sh','-c',SCRIPT,'fixture',str(pid),start,str(target),str(control/'ready')])
                try:
                    deadline=time.monotonic()+10
                    while not (control/'ready').exists():
                        self.assertIsNone(waiter.poll());self.assertLess(time.monotonic(),deadline);time.sleep(.01)
                    if committed:(control/'commit').write_text('commit')
                    shutil.rmtree(control)
                    self.assertEqual(waiter.wait(timeout=10),125)
                    self.assertFalse(marker.exists());os.kill(pid,0)
                finally:
                    if waiter.poll() is None:waiter.kill();waiter.wait()

    def test_missing_host_tools_fail_before_readiness(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);control=root/'control';control.mkdir();ready=control/'ready'
            pid=os.getpid();start=Path(f'/proc/{pid}/stat').read_text().rsplit(') ',1)[1].split()[19]
            result=subprocess.run(['/bin/sh','-c',SCRIPT,'fixture',str(pid),start,'/bin/true',str(ready)],
                                  env={**os.environ,'PATH':str(root/'missing')},capture_output=True,timeout=10)
            self.assertNotEqual(result.returncode,0)
            self.assertFalse(ready.exists())
            self.assertFalse((control/'accepted').exists())

    def test_pid_reuse_does_not_wait_for_unrelated_instance(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);control=root/'control';control.mkdir();(control/'commit').write_text('commit')
            r=subprocess.run(['/bin/sh','-c',SCRIPT,'fixture',str(os.getpid()),'0','/bin/true',str(control/'ready')],timeout=10)
            self.assertEqual(r.returncode,0)

if __name__=='__main__':unittest.main()
