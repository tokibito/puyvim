unit Puyvim.Tui.Terminal;

// The terminal: reads the keys, draws the frames and lends the screen to other programs.
//
// The editor runs in a task of its own, because a program such as that of `:!` can only have the terminal while it is not in raw
// mode, and raw mode lasts as long as a call. The main task makes that call again after each program.

interface

uses
  Puy.Console,
  Puyvim.Core.Engine.Host,
  Puyvim.Tui.Frontend,
  System.SysUtils;

type
  TTerminal = class(TFrontend)
  private
    FWantsShell: Boolean;
    FWantsStop: Boolean;
    FShell: string;
    FCommand: string;
    procedure RunShell;
    procedure WaitForMain;
  protected
    function ScreenSize: TConsoleSize; override;
  public
    constructor Create(const Host: IHost);
    // Runs the editor until the user leaves it. Start comes first, when questions can be asked already
    procedure Run(const Start: TProc);
    procedure RunInteractive(const Shell, Command: string); override;
    procedure Suspend; override;
  end;

implementation

uses
  Puy.OS,
  Puy.Process,
  Puy.Signals,
  Puy.Tasks,
  Puyvim.Host.SystemHost,
  Puyvim.Tui.Painter;

constructor TTerminal.Create(const Host: IHost);
begin
  inherited Create(Host);
  FPainter.Depth := FindColorDepth(
    Host.Environment('COLORTERM'),
    Host.Environment('TERM'),
    IsWindows
  );
end;

function TTerminal.ScreenSize: TConsoleSize;
begin
  Result := TConsole.Size;
end;

{ Other programs }

procedure TTerminal.WaitForMain;
begin
  while FWantsShell or FWantsStop do
    TTask.Select([TTask.After(10)]);
end;

procedure TTerminal.RunInteractive(const Shell, Command: string);
begin
  StopReading;
  FShell := Shell;
  FCommand := Command;
  FWantsShell := True;
  WaitForMain;
end;

procedure TTerminal.Suspend;
begin
  if IsWindows then
    Exit;
  StopReading;
  FWantsStop := True;
  WaitForMain;
end;

// In the main task, outside of raw mode
procedure TTerminal.RunShell;
begin
  if FWantsStop then
  begin
    TProcesses.Open(GetProcessId).SendSignal(TSignal.sigStop);
    // The signal may arrive a little later, and must not find the terminal in raw mode
    TTask.Select([TTask.After(100)]);
    FWantsStop := False;
    Exit;
  end;
  WriteLn(':!', FCommand);
  try
    var Status := ShellCommand(FShell, FCommand)
        .Dir(FHost.CurrentFolder)
        .Status;
    if not Status.Success then
      WriteLn(#10'shell returned ', Status.Code);
  except
    on E: EInOutError do
      WriteLn(E.Message);
  end;
  Send(#10'Press ENTER to continue');
  TConsole.WithRawMode(
    procedure
    begin
      var Buffer: TBytes := nil;
      SetLength(Buffer, 4096);
      var Count := TConsole.Input.Read(Buffer, Length(Buffer));
      if Count <= 0 then
        FHasEnded := True
      else if not (Buffer[0] in [3, 10, 13, 32]) then
        // Another key counts already, such as `:`
        FDecoder.Add(Copy(Buffer, 0, Count));
    end,
    [TRawModeOption.CtrlCAsByte]
  );
  Send(#13#10);
  FWantsShell := False;
end;

procedure TTerminal.Run(const Start: TProc);
begin
  var Failure: Exception := nil;
  var IsDone := False;
  var Work := TTask.Detached(
    procedure
    begin
      try
        try
          Start();
          while not Editor.Session.HasQuit do
            Editor.Step;
        except
          on E: Exception do
          begin
            Failure := E;
            if Editor <> nil then
              Editor.Rescue;
          end;
        end;
      finally
        IsDone := True;
      end;
    end
  );
  var Watcher: TSignalWatcher := nil;
  if not IsWindows then
    Watcher := TSignals.Watch([TSignal.sigTerm, TSignal.sigHup]);
  var WasKilled := False;
  while not IsDone and not WasKilled do
  begin
    try
      TConsole.WithRawMode(
        procedure
        begin
          EnterScreen;
          var Seen := FHost.Ticks;
          try
            while not IsDone and not FWantsShell and not FWantsStop do
            begin
              {$WARN unused-variable OFF}
              var Signal: TSignal;
              {$WARN unused-variable ON}
              if (Watcher <> nil) and Watcher.TryReceive(Signal) then
              begin
                WasKilled := True;
                Break;
              end;
              // After a stop from outside, the shell has changed the mode of the terminal
              if FHost.Ticks - Seen > 1000 then
                Break;
              Seen := FHost.Ticks;
              TTask.Select([Work, TTask.After(50)]);
            end;
          finally
            LeaveScreen;
          end;
        end,
        [TRawModeOption.CtrlCAsByte]
      );
    except
      // The editor would wait for keys for ever
      FHasEnded := True;
      FWantsShell := False;
      FWantsStop := False;
      Work.Wait;
      raise;
    end;
    if FWantsShell or FWantsStop then
      RunShell;
  end;
  StopReading;
  if WasKilled then
  begin
    if Editor <> nil then
      Editor.Rescue;
    Halt(143);
  end;
  if Failure <> nil then
    raise Failure;
end;

end.
