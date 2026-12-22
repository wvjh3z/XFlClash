"""Offline tests of the release SDK and Gradle download recovery boundaries."""
import os
import signal
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tool'))
sys.path.insert(0, str(Path(__file__).parent))
import agp_fixture_runner as agp
import pub_get_retry
import sdk_download


CENTRAL = ("[pub-get output] > Could not GET 'https://repo.maven.apache.org/maven2/example/module/1/module-1.pom'.\n"
           "[pub-get output]    > Received status code 429 from server: Too Many Requests")


class DependencyRecoveryTests(unittest.TestCase):
    def test_retry_launch_failure_preserves_first_exit_and_redacts_exception(self):
        def execute(argv, cwd, env, **kwargs):
            if '--init-script' in argv:
                raise OSError('private-launch-path')
            kwargs['emit'](CENTRAL)
            return 17, {'outcome': 'failed', 'attempts': [{'reason': 'exit', 'permanent': []}]}

        with mock.patch.object(agp, 'execute_cancellable', side_effect=execute):
            code, output = agp.run_agp_fixture(['gradle', 'help'], Path.cwd(), 30)
        self.assertEqual(code, 17)
        self.assertIn(CENTRAL, output)
        self.assertIn('OSError', output)
        self.assertNotIn('private-launch-path', output)

    def test_only_confirmed_central_rate_limit_gets_one_remaining_budget_attempt(self):
        for log, duration, recovered, retry in (
            (CENTRAL, 5, True, True), (CENTRAL, 5, False, True),
            (CENTRAL, 30, True, False), (CENTRAL.replace('GET', 'HEAD'), 3, True, True),
            (CENTRAL.replace('repo.maven.apache.org', 'plugins.gradle.org'), 2, True, False),
            (CENTRAL.replace('module-1.pom', 'unknown.pom'), 2, True, False),
            (CENTRAL + '\nDependency verification failed', 1, True, False),
            (CENTRAL + '\nReceived status code 401', 1, True, False),
            ('WRONG_VERSION: brand_bRelease', 1, True, False),
        ):
            with self.subTest(log=log, duration=duration, recovered=recovered):
                attempts = []
                def runner(argv, cwd, env, **kwargs):
                    attempts.append((argv, kwargs['total_timeout']))
                    first = len(attempts) == 1
                    kwargs['emit'](log if first else 'second attempt output')
                    code = 1 if first else (0 if recovered else 23)
                    return code, {'outcome': 'failed' if code else 'success',
                                  'attempts': [{'reason': 'exit', 'permanent': []}]}
                with mock.patch.object(agp, 'execute_cancellable', side_effect=runner), \
                     mock.patch.object(agp.time, 'monotonic', side_effect=[100, 100 + duration]), \
                     mock.patch.object(agp, 'retain_working_mirror') as retain:
                    code, output = agp.run_agp_fixture(['gradle', 'help'], Path.cwd(), 30)
                self.assertEqual(len(attempts), 2 if retry else 1)
                self.assertEqual(code, 0 if retry and recovered else 1)
                self.assertEqual(retain.called, retry and recovered)
                if retry:
                    self.assertEqual(attempts[1][0][:2], ['gradle', '--init-script'])
                    self.assertEqual(attempts[1][0][3:], ['help'])
                    self.assertEqual(attempts[1][1], 30-duration)
                    self.assertIn('second attempt output', output)
                    if not recovered:
                        self.assertIn(log, output)
                        self.assertIn('mirror exit 23', output)

    def test_only_release_runner_private_home_retains_mirror(self):
        with tempfile.TemporaryDirectory() as temp:
            home = Path(temp) / 'xflclash-android-gradle'
            with mock.patch.dict(os.environ, {'GITHUB_ACTIONS': 'true', 'RUNNER_TEMP': temp,
                                              'GRADLE_USER_HOME': temp}):
                agp.retain_working_mirror()
                self.assertFalse((Path(temp) / 'init.d').exists())
                os.environ['GRADLE_USER_HOME'] = str(home)
                agp.retain_working_mirror()
                self.assertEqual((home/'init.d'/agp.MIRROR_INIT.name).read_bytes(), agp.MIRROR_INIT.read_bytes())

    def test_sdk_fetch_uses_real_retry_engine_without_replaying_permanent_errors(self):
        for output, count in [('HTTP response code: 429', 2),
                              ('429 Too Many Requests\nchecksum failed', 1),
                              ('certificate verify failed\n429 Too Many Requests', 1), ('bad target', 1)]:
            with self.subTest(output=output), tempfile.TemporaryDirectory() as temp:
                marker = Path(temp) / 'calls'
                script = ("from pathlib import Path; import sys; p=Path(sys.argv[1]); "
                          "n=int(p.read_text()) if p.exists() else 0; p.write_text(str(n+1)); "
                          "print(sys.argv[2]); sys.exit(0 if n else 1)")
                def execute(*args, **kwargs):
                    self.assertEqual(kwargs['attempts'], 2)
                    self.assertEqual(kwargs['total_timeout'], 10)
                    self.assertGreater(kwargs['attempt_timeout'], 0)
                    self.assertLess(2 * kwargs['attempt_timeout'] + sum(kwargs['delays']), 10)
                    return pub_get_retry.execute(*args, **{**kwargs, 'delays': (0,), 'emit': lambda _: None})
                with mock.patch.object(sdk_download, 'execute_cancellable', side_effect=execute):
                    command = [sys.executable, '-c', script, str(marker), output]
                    if count == 2:
                        sdk_download.fetch(command, 10)
                    else:
                        with self.assertRaises(RuntimeError):
                            sdk_download.fetch(command, 10)
                self.assertEqual(marker.read_text(), str(count))

    def test_sdk_first_timeout_leaves_a_full_retry_after_backoff_and_cleanup(self):
        for budget, limit in ((120, 50), (600, 290)):
            with self.subTest(budget=budget), mock.patch.object(pub_get_retry, 'time') as clock:
                now = 0
                def advance(seconds):
                    nonlocal now
                    now += seconds
                clock.monotonic.side_effect = lambda: now
                clock.sleep.side_effect = advance
                starts = []
                def attempt(command, cwd, environment, timeout, *_):
                    starts.append(now)
                    self.assertEqual(timeout, limit)
                    first = len(starts) == 1
                    advance(timeout + 3 if first else timeout - 1)
                    return {'reason': 'attempt_timeout' if first else 'exit',
                            'exit_code': 124 if first else 0, 'cleanup_succeeded': True,
                            'network': [], 'permanent': []}
                with mock.patch.object(pub_get_retry, 'attempt', side_effect=attempt):
                    sdk_download.fetch(['sdk-fixture'], budget)
                self.assertEqual(starts, [0, limit + 3 + 10])
                self.assertLess(now, budget)

    def test_cancelled_fetch_restores_handler_and_cannot_retry(self):
        previous = signal.getsignal(signal.SIGTERM)
        def stop(*_, cancelled, **kwargs):
            signal.getsignal(signal.SIGTERM)(signal.SIGTERM, None)
            self.assertEqual(cancelled(), signal.SIGTERM)
            return 143, {'outcome': 'cancelled'}
        with mock.patch.object(pub_get_retry, 'execute', side_effect=stop) as runner:
            with self.assertRaises(SystemExit) as stopped:
                sdk_download.fetch(['rustup', 'target', 'add', 'fixture'], 60)
            self.assertEqual(stopped.exception.code, 128 + signal.SIGTERM)
            runner.assert_called_once()
        self.assertIs(signal.getsignal(signal.SIGTERM), previous)


if __name__ == '__main__':
    unittest.main()
