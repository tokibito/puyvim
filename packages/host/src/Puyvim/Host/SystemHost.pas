unit Puyvim.Host.SystemHost;

// The files, the commands and the clock of the computer.

interface

uses
  Puy.Process,
  Puyvim.Core.Engine.Host,
  System.SysUtils;

type
  TSystemHost = class(TRefObject, IHost)
  private
    FFolder: string;
    FConfigFolder: string;
    FStateFolder: string;
    procedure WriteInPlace(const Path: string; const Bytes: TBytes);
    procedure WriteBeside(
      const Path: string;
      const Bytes: TBytes;
      const Old: TFileSystemInfo;
      Exists: Boolean
    );
  public
    constructor Create;
    // Another place for config.toml and what is next to it
    procedure SetConfigFolder(const Path: string);
    { IHost }
    function TryReadFile(const Path: string; out Bytes: TBytes): Boolean;
    procedure WriteFile(const Path: string; const Bytes: TBytes; const BackupPath: string);
    function StampOf(const Path: string): string;
    function IsWritable(const Path: string): Boolean;
    function FolderExists(const Path: string): Boolean;
    function FullPath(const Path: string): string;
    function CurrentFolder: string;
    procedure ChangeFolder(const Path: string);
    function HomeFolder: string;
    function ListFolder(const Path: string): TArray<string>;
    procedure DeleteFile(const Path: string);
    procedure WritePrivateFile(const Path, Text: string);
    procedure ChangePrivateFile(const Path: string; const Change: TContentChange);
    function StateFolder: string;
    function ConfigFolder: string;
    function RunFilter(const Shell, Command, Input: string; out Output: string): Integer;
    function ProcessId: Integer;
    function IsProcessRunning(Id: Integer): Boolean;
    function Ticks: Int64;
    function TimeText: string;
    function Environment(const Name: string): string;
  end;

function IsWindows: Boolean;
// Runs a command line. Shell is '' for the usual one of the OS
function ShellCommand(const Shell, Command: string): TCommand;

implementation

uses
  Puy.OS,
  Puyvim.Core.Chars.Encodings,
  System.Classes,
  System.Diagnostics,
  System.IOUtils;

const
  LockAttempts = 100;

function IsWindows: Boolean;
begin
  Result := TOSVersion.Platform = TOSVersion.TPlatform.pfWindows;
end;

function ShellCommand(const Shell, Command: string): TCommand;
const
  // cmd does not know the `\"` that quotes in an argument become. In a variable they stay as they are
  Variable = 'PUYVIM_COMMAND';
begin
  var Name := Shell;
  if Name = '' then
    if IsWindows then
      Name := 'cmd'
    else
      Name := 'sh';
  Result := TCommand.Create(Name);
  var Base := TPath.GetFileNameWithoutExtension(Name).ToLower;
  if (Base = 'cmd') and Command.Contains('"') then
    Result.Env(Variable, Command).Args(['/d', '/c', '%' + Variable + '%'])
  else if Base = 'cmd' then
    Result.Args(['/d', '/c', Command])
  else if (Base = 'powershell') or (Base = 'pwsh') then
    Result.Args(['-NoProfile', '-Command', Command])
  else
    Result.Args(['-c', Command]);
end;

constructor TSystemHost.Create;
begin
  inherited Create;
  FFolder := GetCurrentDir;
  if IsWindows then
  begin
    FConfigFolder := GetEnvironmentVariable('APPDATA') + '\puyvim';
    FStateFolder := GetEnvironmentVariable('LOCALAPPDATA') + '\puyvim';
    Exit;
  end;
  FConfigFolder := HomeFolder + '/.config/puyvim';
  FStateFolder := GetEnvironmentVariable('XDG_STATE_HOME');
  if FStateFolder = '' then
    FStateFolder := HomeFolder + '/.local/state';
  FStateFolder := FStateFolder + '/puyvim';
end;

procedure TSystemHost.SetConfigFolder(const Path: string);
begin
  FConfigFolder := Path;
end;

function TSystemHost.TryReadFile(const Path: string; out Bytes: TBytes): Boolean;
begin
  Bytes := nil;
  if not TFile.Exists(Path) then
    Exit(False);
  try
    Bytes := TFile.ReadAllBytes(Path);
    Result := True;
  except
    on E: EInOutError do
      raise EHostError.Create(E.Message);
    on E: EStreamError do
      raise EHostError.Create(E.Message);
  end;
end;

// The file at the end of a chain of links
function Resolve(const Path: string): string;
begin
  Result := Path;
  for var I := 1 to 40 do
  begin
    var Info := Default(TFileSystemInfo);
    try
      Info := TFile.GetInfo(Result, False);
    except
      on EInOutError do
        Exit;
      on EStreamError do
        Exit;
    end;
    if Info.Kind <> TFileKind.fkSymLink then
      Exit;
    var Target := TFile.GetSymLinkTarget(Result);
    if not TPath.IsPathRooted(Target) then
      Target := TPath.Combine(TPath.GetDirectoryName(Result), Target);
    Result := Target;
  end;
end;

// For files with several names, and for folders where nothing new can be made
procedure TSystemHost.WriteInPlace(const Path: string; const Bytes: TBytes);
begin
  // The old text is kept until the new one is there
  var Copy_ := TPath.Combine(
    FStateFolder,
    'rescue-' + IntToStr(ProcessId) + '-' + TPath.GetFileName(Path)
  );
  var Old := TFile.ReadAllBytes(Path);
  ForceDirectories(FStateFolder);
  if TFile.Exists(Copy_) then
    TFile.Delete(Copy_);
  if IsWindows then
    TFile.WriteAllBytes(Copy_, Old)
  else
  begin
    var Stream := TFile.CreateNew(
      Copy_,
      [TFilePermission.fpOwnerRead, TFilePermission.fpOwnerWrite]
    );
    Stream.WriteBuffer(Old, Length(Old));
    Stream.Close;
  end;
  try
    TFile.WriteAllBytes(Path, Bytes);
  except
    on E: Exception do
    begin
      try
        TFile.WriteAllBytes(Path, Old);
      except
        on EInOutError do
          raise EHostError.Create(E.Message + '; the old text is in ' + Copy_);
        on EStreamError do
          raise EHostError.Create(E.Message + '; the old text is in ' + Copy_);
      end;
      TFile.Delete(Copy_);
      raise;
    end;
  end;
  TFile.Delete(Copy_);
end;

// A new file takes the place of the old one at once, so that there is always a whole one
procedure TSystemHost.WriteBeside(
  const Path: string;
  const Bytes: TBytes;
  const Old: TFileSystemInfo;
  Exists: Boolean
);
begin
  var Beside := TPath.Combine(
    TPath.GetDirectoryName(Path),
    '.' + TPath.GetFileName(Path) + '.puyvim-' + IntToStr(ProcessId)
  );
  if TFile.Exists(Beside) then
    TFile.Delete(Beside);
  try
    if Exists and Old.HasPermissions and not IsWindows then
    begin
      // Not more open than the old one at any moment
      var Stream := TFile.CreateNew(
        Beside,
        Old.Permissions + [TFilePermission.fpOwnerRead, TFilePermission.fpOwnerWrite]
      );
      Stream.WriteBuffer(Bytes, Length(Bytes));
      Stream.Close;
      var New := TFile.GetInfo(Beside);
      if Old.HasOwner and ((Old.UserId <> New.UserId) or (Old.GroupId <> New.GroupId)) then
        TFile.SetOwner(Beside, Old.UserId, Old.GroupId);
      TFile.SetPermissions(Beside, Old.Permissions);
    end
    else
      TFile.WriteAllBytes(Beside, Bytes);
    if not RenameFile(Beside, Path) then
      raise EInOutError.Create('cannot replace ' + Path);
  except
    on Exception do
    begin
      if TFile.Exists(Beside) then
        TFile.Delete(Beside);
      raise;
    end;
  end;
end;

procedure TSystemHost.WriteFile(const Path: string; const Bytes: TBytes; const BackupPath: string);
begin
  try
    var Target := Resolve(Path);
    var Exists := TFile.Exists(Target);
    var Info := Default(TFileSystemInfo);
    if Exists then
    begin
      Info := TFile.GetInfo(Target);
      if not IsWritable(Target) then
        raise EHostError.Create('permission denied');
      if BackupPath <> '' then
        TFile.Copy(Target, BackupPath, True);
    end;
    if Exists and ((Info.LinkCount > 1) or (Info.Kind <> TFileKind.fkFile)) then
      WriteInPlace(Target, Bytes)
    else
      try
        WriteBeside(Target, Bytes, Info, Exists);
      except
        on EWriteError do
          // Such as a full disk. In place, it would cost the old text
          raise;
        on EStreamError do
          // Without the right to make files in the folder
          if Exists then
            WriteInPlace(Target, Bytes)
          else
            raise;
        on EInOutError do
          // Without the right to give the owner back
          if Exists then
            WriteInPlace(Target, Bytes)
          else
            raise;
      end;
  except
    on E: EInOutError do
      raise EHostError.Create(E.Message);
    on E: EStreamError do
      raise EHostError.Create(E.Message);
  end;
end;

function TSystemHost.StampOf(const Path: string): string;
begin
  Result := '';
  try
    if not TFile.Exists(Path) then
      Exit;
    var Info := TFile.GetInfo(Path);
    Result := IntToStr(Info.Modified) + '-' + IntToStr(Info.Size);
  except
    on EInOutError do
      Result := '';
    on EStreamError do
      Result := '';
  end;
end;

function TSystemHost.IsWritable(const Path: string): Boolean;
begin
  try
    if not TFile.Exists(Path) then
      Exit(True);
    // Opening is the only sure test; nothing is changed
    TFile.OpenWrite(Path).Close;
    Result := True;
  except
    on EInOutError do
      Result := False;
    on EStreamError do
      Result := False;
  end;
end;

function TSystemHost.FolderExists(const Path: string): Boolean;
begin
  Result := (Path <> '') and TDirectory.Exists(Path);
end;

function TSystemHost.FullPath(const Path: string): string;
begin
  Result := Path;
  if (Path = '~') or Path.StartsWith('~/') or Path.StartsWith('~\') then
    Result := HomeFolder + Path.Substring(1);
  if not TPath.IsPathRooted(Result) then
    Result := TPath.Combine(FFolder, Result);
  Result := TPath.GetFullPath(Result);
end;

function TSystemHost.CurrentFolder: string;
begin
  Result := FFolder;
end;

procedure TSystemHost.ChangeFolder(const Path: string);
begin
  if not TDirectory.Exists(Path) or not SetCurrentDir(Path) then
    raise EHostError.Create('no such directory: ' + Path);
  FFolder := GetCurrentDir;
end;

function TSystemHost.HomeFolder: string;
begin
  Result := TPath.GetHomePath;
end;

function TSystemHost.ListFolder(const Path: string): TArray<string>;
begin
  Result := nil;
  try
    for var Each in TFileSystem.Host.ListDirectory(Path) do
      if (Each.Kind = TFileKind.fkDirectory) or
          ((Each.Kind = TFileKind.fkSymLink) and
          TDirectory.Exists(TPath.Combine(Path, Each.Name))) then
        Result := Result + [Each.Name + '/']
      else
        Result := Result + [Each.Name];
  except
    on EInOutError do
      Exit(nil);
    on EStreamError do
      Exit(nil);
  end;
  // In the order of the names
  for var I := 1 to High(Result) do
  begin
    var Name := Result[I];
    var J := I;
    while (J > 0) and (CompareStr(Result[J - 1], Name) > 0) do
    begin
      Result[J] := Result[J - 1];
      Dec(J);
    end;
    Result[J] := Name;
  end;
end;

procedure TSystemHost.DeleteFile(const Path: string);
begin
  try
    if TFile.Exists(Path) then
      TFile.Delete(Path);
  except
    on E: EInOutError do
      raise EHostError.Create(E.Message);
    on E: EStreamError do
      raise EHostError.Create(E.Message);
  end;
end;

procedure TSystemHost.WritePrivateFile(const Path, Text: string);
begin
  var Beside := Path + '.' + IntToStr(ProcessId);
  try
    ForceDirectories(TPath.GetDirectoryName(Path));
    if TFile.Exists(Beside) then
      TFile.Delete(Beside);
    if IsWindows then
      // The folder of the user is closed for others already
      TFile.WriteAllText(Beside, Text)
    else
    begin
      var Bytes := TEncoding.UTF8.GetBytes(Text);
      var Stream := TFile.CreateNew(
        Beside,
        [TFilePermission.fpOwnerRead, TFilePermission.fpOwnerWrite]
      );
      Stream.WriteBuffer(Bytes, Length(Bytes));
      Stream.Close;
    end;
    if not RenameFile(Beside, Path) then
      raise EHostError.Create('cannot write ' + Path);
  except
    on E: EInOutError do
      raise EHostError.Create(E.Message);
    on E: EStreamError do
      raise EHostError.Create(E.Message);
  end;
end;

procedure TSystemHost.ChangePrivateFile(const Path: string; const Change: TContentChange);
begin
  try
    ForceDirectories(TPath.GetDirectoryName(Path));
    // The lock is a file of its own, because the file itself is replaced
    var Lock: IFileLock := nil;
    for var Attempt := 1 to LockAttempts do
    begin
      Lock := (TFileSystem.Host as IFileSystemLocks).TryLock(Path + '.lock', False);
      if Lock <> nil then
        Break;
      Sleep(20);
    end;
    if Lock = nil then
      raise EHostError.Create(Path + ' is in use by another program');
    try
      var Old := '';
      var Bytes: TBytes := nil;
      if TryReadFile(Path, Bytes) then
        Old := TEncoding.UTF8.GetString(Bytes);
      WritePrivateFile(Path, Change(Old));
    finally
      Lock.Release;
    end;
  except
    on E: EInOutError do
      raise EHostError.Create(E.Message);
    on E: EStreamError do
      raise EHostError.Create(E.Message);
  end;
end;

function TSystemHost.StateFolder: string;
begin
  Result := FStateFolder;
end;

function TSystemHost.ConfigFolder: string;
begin
  Result := FConfigFolder;
end;

function TSystemHost.RunFilter(const Shell, Command, Input: string; out Output: string): Integer;
begin
  Output := '';
  try
    var Child := ShellCommand(Shell, Command).Dir(FFolder);
    var Text := Input;
    if IsWindows then
      // `sort` and others take short texts with bare line feeds for UTF-16
      Text := Text.Replace(#13#10, #10).Replace(#10, #13#10);
    if Input <> '' then
      Child.Input(Text)
    else
      Child.Stdin(TStdio.Null);
    var Written := Child.Stderr(TStdio.ToStdout).Output(False);
    // The tools of Windows write in the encoding of the system
    if not TryDecode(Written.Stdout, TTextEncoding.Utf8, Output) then
      Output := DecodeAnyway(Written.Stdout, TTextEncoding.Cp932);
    if IsWindows then
      Output := Output.Replace(#13#10, #10);
    Result := Integer(Written.Status.Code);
    if Written.Status.Kind = TExitKind.Signaled then
      Result := 128 + Written.Status.SignalNumber;
  except
    on E: EInOutError do
    begin
      Output := E.Message;
      Result := 127;
    end;
  end;
end;

function TSystemHost.ProcessId: Integer;
begin
  Result := Integer(GetProcessId);
end;

function TSystemHost.IsProcessRunning(Id: Integer): Boolean;
begin
  var Process: TProcess := nil;
  Result := (Id > 0) and TProcesses.TryOpen(Id, Process) and Process.IsRunning;
end;

function TSystemHost.Ticks: Int64;
begin
  Result := TStopwatch.GetTimeStamp * 1000 div TStopwatch.Frequency;
end;

function TSystemHost.TimeText: string;
begin
  Result := FormatDateTime('yyyy-mm-dd hh:nn', Now);
end;

function TSystemHost.Environment(const Name: string): string;
begin
  Result := GetEnvironmentVariable(Name);
end;

end.
