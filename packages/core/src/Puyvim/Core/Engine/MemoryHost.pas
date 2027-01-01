unit Puyvim.Core.Engine.MemoryHost;

// A host whose files are only in memory, to run the editor without an OS: in tests and in the browser.

interface

uses
  Puyvim.Core.Engine.Host,
  System.Generics.Collections,
  System.SysUtils;

type
  TFilterRun = reference to function(const Command, Input: string): string;

  TMemoryHost = class(TRefObject, IHost)
  private
    FFiles: TDictionary<string, TBytes>;
    FStamps: TDictionary<string, Integer>;
    FCounter: Integer;
    FFolder: string;
  public
    // Paths that cannot be written
    Protected_: TArray<string>;
    // What RunFilter gives; the default is the input in capital letters
    OnFilter: TFilterRun;
    RunningProcesses: TArray<Integer>;
    constructor Create;
    destructor Destroy; override;
    procedure PutFile(const Path, Text: string);
    function FileText(const Path: string): string;
    function HasFile(const Path: string): Boolean;
    function FileNames: TArray<string>;
    { IHost }
    function TryReadFile(const Path: string; out Bytes: TBytes): Boolean;
    procedure WriteFile(const Path: string; const Bytes: TBytes; const BackupPath: string);
    function StampOf(const Path: string): string;
    function IsWritable(const Path: string): Boolean;
    function FolderExists(const Path: string): Boolean;
    function FullPath(const Path: string): string; virtual;
    function CurrentFolder: string;
    procedure ChangeFolder(const Path: string);
    function HomeFolder: string; virtual;
    function ListFolder(const Path: string): TArray<string>; virtual;
    procedure DeleteFile(const Path: string);
    procedure WritePrivateFile(const Path, Text: string);
    procedure ChangePrivateFile(const Path: string; const Change: TContentChange);
    function StateFolder: string; virtual;
    function ConfigFolder: string; virtual;
    function RunFilter(const Shell, Command, Input: string; out Output: string): Integer; virtual;
    function ProcessId: Integer;
    function IsProcessRunning(Id: Integer): Boolean;
    function Ticks: Int64; virtual;
    function TimeText: string; virtual;
    function Environment(const Name: string): string; virtual;
  end;

implementation

constructor TMemoryHost.Create;
begin
  inherited Create;
  FFiles := TDictionary<string, TBytes>.Create;
  FStamps := TDictionary<string, Integer>.Create;
  FFolder := '/work';
end;

destructor TMemoryHost.Destroy;
begin
  FFiles.Free;
  FStamps.Free;
  inherited;
end;

procedure TMemoryHost.PutFile(const Path, Text: string);
begin
  WriteFile(Path, TEncoding.UTF8.GetBytes(Text), '');
end;

function TMemoryHost.FileText(const Path: string): string;
begin
  Result := TEncoding.UTF8.GetString(FFiles[Path]);
end;

function TMemoryHost.HasFile(const Path: string): Boolean;
begin
  Result := FFiles.ContainsKey(Path);
end;

function TMemoryHost.FileNames: TArray<string>;
begin
  Result := FFiles.Keys.ToArray;
end;

function TMemoryHost.TryReadFile(const Path: string; out Bytes: TBytes): Boolean;
begin
  Bytes := nil;
  Result := FFiles.TryGetValue(Path, Bytes);
end;

procedure TMemoryHost.WriteFile(const Path: string; const Bytes: TBytes; const BackupPath: string);
begin
  if not IsWritable(Path) then
    raise EHostError.Create('permission denied');
  if (BackupPath <> '') and FFiles.ContainsKey(Path) then
    FFiles.AddOrSetValue(BackupPath, FFiles[Path]);
  FFiles.AddOrSetValue(Path, Bytes);
  Inc(FCounter);
  FStamps.AddOrSetValue(Path, FCounter);
end;

function TMemoryHost.StampOf(const Path: string): string;
begin
  Result := '';
  if FFiles.ContainsKey(Path) then
    Result := IntToStr(FStamps[Path]);
end;

function TMemoryHost.IsWritable(const Path: string): Boolean;
begin
  for var Each in Protected_ do
    if Each = Path then
      Exit(False);
  Result := True;
end;

function TMemoryHost.FolderExists(const Path: string): Boolean;
begin
  if (Path = FFolder) or (Path = HomeFolder) or (Path = '/') then
    Exit(True);
  for var Each in FFiles.Keys do
    if Each.StartsWith(Path + '/') then
      Exit(True);
  Result := False;
end;

function TMemoryHost.FullPath(const Path: string): string;
begin
  if Path.StartsWith('~') then
    Result := HomeFolder + Path.Substring(1)
  else if Path.StartsWith('/') then
    Result := Path
  else if (Path = '.') or (Path = '') then
    Result := FFolder
  else
    Result := FFolder + '/' + Path;
end;

function TMemoryHost.CurrentFolder: string;
begin
  Result := FFolder;
end;

procedure TMemoryHost.ChangeFolder(const Path: string);
begin
  if not FolderExists(Path) then
    raise EHostError.Create('no such directory');
  FFolder := Path;
end;

function TMemoryHost.HomeFolder: string;
begin
  Result := '/home/me';
end;

function TMemoryHost.ListFolder(const Path: string): TArray<string>;
begin
  Result := nil;
  var Found := TDictionary<string, Boolean>.Create;
  try
    for var Each in FFiles.Keys do
      if Each.StartsWith(Path + '/') then
      begin
        var Rest := Each.Substring(Length(Path) + 1);
        var Slash := Rest.IndexOf('/');
        if Slash >= 0 then
          Rest := Rest.Substring(0, Slash + 1);
        Found.TryAdd(Rest, True);
      end;
    Result := Found.Keys.ToArray;
  finally
    Found.Free;
  end;
end;

procedure TMemoryHost.DeleteFile(const Path: string);
begin
  FFiles.Remove(Path);
  FStamps.Remove(Path);
end;

procedure TMemoryHost.WritePrivateFile(const Path, Text: string);
begin
  PutFile(Path, Text);
end;

procedure TMemoryHost.ChangePrivateFile(const Path: string; const Change: TContentChange);
begin
  var Old := '';
  if HasFile(Path) then
    Old := FileText(Path);
  PutFile(Path, Change(Old));
end;

function TMemoryHost.StateFolder: string;
begin
  Result := '/state';
end;

function TMemoryHost.ConfigFolder: string;
begin
  Result := '/config';
end;

function TMemoryHost.RunFilter(const Shell, Command, Input: string; out Output: string): Integer;
begin
  if Assigned(OnFilter) then
    Output := OnFilter(Command, Input)
  else
    Output := Input.ToUpper;
  Result := 0;
end;

function TMemoryHost.ProcessId: Integer;
begin
  Result := 1;
end;

function TMemoryHost.IsProcessRunning(Id: Integer): Boolean;
begin
  for var Each in RunningProcesses do
    if Each = Id then
      Exit(True);
  Result := False;
end;

function TMemoryHost.Ticks: Int64;
begin
  Inc(FCounter);
  Result := FCounter;
end;

function TMemoryHost.TimeText: string;
begin
  Result := '2027-01-01 12:00';
end;

function TMemoryHost.Environment(const Name: string): string;
begin
  Result := '';
end;

end.
