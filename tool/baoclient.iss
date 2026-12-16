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
Uninstallable=not PortableUpdate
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
Name: "{autoprograms}\BaoClient"; Filename: "{app}\BaoClient.exe"; Check: not PortableUpdate
Name: "{autodesktop}\BaoClient"; Filename: "{app}\BaoClient.exe"; Tasks: desktopicon; Check: not RelaunchRequested

[Run]
Filename: "{app}\BaoClient.exe"; Description: "{cm:LaunchProgram,BaoClient}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\BaoClient.exe"; WorkingDir: "{app}"; Flags: nowait runasoriginaluser; Check: RelaunchRequested

[Code]
function RelaunchRequested: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:RELAUNCH|0}') = '1');
end;

function PortableUpdate: Boolean;
begin
  Result := RelaunchRequested and (ExpandConstant('{param:PORTABLE|0}') = '1');
end;

function OpenProcess(Access: DWORD; Inherit: BOOL; Pid: DWORD): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(Handle: THandle; Timeout: DWORD): DWORD;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(Handle: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';

// The client starts Setup before quitting so a launch failure leaves it open.
function InitializeSetup: Boolean;
var
  Pid: Integer;
  App: THandle;
begin
  Result := True;
  if not RelaunchRequested then Exit;
  Pid := StrToIntDef(ExpandConstant('{param:WAITPID|0}'), 0);
  if Pid <= 0 then Exit;
  App := OpenProcess($00100000, False, Pid); // SYNCHRONIZE
  if App = 0 then Exit;
  Log(Format('Waiting for BaoClient process %d', [Pid]));
  Result := WaitForSingleObject(App, 120000) = 0;
  CloseHandle(App);
  if not Result then Log('BaoClient did not exit. Update cancelled.');
end;
