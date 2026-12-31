unit Puyvim.Compat.Vim_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Compat.Cases,
  System.IOUtils,
  System.SysUtils;

// The tests run in the folder of the workspace or in that of the package
function Folder: string;
begin
  Result := '.';
  if not TDirectory.Exists('cases') then
    Result := TPath.Combine('packages', 'compat');
end;

function CompareWith(const Expected, Actual: TArray<string>; const Cases: TArray<TCase>): string;
begin
  Result := '';
  for var I := 0 to High(Cases) do
    if WithoutSkipped(Cases[I], Expected[I]) <> WithoutSkipped(Cases[I], Actual[I]) then
      Result := Result + #10 + Cases[I].Name;
end;

// What Vim does is in expected/, so this runs everywhere
[Test]
[TestCase('ex')]
[TestCase('insert')]
[TestCase('macros')]
[TestCase('motions')]
[TestCase('objects')]
[TestCase('operators')]
[TestCase('patterns')]
[TestCase('scrolling')]
[TestCase('visual')]
procedure DoesWhatVimDoes(const Name: string);
begin
  var Cases := ReadCases(TPath.Combine(Folder, 'cases', Name + '.toml'));
  var Expected := LoadResults(TFile.ReadAllText(TPath.Combine(Folder, 'expected', Name + '.txt')));
  // After a change of the cases: puy run tools/compare.pas --record VIM
  Assert(Length(Expected) = Length(Cases));
  var Actual: TArray<string> := nil;
  for var One in Cases do
    Actual := Actual + [RunHere(One)];
  Assert(CompareWith(Expected, Actual, Cases) = '');
end;

[Test]
procedure HasATestForEachFile;
begin
  Assert(Length(TDirectory.GetFiles(TPath.Combine(Folder, 'cases'), '*.toml')) = 9);
end;

// Only with the reference version: PUYVIM_VIM is the command that starts it
[Test]
procedure TheRecordsAreRight;
begin
  var Vim := GetEnvironmentVariable('PUYVIM_VIM');
  if Vim = '' then
    Exit;
  for var Path in TDirectory.GetFiles(TPath.Combine(Folder, 'cases'), '*.toml') do
  begin
    var Cases := ReadCases(Path);
    var Expected := LoadResults(
      TFile.ReadAllText(
        TPath.Combine(Folder, 'expected', TPath.GetFileNameWithoutExtension(Path) + '.txt')
      )
    );
    Assert(CompareWith(RunInVim(Vim, Folder, Cases), Expected, Cases) = '');
  end;
end;

end.
