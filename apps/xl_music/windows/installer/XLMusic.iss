; The updater swaps the complete player directory. Keep the uninstaller outside it.
[Setup]
AppId=XLMusic
AppName=XLMusic
AppVersion={#Version}
AppVerName=XLMusic {#Version}
AppPublisher=XLMusic
AppPublisherURL=https://github.com/qylazy/XLMusic
AppUpdatesURL=https://github.com/qylazy/XLMusic/releases/latest
VersionInfoVersion={#Version}.{#Build}
VersionInfoProductName=XLMusic
DefaultDirName={localappdata}\Programs\XLMusic Desktop
DisableDirPage=no
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
WizardStyle=modern
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\player\xl_music.exe
UninstallDisplayName=XLMusic
OutputDir={#Output}
OutputBaseFilename=XLMusic-Setup-{#Version}-windows-x64
Compression=lzma2/fast
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
SetupMutex=XLMusicWindowsSetup

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "zh"; MessagesFile: "{#Chinese}"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}\player"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\XLMusic"; Filename: "{app}\player\xl_music.exe"; WorkingDir: "{app}\player"
Name: "{userdesktop}\XLMusic"; Filename: "{app}\player\xl_music.exe"; WorkingDir: "{app}\player"; Tasks: desktopicon

[Run]
Filename: "{app}\player\xl_music.exe"; WorkingDir: "{app}\player"; Description: "{cm:LaunchProgram,XLMusic}"; Flags: nowait postinstall skipifsilent
