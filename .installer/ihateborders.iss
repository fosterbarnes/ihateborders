; Built by .scripts\buildInstaller.ps1, which passes AppVersion and AppURL.
#define AppName "ihateborders"
#define AppExeName "ihateborders.exe"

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

[Files]
Source: "..\publish\{#AppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: startmenuicon
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';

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

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  CloseApp;
  Result := '';
end;

// The app adds its own startup entry. Only remove it if it starts this copy, not a portable one.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Command: String;
begin
  if CurUninstallStep <> usUninstall then
    Exit;
  CloseApp;
  if RegQueryStringValue(HKCU, RunKey, '{#AppName}', Command) and
     (Pos(Lowercase(ExpandConstant('{app}\{#AppExeName}')), Lowercase(Command)) > 0) then
    RegDeleteValue(HKCU, RunKey, '{#AppName}');
end;
