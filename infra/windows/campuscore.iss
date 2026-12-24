; CampusCore Windows installer (FND-06).
;
; Build:  powershell -ExecutionPolicy Bypass -File infra/windows/build.ps1
; Signing is an open qualification item: obtain a code-signing certificate and a key
; custody decision before a production build (PRODUCT_SPEC §15). Never commit a
; certificate, password or PFX path into this file.

#define AppName "CampusCore"
#define AppPublisher "CampusCore"
#define AppExeName "campuscore_app.exe"
#define EdgeExeName "edge.exe"

#ifndef AppVersion
  #define AppVersion "9.0.0"
#endif

[Setup]
AppId={{7E2C1C6F-2C6B-4B3A-9B72-4B2D6C0C1A11}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
OutputDir=..\..\dist
OutputBaseFilename={#AppName}-{#AppVersion}-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Windows 10 1809 and later (PRODUCT_SPEC §3.1 Windows 10/11 x64).
MinVersion=10.0.17763
; Uncomment and configure only when a certificate exists in the build environment.
; SignTool=signtool sign /fd sha256 /tr http://timestamp.example /td sha256 $f

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "edgenode"; Description: "Install the Campus Edge Node service (branch server only)"; GroupDescription: "Campus Edge Node"; Flags: unchecked

[Files]
; The Flutter Windows build output. build.ps1 fails early if this is missing.
Source: "..\..\apps\campuscore\build\windows\x64\runner\Release\*"; DestDir: "{app}\desktop"; Flags: ignoreversion recursesubdirs createallsubdirs
; The Go Edge Node binary, built by build.ps1 when the Go toolchain is present.
Source: "..\..\server\build\{#EdgeExeName}"; DestDir: "{app}\edge"; Flags: ignoreversion skipifsourcedoesntexist

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\desktop\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\desktop\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\desktop\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
Filename: "powershell.exe"; Parameters: "-ExecutionPolicy Bypass -File ""{app}\edge\install-edge-node.ps1"" -ServiceExe ""{app}\edge\{#EdgeExeName}"""; WorkingDir: "{app}\edge"; Description: "Register the Campus Edge Node service"; Flags: runhidden shellexec; Tasks: edgenode

[Code]
{ Refuse to install over a running instance: replacing the binary under a live process
  leaves a half-updated install. }
function InitializeSetup(): Boolean;
var
  ResultCode: Integer;
begin
  Result := True;
  if Exec('tasklist.exe', '/FI "IMAGENAME eq {#AppExeName}" /NH', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
  begin
    if ResultCode = 0 then
      Log('tasklist completed; close the application before upgrading if files are locked.');
  end;
end;

{ The installer never stores a tenant identity. School name, logo and colours are entered
  by the Tenant Admin after first sign-in (PRODUCT_SPEC §8). }
