; SoundLounge for Windows. Per-user install, no admin prompt.
; Build: ISCC /DBundle=<Release bundle folder> packaging\windows.iss
#ifndef Bundle
  #define Bundle "..\app\build\windows\x64\runner\Release"
#endif
#define AppVersion "2.5.0"

[Setup]
; New id on purpose: this is a separate app from the old Sound Lounge 1.x.
AppId={{5B0E7C1A-3C5F-4E0B-9B7E-6D2A1F84C9E3}
AppName=SoundLounge
AppVersion={#AppVersion}
AppPublisher=SoundLounge
DefaultDirName={localappdata}\Programs\SoundLounge Pocket
; A folder others can write to would let them slip in a library, and an own choice could be any folder.
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=out
OutputBaseFilename=SoundLounge-{#AppVersion}-windows-setup
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\soundlounge.exe
UninstallDisplayName=SoundLounge
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
AppMutex=SoundLoungePocket.SingleInstance

[Tasks]
Name: desktopicon; Description: "Create a desktop shortcut"

[InstallDelete]
Type: filesandordirs; Name: "{app}\data"; Check: InOwnFolder
; Libraries of earlier versions that nothing would ever update again.
Type: files; Name: "{app}\*.dll"; Check: InOwnFolder

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\SoundLounge"; Filename: "{app}\soundlounge.exe"
Name: "{autodesktop}\SoundLounge"; Filename: "{app}\soundlounge.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\soundlounge.exe"; Description: "Open SoundLounge"; Flags: nowait postinstall skipifsilent
; The app started this to update itself, see app/lib/update/installers.dart.
Filename: "{app}\soundlounge.exe"; Flags: nowait; Check: IsUpdate

; The library in %APPDATA%\SoundLounge (likes, playlists, tapes, own files) is kept on uninstall.

[Code]
const
  Running = 'SoundLoungePocket.SingleInstance';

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

// Versions up to 2.2 let the user choose a folder, which may hold other programs' files too.
function InOwnFolder: Boolean;
begin
  Result := CompareText(ExpandConstant('{app}'), ExpandConstant('{localappdata}\Programs\SoundLounge Pocket')) = 0;
end;

