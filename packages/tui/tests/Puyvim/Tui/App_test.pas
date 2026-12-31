unit Puyvim.Tui.App_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Tui.App;

[Test]
procedure KnowsOnlyVersion;
begin
  Assert(RunPuyvim(['--version']) = 0);
  Assert(RunPuyvim([]) = 1);
  Assert(RunPuyvim(['file.txt']) = 1);
end;

end.
