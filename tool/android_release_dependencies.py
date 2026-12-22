#!/usr/bin/env python3
"""Resolve Android release artifacts using the real Gradle scripts, without signing inputs."""
import argparse
import os
from pathlib import Path
import shutil
import sys
import tempfile

from prepare_test_gradle import prepare

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tool/test'))
from agp_fixture_runner import run_agp_fixture

TIMEOUT = 600
FLAVORS = ('brand_a', 'brand_b')
TASK = 'resolveXflclashReleaseDependencies'

# Use a task per project so Gradle resolves each configuration in its owning
# project. Do not model these files as task inputs: doing so schedules producers
# (including gomobile, Flutter and other app tasks). A dependency report alone
# would not download JARs/AARs and can exit successfully with FAILED entries.
RESOLVE_INIT = r'''
import org.gradle.api.artifacts.component.ModuleComponentIdentifier
import org.gradle.api.artifacts.component.ProjectComponentIdentifier

if (gradle.parent != null) return
def taskName = 'resolveXflclashReleaseDependencies'
def reachable = [] as Set
gradle.beforeProject { p ->
    def app = p.path == ':app'
    p.pluginManager.withPlugin(app ? 'com.android.application' : 'com.android.library') {
        p.tasks.register(taskName) {
            if (!app) {
                // Flutter also includes development plugins (e.g. integration_test).
                dependsOn(':app:' + taskName)
                onlyIf { reachable.contains(p.path) }
            }
            doLast {
                def variant = app ? p.property('xflclashBrand') + 'Release' : 'release'
                ['CompileClasspath', 'RuntimeClasspath'].each { suffix ->
                    def config = p.configurations.getByName(variant + suffix)
                    def external = config.incoming.artifactView {
                        componentFilter { it instanceof ModuleComponentIdentifier }
                    }.files.files
                    if (app) {
                        if (external.empty) throw new GradleException("Empty ${config.name}")
                        config.incoming.resolutionResult.allComponents.each { component ->
                            def id = component.id
                            if (id instanceof ProjectComponentIdentifier && id.build.buildPath == ':') {
                                reachable.add(id.projectPath)
                            }
                        }
                    }
                    println("Resolved ${p.path}:${config.name}: ${external.size()} external artifacts")
                }
            }
        }
    }
}
gradle.taskGraph.whenReady { graph ->
    if (!graph.hasTask(':app:' + taskName) || graph.allTasks.any { it.name != taskName }) {
        throw new GradleException('Unexpected Android dependency preflight task graph')
    }
}
'''


def stage_project(source, root, sdk, flutter):
    # Positive selection: never copy or open local.properties, keystores,
    # generated defines or real brand YAML. The app DSL permits absent brands.
    for relative in (
        'android/settings.gradle.kts', 'android/build.gradle.kts', 'android/gradle.properties',
        'android/gradle/libs.versions.toml', 'tool/gradle/android_plugin_compat.gradle',
        'tool/android_version_policy.json', 'build_config.yaml', 'pubspec.yaml',
        '.flutter-plugins-dependencies',
    ):
        dest = root / relative
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source / relative, dest)
    # Preserve Gradle dependency verification and locks if the project uses them.
    for pattern in ('*/build.gradle.kts', 'gradle/verification-*', 'gradle/dependency-locks/*.lockfile',
                    'gradle.lockfile', '*/gradle.lockfile', 'buildscript-gradle.lockfile',
                    '*/buildscript-gradle.lockfile'):
        for item in (source / 'android').glob(pattern):
            dest = root / item.relative_to(source)
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(item, dest)
    project = root / 'android'
    (project / 'local.properties').write_text(
        f'sdk.dir={sdk}\nflutter.sdk={flutter}\n', encoding='utf-8')
    return project


def resolve(gradle, project, flavor):
    if flavor not in FLAVORS:
        raise ValueError('Unsupported Android flavor')
    init = project.parent / 'resolve.init.gradle'
    init.write_text(RESOLVE_INIT, encoding='utf-8')
    command = [gradle, '--no-daemon', '--console=plain', '--no-configuration-cache',
               '--init-script', init, '-Psplit-per-abi=true',
               '-Ptarget-platform=android-arm,android-arm64', f'-PxflclashBrand={flavor}', TASK]
    return run_agp_fixture(command, project, timeout=TIMEOUT)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--flavor', choices=FLAVORS, required=True)
    flavor = parser.parse_args().flavor
    sdk = os.environ.get('ANDROID_HOME') or os.environ['ANDROID_SDK_ROOT']
    flutter = os.environ.get('FLUTTER_ROOT') or Path(shutil.which('flutter')).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix='android-dependencies-') as tmp:
        root = Path(tmp)
        project = stage_project(ROOT, root, sdk, flutter)
        code, output = resolve(prepare(root / 'verified-gradle'), project, flavor)
        print(output)
        return code


if __name__ == '__main__':
    sys.exit(main())
