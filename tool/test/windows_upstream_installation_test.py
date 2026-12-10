"""Upstream lifecycle contracts and Windows native proxy policy fixture.

Never runs an installer or modifies registry/services/processes. The Windows
fixture compiles actual release/listening functions with controlled OS queries.
"""
import os
from pathlib import Path
import re
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


def body(source, name):
    match = re.search(r'(?:function|procedure)\s+' + name + r'\b[^\n]*\n(?:var\n[^;]+;\n)?begin\n(.*?)\nend;', source, re.S)
    assert match, name
    return re.sub(r'//[^\n]*\n\s*', '', match[1].strip())


def check_order(source):
    assert body(source, 'PrepareToInstall') == """Captured := RunProxyCleanup('capture');
  UnregisterHelperService;
  KillProcesses;
  if Captured then RunProxyCleanup('clear');
  Result := '';"""
    assert body(source, 'CurStepChanged') == 'if CurStep = ssPostInstall then XbFinishVCRuntime;'
    assert body(source, 'InitializeUninstall') == 'UnregisterHelperService;\n  KillProcesses;\n  ClearStaleProxy;\n  Result := True;'
    for retired in ('RunOwnedInstallationPhase', 'XbFinalizeInstall', 'BeforeInstall:', 'DeinitializeSetup', 'stop_brand_installation.ps1'):
        assert retired not in source, retired


class InstallerTests(unittest.TestCase):
    def test_order_and_negative_controls(self):
        source = (ROOT / 'windows/packaging/exe/inno_setup.iss').read_text(encoding='utf-8')
        check_order(source)
        for old, new in [
            ("  if Captured then RunProxyCleanup('clear');", "  ClearStaleProxy;"),
            ('  UnregisterHelperService;\n  KillProcesses;', '  KillProcesses;\n  UnregisterHelperService;'),
            ('ssPostInstall', 'ssInstall'),
            ("  Captured := RunProxyCleanup('capture');", ''),
            ('  ClearStaleProxy;', ''),
        ]:
            with self.subTest(mutation=old), self.assertRaises(AssertionError):
                check_order(source.replace(old, new))

    def test_identity_and_upstream_launch_contract(self):
        source = (ROOT / 'windows/packaging/exe/inno_setup.iss').read_text(encoding='utf-8')
        self.assertIn("Exec('taskkill', '/f /im ' + Processes[i], '', SW_HIDE, ewWaitUntilTerminated, ResultCode)", source)
        self.assertIn("ChangeFileExt('{{EXECUTABLE_NAME}}', '') + 'Core.exe', '{#XbServiceName}.exe'", source)
        self.assertIn("Exec(HelperPath, 'uninstall', '', SW_HIDE, ewWaitUntilTerminated, ResultCode)", source)
        self.assertIn("Exec(AppPath, '--clear-stale-proxy', '', SW_HIDE, ewWaitUntilTerminated, ResultCode)", source)
        self.assertNotIn('FlClash.exe', source)
        self.assertNotIn('FlClashHelperService', source)
        native = (ROOT / 'windows/runner/main.cpp').read_text(encoding='utf-8')
        self.assertLess(native.index('--clear-stale-proxy'), native.index('FlutterWindow'))
        self.assertIn('RustApiFunction<bool (*)()>("flclash_clear_stale_proxy")', native)
        self.assertIn('return ClearStaleProxy() ? EXIT_SUCCESS : EXIT_FAILURE;', native)

    def test_retired_script_and_formal_entry(self):
        self.assertFalse((ROOT / 'tool/windows/stop_brand_installation.ps1').exists())
        workflow = (ROOT / '.github/workflows/release-package.yml').read_text(encoding='utf-8')
        self.assertIn('python tool/test/windows_upstream_installation_test.py\n          if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }', workflow)

    @unittest.skipUnless(os.name == 'nt', 'Native Rust fixture runs on Windows')
    def test_actual_native_proxy_policy_and_negative_control(self):
        from windows_title_encoding_test import run
        source = (ROOT / 'plugins/rust_api/rust/src/proxy/windows.rs').read_text(encoding='utf-8')
        policy = source[source.index('fn is_port_released('):source.index('fn has_listener(')]
        self.assertIn('.unwrap_or(true)', policy)
        wait = 'std::thread::sleep(Duration::from_millis(100));'
        self.assertEqual(policy.count(wait), 1)
        policy = policy.replace(wait, 'SLEEPS.fetch_add(1, SeqCst);')
        harness = r'''use std::sync::atomic::{AtomicUsize, Ordering::SeqCst};
const AF_INET: u16 = 2;
const AF_INET6: u16 = 23;
static SCENARIO: AtomicUsize = AtomicUsize::new(0);
static SLEEPS: AtomicUsize = AtomicUsize::new(0);
fn has_listener(family: u32, _: u16) -> Option<bool> {
    match (SCENARIO.load(SeqCst), family) {
        (1, 2) | (2, 23) => None,
        (3, 2) | (4, 23) => Some(true),
        _ => Some(false),
    }
}
fn main() {
    for port in [17890, 27890] {
        for scenario in 0..5 {
            SCENARIO.store(scenario, SeqCst);
            SLEEPS.store(0, SeqCst);
            assert_eq!(is_port_released(port), scenario == 0);
            assert_eq!(SLEEPS.load(SeqCst), if scenario == 0 { 0 } else { 20 });
        }
    }
}
'''
        with tempfile.TemporaryDirectory(prefix='xb-proxy-policy-') as name:
            root = Path(name)
            for target, code in [('current', policy), ('unsafe_control', policy.replace('.unwrap_or(true)', '.unwrap_or(false)'))]:
                fixture = root / f'{target}.rs'
                binary = root / f'{target}.exe'
                fixture.write_text(harness + code, encoding='utf-8')
                run(['rustc', '--edition=2021', fixture, '-o', binary])
                if target == 'current':
                    run([binary])
                else:
                    with self.assertRaises(AssertionError):
                        run([binary])


if __name__ == '__main__':
    unittest.main()
