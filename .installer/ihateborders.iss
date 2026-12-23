; Built by .scripts\buildInstaller.ps1, which passes AppVersion and AppURL.
#define AppName "ihateborders"
#define AppExeName "ihateborders.exe"
#define ConsoleName "ihateborders.com"

[Setup]
; Never change AppId: it is how an update finds and replaces the installed copy.
AppId=fosterbarnes.ihateborders
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=fosterbarnes
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}
VersionInfoVersion={#AppVersion}
UninstallDisplayIcon={app}\{#AppExeName}
; Installs for the current user, so Windows doesn't ask for administrator rights.
PrivilegesRequired=lowest
DefaultDirName={autopf}\{#AppName}
DisableProgramGroupPage=yes
DisableWelcomePage=no
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
ChangesEnvironment=yes
; Closing the window only hides the app in the tray, so CloseApp below stops it instead.
CloseApplications=no
LicenseFile=..\LICENSE
SetupIconFile=..\assets\icon.ico
WizardStyle=modern dark
WizardBackColor=#101014
WizardImageBackColor=#101014
WizardSmallImageBackColor=#101014
WizardImageFile=wizard-large.png
WizardSmallImageFile=wizard-small.png
OutputDir=..\publish
OutputBaseFilename={#AppName}_installer

[Tasks]
Name: startmenuicon; Description: "Create a Start Menu shortcut"; GroupDescription: "{cm:AdditionalIcons}"
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: addtopath; Description: "Add to PATH, to use ihateborders in a terminal"; GroupDescription: "Command line:"; Flags: unchecked

[Files]
Source: "..\publish\{#AppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\publish\{#ConsoleName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: startmenuicon
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Environment"; ValueType: expandsz; ValueName: "Path"; ValueData: "{olddata};{app}"; Tasks: addtopath; Check: NotInPath

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';
  RuntimeKey = 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64';
  RuntimeURL = 'https://aka.ms/vc14/vc_redist.x64.exe';

procedure CloseApp;
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM {#AppExeName}', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

// The GPL isn't an agreement to accept, so the license page starts out accepted.
procedure InitializeWizard;
begin
  WizardForm.LicenseAcceptedRadio.Checked := True;
end;

// An older runtime than 14.40 can crash apps that are built with a newer one.
function HasRuntime: Boolean;
var
  Installed, Minor: Cardinal;
begin
  Result := RegQueryDWordValue(HKLM64, RuntimeKey, 'Installed', Installed) and (Installed = 1) and
    RegQueryDWordValue(HKLM64, RuntimeKey, 'Minor', Minor) and (Minor >= 40);
end;

// The only step that asks for administrator rights. Returns what went wrong, if anything did.
function InstallRuntime: String;
var
  Page: TOutputMarqueeProgressWizardPage;
  ResultCode: Integer;
begin
  Result := '';
  Page := CreateOutputMarqueeProgressPage('Microsoft Visual C++', 'ihateborders needs this to run. Downloading it from Microsoft and installing it.');
  Page.Show;
  try
    try
      Page.Animate;
      DownloadTemporaryFile(RuntimeURL, 'vc_redist.x64.exe', '', nil);
      if not ShellExec('runas', ExpandConstant('{tmp}\vc_redist.x64.exe'), '/install /quiet /norestart', '', SW_SHOW, ewWaitUntilTerminated, ResultCode) then
        Result := SysErrorMessage(ResultCode)
      // 1638: a newer one is there. 3010: done, after a restart.
      else if (ResultCode <> 0) and (ResultCode <> 1638) and (ResultCode <> 3010) then
        Result := 'Error ' + IntToStr(ResultCode);
    except
      Result := GetExceptionMessage;
    end;
  finally
    Page.Hide;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not HasRuntime then
    Result := InstallRuntime;
  if Result <> '' then
    Result := 'Microsoft Visual C++ could not be installed: ' + Result + #13#10#13#10 + 'Install it from ' + RuntimeURL + ' and try again.'
  else
    CloseApp;
end;

function NotInPath: Boolean;
var
  Path: String;
begin
  Result := not RegQueryStringValue(HKCU, 'Environment', 'Path', Path) or
    (Pos(';' + Lowercase(ExpandConstant('{app}')) + ';', ';' + Lowercase(Path) + ';') = 0);
end;

procedure RemoveFromPath;
var
  Path, Folder: String;
  At: Integer;
begin
  Folder := ';' + ExpandConstant('{app}');
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', Path) then
    Exit;
  At := Pos(Lowercase(Folder) + ';', Lowercase(Path) + ';');
  if At > 0 then
  begin
    Delete(Path, At, Length(Folder));
    RegWriteExpandStringValue(HKCU, 'Environment', 'Path', Path);
  end;
end;

// The app adds its own startup entry. Only remove it if it starts this copy, not a portable one.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Command: String;
begin
  if CurUninstallStep <> usUninstall then
    Exit;
  CloseApp;
  RemoveFromPath;
  if RegQueryStringValue(HKCU, RunKey, '{#AppName}', Command) and
     (Pos(Lowercase(ExpandConstant('{app}\{#AppExeName}')), Lowercase(Command)) > 0) then
    RegDeleteValue(HKCU, RunKey, '{#AppName}');
end;
