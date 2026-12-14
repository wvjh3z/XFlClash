"""Upstream lifecycle contracts and Windows native proxy policy fixture.

Never runs an installer or modifies registry/services/processes. The Windows
fixture compiles actual release/listening functions with controlled OS queries.
"""
import os
from pathlib import Path
import re
import shutil
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


def body(source, name):
    match = re.search(r'(?:function|procedure)\s+' + name + r'\b[^\n]*\n(?:var\n(?:  [^\n]+;\n)+)?begin\n(.*?)\nend;', source, re.S)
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
        self.assertNotIn('updatefrom', source.lower())
        self.assertEqual(source.split('[Run]\n')[1].count('Filename:'), 1)
        self.assertIn('nowait postinstall skipifsilent', source)
        self.assertIn('RestartApplications=no', source)
        self.assertIn("Exec(AppPath, '--clear-stale-proxy', '', SW_HIDE, ewWaitUntilTerminated, ResultCode)", source)
        self.assertNotIn('FlClash.exe', source)
        self.assertNotIn('FlClashHelperService', source)
        native = (ROOT / 'windows/runner/main.cpp').read_text(encoding='utf-8')
        self.assertLess(native.index('--clear-stale-proxy'), native.index('FlutterWindow'))
        self.assertIn('RustApiFunction<bool (*)()>("flclash_clear_stale_proxy")', native)
        self.assertIn('return ClearStaleProxy() ? EXIT_SUCCESS : EXIT_FAILURE;', native)

    def test_only_verified_images_are_stopped(self):
        source = (ROOT / 'windows/packaging/exe/inno_setup.iss').read_text(encoding='utf-8')
        self.assertNotRegex(source, r'(?i)taskkill|stop-process|/f /im')
        stop = body(source, 'KillProcesses')
        self.assertIn("AppDir := AddBackslash(ExpandConstant('{app}'));", stop)
        self.assertIn("Processes := ['{{EXECUTABLE_NAME}}',\n"
                      "    ChangeFileExt('{{EXECUTABLE_NAME}}', '') + 'Core.exe', '{#XbServiceName}.exe'];", stop)
        self.assertIn('for j := 0 to Rows.Count-1 do', stop)
        self.assertIn('XbCheckProcess(Row.ProcessId, AppDir + Processes[i], True);', stop)
        self.assertNotIn('Exec(', stop)
        self.assertIn('QueryFullProcessImageNameW@kernel32.dll', source)
        self.assertIn('CompareStringOrdinal@kernel32.dll', source)
        self.assertIn('XbCompareOrdinal(A, Length(A), B, Length(B), True) = 2', body(source, 'XbSamePath'))
        self.assertEqual(source.count('XbTerminateProcess('), 2)  # declaration and one guarded call
        check = body(source, 'XbCheckProcess')
        self.assertIn('Handle := XbOpenProcess(Access, False, Pid);\n  if Handle = 0 then exit;', check)
        self.assertIn('if not XbQueryImage(Handle, 0, Image, Size) then exit;\n'
                      '    SetLength(Image, Size);\n'
                      '    Result := XbSamePath(Image, Expected);\n'
                      '    if Result and Stop then\n'
                      '    begin\n'
                      '      Result := XbTerminateProcess(Handle, 1);', check)
        self.assertIn('finally\n    XbCloseHandle(Handle);', check)

    def test_helper_uninstall_checks_registered_and_running_image(self):
        source = (ROOT / 'windows/packaging/exe/inno_setup.iss').read_text(encoding='utf-8')
        unregister = body(source, 'UnregisterHelperService')
        self.assertIn(r"HelperPath := ExpandConstant('{app}\{#XbServiceName}.exe');", unregister)
        self.assertIn("if FileExists(HelperPath) and XbOwnsHelperService(HelperPath) then\n"
                      "    Exec(HelperPath, 'uninstall', '', SW_HIDE, ewWaitUntilTerminated, ResultCode)", unregister)
        owner = body(source, 'XbOwnsHelperService')
        self.assertIn('Win32_Service.Name="{#XbServiceName}"', owner)
        self.assertIn('if not XbHelperCommandMatches(Service.PathName, HelperPath) then exit;\n'
                      '    Pid := Service.ProcessId;\n'
                      '    if Pid = 0 then\n'
                      "      Result := Service.State = 'Stopped'\n"
                      '    else\n'
                      '      Result := XbCheckProcess(Pid, HelperPath, False);', owner)

    def test_retired_script_and_formal_entry(self):
        self.assertFalse((ROOT / 'tool/windows/stop_brand_installation.ps1').exists())
        workflow = (ROOT / '.github/workflows/release-package.yml').read_text(encoding='utf-8')
        self.assertIn('python tool/test/windows_upstream_installation_test.py\n          if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }', workflow)

    @unittest.skipUnless(os.name == 'nt' or shutil.which('rustc'), 'Rust fixture requires rustc')
    def test_partial_proxy_failure_and_stop_retry(self):
        """Use actual start/stop orchestration, without changing WinINet settings."""
        from windows_title_encoding_test import run
        source = (ROOT / 'plugins/rust_api/rust/src/proxy/windows.rs').read_text(encoding='utf-8')
        operations = source[source.index('static APPLIED:'):source.index('/// Clears a `127.0.0.1:')]
        apply = source[source.index('fn apply_to_connections('):source.index('fn notify_settings_changed(')]
        lock = source[source.index('fn lock_settings('):source.index('fn flags_option(')]
        fixture = r'''
use std::collections::HashMap;
use std::sync::{LazyLock, Mutex, MutexGuard, atomic::{AtomicBool,AtomicUsize,Ordering}};
use std::sync::atomic::Ordering::SeqCst;
static WRITE: AtomicBool = AtomicBool::new(true);
static NOTIFY: AtomicBool = AtomicBool::new(true);
static NOTIFICATIONS: AtomicUsize = AtomicUsize::new(0);
static CLEARS: AtomicUsize = AtomicUsize::new(0);
static QUERY: AtomicBool = AtomicBool::new(true);
static RAS_WRITE: AtomicBool = AtomicBool::new(true);
static CONFIG: Mutex<[ProxySetting;2]> = Mutex::new([ProxySetting::Other, ProxySetting::Other]);
const PROXY_HOST: &str = "127.0.0.1";
const PROXY_TYPE_DIRECT:u32=1;
const PROXY_TYPE_PROXY:u32=2;
const PROXY_TYPE_AUTO_PROXY_URL:u32=4;
const INTERNET_PER_CONN_PROXY_SERVER:u32=5;
const INTERNET_PER_CONN_PROXY_BYPASS:u32=6;
const INTERNET_PER_CONN_AUTOCONFIG_URL:u32=7;
pub enum Target { Manual {port:u16, bypass_domain: Vec<String>}, Pac {url:String} }
type PWSTR = *mut u16;
#[allow(non_camel_case_types)]
type INTERNET_PER_CONN_OPTIONW = (u32,String);
fn watch_session_end() {}
fn bypass_list(s: &[String])->String { s.join(";") }
fn flags_option(f:u32)->INTERNET_PER_CONN_OPTIONW { (f,String::new()) }
fn string_option(f:u32,p:PWSTR)->INTERNET_PER_CONN_OPTIONW {
    let mut n=0;
    unsafe {
        while *p.add(n)!=0 { n+=1; }
        (f,String::from_utf16(std::slice::from_raw_parts(p,n)).unwrap())
    }
}
fn for_each_connection(mut visit:impl FnMut(usize,&[u16])->bool)->bool {
    let lan=visit(0,&[]);
    visit(1,&[123]) && lan
}
fn current_setting(id:usize)->Option<ProxySetting> {
    (id!=0 || QUERY.load(SeqCst)).then(|| CONFIG.lock().unwrap()[id].clone())
}
fn set_options(id:usize,opts:&mut [INTERNET_PER_CONN_OPTIONW])->bool {
    if !WRITE.load(SeqCst) || (id==1 && !RAS_WRITE.load(SeqCst)) {return false;}
    let val=|key| opts.iter().find(|(k,_)| *k==key).map(|p|p.1.clone()).unwrap_or_default();
    if opts[0].0==PROXY_TYPE_DIRECT { CLEARS.fetch_add(1,SeqCst); }
    CONFIG.lock().unwrap()[id]=active_setting(opts[0].0,val(INTERNET_PER_CONN_PROXY_SERVER),
        val(INTERNET_PER_CONN_PROXY_BYPASS),val(INTERNET_PER_CONN_AUTOCONFIG_URL));
    true
}
fn notify_settings_changed()->bool {
    NOTIFICATIONS.fetch_add(1,SeqCst);
    NOTIFY.load(SeqCst)
}
fn main() {
    for mode in [Target::Manual{port:7890,bypass_domain:vec!["local".into()]},Target::Pac{url:"fixture".into()}] {
        for (write,notify) in [(true,true),(false,true),(true,false),(false,false)] {
            WRITE.store(write,SeqCst);
            NOTIFY.store(notify,SeqCst);
            assert_eq!(start(&mode),write && notify);
            assert!(APPLIED.load(SeqCst));
            let before=CLEARS.load(SeqCst);
            assert_eq!(stop(),notify);
            assert_eq!(CLEARS.load(SeqCst)-before,if write {2} else {0});
            assert_eq!(APPLIED.load(SeqCst),!notify);
            WRITE.store(true,SeqCst);
            NOTIFY.store(true,SeqCst);
            assert!(stop());
            assert!(!APPLIED.load(SeqCst));
        }
        // The write to DIRECT succeeded but notification failed. Even if
        // someone reinstates the exact same target, only notify on retry.
        assert!(start(&mode));
        let prior=CONFIG.lock().unwrap().clone();
        NOTIFY.store(false,SeqCst);
        assert!(!stop());
        *CONFIG.lock().unwrap()=prior.clone();
        NOTIFY.store(true,SeqCst);
        let sent=NOTIFICATIONS.load(SeqCst);
        assert!(stop());
        assert_eq!(NOTIFICATIONS.load(SeqCst),sent+1);
        assert!(*CONFIG.lock().unwrap()==prior);
        // Query failure must leave LAN alone without blocking RAS cleanup.
        assert!(start(&mode));
        QUERY.store(false,SeqCst);
        assert!(!stop());
        assert!(CONFIG.lock().unwrap()[0]==prior[0]);
        assert!(CONFIG.lock().unwrap()[1]==ProxySetting::Other);
        QUERY.store(true,SeqCst);
        CONFIG.lock().unwrap()[0]=match mode {
            Target::Manual{..} => ProxySetting::Manual{server:"127.0.0.1:7890".into(),bypass:"changed".into()},
            Target::Pac{..} => ProxySetting::Pac("other".into()),
        };
        let external=CONFIG.lock().unwrap().clone();
        assert!(stop());
        assert!(*CONFIG.lock().unwrap()==external);
        // A failed RAS write cannot confer ownership of a matching entry.
        *CONFIG.lock().unwrap()=prior.clone();
        RAS_WRITE.store(false,SeqCst);
        assert!(!start(&mode));
        RAS_WRITE.store(true,SeqCst);
        assert!(stop());
        assert!(CONFIG.lock().unwrap()[1]==prior[1]);
        // A genuine failed stop can still clear an unchanged entry on retry.
        assert!(start(&mode));
        WRITE.store(false,SeqCst);
        assert!(!stop());
        WRITE.store(true,SeqCst);
        assert!(stop());
        assert!(CONFIG.lock().unwrap().iter().all(|v| *v==ProxySetting::Other));
    }
}
'''
        with tempfile.TemporaryDirectory(prefix='xb-proxy-result-') as name:
            path = Path(name) / 'proxy_result.rs'
            path.write_text(fixture + operations + lock + apply, encoding='utf-8')
            binary = path.with_suffix('.exe')
            run(['rustc', '--edition=2021', path, '-o', binary])
            run([binary])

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
