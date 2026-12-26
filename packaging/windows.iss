; PhonL for Windows. Per-user install, no admin prompt.
; Build: ISCC /DBundle=<Release bundle folder> packaging\windows.iss
#ifndef Bundle
  #define Bundle "..\app\build\windows\x64\runner\Release"
#endif
#define AppVersion "2.5.0"

[Setup]
; The id of SoundLounge 2.x, as the app was called up to 2.4, so that this takes its place.
AppId={{5B0E7C1A-3C5F-4E0B-9B7E-6D2A1F84C9E3}
AppName=PhonL
AppVersion={#AppVersion}
AppPublisher=PhonL
DefaultDirName={localappdata}\Programs\PhonL
UsePreviousAppDir=no
; A folder others can write to would let them slip in a library, and an own choice could be any folder.
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=out
OutputBaseFilename=PhonL-{#AppVersion}-windows-setup
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\phonl.exe
UninstallDisplayName=PhonL
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
AppMutex=PhonL.SingleInstance,SoundLoungePocket.SingleInstance

[Tasks]
Name: desktopicon; Description: "Create a desktop shortcut"

[InstallDelete]
Type: filesandordirs; Name: "{app}\data"; Check: InOwnFolder
; Libraries of earlier versions that nothing would ever update again.
Type: files; Name: "{app}\*.dll"; Check: InOwnFolder

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\PhonL"; Filename: "{app}\phonl.exe"
Name: "{autodesktop}\PhonL"; Filename: "{app}\phonl.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\phonl.exe"; Description: "Open PhonL"; Flags: nowait postinstall skipifsilent
; The app started this to update itself, see app/lib/update/installers.dart.
Filename: "{app}\phonl.exe"; Flags: nowait; Check: IsUpdate

; The library in %APPDATA%\PhonL (likes, mixtapes, own files) is kept on uninstall.

[Code]
const
  Running = 'PhonL.SingleInstance';
  UninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{5B0E7C1A-3C5F-4E0B-9B7E-6D2A1F84C9E3}_is1';

function IsUpdate: Boolean;
begin
  Result := ExpandConstant('{param:UPDATE|0}') = '1';
end;

// The app closes as soon as it has started this. Writing its library down can take a few seconds.
function InitializeSetup: Boolean;
var
  Waited: Integer;
begin
  Waited := 0;
  while IsUpdate and CheckForMutexes(Running) and (Waited < 20000) do
  begin
    Sleep(200);
    Waited := Waited + 200;
  end;
  Result := True;
end;

// The app cannot be put anywhere else, but nothing may ever be deleted from another folder.
function InOwnFolder: Boolean;
begin
  Result := CompareText(ExpandConstant('{app}'), ExpandConstant('{localappdata}\Programs\PhonL')) = 0;
end;

// SoundLounge had a folder, a name and shortcuts of its own, so its own uninstaller takes them away. That keeps the
// library. When it fails, the old app is merely still there.
procedure RemoveSoundLounge;
var
  Folder, Uninstaller: String;
  Code, Waited: Integer;
begin
  if not RegQueryStringValue(HKCU, UninstallKey, 'InstallLocation', Folder) then
    Exit;
  Folder := RemoveBackslashUnlessRoot(Folder);
  Uninstaller := Folder + '\unins000.exe';
  if not FileExists(Folder + '\soundlounge.exe') or not FileExists(Uninstaller) then
    Exit;
  if not Exec(Uninstaller, '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART', '', SW_HIDE, ewWaitUntilTerminated, Code) then
    Exit;
  Waited := 0;
  while FileExists(Uninstaller) and (Waited < 20000) do
  begin
    Sleep(200);
    Waited := Waited + 200;
  end;
end;

procedure CurStepChanged(Step: TSetupStep);
begin
  if Step = ssInstall then
    RemoveSoundLounge;
end;

