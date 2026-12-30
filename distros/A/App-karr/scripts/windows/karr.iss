; Inno Setup script for the Windows installer of karr.exe and karrw.exe (Inno
; Setup 6.3 or later, 7.x included). scripts/windows/build-installer.sh runs the compiler
; with the version from lib/App/karr.pm; by hand, from the checkout root:
;
;   ISCC -DAppVersion=0.603 -DKarrExe=C:\path\to\karr.exe -O. scripts\windows\karr.iss
;
; KarrExe and KarrwExe default to karr.exe and karrw.exe in the checkout root,
; where build-binary.sh puts them.
;
; An update closes a running karr or karrw instead of failing on the file in
; use.
;
; Installs for all users (Program Files, Path in HKLM) or, with /CURRENTUSER or
; the dialog's choice, for the current user only (%LOCALAPPDATA%\Programs, Path
; in HKCU). Either way the install folder goes onto that Path once, and the
; uninstaller takes that entry out again -- only if Setup added it, which it
; remembers in the registry across updates.

#ifndef AppVersion
  #error Pass the version: ISCC -DAppVersion=<version> karr.iss
#endif
#ifndef KarrExe
  #define KarrExe "..\..\karr.exe"
#endif
#ifndef KarrwExe
  #define KarrwExe "..\..\karrw.exe"
#endif

[Setup]
; Fixed for good: an install with the same AppId replaces the old one in place.
AppId={{7B25554F-1B59-48B2-B93A-C1F023093456}
AppName=karr
AppVersion={#AppVersion}
AppPublisher=Torsten Raudssus
AppPublisherURL=https://github.com/Getty/karr
AppSupportURL=https://github.com/Getty/karr/issues
DefaultDirName={autopf}\karr
DisableProgramGroupPage=yes
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=dialog commandline
; x64compatible (6.3+) also admits Windows on Arm, which runs x64 programs.
; 64-bit install mode makes {autopf} Program Files, not Program Files (x86).
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
ChangesEnvironment=yes
; A karr that is running holds its exe. It has no window Restart Manager could
; ask to close, so it is ended (without this a silent update aborts with rc=5);
; karr commands are not restarted afterwards.
CloseApplications=force
RestartApplications=no
LicenseFile=..\..\LICENSE
OutputBaseFilename=karr-{#AppVersion}-windows-x64-setup
UninstallDisplayIcon={app}\karr.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "{#KarrExe}"; DestDir: "{app}"; DestName: "karr.exe"; Flags: ignoreversion
Source: "{#KarrwExe}"; DestDir: "{app}"; DestName: "karrw.exe"; Flags: ignoreversion

[Run]
; The first start of a pp exe unpacks it into a per-user PAR cache under
; %TEMP% -- 40 to 110 s with Defender scanning every file, 2 s once warm. An
; agent hook with a 30 s timeout would fail on that first start, so Setup
; takes it. runasoriginaluser: the cache belongs to whoever runs karr, so warm
; it for the user who started Setup, not for the account that elevated it.
; Another user on the machine still pays the first start once. Each exe has a
; cache of its own.
Filename: "{app}\karr.exe"; Parameters: "--version"; StatusMsg: "Preparing karr for its first start (this can take a minute)..."; Flags: runhidden waituntilterminated runasoriginaluser
Filename: "{app}\karrw.exe"; Parameters: "--version"; StatusMsg: "Preparing karrw for its first start (this can take a minute)..."; Flags: runhidden waituntilterminated runasoriginaluser

[Code]
const
  MachineEnvKey = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment';
  UserEnvKey = 'Environment';
  { Under HKLM or HKCU as the Path is; PathAdded holds the folder Setup put
    on it. }
  OwnKey = 'Software\karr';

function EnvRoot: Integer;
begin
  if IsAdminInstallMode then
    Result := HKLM
  else
    Result := HKCU;
end;

function EnvKey: String;
begin
  if IsAdminInstallMode then
    Result := MachineEnvKey
  else
    Result := UserEnvKey;
end;

{ The Path value as stored, %SystemRoot% and friends unexpanded; '' if unset. }
function ReadPath: String;
begin
  if not RegQueryStringValue(EnvRoot, EnvKey, 'Path', Result) then
    Result := '';
end;

{ Position of Dir as a whole entry of the ';'-wrapped Path, with or without a
  trailing backslash, case-insensitive; 0 if absent. Sets Len to the length of
  the entry that matched, its leading ';' included. }
function FindEntry(const Wrapped, Dir: String; var Len: Integer): Integer;
begin
  Len := Length(Dir) + 1;
  Result := Pos(Uppercase(';' + Dir + ';'), Uppercase(Wrapped));
  if Result = 0 then begin
    Len := Length(Dir) + 2;
    Result := Pos(Uppercase(';' + Dir + '\;'), Uppercase(Wrapped));
  end;
end;

procedure AddToPath;
var
  Path, Dir: String;
  Len: Integer;
begin
  Dir := ExpandConstant('{app}');
  Path := ReadPath;
  if FindEntry(';' + Path + ';', Dir, Len) > 0 then begin
    Log('Path already holds ' + Dir);
    exit;
  end;
  { A Path that ends in ';' keeps ending in one, so that RemoveFromPath gives
    back the text it found. }
  if Path = '' then
    Path := Dir
  else if Path[Length(Path)] = ';' then
    Path := Path + Dir + ';'
  else
    Path := Path + ';' + Dir;
  { REG_EXPAND_SZ, the type Windows gives Path: written as REG_SZ, the
    %SystemRoot% entries in a machine Path would stop resolving. }
  if RegWriteExpandStringValue(EnvRoot, EnvKey, 'Path', Path) then begin
    RegWriteStringValue(EnvRoot, OwnKey, 'PathAdded', Dir);
    Log('Added ' + Dir + ' to Path');
  end else
    Log('Could not add ' + Dir + ' to Path');
end;

{ Takes out every entry that is the install folder and nothing else: the
  other entries keep their text and their order. }
procedure RemoveFromPath;
var
  Wrapped, Dir, Added: String;
  P, Len: Integer;
begin
  Dir := ExpandConstant('{app}');
  if not RegQueryStringValue(EnvRoot, OwnKey, 'PathAdded', Added)
    or (CompareText(Added, Dir) <> 0) then begin
    Log('Setup did not add ' + Dir + ' to Path');
    exit;
  end;
  RegDeleteValue(EnvRoot, OwnKey, 'PathAdded');
  RegDeleteKeyIfEmpty(EnvRoot, OwnKey);
  Wrapped := ';' + ReadPath + ';';
  P := FindEntry(Wrapped, Dir, Len);
  if P = 0 then begin
    Log('Path holds no ' + Dir);
    exit;
  end;
  while P > 0 do begin
    Delete(Wrapped, P, Len);
    P := FindEntry(Wrapped, Dir, Len);
  end;
  Wrapped := Copy(Wrapped, 2, Length(Wrapped) - 2);
  if Wrapped = '' then
    RegDeleteValue(EnvRoot, EnvKey, 'Path')
  else
    RegWriteExpandStringValue(EnvRoot, EnvKey, 'Path', Wrapped);
  Log('Removed ' + Dir + ' from Path');
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    AddToPath;
end;

{ usUninstall comes before the uninstaller broadcasts the environment change
  (ChangesEnvironment), so the removal is part of that broadcast. }
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    RemoveFromPath;
end;
