unit Puyvim.Tui.App;

// The command line.

interface

function RunPuyvim(const Args: TArray<string>): Integer;

implementation

uses
  Puy.Runtime;

function RunPuyvim(const Args: TArray<string>): Integer;
begin
  if (Length(Args) = 1) and (Args[0] = '--version') then
  begin
    WriteLn('puyvim ', TRuntime.BuildInfo.PackageVersion);
    Exit(0);
  end;
  WriteLn(ErrOutput, 'puyvim: editing does not work yet; there is only --version');
  Result := 1;
end;

end.
