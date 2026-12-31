program Main;

uses
  Puy.CommandLine,
  Puyvim.Tui.App;

begin
  ExitCode := RunPuyvim(TCommandLine.Arguments);
end.
