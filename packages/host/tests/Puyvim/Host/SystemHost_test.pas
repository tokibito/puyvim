unit Puyvim.Host.SystemHost_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Engine.Host,
  Puyvim.Host.SystemHost,
  System.IOUtils,
  System.SysUtils;

function NewFolder: string;
begin
  Result := TPath.Combine(
    TPath.GetTempPath,
    'puyvim-test-' + TGUID.NewGuid.ToString.Trim(['{', '}'])
  );
  TDirectory.CreateDirectory(Result);
end;

function Bytes(const Text: string): TBytes;
begin
  Result := TEncoding.UTF8.GetBytes(Text);
end;

[Test]
procedure WritesAndKeepsWhatBelongsToTheFile;
begin
  var Folder := NewFolder;
  try
    var Host := TSystemHost.Create;
    var Path := TPath.Combine(Folder, 'a.txt');
    Host.WriteFile(Path, Bytes('one'), '');
    Assert(TFile.ReadAllText(Path) = 'one');
    var Stamp := Host.StampOf(Path);
    Assert(Stamp <> '');
    if not IsWindows then
      TFile.SetPermissions(
        Path,
        [TFilePermission.fpOwnerRead, TFilePermission.fpOwnerWrite, TFilePermission.fpOwnerExecute]
      );
    Host.WriteFile(Path, Bytes('two!'), Path + '~');
    Assert(TFile.ReadAllText(Path) = 'two!');
    Assert(TFile.ReadAllText(Path + '~') = 'one');
    Assert(Host.StampOf(Path) <> Stamp);
    if not IsWindows then
      Assert(TFilePermission.fpOwnerExecute in TFile.GetPermissions(Path));
    Assert(Length(TDirectory.GetFiles(Folder)) = 2);
  finally
    TDirectory.Delete(Folder, True);
  end;
end;

[Test]
procedure KeepsLinks;
begin
  if IsWindows then
    Exit;
  var Folder := NewFolder;
  try
    var Host := TSystemHost.Create;
    var Path := TPath.Combine(Folder, 'real.txt');
    TFile.WriteAllText(Path, 'one');
    TFile.CreateSymLink(TPath.Combine(Folder, 'link.txt'), 'real.txt');
    Host.WriteFile(TPath.Combine(Folder, 'link.txt'), Bytes('two'), '');
    Assert(TFile.GetSymLinkTarget(TPath.Combine(Folder, 'link.txt')) = 'real.txt');
    Assert(TFile.ReadAllText(Path) = 'two');
    TFile.CreateHardLink(TPath.Combine(Folder, 'hard.txt'), Path);
    Host.WriteFile(Path, Bytes('three'), '');
    Assert(TFile.ReadAllText(TPath.Combine(Folder, 'hard.txt')) = 'three');
  finally
    TDirectory.Delete(Folder, True);
  end;
end;

[Test]
procedure LeavesTheOldFileWhenItFails;
begin
  var Folder := NewFolder;
  try
    var Host := TSystemHost.Create;
    var Failed := False;
    try
      Host.WriteFile(TPath.Combine(TPath.Combine(Folder, 'missing'), 'a.txt'), Bytes('x'), '');
    except
      on EHostError do
        Failed := True;
    end;
    Assert(Failed);
    var Path := TPath.Combine(Folder, 'a.txt');
    TFile.WriteAllText(Path, 'one');
    TFile.SetAttributes(Path, [TFileAttribute.faReadOnly]);
    // For root nothing is read-only on Unix
    if not Host.IsWritable(Path) then
    begin
      Failed := False;
      try
        Host.WriteFile(Path, Bytes('two'), '');
      except
        on EHostError do
          Failed := True;
      end;
      Assert(Failed);
      Assert(TFile.ReadAllText(Path) = 'one');
    end;
    TFile.SetAttributes(Path, []);
  finally
    TDirectory.Delete(Folder, True);
  end;
end;

// Only useful without the rights of root
[Test]
procedure TellsOfMissingRights;
begin
  if IsWindows then
    Exit;
  var Folder := NewFolder;
  var Path := TPath.Combine(Folder, 'a.txt');
  try
    var Host := TSystemHost.Create;
    TFile.WriteAllText(Path, 'one');
    TFile.SetPermissions(Folder, [TFilePermission.fpOwnerRead, TFilePermission.fpOwnerExecute]);
    // The folder takes no new files, but the file itself can be changed
    Host.WriteFile(Path, Bytes('two'), '');
    Assert(TFile.ReadAllText(Path) = 'two');
    TFile.SetPermissions(Path, []);
    var Text: TBytes := nil;
    var Failed := False;
    try
      Host.TryReadFile(Path, Text);
    except
      on EHostError do
        Failed := True;
    end;
    Assert(Failed <> Host.IsWritable(Path));
  finally
    TFile.SetPermissions(
      Folder,
      [TFilePermission.fpOwnerRead, TFilePermission.fpOwnerWrite, TFilePermission.fpOwnerExecute]
    );
    TDirectory.Delete(Folder, True);
  end;
end;

[Test]
procedure ChangesPrivateFiles;
begin
  var Folder := NewFolder;
  try
    var Host := TSystemHost.Create;
    var Path := TPath.Combine(TPath.Combine(Folder, 'new'), 'state');
    for var I := 1 to 3 do
      Host.ChangePrivateFile(
        Path,
        function(const Old: string): string
        begin
          Result := Old + 'x'
        end
      );
    Assert(TFile.ReadAllText(Path) = 'xxx');
    if not IsWindows then
      Assert(
        TFile.GetPermissions(Path) = [TFilePermission.fpOwnerRead, TFilePermission.fpOwnerWrite]
      );
  finally
    TDirectory.Delete(Folder, True);
  end;
end;

[Test]
procedure RunsFilters;
begin
  var Host := TSystemHost.Create;
  var Output := '';
  if IsWindows then
  begin
    Assert(Host.RunFilter('', 'sort', 'b'#10'a'#10, Output) = 0);
    Assert(Output = 'a'#10'b'#10);
    Assert(Host.RunFilter('', 'if "a b"=="a b" (echo "x y")', '', Output) = 0);
    Assert(Output = '"x y"'#10);
    Assert(Host.RunFilter('', 'exit 3', '', Output) = 3);
    Exit;
  end;
  Assert(Host.RunFilter('', 'sort; echo 日本 >&2', 'b'#10'a'#10, Output) = 0);
  Assert(Output = 'a'#10'b'#10'日本'#10);
  Assert(Host.RunFilter('', 'exit 3', '', Output) = 3);
  Assert(Host.IsProcessRunning(Host.ProcessId));
end;

[Test]
procedure FindsPaths;
begin
  var Host := TSystemHost.Create;
  Assert(Host.FullPath('~') = Host.HomeFolder);
  Assert(TPath.IsPathRooted(Host.FullPath('a')));
  Assert(not Host.FullPath('a/../b').Contains('..'));
end;

end.
