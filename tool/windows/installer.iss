; Builds SseddumeLabs-Setup.exe (run by the "Build Windows" workflow with Inno Setup).
; Defines passed in by the workflow: SourceDir (the Release folder), AppVersion.
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{6E3C7B52-5D0A-4C58-9D0B-5A5E11A0B1C1}
AppName=Sseddume Labs
AppVersion={#AppVersion}
AppPublisher=SSEDDUME LABS
AppSupportPhone=+256 702 925 555
DefaultDirName={autopf}\Sseddume Labs
DefaultGroupName=Sseddume Labs
DisableProgramGroupPage=yes
OutputBaseFilename=SseddumeLabs-Setup
SetupIconFile=app_icon.ico
UninstallDisplayIcon={app}\sseddume_labs.exe
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "Put a Sseddume Labs icon on the desktop"; Flags: checkedonce

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{group}\Sseddume Labs"; Filename: "{app}\sseddume_labs.exe"
Name: "{autodesktop}\Sseddume Labs"; Filename: "{app}\sseddume_labs.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\sseddume_labs.exe"; Description: "Open Sseddume Labs"; Flags: nowait postinstall skipifsilent
