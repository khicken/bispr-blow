; BisprBlow-Setup.exe: a small per-user installer that downloads the app and puts it in Start and in
; Windows' list of installed apps. package.ps1 compiles it and passes the zip's facts, so the hash in it
; is of exactly the zip in the same release.
#define Repo "https://github.com/khicken/bispr-blow"

[Setup]
; UpdateChecker.cs writes the version under this id after an update. Changing it strands installs.
AppId={{6A0C7F0E-5B0B-4E0B-9C1D-7B1A5B0E2F31}
AppName=BisprBlow
AppVersion={#Version}
AppVerName=BisprBlow
AppPublisher=BisprBlow
AppPublisherURL={#Repo}
; The folder build.ps1 and the updater use, and one the updater can write without an admin prompt.
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\BisprBlow
UsePreviousAppDir=no
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
DisableWelcomePage=yes
DisableFinishedPage=yes
ArchitecturesAllowed=x64compatible
MinVersion=10.0.19041
ArchiveExtraction=full
SetupIconFile=Resources\AppIcon.ico
UninstallDisplayIcon={app}\BisprBlow.exe
WizardStyle=modern
OutputDir=..\.build
OutputBaseFilename=BisprBlow-Setup

[InstallDelete]
; 58 MB that versions before 0.3.02 shipped by mistake.
Type: filesandordirs; Name: "{app}\runtimes\linux-x64"

[Files]
Source: "{#Url}"; DestDir: "{app}"; DestName: "BisprBlow-Windows.zip"; Hash: "{#Hash}"; ExternalSize: {#Size}; \
    Flags: external download extractarchive ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\BisprBlow"; Filename: "{app}\BisprBlow.exe"; WorkingDir: "{app}"

[Run]
Filename: "{app}\BisprBlow.exe"; Flags: nowait

[UninstallDelete]
; The updater adds files Setup never saw. The second is the models, the log and staged updates; settings
; and history are in %APPDATA% and stay.
Type: filesandordirs; Name: "{app}"
Type: filesandordirs; Name: "{localappdata}\BisprBlow"

[Registry]
; Written by the app, removed with it: the sign-in link and start with Windows.
Root: HKCU; Subkey: "Software\Classes\bisprblow"; Flags: uninsdeletekey dontcreatekey
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "BisprBlow"; ValueType: none; Flags: uninsdeletevalue dontcreatekey

[Code]
// It has no window to close politely, and its files cannot be replaced while it runs.
procedure CloseApp;
var
  Code: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM BisprBlow.exe', '', SW_HIDE, ewWaitUntilTerminated, Code);
  if Code = 0 then Sleep(1000);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  CloseApp;
  Result := '';
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
begin
  if Step = usUninstall then CloseApp;
end;
