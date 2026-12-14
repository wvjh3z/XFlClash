"""Run production Inno diagnostic functions in a harmless Windows-only harness.

No app or VC installation; strips only packaging directives, retains all Code.
This supplements, rather than replaces, the complete maker/ISCC preflight.
"""
from pathlib import Path
import argparse
import json
import os
import subprocess
import time

ROOT = Path(__file__).resolve().parents[2]

# Keep production parsing, comparison, both registry views and file selection.
# Replace only machine-dependent inputs in the temporary harness.
NATIVE_INPUTS = r'''
function FixtureInstalled(RootKey: Integer; Key, Name: String; var Value: Cardinal): Boolean;
begin
  Result := (Key = 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64') and
    (Name = 'Installed') and ((RootKey = HKLM32) or (FixtureVcState <> 'view32'));
  Value := 1;
  if FixtureVcState = 'absent' then Value := 0;
end;

function FixtureVersion(RootKey: Integer; Key, Name: String; var Value: String): Boolean;
begin
  Result := Name = 'Version';
  Value := 'v14.44.35211.00';
  if FixtureVcState = 'newer' then Value := 'v14.52.37029.00';
  if FixtureVcState = 'overflow' then Value := '14.52.65536.0';
  if FixtureVcState = 'empty-part' then Value := '14.52..0';
  if FixtureVcState = 'old' then Value := 'v14.9.40000.0';
  if FixtureVcState = 'short' then Value := '14.44.35211';
  if FixtureVcState = 'malformed' then Value := 'v14.52.37029.0-beta';
end;

function FixtureFile(Path: String; var Value: Int64): Boolean;
begin
  if FixtureVcState = 'exception' then RaiseException('fixture read failure');
  Result := StrToVersion('14.52.37029.0', Value);
  if ExtractFileName(Path) = FixtureVcState then Result := False;
  if (FixtureVcState = 'old-dll') and (ExtractFileName(Path) = 'vcruntime140_1.dll') then
    Result := StrToVersion('14.44.35210.9', Value);
end;
'''


def native_fixture(source):
    source = source.replace('  XbVcPage: TOutputProgressWizardPage;',
                            '  FixtureVcState: String;\n  XbVcPage: TOutputProgressWizardPage;')
    for old, new in [('Is64BitInstallMode', "(FixtureVcState <> 'mode32')"),
                     ('IsX64OS', "(FixtureVcState <> 'emulated')"), ('IsArm64', 'False'),
                     ('RegQueryDWordValue(', 'FixtureInstalled('),
                     ('RegQueryStringValue(', 'FixtureVersion('),
                     ('GetPackedVersion(', 'FixtureFile(')]:
        assert source.count(old) == 1, old
        source = source.replace(old, new)
    return source.replace('function XbVcParseVersion(', NATIVE_INPUTS + '\nfunction XbVcParseVersion(')


HARNESS = r'''
procedure AssertDiagnostic(Condition: Boolean; Name: String);
begin
  if not Condition then RaiseException('FAIL ' + Name);
  Log('PASS ' + Name);
end;

procedure TestChecker(ScriptPath: String; Expected: Integer; Name: String);
var
  Output: TExecOutput;
  Code: Integer;
  Started: Boolean;
  Params, Joined: String;
  I: Integer;
begin
  Params := '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "' +
    XbVcCommand(ScriptPath, 'unused', 'unused', 'unused') + '"';
  Started := ExecAndCaptureOutput(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    Params, ExpandConstant('{src}'), SW_HIDE, ewWaitUntilTerminated, Code, Output);
  AssertDiagnostic(Started and (Code = Expected), Name + ' raw exit');
  if Name = 'valid' then begin
    Joined := '';
    for I := 0 to GetArrayLength(Output.StdOut) - 1 do begin
      Joined := Joined + Output.StdOut[I];
      XbVcReadProtocol(Output.StdOut[I]);
    end;
    AssertDiagnostic(Pos('中文', Joined) > 0, 'UTF8 capture');
    AssertDiagnostic(XbVcHasReport and (XbVcReportedCode = 1) and
      XbVcHasRedist and (XbVcRedistCode = 1) and (XbVcKind = 'redist-exit'), 'protocol');
  end else
    AssertDiagnostic(GetArrayLength(Output.StdErr) > 0, Name + ' stderr');
end;

procedure TestClassification;
var
  MessageText: String;
  Cases: TArrayOfString;
  I: Integer;
begin
  FixtureVcState := 'ready';
  AssertDiagnostic(XbVcNativeReady, 'native minimum accepted');
  FixtureVcState := 'newer';
  AssertDiagnostic(XbVcNativeReady, 'Microsoft registry version with trailing .00');
  FixtureVcState := 'view32';
  AssertDiagnostic(XbVcNativeReady, 'native alternate registry view');
  Cases := ['absent', 'old', 'short', 'malformed', 'overflow', 'empty-part', 'old-dll', 'exception',
    'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll', 'mode32', 'emulated'];
  for I := 0 to GetArrayLength(Cases) - 1 do begin
    FixtureVcState := Cases[I];
    AssertDiagnostic(not XbVcNativeReady, 'full checker required: ' + Cases[I]);
  end;
  XbVcHasReport := False;
  XbVcHasRedist := False;
  MessageText := XbVcError(1, XbVcLogPath);
  AssertDiagnostic(Pos(CustomMessage('XbVcShell'), MessageText) = 0, 'missing protocol exit1 neutral');
  MessageText := XbVcError(4004, XbVcLogPath);
  AssertDiagnostic(Pos(CustomMessage('XbVcTimeout'), MessageText) = 0, 'missing protocol collision neutral');
  XbVcHasReport := True;
  XbVcReportedCode := 4004;
  XbVcKind := 'redist-exit';
  XbVcHasRedist := True;
  XbVcRedistCode := 4004;
  MessageText := XbVcError(1, XbVcLogPath);
  AssertDiagnostic(Pos(CustomMessage('XbVcShell'), MessageText) = 0, 'mismatched protocol neutral');
  MessageText := XbVcError(4004, XbVcLogPath);
  AssertDiagnostic(Pos(CustomMessage('XbVcRedist'), MessageText) > 0, 'redist collision classified');
  XbVcKind := 'redist-timeout';
  XbVcHasRedist := False;
  MessageText := XbVcError(4004, XbVcLogPath);
  AssertDiagnostic(Pos(CustomMessage('XbVcTimeout'), MessageText) > 0, 'matching timeout classified');
  XbVcReportedCode := 1;
  XbVcKind := 'redist-exit';
  XbVcHasRedist := True;
  XbVcRedistCode := 1;
  MessageText := XbVcError(1, XbVcLogPath);
  AssertDiagnostic(Pos(CustomMessage('XbVcRedist'), MessageText) > 0, 'matching redist exit1 classified');
  XbVcLocalFailureCode := 4005;
  MessageText := XbVcError(4005, XbVcLogPath);
  AssertDiagnostic(Pos(CustomMessage('XbVcShell'), MessageText) > 0, 'local launch error classified');
  XbVcLocalFailureCode := 4009;
  MessageText := XbVcError(4009, XbVcLogPath);
  AssertDiagnostic(Pos(CustomMessage('XbVcPrepare'), MessageText) > 0, 'local preparation error classified');
  XbVcLocalFailureCode := 0;
  XbVcStopCode := 1;
  XbVcChecked := True;
  XbFinishVCRuntime;
  AssertDiagnostic((XbVcStopCode = 1) and (XbVcPage = nil), 'finalizer cannot run twice');
  XbVcReportedCode := 3010;
  XbVcKind := 'reboot';
  XbVcRedistCode := 3010;
  AssertDiagnostic(XbVcConfirmedRestart(3010), 'confirmed reboot');
  XbVcRedistCode := 1641;
  AssertDiagnostic(XbVcConfirmedRestart(3010), 'initiated reboot normalized');
  XbVcCaptureError := True;
  AssertDiagnostic(not XbVcConfirmedRestart(3010), 'incomplete capture rejects reboot');
  XbVcCaptureError := False;
  XbVcKind := 'checker';
  AssertDiagnostic(not XbVcConfirmedRestart(3010), 'checker code collision rejects reboot');
  XbVcStopCode := 0;
end;

procedure InitializeWizard;
var
  Lines: TArrayOfString;
  Summary, ScriptDir: String;
begin
  Summary := ExpandConstant('{src}\native-result.txt');
  try
    ScriptDir := ExpandConstant('{src}\中文 space '' path');
    TestChecker(ScriptDir + '\valid.ps1', 1, 'valid');
    TestChecker(ScriptDir + '\invalid.ps1', 1, 'parse-error');
    TestChecker(ScriptDir + '\missing.ps1', 1, 'missing-entry');
    SetArrayLength(Lines, 1);
    Lines[0] := 'test';
    AssertDiagnostic(not XbVcSaveLines(ExpandConstant('{src}'), Lines), 'unwritable log');
    XbVcLogPath := ExpandConstant('{src}\diagnostic.log');
    XbVcStage := 'redist-wait';
    XbVcRawCode := 1;
    XbVcHasRawCode := True;
    XbVcLaunchStatus := 'started';
    TestClassification;
    XbVcBuildDiagnostic(1);
    XbVcShowCopyButton;
    XbVcCopyDiagnostics(nil);
    if ExpandConstant('{param:locktest|0}') = '1' then
      AssertDiagnostic(XbVcCopyButton.Caption = CustomMessage('XbVcCopy'), 'clipboard lock reports failure')
    else
      AssertDiagnostic(XbVcCopyButton.Caption = CustomMessage('XbVcCopied'), 'clipboard copy');
    Lines[0] := 'PASS: raw exits; UTF8; protocol; classification; parse error; missing entry; unwritable log; clipboard';
    SaveStringsToUTF8File(Summary, Lines, False);
  except
    SetArrayLength(Lines, 1);
    Lines[0] := 'FAIL: ' + GetExceptionMessage;
    SaveStringsToUTF8File(Summary, Lines, False);
  end;
end;
'''


def click_fixture_retry(pid_file, process):
    """Click only the Retry button in the synthetic installer's own modal."""
    import ctypes
    from ctypes import wintypes as w
    ui = ctypes.windll.user32
    callback = ctypes.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)
    ui.GetWindowThreadProcessId.argtypes = [w.HWND, ctypes.POINTER(w.DWORD)]
    ui.EnumWindows.argtypes = [callback, w.LPARAM]
    ui.EnumChildWindows.argtypes = [w.HWND, callback, w.LPARAM]
    ui.PostMessageW.argtypes = [w.HWND, w.UINT, w.WPARAM, w.LPARAM]
    ui.SendMessageTimeoutW.argtypes = [w.HWND, w.UINT, w.WPARAM, ctypes.c_void_p,
                                        w.UINT, w.UINT, ctypes.POINTER(ctypes.c_size_t)]
    deadline = time.monotonic() + 60
    observed = set()
    while time.monotonic() < deadline and process.poll() is None:
        if pid_file.is_file() and pid_file.stat().st_size:
            expected = int(pid_file.read_text())
            clicked = []

            @callback
            def child(hwnd, _):
                text = ctypes.create_unicode_buffer(128)
                result = ctypes.c_size_t()
                ui.SendMessageTimeoutW(hwnd, 0xD, len(text), text, 2, 200, ctypes.byref(result))
                caption = text.value.replace('&', '').strip()
                if caption and len(caption) <= 25:
                    observed.add(caption)
                if caption in ('Retry', '重试', '重试(R)'):
                    clicked.append(bool(ui.PostMessageW(hwnd, 0xF5, 0, 0)))
                    return False
                return True

            @callback
            def window(hwnd, _):
                owner = w.DWORD()
                ui.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
                if owner.value == expected:
                    ui.EnumChildWindows(hwnd, child, 0)
                return not clicked

            ui.EnumWindows(window, 0)
            if any(clicked):
                return
        time.sleep(0.1)
    raise RuntimeError(f'Owned fixture retry unavailable: pid file={pid_file.exists()}, controls={sorted(observed)}')


def test_finish_flow(iscc, output, header, source):
    """Exercise the real wizard events with a synthetic redist result and no system changes."""
    template = (ROOT / 'windows/packaging/exe/inno_setup.iss').read_text(encoding='utf-8-sig')
    events = template[template.index('function RunProxyCleanup'):template.index('function InitializeUninstall')]
    events = events.replace('{{EXECUTABLE_NAME}}', 'client.exe')
    events = events.replace('procedure CurPageChanged(', 'procedure ProductionPageChanged(')
    # Run the actual page handler and inspect the radio buttons *before* the
    # fixture selects Later as a safety interlock. Never exercise a real reboot.
    events += r'''
function FixtureProcessId: LongWord;
  external 'GetCurrentProcessId@kernel32.dll stdcall';
procedure CurPageChanged(CurPageID: Integer);
var
  Good: Boolean;
begin
  ProductionPageChanged(CurPageID);
  Log('Fixture page ' + IntToStr(CurPageID));
  if WizardSilent then exit;
  if (CurPageID = wpReady) and (GetEnv('XB_VC_FIXTURE_CODE') = '1618') then
    SaveStringToFile(ExtractFileDir(GetEnv('XB_VC_FIXTURE_LOG')) + '\retry-pid',
      IntToStr(FixtureProcessId), False);
  if CurPageID = wpFinished then begin
    if XbVcPendingRestart then
      Good := WizardForm.YesRadio.Visible and WizardForm.NoRadio.Visible and
        WizardForm.NoRadio.Checked and not WizardForm.YesRadio.Checked and not WizardForm.RunList.Visible
    else Good := XbCanStartApp and WizardForm.RunList.Visible;
    SaveStringToFile(ExpandConstant('{app}\finish-choice'), IntToStr(Ord(Good)), False);
    if WizardForm.NoRadio.Visible then WizardForm.NoRadio.Checked := True;
  end;
  if ((CurPageID = wpWelcome) or (CurPageID = wpSelectDir) or
      (CurPageID = wpReady) or (CurPageID = wpFinished)) then
    PostMessage(WizardForm.NextButton.Handle, $00F5, 0, 0);
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := (CurPageID <> wpFinished) or WizardSilent or not XbVcPendingRestart or
    (WizardForm.NoRadio.Checked and not WizardForm.YesRadio.Checked);
end;
'''
    fixture = output / 'finish'
    fixture.mkdir()
    (fixture / 'xb_vc_runtime.ps1').write_text(r'''
param($ConfigPath, $PayloadPath, $LogPath)
$ErrorActionPreference = 'Stop'
$dir = Split-Path -Parent $env:XB_VC_FIXTURE_LOG
if (!(Test-Path "$dir\installed\client.exe") -or !(Test-Path "$dir\installed\app.lnk")) { exit 77 }
$alreadyChecked = Test-Path $env:XB_VC_FIXTURE_LOG
Add-Content $env:XB_VC_FIXTURE_LOG 'checked'
$exitCode = [int]$env:XB_VC_FIXTURE_CODE
if ($exitCode -eq 1618) {
    if ($alreadyChecked) { exit 0 }
    [Console]::Out.WriteLine('XBVC_KIND=redist-exit')
    [Console]::Out.WriteLine('XBVC_REDIST_EXIT=1618')
    [Console]::Out.WriteLine('XBVC_RESULT=1618')
}
if ($exitCode -eq 3010 -or $exitCode -eq 1641) {
    [Console]::Out.WriteLine('XBVC_KIND=reboot')
    [Console]::Out.WriteLine("XBVC_REDIST_EXIT=$exitCode")
    [Console]::Out.WriteLine('XBVC_RESULT=3010')
    exit 3010
}
exit $exitCode
''', encoding='utf-8-sig')
    for name in ('xb_vc_runtime.json', 'xb_vc_redist.x64.exe'):
        (fixture / name).write_text('fixture')
    compiler = Path(os.environ['SystemRoot']) / 'Microsoft.NET/Framework/v4.0.30319/csc.exe'
    policy_test = fixture / 'policy-test.exe'
    subprocess.run([compiler, '/nologo', '/platform:anycpu', '/main:InstallerProxyPolicyTest',
                    f'/out:{policy_test}', ROOT / 'tool/windows/InstallerProxyCleanup.cs',
                    ROOT / 'tool/test/InstallerProxyPolicyTest.cs'], check=True)
    subprocess.run([policy_test], check=True, timeout=15)
    # Keep the production Inno extraction, arguments and capture/stop/clear
    # sequence. Substitute only the destructive operations and WinINet mutation.
    helper = fixture / 'cleanup.cs'
    helper.write_text(r'''using System; using System.IO; class Helper {
      static int Main(string[] args) {
        if (args.Length != 3 || !File.Exists(args[1])) return 1;
        if (args[0] == "capture") File.WriteAllText(args[2], args[1]);
        else if (args[0] != "clear" || File.ReadAllText(args[2]) != args[1]) return 2;
        File.AppendAllText(Path.Combine(Path.GetDirectoryName(
            Environment.GetEnvironmentVariable("XB_VC_FIXTURE_LOG")), "order"), args[0] + ";");
        return 0;
      }
    }''')
    subprocess.run([compiler, '/nologo', f'/out:{fixture / "xb_proxy_cleanup.exe"}', helper], check=True)
    for version in ('old', 'new'):
        program = fixture / f'{version}.cs'
        program.write_text('using System; using System.IO; class Client { static void Main() { '
                           'File.AppendAllText(Path.Combine(Path.GetDirectoryName('
                           'Environment.GetEnvironmentVariable("XB_VC_FIXTURE_LOG")), "launches"), '
                           f'"{version}"); }} }}')
        subprocess.run([compiler, '/nologo', f'/out:{fixture / (version + ".exe")}', program], check=True)
    entries = r'''
[Files]
Source: "xb_proxy_cleanup.exe"; Flags: dontcopy
Source: "new.exe"; DestDir: "{app}"; DestName: "client.exe"; Flags: ignoreversion; AfterInstall: RecordCopy
Source: "xb_vc_runtime.ps1"; Flags: dontcopy
Source: "xb_vc_redist.x64.exe"; Flags: dontcopy
Source: "xb_vc_runtime.json"; Flags: dontcopy
[Icons]
Name: "{app}\app"; Filename: "{app}\client.exe"
'''
    launch_entry = template.split('[Run]\n')[1].replace('{{EXECUTABLE_NAME}}', 'client.exe')
    launch_entry = launch_entry.replace('{{DISPLAY_NAME}}', 'fixture')
    launch_entry = launch_entry.replace("{% if PRIVILEGES_REQUIRED == 'admin' %}runascurrentuser{% endif %}", '')
    # Wait for the harmless marker so result assertions do not race the process.
    assert ' nowait postinstall' in launch_entry
    entries += '[Run]\n' + launch_entry.replace(' nowait postinstall', ' waituntilterminated postinstall')
    # Exercise the real path predicates in the existing non-admin harness.
    # Do not import process/service control, even for the positive cases.
    predicates = template[template.index('function XbCompareOrdinal('):template.index('function XbCheckProcess(')]
    assert predicates.count('external ') == 1 and 'CompareStringOrdinal@kernel32.dll' in predicates
    stubs = predicates + r'''
procedure CheckInstallationPaths;
var
  Root, Image, Helper: String;
begin
  Root := 'C:\中文 O''Brien & [test] $`(1)\';
  Image := Root + 'client.exe';
  Helper := Root + 'clientHelperService.exe';
  if not XbSamePath(Root + 'CLIENT.EXE', Image) or
     XbSamePath('', Image) or
     XbSamePath('D:\other\client.exe', Image) or
     XbSamePath(Root + 'nested\client.exe', Image) or
     XbSamePath(Image + '.bak', Image) or
     XbSamePath(Root + 'clientCore.exe', Image) then
    RaiseException('Installer process path isolation failed');
  if not XbHelperCommandMatches('"' + Helper + '" --owner-sid S-1-5-21', Helper) or
     not XbHelperCommandMatches('C:\old\helper.exe', 'C:\old\helper.exe') or
     XbHelperCommandMatches(Helper, Helper) or
     XbHelperCommandMatches('"' + Helper + '".bad', Helper) or
     XbHelperCommandMatches('C:\old\helper.exe2', 'C:\old\helper.exe') or
     XbHelperCommandMatches('"D:\other\clientHelperService.exe" "' + Helper + '"', Helper) then
    RaiseException('Installer helper ownership failed');
end;
procedure InitializeWizard;
begin
  CheckInstallationPaths;
  FixtureVcState := 'absent';
  if GetEnv('XB_VC_FIXTURE_CODE') = 'ready' then FixtureVcState := 'ready';
end;
procedure RecordCopy;
begin
  SaveStringToFile(ExpandConstant('{app}\copies'), 'x', True);
end;
procedure FixtureMark(Value: String);
begin
  SaveStringToFile(ExtractFileDir(GetEnv('XB_VC_FIXTURE_LOG')) + '\order', Value + ';', True);
end;
procedure UnregisterHelperService; begin FixtureMark('unregister'); end;
procedure KillProcesses; begin FixtureMark('stop'); end;
'''
    source = source.replace('procedure XbFinishVCRuntime;', stubs + '\nprocedure XbFinishVCRuntime;')
    old_clear = template[template.index('procedure ClearStaleProxy;'):template.index('function PointsIntoApp')]
    script = fixture / 'finish.iss'
    script.write_text(header.replace('CreateAppDir=no', 'CreateAppDir=yes\nDisableProgramGroupPage=yes\nDirExistsWarning=no') +
                      entries + source + old_clear.replace('{{EXECUTABLE_NAME}}', 'client.exe') +
                      events, encoding='utf-8-sig')
    subprocess.run([iscc, str(script)], cwd=fixture, check=True)
    cases = []
    for code, expected in [('ready', 0), (0, 0), (3010, 3010), (1641, 3010), (1, 4000)]:
        case = fixture / str(code)
        case.mkdir()
        installed = case / 'installed'
        installed.mkdir()
        if code != 0:
            (installed / 'client.exe').write_bytes((fixture / 'old.exe').read_bytes())
            (installed / 'clientCore.exe').touch()
        log = case / 'calls.txt'
        run = subprocess.run([fixture / 'diagnostic-harness.exe', '/VERYSILENT', '/NORESTART',
                              '/SUPPRESSMSGBOXES', '/SP-', f'/DIR={installed}'], timeout=90,
                             env={**os.environ, 'XB_VC_FIXTURE_LOG': str(log), 'XB_VC_FIXTURE_CODE': str(code)})
        checked = not log.exists() if code == 'ready' else log.exists() and log.read_text().splitlines() == ['checked']
        ok = (run.returncode == expected and checked and
              (installed / 'copies').read_bytes() == b'x' and not (case / 'launches').exists()
              and (case / 'order').read_text() == ('unregister;stop;' if code == 0 else 'capture;unregister;stop;clear;'))
        cases.append({'checker': code, 'expected': expected, 'exit': run.returncode, 'passed': ok})
    for language, code in [('english', 3010), ('chineseSimplified', 3010), ('english', 1618)]:
        case = fixture / (language + str(code))
        case.mkdir()
        installed = case / 'installed'
        installed.mkdir()
        (installed / 'client.exe').write_bytes((fixture / 'old.exe').read_bytes())
        (installed / 'clientCore.exe').touch()
        log = case / 'calls.txt'
        installer_log = case / 'fixture-setup.log'
        try:
            run = subprocess.Popen([fixture / 'diagnostic-harness.exe', '/SP-', f'/LANG={language}',
                                    f'/DIR={installed}', f'/LOG={installer_log}'],
                                   env={**os.environ, 'XB_VC_FIXTURE_LOG': str(log), 'XB_VC_FIXTURE_CODE': str(code)})
            try:
                if code == 1618:
                    click_fixture_retry(case / 'retry-pid', run)
                run.wait(timeout=90)
            finally:
                if run.poll() is None:
                    subprocess.run(['taskkill', '/PID', str(run.pid), '/T', '/F'], timeout=15)
        except (subprocess.TimeoutExpired, RuntimeError):
            if installer_log.exists():
                lines = installer_log.read_text(encoding='utf-8-sig', errors='replace').splitlines()
                print('\n'.join(line for line in lines if any(marker in line for marker in
                    ('Fixture page', 'prerequisite result', 'Retry/Cancel', 'Message box', 'runtime installer'))), flush=True)
            raise
        retry = code == 1618
        launches = case / 'launches'
        ok = (run.returncode == 0 and (installed / 'finish-choice').read_bytes() == b'1'
              and log.read_text().splitlines() == ['checked'] * (2 if retry else 1)
              and (installed / 'copies').read_bytes() == b'x'
              and (case / 'order').read_text() == 'capture;unregister;stop;clear;'
              and (launches.read_text() if launches.exists() else '') == ('new' if retry else ''))
        cases.append({'language': language, 'mode': 'retry' if retry else 'restart-later',
                      'exit': run.returncode, 'passed': ok})
    return cases


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--iscc', default=r'C:\Program Files (x86)\Inno Setup 6\ISCC.exe')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=False)
    source = (ROOT / 'windows/packaging/exe/vc_runtime.iss').read_text(encoding='utf-8-sig')
    source = native_fixture(source[source.index('[CustomMessages]'):])
    # Both sets of production messages and complete production Pascal code.
    language = ROOT / 'windows/packaging/exe/ChineseSimplified.isl'
    header = '\n'.join([
        '#define XbVcArch "x64"', '#define XbVcMinimum "14.44.35211.0"',
        '[Setup]', 'AppName=VC diagnostic harness', 'AppVersion=1',
        'DefaultDirName={tmp}\\xb-vc-harness', 'PrivilegesRequired=lowest',
        'Uninstallable=no', 'CreateAppDir=no', 'OutputDir=.',
        'OutputBaseFilename=diagnostic-harness', '[Languages]',
        'Name: english; MessagesFile: compiler:Default.isl',
        'Name: chineseSimplified; MessagesFile: "' + str(language) + '"', '',
    ])
    script = args.output / 'harness.iss'
    script.write_text(header + source + HARNESS, encoding='utf-8-sig')
    fixtures = args.output / "中文 space ' path"
    fixtures.mkdir()
    (fixtures / 'valid.ps1').write_text(
        "[Console]::Out.WriteLine('中文'); "
        "[Console]::Out.WriteLine('XBVC_KIND=redist-exit'); "
        "[Console]::Out.WriteLine('XBVC_REDIST_EXIT=1'); "
        "[Console]::Out.WriteLine('XBVC_RESULT=1'); exit 1", encoding='utf-8-sig')
    (fixtures / 'invalid.ps1').write_text('function {', encoding='utf-8-sig')
    result = subprocess.run([args.iscc, str(script)], capture_output=True)
    (args.output / 'compile.stdout').write_bytes(result.stdout)
    (args.output / 'compile.stderr').write_bytes(result.stderr)
    report = {'compile_exit': result.returncode, 'cases': [],
              'client_build': False, 'vc_installation': False}
    if result.returncode == 0:
        driver = ROOT / 'tool/test/windows_vc_diagnostics_driver.ps1'
        for language in ('english', 'chineseSimplified'):
            for mode in ('normal', 'locked'):
                try:
                    run = subprocess.run(['powershell', '-NoLogo', '-NoProfile', '-STA',
                        '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', str(driver),
                        '-Directory', str(args.output.resolve()), '-Language', language,
                        '-Mode', mode], capture_output=True, timeout=90)
                except subprocess.TimeoutExpired as error:
                    # The runner's kill-on-close job owns the harness descendants.
                    # A forced timeout cannot claim clipboard restoration succeeded.
                    report['driver_timeout'] = True
                    run = subprocess.CompletedProcess([], 124, error.stdout or b'', error.stderr or b'')
                prefix = args.output / (language + '-' + mode)
                prefix.with_suffix('.stdout').write_bytes(run.stdout)
                prefix.with_suffix('.stderr').write_bytes(run.stderr)
                report['cases'].append({'language': language, 'mode': mode, 'exit': run.returncode})
                if report.get('driver_timeout'):
                    break
            if report.get('driver_timeout'):
                break
    report['passed'] = (result.returncode == 0 and len(report['cases']) == 4
                        and all(case['exit'] == 0 for case in report['cases']))
    if report['passed']:
        report['finish_cases'] = test_finish_flow(args.iscc, args.output.resolve(), header, source)
        report['passed'] = all(case['passed'] for case in report['finish_cases'])
    (args.output / 'report.json').write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(report))
    return 0 if report['passed'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
