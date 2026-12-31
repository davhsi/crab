; Inno Setup script for a per-user install of Crab for Windows.
; Build after windows\scripts\publish.ps1 has populated windows\publish\win-x64.
;   iscc windows\installer\crab.iss
; Output: dist\Crab-<version>-win-x64-Setup.exe

#define MyAppName "Crab"
#define MyAppVersion "0.2.0"
#define MyAppPublisher "Crab contributors"
#define MyAppURL "https://github.com/davhsi/crab"
#define MyAppExeName "Crab.exe"

[Setup]
AppId={{8D6C7B0E-2C1A-4E57-9D4B-2B7F0C0A5E11}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\Crab
DefaultGroupName=Crab
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\..\dist
OutputBaseFilename=Crab-{#MyAppVersion}-win-x64-Setup
SetupIconFile=..\Crab.App\Assets\crab.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked

[Files]
Source: "..\publish\win-x64\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Crab"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\Crab"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch Crab"; Flags: nowait postinstall skipifsilent
