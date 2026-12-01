; Kinora setup for Windows: per-user, no admin rights.
; Build: iscc /DAppVersion=0.1.0 /DSourceDir=<folder with kinora.exe and its DLLs> kinora.iss
; Writes dist\kinora-<version>-windows-x64-setup.exe at the repo root.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\..\dist\kinora-windows"
#endif

[Setup]
; Never change AppId: it ties upgrades and the uninstaller to earlier installs.
AppId={{6F1C2B8E-4A7D-4E39-9C51-3D8B2E7A0F64}
AppName=Kinora
AppVersion={#AppVersion}
AppVerName=Kinora {#AppVersion}
AppPublisher=shahriyardx
AppPublisherURL=https://github.com/shahriyardx/kinora
AppSupportURL=https://github.com/shahriyardx/kinora/issues
AppUpdatesURL=https://github.com/shahriyardx/kinora/releases
DefaultDirName={localappdata}\Programs\Kinora
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
ChangesAssociations=yes
CloseApplications=yes
WizardStyle=modern
SetupIconFile=kinora.ico
UninstallDisplayIcon={app}\kinora.ico
UninstallDisplayName=Kinora
OutputDir=..\..\..\dist
OutputBaseFilename=kinora-{#AppVersion}-windows-x64-setup
Compression=lzma2/max
SolidCompression=yes

[Tasks]
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "kinora.ico"; DestDir: "{app}"; Flags: ignoreversion

[InstallDelete]
; Old Qt/mpv DLLs from an earlier version must not linger next to new ones.
Type: filesandordirs; Name: "{app}\*"

[Icons]
Name: "{autoprograms}\Kinora"; Filename: "{app}\kinora.exe"; IconFilename: "{app}\kinora.ico"
Name: "{autodesktop}\Kinora"; Filename: "{app}\kinora.exe"; IconFilename: "{app}\kinora.ico"; Tasks: desktopicon

[Registry]
; Kinora shows up under "Open with" for these types; the user's default player stays.
Root: HKA; Subkey: "Software\Classes\Kinora.Video"; ValueType: string; ValueData: "Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Kinora.Video\DefaultIcon"; ValueType: string; ValueData: "{app}\kinora.ico"
Root: HKA; Subkey: "Software\Classes\Kinora.Video\shell\open\command"; ValueType: string; ValueData: """{app}\kinora.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Kinora.Torrent"; ValueType: string; ValueData: "Torrent"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Kinora.Torrent\DefaultIcon"; ValueType: string; ValueData: "{app}\kinora.ico"
Root: HKA; Subkey: "Software\Classes\Kinora.Torrent\shell\open\command"; ValueType: string; ValueData: """{app}\kinora.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4v\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpg\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m3u\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m3u8\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.torrent\OpenWithProgids"; ValueType: string; ValueName: "Kinora.Torrent"; ValueData: ""; Flags: uninsdeletevalue
; Lets "Open with" list Kinora for any of these types without a ProgID lookup.
Root: HKA; Subkey: "Software\Classes\Applications\kinora.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "Kinora"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\kinora.exe\shell\open\command"; ValueType: string; ValueData: """{app}\kinora.exe"" ""%1"""
; magnet: links open in Kinora.
Root: HKA; Subkey: "Software\Classes\magnet"; ValueType: string; ValueData: "URL:Magnet link"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\magnet"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\magnet\DefaultIcon"; ValueType: string; ValueData: "{app}\kinora.ico"
Root: HKA; Subkey: "Software\Classes\magnet\shell\open\command"; ValueType: string; ValueData: """{app}\kinora.exe"" ""%1"""

[Run]
Filename: "{app}\kinora.exe"; Description: "{cm:LaunchProgram,Kinora}"; Flags: nowait postinstall skipifsilent
; Kinora's own updater runs this setup with /SILENT /RELAUNCH=1 and has quit: start the new version.
Filename: "{app}\kinora.exe"; Flags: nowait; Check: Relaunch

[Code]
function Relaunch: Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;
