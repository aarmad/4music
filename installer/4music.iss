; Installateur Windows de 4music : pour l'utilisateur seulement, sans droits
; d'administrateur. Les mises à jour s'en servent aussi, en silence.
;
;   ISCC.exe /DVersion=1.0.0 installer\4music.iss

#ifndef Version
  #error Donne la version : /DVersion=1.0.0
#endif
#define App "io.github.aarmad.fourmusic"

[Setup]
AppId={{5FED3A3F-624B-48D9-B27D-13EEC74772A9}
AppName=4music
AppVersion={#Version}
AppVerName=4music {#Version}
AppPublisher=aarmad
AppPublisherURL=https://github.com/aarmad/4music
VersionInfoVersion={#Version}
DefaultDirName={localappdata}\Programs\4music
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
CloseApplications=no
WizardStyle=modern
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\4music.exe
Compression=lzma2/max
SolidCompression=yes
OutputDir=..\livraison
OutputBaseFilename=4music-{#Version}-windows

[Languages]
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"

[Tasks]
Name: "bureau"; Description: "Icône sur le Bureau"

[InstallDelete]
; Une nouvelle version repart d'un dossier propre.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\4music"; Filename: "{app}\4music.exe"; AppUserModelID: "{#App}"
Name: "{autodesktop}\4music"; Filename: "{app}\4music.exe"; AppUserModelID: "{#App}"; Tasks: bureau

[Registry]
; « Ouvrir avec » pour les MP3 et les FLAC. Le lecteur habituel ne change pas.
Root: HKCU; Subkey: "Software\Classes\4music.audio"; ValueType: string; ValueData: "Morceau"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\4music.audio\DefaultIcon"; ValueType: string; ValueData: "{app}\4music.exe,0"
Root: HKCU; Subkey: "Software\Classes\4music.audio\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "4music"
Root: HKCU; Subkey: "Software\Classes\4music.audio\shell\open\command"; ValueType: string; ValueData: """{app}\4music.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\.mp3\OpenWithProgids"; ValueType: string; ValueName: "4music.audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.flac\OpenWithProgids"; ValueType: string; ValueName: "4music.audio"; ValueData: ""; Flags: uninsdeletevalue

[Run]
Filename: "{app}\4music.exe"; Description: "Ouvrir 4music"; Flags: nowait postinstall skipifsilent
Filename: "{app}\4music.exe"; Flags: nowait; Check: Relaunch

[Code]
{ Une mise à jour demandée depuis l'appli la rouvre à la fin. }
function Relaunch: Boolean;
begin
  Result := WizardSilent and (Pos('/RELANCE', Uppercase(GetCmdTail)) > 0);
end;

{ L'appli se ferme juste après avoir lancé l'installateur : on lui laisse le temps. }
function InitializeSetup: Boolean;
var
  I: Integer;
begin
  for I := 1 to 80 do
  begin
    if not CheckForMutexes('{#App}') then Break;
    if not WizardSilent then
      if MsgBox('Ferme 4music pour continuer.', mbInformation, MB_OKCANCEL) = IDCANCEL then Break;
    Sleep(250);
  end;
  Result := not CheckForMutexes('{#App}');
end;

function InitializeUninstall: Boolean;
begin
  Result := not CheckForMutexes('{#App}');
  if not Result then MsgBox('Ferme 4music, puis recommence.', mbInformation, MB_OK);
end;

{ La bibliothèque reste, sauf demande claire. }
procedure CurUninstallStepChanged(Step: TUninstallStep);
begin
  if (Step <> usPostUninstall) or UninstallSilent then Exit;
  if not DirExists(ExpandConstant('{localappdata}\4music')) then Exit;
  if MsgBox('Supprimer aussi ta bibliothèque 4music : copies des morceaux, playlists et paroles ?' + #13#10#13#10 + 'Tes fichiers d''origine ne sont pas touchés.', mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
    DelTree(ExpandConstant('{localappdata}\4music'), True, True, True);
end;
