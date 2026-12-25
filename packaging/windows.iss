; SoundLounge for Windows. Per-user install, no admin prompt.
; Build: ISCC /DBundle=<Release bundle folder> packaging\windows.iss
#ifndef Bundle
  #define Bundle "..\app\build\windows\x64\runner\Release"
#endif
#define AppVersion "2.2.0"

[Setup]
; New id on purpose: this is a separate app from the old Sound Lounge 1.x.
AppId={{5B0E7C1A-3C5F-4E0B-9B7E-6D2A1F84C9E3}
AppName=SoundLounge
AppVersion={#AppVersion}
AppPublisher=SoundLounge
DefaultDirName={localappdata}\Programs\SoundLounge Pocket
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
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\SoundLounge"; Filename: "{app}\soundlounge.exe"
Name: "{autodesktop}\SoundLounge"; Filename: "{app}\soundlounge.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\soundlounge.exe"; Description: "Open SoundLounge"; Flags: nowait postinstall skipifsilent

; The library in %APPDATA%\SoundLounge (likes, playlists, tapes, own files) is kept on uninstall.
