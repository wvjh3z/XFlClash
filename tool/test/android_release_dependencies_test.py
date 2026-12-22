"""Offline Android release dependency preflight tests, with no brand or signing data."""
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile
import unittest
from unittest import mock
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tool'))
import android_release_dependencies as release
import agp_fixture_runner as runner


def limited(path, method='GET'):
    return (f"Could not {method} 'https://repo.maven.apache.org/maven2/{path}'.\n"
            "[pub-get output] > Received status code 429 from server: Too Many Requests")


class ReleaseDependencyTests(unittest.TestCase):
    def test_isolated_android_scripts_without_signing_or_brand_inputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / 'source'
            for name in ('android/settings.gradle.kts', 'android/build.gradle.kts',
                         'android/gradle.properties', 'android/app/build.gradle.kts',
                         'android/gradle/libs.versions.toml', 'tool/gradle/android_plugin_compat.gradle',
                         'tool/android_version_policy.json', 'build_config.yaml', 'pubspec.yaml',
                         'android/core/build.gradle.kts'):
                target = source / name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / name, target)
            for name in ('.flutter-plugins-dependencies', 'android/gradle/verification-metadata.xml',
                         'android/app/gradle.lockfile'):
                (source / name).write_text('fixture')
            for name in ('android/local.properties', 'android/app/keystore.jks',
                         'flavors/brand_a/flavor.yaml', 'env.json'):
                (source / name).mkdir(parents=True)
            project = release.stage_project(source, root / 'private', '/sdk', '/flutter')
            self.assertEqual((project / 'local.properties').read_text(), 'sdk.dir=/sdk\nflutter.sdk=/flutter\n')
            self.assertFalse((project / 'app/keystore.jks').exists())
            self.assertFalse((project.parent / 'flavors').exists())
            self.assertEqual((project / 'gradle/verification-metadata.xml').read_text(), 'fixture')
            self.assertEqual((project / 'app/gradle.lockfile').read_text(), 'fixture')
            self.assertEqual((project / 'core/build.gradle.kts').read_bytes(),
                             (ROOT / 'android/core/build.gradle.kts').read_bytes())

    def test_release_command_and_budget(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(release, 'run_agp_fixture') as run:
            project = Path(tmp) / 'android'
            for flavor in release.FLAVORS:
                release.resolve('gradle', project, flavor)
                run.assert_called_with(
                    ['gradle', '--no-daemon', '--console=plain', '--no-configuration-cache',
                     '--init-script', project.parent / 'resolve.init.gradle', '-Psplit-per-abi=true',
                     '-Ptarget-platform=android-arm,android-arm64', '-PxflclashBrand=' + flavor,
                     'resolveXflclashReleaseDependencies'], project, timeout=600)
            with self.assertRaises(ValueError):
                release.resolve('gradle', project, 'brand_a:assembleRelease')
            self.assertEqual(run.call_count, 2)

    def test_only_confirmed_literal_versions_from_central(self):
        logs = [
            limited('test/group/lib/1.2/lib-1.2.module', 'HEAD'),
            limited('test/group/lib/1.2/lib-1.2.jar'),
            limited('other/parent/2/parent-2.pom'),
            limited('foo/bar/1/bar-1.jar').replace('repo.maven.apache.org', 'plugins.gradle.org'),
            limited('foo/bar/1/bar-1.jar').replace('429', '500'),
            limited('foo/bar/1/bar-1.jar', 'POST'),
            limited('foo/bar/+/bar-+.jar'),
            limited('foo/bar/latest.release/bar-latest.release.jar'),
            limited('foo/foo.gradle.plugin/1/foo.gradle.plugin-1.pom'),
            limited('foo/$bar/1/$bar-1.pom'),
            limited('foo/lib/2/different-2.jar'),
            limited('unknown.pom'),
        ]
        self.assertEqual(runner.throttled_versions('\n'.join(logs)),
                         [('other', 'parent', '2'), ('test.group', 'lib', '1.2')])

    def test_mirror_persistence_and_permanent_failures(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp) / 'xflclash-android-gradle'
            with mock.patch.dict(os.environ, GITHUB_ACTIONS='true', RUNNER_TEMP=tmp,
                                 GRADLE_USER_HOME=str(home)):
                for extra, success, count in (('SSLHandshakeException', True, 1),
                                              ('checksum verification failed', True, 1),
                                              ('', False, 2), ('', True, 2)):
                    calls = []

                    def execute(args, cwd, env, **options):
                        calls.append(args)
                        if len(calls) == 1:
                            options['emit'](limited('example/leaf/3/leaf-3.pom') + '\n' + extra)
                        code = int(len(calls) == 1 or not success)
                        return code, {'outcome': 'failed' if code else 'success',
                                      'attempts': [{'reason': 'exit', 'permanent': []}]}

                    with mock.patch.object(runner, 'execute_cancellable', side_effect=execute):
                        code, _ = release.resolve('gradle', Path(tmp) / 'android', 'brand_b')
                    self.assertEqual(len(calls), count)
                    retained = home / 'init.d' / runner.MIRROR_INIT.name
                    self.assertEqual(retained.exists(), code == 0)
                    if code == 0:
                        self.assertIn('["example", "leaf", "3"]', retained.read_text())
                        self.assertEqual(calls[0][1:], calls[1][3:])
                        second = runner.recovery_script(limited('example/other/4/other-4.jar'), Path(tmp))
                        runner.retain_working_mirror(second)
                        self.assertIn('["example", "leaf", "3"]', retained.read_text())
                        self.assertIn('["example", "other", "4"]', retained.read_text())

    def test_release_resolution_accumulates_only_new_429s_under_one_deadline(self):
        # A65: Central exposed one previously unseen coordinate at each retry.
        coords = [('kotlin-gradle-plugins-bom', '2.2.20'), ('kotlin-gradle-plugins-bom', '2.4.10'),
                  ('kotlin-gradle-plugin-api', '2.4.10'), ('kotlin-stdlib', '2.4.10')]
        coords += [(f'fixture-{i}', '1') for i in range(5)]
        hits = [limited(f'org/jetbrains/kotlin/{name}/{v}/{name}-{v}.pom') for name,v in coords]
        for failures, expected, code in [
                (hits[:4], 5, 0), (hits, 9, 17), ([hits[0], hits[0]], 2, 17),
                ([hits[0], hits[1] + '\nchecksum failed'], 2, 17)]:
            with self.subTest(failures=failures), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                home = root/'xflclash-android-gradle'
                calls = []
                def execute(argv, cwd, env, **options):
                    i = len(calls)
                    calls.append(options['total_timeout'])
                    self.assertEqual(argv[-1], release.TASK)
                    self.assertNotIn('assemble', ' '.join(argv))
                    if i:
                        init = Path(argv[2]).read_text()
                        for name,v in coords[:i]:
                            self.assertIn(f'["org.jetbrains.kotlin", "{name}", "{v}"]', init)
                        self.assertNotIn(f'"{coords[i][0]}", "{coords[i][1]}"', init)
                    failed = i < len(failures)
                    options['emit'](failures[i] if failed else 'resolved')
                    return (17 + i if failed else 0), {'outcome': 'failed' if failed else 'success',
                        'attempts': [{'reason': 'exit', 'permanent': []}]}
                with mock.patch.dict(os.environ, GITHUB_ACTIONS='true', RUNNER_TEMP=tmp, GRADLE_USER_HOME=str(home)), \
                        mock.patch.object(runner.time, 'monotonic', side_effect=range(0, 600, 60)), \
                        mock.patch.object(runner, 'execute_cancellable', side_effect=execute):
                    status, output = release.resolve('gradle', root/'android', 'brand_b')
                    self.assertEqual(status, code)
                    self.assertEqual(calls, list(range(600, 0, -60))[:expected])
                    self.assertEqual(runner.job_mirror().exists(), not code)
                    if code:
                        self.assertIn(hits[0], output)
                        self.assertIn(failures[-1], output)

        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(runner.time, 'monotonic', side_effect=[0, 600]), \
                mock.patch.object(runner, 'execute_cancellable') as execute:
            def expired(*args, **kwargs):
                kwargs['emit'](hits[0])
                return 17, {'outcome':'failed', 'attempts':[{'reason':'exit', 'permanent':[]}]}
            execute.side_effect = expired
            self.assertEqual(release.resolve('gradle', Path(tmp)/'android', 'brand_a')[0], 17)
            execute.assert_called_once()

    def test_symlink_cannot_escape_job_home(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp) / 'xflclash-android-gradle'
            home.mkdir()
            (home / 'init.d').symlink_to(tmp, target_is_directory=True)
            with mock.patch.dict(os.environ, GITHUB_ACTIONS='true', RUNNER_TEMP=tmp,
                                 GRADLE_USER_HOME=str(home)):
                runner.retain_working_mirror()
                self.assertFalse((Path(tmp) / runner.MIRROR_INIT.name).exists())

    @unittest.skipUnless(os.environ.get('XFLCLASH_TEST_GRADLE_CACHE') and os.environ.get('ANDROID_HOME'),
                         'needs prepared Android fixture environment and offline AGP cache')
    def test_real_agp_release_only_and_missing_transitive_jar(self):
        from prepare_test_gradle import prepare
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            gradle = prepare(root / 'gradle')
            project = root / 'android'
            for module in ('app', 'lib', 'dev'):
                (project / module).mkdir(parents=True)
            (project / 'settings.gradle').write_text('''
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
include ':app', ':lib', ':dev'
''')
            agp = re.search(r'id\("com.android.application"\) version "([^"]+)"',
                            (ROOT / 'android/settings.gradle.kts').read_text())[1]
            (project / 'build.gradle').write_text('''
plugins { id 'com.android.application' version 'AGP_VERSION' apply false }
allprojects { repositories { maven { url = rootProject.file("repo") } } }
'''.replace('AGP_VERSION', agp))
            (project / 'gradle.properties').write_text(
                'kotlin.stdlib.default.dependency=false\nandroid.useAndroidX=true\n')
            (project / 'lib/build.gradle').write_text('''
plugins { id 'com.android.library' }
android { namespace = 'fixture.lib'; compileSdk = 36 }
def nativeOutput = tasks.register('nativeOutput', Jar) {
    destinationDirectory.set(layout.buildDirectory.dir('native'))
    archiveFileName.set('classes.jar')
    doFirst { throw new GradleException('Should never run the native producer') }
}
dependencies {
    implementation files(nativeOutput.flatMap { it.archiveFile })
    releaseImplementation 'fixture:root:1'
}
''')
            (project / 'dev/build.gradle').write_text('''
plugins { id 'com.android.library' }
android { namespace = 'fixture.dev'; compileSdk = 36 }
dependencies { releaseImplementation 'fixture:absent:1' }
''')
            (project / 'app/build.gradle').write_text('''
plugins { id 'com.android.application' }
android {
    namespace = 'fixture.app'
    compileSdk = 36
    flavorDimensions += 'brand'
    productFlavors { brand_a { dimension = 'brand' }; brand_b { dimension = 'brand' } }
}
dependencies {
    implementation project(':lib')
    debugImplementation project(':dev')
    brand_aImplementation 'fixture:root:1'
    brand_bImplementation 'fixture:absent:1'
    debugImplementation 'fixture:absent:1'
}
''')
            for name in ('root', 'leaf'):
                directory = project / 'repo/fixture' / name / '1'
                directory.mkdir(parents=True)
                deps = ('' if name == 'leaf' else '<dependencies><dependency><groupId>fixture</groupId>'
                        '<artifactId>leaf</artifactId><version>1</version></dependency></dependencies>')
                packaging = 'aar' if name == 'root' else 'jar'
                (directory / f'{name}-1.pom').write_text(
                    '<project><modelVersion>4.0.0</modelVersion><groupId>fixture</groupId>'
                    f'<artifactId>{name}</artifactId><version>1</version>'
                    f'<packaging>{packaging}</packaging>{deps}</project>')
                with zipfile.ZipFile(directory / f'{name}-1.{packaging}', 'w'):
                    pass

            def offline(command, *args, **kwargs):
                return runner.run_agp_fixture([command[0], '--offline', *command[1:]], *args, **kwargs)

            with mock.patch.object(release, 'run_agp_fixture', side_effect=offline):
                code, log = release.resolve(gradle, project, 'brand_a')
                self.assertEqual(code, 0, log)
                self.assertNotIn('Resolved :dev:', log)
                for module, variant in (('app', 'brand_aRelease'), ('lib', 'release')):
                    for scope in ('Compile', 'Runtime'):
                        self.assertIn(f'Resolved :{module}:{variant}{scope}Classpath: 2 external', log)
                (project / 'repo/fixture/leaf/1/leaf-1.jar').unlink()
                code, log = release.resolve(gradle, project, 'brand_a')
                self.assertNotEqual(code, 0, log)
                self.assertIn('leaf-1.jar', log)


if __name__ == '__main__':
    unittest.main()
