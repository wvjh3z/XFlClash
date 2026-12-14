; Both brands finish VC++ setup after installing the application files.
#define XbBundle "{{SOURCE_DIR}}"
; xboard-service-identity: injected before packaging
#define XbServiceName "UNCONFIGURED"
#define XbDataSlug "UNCONFIGURED"
#include "..\windows\packaging\exe\vc_runtime.iss"

[Files]
Source: "{#XbRoot}build\windows-prerequisites\xb_proxy_cleanup.exe"; Flags: dontcopy
Source: "{#XbRoot}tool\windows\remove_brand_user_data.ps1"; DestDir: "{app}\maintenance"; Flags: ignoreversion

[Setup]
MinVersion=10.0
CloseApplications=yes
RestartApplications=no
AppId={{APP_ID}}
; xboard-installer-version:start
#error "Run inject_desktop_brand with the product version and actual build number before packaging"
; xboard-installer-version:end
AppName={{DISPLAY_NAME}}
AppPublisher={{PUBLISHER_NAME}}
; xboard-installer-links:start
; xboard-installer-links:end
DefaultDirName={{INSTALL_DIR_NAME}}
DisableProgramGroupPage=yes
UsePreviousTasks=no
OutputDir=.
OutputBaseFilename={{OUTPUT_BASE_FILENAME}}
Compression=lzma
SolidCompression=yes
SetupIconFile={{SETUP_ICON_FILE}}
WizardStyle=modern
PrivilegesRequired={{PRIVILEGES_REQUIRED}}
ArchitecturesAllowed={{ARCH}}
ArchitecturesInstallIn64BitMode={{ARCH}}

[CustomMessages]
chineseSimplified.XbBuildLabel=构建
english.XbBuildLabel=build
chineseSimplified.XbDataBrand={{DISPLAY_NAME}}
english.XbDataBrand={{DISPLAY_NAME}}
chineseSimplified.XbRemoveData=是否删除 %1 的本地配置与缓存（含其中保存的登录信息）？其他品牌和原版 FlClash 的数据会保留。
english.XbRemoveData=Delete local settings, login information and cache for %1? Other brands and original FlClash data will be retained.
chineseSimplified.XbDataUserUnknown=无法确认当前桌面用户与卸载账户一致，已保留所有用户数据。
english.XbDataUserUnknown=The desktop user could not be matched to the uninstall account. All user data was retained.
chineseSimplified.XbDataIncomplete=部分数据未清理，可能存在占用、权限问题或不安全的目录链接。请检查以下品牌目录（不要删除其父目录）：
english.XbDataIncomplete=Some data was retained because of active files, permissions or unsafe directory links. Check these brand directories; do not delete their parent:

[Code]
function XbOpenProcess(Access: DWORD; Inherit: BOOL; Pid: DWORD): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function XbQueryImage(Handle: THandle; Flags: DWORD; Buffer: String; var Size: DWORD): BOOL;
  external 'QueryFullProcessImageNameW@kernel32.dll stdcall';
function XbTerminateProcess(Handle: THandle; ExitCode: DWORD): BOOL;
  external 'TerminateProcess@kernel32.dll stdcall';
function XbWaitForProcess(Handle: THandle; Timeout: DWORD): DWORD;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function XbCloseHandle(Handle: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';
function XbCompareOrdinal(A: String; ALength: Integer; B: String; BLength: Integer; IgnoreCase: BOOL): Integer;
  external 'CompareStringOrdinal@kernel32.dll stdcall';

function XbSamePath(A, B: String): Boolean;
begin
  Result := XbCompareOrdinal(A, Length(A), B, Length(B), True) = 2; // CSTR_EQUAL
end;

// The service command may include --owner-sid. Require a whole executable
// token and reject ambiguous unquoted paths containing spaces.
function XbHelperCommandMatches(Command, HelperPath: String): Boolean;
var
  Expected: String;
begin
  Result := False;
  Expected := HelperPath;
  if Copy(Command, 1, 1) = '"' then
    Expected := '"' + HelperPath + '"'
  else if Pos(' ', HelperPath) > 0 then exit;
  Result := XbSamePath(Copy(Command + ' ', 1, Length(Expected) + 1), Expected + ' ');
end;

// Names only narrow the search. Query and terminate through the same handle:
// neither PID reuse nor shell metacharacters in {app} can redirect the stop.
function XbCheckProcess(Pid: DWORD; Expected: String; Stop: Boolean): Boolean;
var
  Handle: THandle;
  Access, Size: DWORD;
  Image: String;
begin
  Result := False;
  Access := $1000; // PROCESS_QUERY_LIMITED_INFORMATION
  if Stop then Access := Access or $00100001; // SYNCHRONIZE | PROCESS_TERMINATE
  Handle := XbOpenProcess(Access, False, Pid);
  if Handle = 0 then exit;
  try
    Size := 32768;
    SetLength(Image, Size);
    if not XbQueryImage(Handle, 0, Image, Size) then exit;
    SetLength(Image, Size);
    Result := XbSamePath(Image, Expected);
    if Result and Stop then
    begin
      Result := XbTerminateProcess(Handle, 1);
      if Result then XbWaitForProcess(Handle, 5000);
    end;
  finally
    XbCloseHandle(Handle);
  end;
end;

function XbWmi: Variant;
var
  Locator: Variant;
begin
  Locator := CreateOleObject('WbemScripting.SWbemLocator');
  Result := Locator.ConnectServer('.', 'root\CIMV2');
end;

procedure KillProcesses;
var
  Processes: TArrayOfString;
  Wmi, Rows, Row: Variant;
  AppDir: String;
  i, j: Integer;
begin
  AppDir := AddBackslash(ExpandConstant('{app}'));
  Processes := ['{{EXECUTABLE_NAME}}',
    ChangeFileExt('{{EXECUTABLE_NAME}}', '') + 'Core.exe', '{#XbServiceName}.exe'];
  try
    Wmi := XbWmi;
    for i := 0 to GetArrayLength(Processes)-1 do
    begin
      Rows := Wmi.ExecQuery('SELECT ProcessId FROM Win32_Process WHERE Name="' + Processes[i] + '"');
      for j := 0 to Rows.Count-1 do
      begin
        Row := Rows.ItemIndex(j);
        XbCheckProcess(Row.ProcessId, AppDir + Processes[i], True);
      end;
    end;
  except
    Log('Cannot verify running processes; leaving remaining instances to Inno.');
  end;
end;

// Helper uninstall opens the machine-wide service by name. Check both its
// configured executable and any live PID.
function XbOwnsHelperService(HelperPath: String): Boolean;
var
  Wmi, Service: Variant;
  Pid: DWORD;
begin
  Result := False;
  try
    Wmi := XbWmi;
    Service := Wmi.Get('Win32_Service.Name="{#XbServiceName}"');
    if not XbHelperCommandMatches(Service.PathName, HelperPath) then exit;
    Pid := Service.ProcessId;
    if Pid = 0 then
      Result := Service.State = 'Stopped'
    else
      Result := XbCheckProcess(Pid, HelperPath, False);
  except
    Log('Helper service absent or ownership unavailable; skipping unregister.');
  end;
end;

procedure UnregisterHelperService;
var
  HelperPath: String;
  ResultCode: Integer;
begin
  HelperPath := ExpandConstant('{app}\{#XbServiceName}.exe');
  if FileExists(HelperPath) and XbOwnsHelperService(HelperPath) then
    Exec(HelperPath, 'uninstall', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure ClearStaleProxy;
var
  AppPath: String;
  ResultCode: Integer;
begin
  AppPath := ExpandConstant('{app}\{{EXECUTABLE_NAME}}');
  if FileExists(AppPath) then
    Exec(AppPath, '--clear-stale-proxy', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

function PointsIntoApp(Value: String): Boolean;
begin
  Result := Pos(Lowercase(AddBackslash(ExpandConstant('{app}'))), Lowercase(Value)) > 0;
end;

// The value name is appName and the schemes are protocolSchemes, both in
// lib/common.
procedure RemoveUserRegistrations;
var
  Schemes: TArrayOfString;
  Value: String;
  i: Integer;
begin
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{APP_NAME}}', Value) and PointsIntoApp(Value) then
  begin
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{APP_NAME}}');
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', '{{APP_NAME}}');
  end;

  Schemes := ['XBOARD_SCHEME'];
  for i := 0 to GetArrayLength(Schemes)-1 do
  begin
    if RegQueryStringValue(HKCU, 'Software\Classes\' + Schemes[i] + '\shell\open\command', '', Value) and PointsIntoApp(Value) then
    begin
      RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\' + Schemes[i]);
    end;
  end;
end;

function RunProxyCleanup(Action: String): Boolean;
var
  Code: Integer;
  CorePath, SnapshotPath: String;
begin
  Result := False;
  CorePath := ExpandConstant('{app}\') + ChangeFileExt('{{EXECUTABLE_NAME}}', '') + 'Core.exe';
  if not FileExists(CorePath) then exit;
  try
    if Action = 'capture' then ExtractTemporaryFile('xb_proxy_cleanup.exe');
    SnapshotPath := ExpandConstant('{tmp}\xb-owned-proxy.bin');
    Result := Exec(ExpandConstant('{tmp}\xb_proxy_cleanup.exe'),
      Action + ' "' + CorePath + '" "' + SnapshotPath + '"',
      ExpandConstant('{tmp}'), SW_HIDE, ewWaitUntilTerminated, Code) and (Code = 0);
    if not Result then Log('Proxy ownership check unavailable: ' + Action);
  except
    Log('Cannot prepare proxy ownership check: ' + Action);
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Captured: Boolean;
begin
  Captured := RunProxyCleanup('capture');
  UnregisterHelperService;
  KillProcesses;
  if Captured then RunProxyCleanup('clear');
  Result := '';
end;

function NeedRestart(): Boolean;
begin
  XbFinishVCRuntime;
  // Silent callers receive 3010 without asking Inno to reboot for VC++.
  Result := XbVcPendingRestart and not WizardSilent;
end;

function XbCanStartApp: Boolean;
begin
  Result := XbVcChecked and (XbVcStopCode = 0) and not XbVcPendingRestart;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then XbFinishVCRuntime;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID <> wpFinished then exit;
  if XbVcStopCode <> 0 then begin
    WizardForm.FinishedHeadingLabel.Caption := CustomMessage('XbVcIncomplete');
    WizardForm.AdjustLabelHeight(WizardForm.FinishedHeadingLabel);
    WizardForm.FinishedLabel.Top := WizardForm.FinishedHeadingLabel.Top +
      WizardForm.FinishedHeadingLabel.Height;
    WizardForm.FinishedLabel.Caption := CustomMessage('XbVcFinishFailed');
    WizardForm.AdjustLabelHeight(WizardForm.FinishedLabel);
    WizardForm.YesRadio.Top := WizardForm.FinishedLabel.Top + WizardForm.FinishedLabel.Height;
    WizardForm.NoRadio.Top := WizardForm.YesRadio.Top + ScaleY(22);
  end else if XbVcPendingRestart and not WizardForm.YesRadio.Visible then begin
    // /NORESTART hides the restart controls. Otherwise retain Inno's native
    // restart prompt and its DPI/language-aware layout.
    WizardForm.FinishedLabel.Caption := CustomMessage('XbVcReboot');
    WizardForm.AdjustLabelHeight(WizardForm.FinishedLabel);
  end;
  if WizardForm.NoRadio.Visible then WizardForm.NoRadio.Checked := True;
end;

function GetCustomSetupExitCode: Integer;
begin
  Result := 0;
  if XbVcStopCode <> 0 then Result := 4000
  else if WizardSilent and XbVcPendingRestart then Result := 3010;
end;

function InitializeUninstall(): Boolean;
begin
  // Same as upstream: these actions precede the uninstall confirmation.
  UnregisterHelperService;
  KillProcesses;
  ClearStaleProxy;
  Result := True;
end;

// Called only after the user confirms an interactive uninstall, while the
// installed maintenance script still exists. Never delete data during update.
procedure RemoveUserData;
var
  PowerShellPath, ScriptPath, RetainedPaths: String;
  ResultCode: Integer;
  Started: Boolean;
begin
  ScriptPath := ExpandConstant('{app}\maintenance\remove_brand_user_data.ps1');
  PowerShellPath := ExpandConstant('{sysnative}\WindowsPowerShell\v1.0\powershell.exe');
  if not FileExists(PowerShellPath) then
    PowerShellPath := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  ResultCode := 20;
  Started := False;
  if FileExists(ScriptPath) then
    Started := Exec(PowerShellPath,
      '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
      ScriptPath + '" -Brand "{#XbDataSlug}"',
      ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, ResultCode);
  if Started and (ResultCode = 0) then exit;
  Log('Brand user data retained; cleanup exit code=' + IntToStr(ResultCode));
  if Started and (ResultCode = 10) then
    MsgBox(CustomMessage('XbDataUserUnknown'), mbInformation, MB_OK)
  else
  begin
    RetainedPaths := ExpandConstant('{userappdata}\com.cloud.app\{#XbDataSlug}') + #13#10 +
      ExpandConstant('{localappdata}\com.cloud.app\{#XbDataSlug}');
    MsgBox(CustomMessage('XbDataIncomplete') + #13#10 + RetainedPaths, mbInformation, MB_OK);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if (CurUninstallStep = usUninstall) and not UninstallSilent then
  begin
    if MsgBox(FmtMessage(CustomMessage('XbRemoveData'), [CustomMessage('XbDataBrand')]),
        mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      RemoveUserData;
  end;
  if CurUninstallStep = usPostUninstall then
    RemoveUserRegistrations;
end;

[Languages]
{% for locale in LOCALES %}
{% if locale.lang == 'en' %}Name: "english"; MessagesFile: "compiler:Default.isl"{% endif %}
{% if locale.lang == 'hy' %}Name: "armenian"; MessagesFile: "compiler:Languages\\Armenian.isl"{% endif %}
{% if locale.lang == 'bg' %}Name: "bulgarian"; MessagesFile: "compiler:Languages\\Bulgarian.isl"{% endif %}
{% if locale.lang == 'ca' %}Name: "catalan"; MessagesFile: "compiler:Languages\\Catalan.isl"{% endif %}
{% if locale.lang == 'zh' %}
Name: "chineseSimplified"; MessagesFile: {% if locale.file %}{{ locale.file }}{% else %}"compiler:Languages\\ChineseSimplified.isl"{% endif %}
{% endif %}
{% if locale.lang == 'co' %}Name: "corsican"; MessagesFile: "compiler:Languages\\Corsican.isl"{% endif %}
{% if locale.lang == 'cs' %}Name: "czech"; MessagesFile: "compiler:Languages\\Czech.isl"{% endif %}
{% if locale.lang == 'da' %}Name: "danish"; MessagesFile: "compiler:Languages\\Danish.isl"{% endif %}
{% if locale.lang == 'nl' %}Name: "dutch"; MessagesFile: "compiler:Languages\\Dutch.isl"{% endif %}
{% if locale.lang == 'fi' %}Name: "finnish"; MessagesFile: "compiler:Languages\\Finnish.isl"{% endif %}
{% if locale.lang == 'fr' %}Name: "french"; MessagesFile: "compiler:Languages\\French.isl"{% endif %}
{% if locale.lang == 'de' %}Name: "german"; MessagesFile: "compiler:Languages\\German.isl"{% endif %}
{% if locale.lang == 'he' %}Name: "hebrew"; MessagesFile: "compiler:Languages\\Hebrew.isl"{% endif %}
{% if locale.lang == 'is' %}Name: "icelandic"; MessagesFile: "compiler:Languages\\Icelandic.isl"{% endif %}
{% if locale.lang == 'it' %}Name: "italian"; MessagesFile: "compiler:Languages\\Italian.isl"{% endif %}
{% if locale.lang == 'ja' %}Name: "japanese"; MessagesFile: "compiler:Languages\\Japanese.isl"{% endif %}
{% if locale.lang == 'no' %}Name: "norwegian"; MessagesFile: "compiler:Languages\\Norwegian.isl"{% endif %}
{% if locale.lang == 'pl' %}Name: "polish"; MessagesFile: "compiler:Languages\\Polish.isl"{% endif %}
{% if locale.lang == 'pt' %}Name: "portuguese"; MessagesFile: "compiler:Languages\\Portuguese.isl"{% endif %}
{% if locale.lang == 'ru' %}Name: "russian"; MessagesFile: "compiler:Languages\\Russian.isl"{% endif %}
{% if locale.lang == 'sk' %}Name: "slovak"; MessagesFile: "compiler:Languages\\Slovak.isl"{% endif %}
{% if locale.lang == 'sl' %}Name: "slovenian"; MessagesFile: "compiler:Languages\\Slovenian.isl"{% endif %}
{% if locale.lang == 'es' %}Name: "spanish"; MessagesFile: "compiler:Languages\\Spanish.isl"{% endif %}
{% if locale.lang == 'tr' %}Name: "turkish"; MessagesFile: "compiler:Languages\\Turkish.isl"{% endif %}
{% if locale.lang == 'uk' %}Name: "ukrainian"; MessagesFile: "compiler:Languages\\Ukrainian.isl"{% endif %}
{% endfor %}

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: {% if CREATE_DESKTOP_ICON != true %}unchecked{% else %}checkedonce{% endif %}
[Files]
Source: "{{SOURCE_DIR}}\\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; NOTE: Don't use "Flags: ignoreversion" on any shared system files

[Icons]
Name: "{autoprograms}\\{{DISPLAY_NAME}}"; Filename: "{app}\\{{EXECUTABLE_NAME}}"
Name: "{autodesktop}\\{{DISPLAY_NAME}}"; Filename: "{app}\\{{EXECUTABLE_NAME}}"; Tasks: desktopicon
[Run]
Filename: "{app}\\{{EXECUTABLE_NAME}}"; Description: "{cm:LaunchProgram,{{DISPLAY_NAME}}}"; Check: XbCanStartApp; Flags: {% if PRIVILEGES_REQUIRED == 'admin' %}runascurrentuser{% endif %} nowait postinstall skipifsilent
