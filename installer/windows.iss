; Windows setup for one game's packaged folder (scripts/package.sh output). Built by CI:
;
;   ISCC /DAppExe=PathOfBuildingResking "/DAppTitle=Path of Building Resking" /DGame=poe1
;        /DAppVersion=0.1.4 /DSourceDir=<package folder> /DOutputDir=<folder> /DOutputName=<name>
;        installer\windows.iss
;
; The setup asks whether to install for the current user (no admin, writable folder: PoB and
; the app update in place) or for all users (Program Files; PoB's files are then copied to
; %APPDATA% on first start). Updates re-run it silently with the previous choice
; (src/selfupdate.rs); /relaunch=1 starts the app again afterwards.
;
; /DUpdateOnly builds the update setup the app downloads: the executables only (a few MB), as
; PoB's files update through PoB's own updater. It only makes sense over an existing install.

[Setup]
AppId={#AppExe}
AppName={#AppTitle}
AppVersion={#AppVersion}
AppPublisher=wellrcosta
AppPublisherURL=https://github.com/wellrcosta/PathOfBuildingResking
DefaultDirName={autopf}\{#AppExe}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename={#OutputName}
SetupIconFile=..\assets\icon\{#Game}.ico
UninstallDisplayIcon={app}\{#AppExe}.exe
CloseApplications=yes
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
#ifdef UpdateOnly
Source: "{#SourceDir}\{#AppExe}.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\resking-browser.exe"; DestDir: "{app}"; Flags: ignoreversion
#else
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#endif

[Icons]
Name: "{autoprograms}\{#AppTitle}"; Filename: "{app}\{#AppExe}.exe"
Name: "{autodesktop}\{#AppTitle}"; Filename: "{app}\{#AppExe}.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}.exe"; Description: "{cm:LaunchProgram,{#AppTitle}}"; Flags: nowait postinstall skipifsilent runasoriginaluser
Filename: "{app}\{#AppExe}.exe"; Flags: nowait runasoriginaluser; Check: RelaunchRequested

[UninstallDelete]
; PoB's updater adds files to its folder that the setup doesn't know about.
Type: filesandordirs; Name: "{app}\{#Game}"

[Code]
function RelaunchRequested: Boolean;
begin
  Result := ExpandConstant('{param:relaunch|0}') = '1';
end;
