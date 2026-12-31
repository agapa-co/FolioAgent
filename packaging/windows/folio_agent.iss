; FolioAgent Windows 10/11 x64 Inno Setup Installer Script
; Recommended build via:
; powershell -ExecutionPolicy Bypass -File packaging\windows\build_windows_release.ps1
; Direct build via:
; ISCC.exe /DMyAppVersion=0.0.6 /DMyAppNumericVersion=0.0.6.6 packaging\windows\folio_agent.iss

#ifndef MyAppName
  #define MyAppName "FolioAgent"
#endif
#ifndef MyAppVersion
  #define MyAppVersion "0.0.6"
#endif
#ifndef MyAppNumericVersion
  #define MyAppNumericVersion "0.0.6.0"
#endif
#ifndef MyAppPublisher
  #define MyAppPublisher "FolioAgent"
#endif
#ifndef MyAppExeName
  #define MyAppExeName "folio_agent.exe"
#endif
#ifndef BuildDir
  #define BuildDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist\windows"
#endif

[Setup]
AppId={{8D6B9E12-4F5A-4D7A-9C3E-2A7E91F0B321}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL=https://github.com/agapa-co/FolioAgent
AppSupportURL=https://github.com/agapa-co/FolioAgent/issues
AppUpdatesURL=https://github.com/agapa-co/FolioAgent/releases
VersionInfoVersion={#MyAppNumericVersion}
VersionInfoProductName={#MyAppName}
VersionInfoDescription=FolioAgent — Offline Document Intelligence & Local AI Agent
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
AllowNoIcons=yes
MinVersion=10.0.17763
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Default to per-user install (no UAC needed), while supporting /CURRENTUSER and /ALLUSERS (WinGet dual-scope).
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog commandline
; Cleanly close running instances during upgrades so native DLLs can be replaced.
CloseApplications=yes
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no
OutputDir={#OutputDir}
OutputBaseFilename=FolioAgent-{#MyAppVersion}-windows-x64-setup
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Exclude portable mode markers so standard installed builds always use user profile storage.
Source: "{#BuildDir}\*"; DestDir: "{app}"; Excludes: "portable.flag,folio_agent.portable,portable.json"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
