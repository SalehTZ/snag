; Snag for Windows installer (Inno Setup 6).
; Build after `flutter build windows --release`:
;   ISCC.exe /DAppVersion=0.4.0 windows\packaging\snag.iss
#ifndef AppVersion
  #define AppVersion "0.4.0"
#endif

[Setup]
AppId={{8D3A0C7E-4E6A-4D5E-9E2B-5B6F2C1A7D44}}
AppName=Snag
AppVersion={#AppVersion}
AppVerName=Snag {#AppVersion}
AppPublisher=SalehTZ
AppPublisherURL=https://salehtz.github.io/snag/
AppSupportURL=https://github.com/SalehTZ/snag/issues
AppUpdatesURL=https://github.com/SalehTZ/snag/releases
DefaultDirName={localappdata}\Programs\Snag
DefaultGroupName=Snag
DisableProgramGroupPage=yes
OutputDir=..\..\dist
OutputBaseFilename=snag-windows-x64-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\snag.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableWelcomePage=no
LicenseFile=..\..\LICENSE

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Snag"; Filename: "{app}\snag.exe"
Name: "{autodesktop}\Snag"; Filename: "{app}\snag.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\snag.exe"; Description: "{cm:LaunchProgram,Snag}"; Flags: nowait postinstall skipifsilent
