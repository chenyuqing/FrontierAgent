#define AppVersion "0.2.0"
[Setup]
AppId={{6B81FCA1-6403-428C-B82F-EDBE404261AF}
AppName=FrontierAgent
AppVersion={#AppVersion}
AppPublisher=chenyuqing
AppPublisherURL=https://github.com/chenyuqing/FrontierAgent
DefaultDirName={localappdata}\Programs\FrontierAgent
DefaultGroupName=FrontierAgent
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\dist
OutputBaseFilename=FrontierAgent-windows-{#AppVersion}-x64-Setup
SetupIconFile=..\FrontierAgent.Windows\App.ico
UninstallDisplayIcon={app}\FrontierAgent.exe
Compression=lzma2
SolidCompression=yes
; Codex contains large executables; the encoder's dictionary need not hold them.
LZMADictionarySize=32768
WizardStyle=modern
[Files]
Source: "..\dist\app\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{group}\FrontierAgent"; Filename: "{app}\FrontierAgent.exe"
[Run]
Filename: "{app}\FrontierAgent.exe"; Description: "Launch FrontierAgent"; Flags: nowait postinstall skipifsilent
