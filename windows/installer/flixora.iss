; Flixora Windows x64 Installer Script (Inno Setup 6)
; Stable AppId must NEVER be changed across releases so upgrades replace
; the existing installation cleanly while preserving %APPDATA% user data.

#ifndef MyAppVersion
  #define MyAppVersion "0.5.1"
#endif

#ifndef MyReleaseTag
  #define MyReleaseTag "v" + MyAppVersion
#endif

#ifndef MySourceDir
  #define MySourceDir "..\..\build\windows\x64\runner\Release"
#endif

#ifndef MyOutputDir
  #define MyOutputDir "..\.."
#endif

[Setup]
AppId={{7E8A4B3C-9D12-4F6A-B8C1-2E5D9A0F3B47}
AppName=Flixora
AppVersion={#MyAppVersion}
AppVerName=Flixora {#MyAppVersion}
AppPublisher=dev.flixora
AppPublisherURL=https://github.com/Maduranga14/flixora
AppSupportURL=https://github.com/Maduranga14/flixora/issues
AppUpdatesURL=https://github.com/Maduranga14/flixora/releases
DefaultDirName={autopf}\Flixora
DefaultGroupName=Flixora
AllowNoIcons=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
CloseApplications=yes
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no
OutputDir={#MyOutputDir}
OutputBaseFilename=flixora-{#MyReleaseTag}-windows-x64-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\flixora.exe
UninstallDisplayName=Flixora
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
DisableProgramGroupPage=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Bundle the complete Flutter Windows release directory (flixora.exe, DLLs, data/, native assets)
Source: "{#MySourceDir}\*"; DestDir: "{app}"; Excludes: "*.WebView2\*"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Flixora"; Filename: "{app}\flixora.exe"
Name: "{group}\{cm:UninstallProgram,Flixora}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Flixora"; Filename: "{app}\flixora.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\flixora.exe"; Description: "{cm:LaunchProgram,Flixora}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}\flixora.exe.WebView2"
Type: dirifempty; Name: "{app}"
