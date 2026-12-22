"""Verify tests really executed. Android JVM tasks run only on the authorized CI host."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET


def count(kind, path):
    if kind == 'go':
        with path.open(encoding='utf-8') as stream:
            events = [json.loads(line) for line in stream]
        if any(e['Action'] == 'fail' for e in events):
            raise ValueError('Go tests failed')
        return sum(1 for e in events if e['Action'] == 'pass' and e.get('Test'))
    if kind == 'rust':
        text = path.read_text(encoding='utf-8', errors='replace')
        if 'test result: FAILED' in text:
            raise ValueError('Rust tests failed')
        return sum(map(int, re.findall(r'(?m)^test result: ok\. (\d+) passed; 0 failed;', text)))
    if kind != 'jvm':
        raise ValueError('Unknown native suite')
    total = 0
    for report in path.glob('TEST-*.xml'):
        suite = ET.parse(report).getroot()
        if suite.findall('.//failure') or suite.findall('.//error'):
            raise ValueError('JVM tests failed')
        total += sum(t.find('skipped') is None for t in suite.iter('testcase'))
    return total


def check(kind, path):
    executed = count(kind, path)
    if not executed:
        raise ValueError(f'No passing tests for {kind}: {path.name}')
    print(kind, path.name, 'passed:', executed)


def platforms():
    if os.environ.get('GITHUB_ACTIONS') != 'true':
        raise ValueError('SDK provisioning is restricted to CI')
    sdk = Path(os.environ['ANDROID_HOME'])
    # flutter_inappwebview_android, jni, and the other pinned plugins.
    missing = [v for v in ('34', '35', '36') if not (sdk/f'platforms/android-{v}/android.jar').is_file()]
    if missing:
        subprocess.run(['sdkmanager', '--sdk_root=' + str(sdk),
                        *['platforms;android-' + v for v in missing]], stdin=subprocess.DEVNULL,
                       check=True, timeout=540)
    if any(not (sdk/f'platforms/android-{v}/android.jar').is_file() for v in missing):
        raise ValueError('Android plugin platform provisioning incomplete')


def android(*, preview=False):
    from prepare_test_gradle import prepare
    from pub_get_retry import execute_cancellable
    if not preview and os.environ.get('GITHUB_ACTIONS') != 'true':
        raise ValueError('Android JVM suite requires its designated CI environment')
    project = Path('android').resolve()
    suites = [('common', 'Debug'), ('service', 'Debug'), ('app', 'Brand_aDebug'), ('app', 'Brand_bDebug')]
    reports = [Path('build')/module/'test-results'/f'test{variant}UnitTest' for module, variant in suites]
    if any(path.exists() for path in reports) or (project/'app/keystore.jks').exists():
        raise ValueError('Expected a clean, unsigned JVM test workspace')
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        if preview:
            from android_release_dependencies import stage_project
            project = stage_project(Path.cwd(), root, os.environ['ANDROID_HOME'], os.environ['FLUTTER_ROOT'])
        else:
            props = project/'local.properties'
            if props.is_symlink():
                raise ValueError('Unsafe local properties path')
            props.write_text('flutter.sdk=' + os.environ['FLUTTER_ROOT'] +
                             '\nsdk.dir=' + os.environ['ANDROID_HOME'] + '\n')
        guard = root/'unit-only.gradle'
        guard.write_text('''
gradle.taskGraph.whenReady { graph ->
    if (graph.allTasks.any { it.path.startsWith(':app:') &&
        (it.name.startsWith('compileFlutterBuild') || it.name.startsWith('copyFlutterAssets') ||
         it.name.startsWith('assemble') || it.name.startsWith('sign') ||
         it.name ==~ /package.*(Debug|Release)/) }) {
        throw new GradleException('Unexpected application packaging in JVM tests')
    }
}
''')
        argv = [str(prepare(root/'gradle')), '--no-daemon', '--no-configuration-cache',
                '--console=plain', '-I', str(guard), '-Ptarget-platform=android-arm64']
        if preview:
            argv.extend(['--offline', '--dry-run'])
        for module, variant in suites:
            argv.append(f':{module}:test{variant}UnitTest')
            if module == 'app':
                for task in ('compileFlutterBuild', 'copyFlutterAssets'):
                    argv.extend(['-x', f':app:{task}{variant}'])
        code, _ = execute_cancellable(argv, project, os.environ, attempts=1, attempt_timeout=2100,
                                      total_timeout=2100, emit=print)
        if code:
            raise SystemExit(code)
    if preview:
        return
    for path in reports:
        check('jvm', path)


if __name__ == '__main__':
    if sys.argv[1:] == ['platforms']:
        platforms()
    elif sys.argv[1:] == ['android-plan']:
        android(preview=True)
    elif sys.argv[1:] == ['android']:
        android()
    else:
        check(sys.argv[1], Path(sys.argv[2]))
