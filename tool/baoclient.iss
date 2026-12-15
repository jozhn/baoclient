#ifndef Version
  #error Version must come from pubspec.yaml
#endif

[Setup]
AppId={{3777B0F4-DFE0-4194-80D6-9603D49AB534}
AppName=BaoClient
AppVersion={#Version}
VersionInfoVersion={#Version}.0
AppPublisher=BaoClient
AppPublisherURL=https://github.com/jozhn/baoclient
DefaultDirName={localappdata}\Programs\BaoClient
DefaultGroupName=BaoClient
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
AppMutex=Local\dev.baoclient.link-v2
UninstallDisplayIcon={app}\BaoClient.exe
OutputDir=..\build\installers
OutputBaseFilename=BaoClient-{#Version}-windows-{#Arch}-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
#if Arch == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\BaoClient"; Filename: "{app}\BaoClient.exe"
Name: "{autodesktop}\BaoClient"; Filename: "{app}\BaoClient.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\BaoClient.exe"; Description: "{cm:LaunchProgram,BaoClient}"; Flags: nowait postinstall skipifsilent
