unit Puyvim.Tui.Terminal;

// The terminal: reads the keys, draws the frames and lends the screen to other programs.
//
// The editor runs in a task of its own, because a program such as that of `:!` can only have the terminal while it is not in raw
// mode, and raw mode lasts as long as a call. The main task makes that call again after each program.

interface

uses
  Puy.Tasks,
  Puyvim.Core.Engine.Editor,
  Puyvim.Core.Engine.Host,
  Puyvim.Tui.KeyDecoder,
  Puyvim.Tui.Painter,
  System.SysUtils;

type
  TTerminal = class(TRefObject, IFrontend)
  private
    FHost: IHost;
    FDecoder: TKeyDecoder;
    FPainter: TPainter;
    FReading: IFuture<TBytes>;
    FHasEnded: Boolean;
    FNeedsDrawing: Boolean;
    FIdleSince: Int64;
    FCheckedAt: Int64;
    FWantsShell: Boolean;
    FWantsStop: Boolean;
    FShell: string;
    FCommand: string;
    FMouseIsOn: Boolean;
    FSawBackground: Boolean;
    procedure Send(const Text: string);
    procedure StartReading;
    procedure StopReading;
    // Waits for bytes. False when the time is over
    function Receive(TimeoutMs: Integer): Boolean;
    procedure Draw;
    procedure FollowSize;
    procedure EnterScreen;
    procedure LeaveScreen;
    procedure RunShell;
    procedure WaitForMain;
  public
    Editor: TEditor;
    constructor Create(const Host: IHost);
    destructor Destroy; override;
    // Runs the editor until the user leaves it. Start comes first, when questions can be asked already
    procedure Run(const Start: TProc);
    { IFrontend }
    function ReadKey(TimeoutMs: Integer; out Key: Char): Boolean;
    function TakePaste: string;
    procedure RunInteractive(const Shell, Command: string);
    procedure Bell;
    procedure Suspend;
    function WasInterrupted: Boolean;
    function TakeMouse(out X, Y: Integer; out Action: Char): Boolean;
  end;

implementation

uses
  Puy.Console,
  Puy.OS,
  Puy.Process,
  Puy.Signals,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Session,
  Puyvim.Host.SystemHost,
  System.Math;

const
  // How long an Esc may be the start of something longer
  EscapeTime = 50;
  // How often the size of the terminal and the other programs are looked after
  TickTime = 250;

constructor TTerminal.Create(const Host: IHost);
begin
  inherited Create;
  FHost := Host;
  FDecoder := TKeyDecoder.Create;
  FPainter := TPainter.Create;
  FPainter.Depth := FindColorDepth(
    Host.Environment('COLORTERM'),
    Host.Environment('TERM'),
    IsWindows
  );
  FNeedsDrawing := True;
end;

destructor TTerminal.Destroy;
begin
  FDecoder.Free;
  inherited;
end;

procedure TTerminal.Send(const Text: string);
begin
  var Bytes := TEncoding.UTF8.GetBytes(Text);
  TConsole.Output.WriteBuffer(Bytes, Length(Bytes));
  // The stream keeps text without a line end, and the frames have none
  Flush(Output);
end;

{ Reading }

procedure TTerminal.StartReading;
begin
  if (FReading <> nil) or FHasEnded then
    Exit;
  FReading := TTask.Detached<TBytes>(
    function: TBytes
    begin
      var Buffer: TBytes := nil;
      SetLength(Buffer, 4096);
      var Count := TConsole.Input.Read(Buffer, Length(Buffer));
      SetLength(Buffer, Max(0, Count));
      Result := Buffer;
    end
  );
end;

// The keys belong to the other program from now on
procedure TTerminal.StopReading;
begin
  if FReading = nil then
    Exit;
  var Reading := FReading;
  FReading := nil;
  Reading.Cancel;
  try
    var Bytes := Reading.Value;
    FDecoder.Add(Bytes);
  except
    on ECanceledError do
    begin
      // Nothing was read
    end;
  end;
end;

function TTerminal.Receive(TimeoutMs: Integer): Boolean;
begin
  StartReading;
  if FReading = nil then
    Exit(False);
  if TTask.Select([FReading, TTask.After(Max(0, TimeoutMs))]) = 1 then
    Exit(False);
  var Bytes := FReading.Value;
  FReading := nil;
  if Bytes = nil then
  begin
    // The terminal is gone
    FHasEnded := True;
    Exit(False);
  end;
  FDecoder.Add(Bytes);
  Result := True;
end;

function TTerminal.ReadKey(TimeoutMs: Integer; out Key: Char): Boolean;
begin
  Key := #0;
  var Start := FHost.Ticks;
  while FDecoder.Keys.Count = 0 do
  begin
    if FHasEnded then
    begin
      // As when the window is closed: nothing that was not saved gets lost
      if Editor <> nil then
        Editor.Rescue;
      Editor.Session.HasQuit := True;
      Exit(False);
    end;
    if FDecoder.IsWaiting then
    begin
      if not Receive(EscapeTime) then
        FDecoder.Finish;
      Continue;
    end;
    // What waits already comes first, so that a fast typist does not wait for the screen
    if FNeedsDrawing and not Receive(0) then
      Draw;
    if FDecoder.Keys.Count > 0 then
      Break;
    var Wait := TickTime;
    if TimeoutMs >= 0 then
    begin
      Wait := Min(Wait, Integer(Start + TimeoutMs - FHost.Ticks));
      if Wait <= 0 then
        Exit(False);
    end;
    if Receive(Wait) then
      Continue;
    FollowSize;
    if FHost.Ticks - FIdleSince > 1000 then
    begin
      FIdleSince := FHost.Ticks;
      if Editor.Idle then
        FNeedsDrawing := True;
    end;
    if FDecoder.Background >= 0 then
    begin
      if not FSawBackground then
      begin
        FSawBackground := True;
        var Color := FDecoder.Background;
        var Light := 299 * (Color shr 16) + 587 * ((Color shr 8) and $FF) + 114 * (Color and $FF);
        Editor.SetBackground(Light > 127500);
        FNeedsDrawing := True;
      end;
    end;
  end;
  Key := FDecoder.Keys.Dequeue;
  FNeedsDrawing := True;
  FIdleSince := FHost.Ticks;
  Result := True;
end;

function TTerminal.TakePaste: string;
begin
  Result := '';
  if FDecoder.Pastes.Count > 0 then
    Result := FDecoder.Pastes.Dequeue;
end;

function TTerminal.TakeMouse(out X, Y: Integer; out Action: Char): Boolean;
begin
  X := 0;
  Y := 0;
  Action := #0;
  Result := FDecoder.Mouse.Count > 0;
  if not Result then
    Exit;
  var Report := FDecoder.Mouse.Dequeue;
  X := Report.X;
  Y := Report.Y;
  Action := Report.Action;
end;

function TTerminal.WasInterrupted: Boolean;
begin
  Result := False;
  if FHost.Ticks - FCheckedAt < 50 then
    Exit;
  FCheckedAt := FHost.Ticks;
  // Without a real wait, the task that reads does not get its turn
  if not Receive(1) then
    Exit;
  // Ctrl-C jumps the queue; the other keys stay
  var Keys := FDecoder.Keys.ToArray;
  FDecoder.Keys.Clear;
  for var Key in Keys do
    if Key = #3 then
      Result := True
    else
      FDecoder.Keys.Enqueue(Key);
end;

{ Drawing }

procedure TTerminal.FollowSize;
begin
  var Size := TConsole.Size;
  var Session := Editor.Session;
  if (Size.Columns < 1) or (Size.Rows < 1) or
      ((Size.Columns = Session.ScreenWidth) and (Size.Rows = Session.ScreenHeight)) then
    Exit;
  // Very small windows show a part
  Session.ScreenWidth := Max(10, Size.Columns);
  Session.ScreenHeight := Max(4, Size.Rows);
  Session.Arrange;
  FPainter.Forget;
  FNeedsDrawing := True;
end;

procedure TTerminal.Draw;
begin
  FNeedsDrawing := False;
  FollowSize;
  var Session := Editor.Session;
  if Session.NeedsRedraw then
  begin
    Session.NeedsRedraw := False;
    FPainter.Forget;
  end;
  var WantsMouse := Session.Options.Text(TOption.Mouse) <> '';
  if WantsMouse <> FMouseIsOn then
  begin
    FMouseIsOn := WantsMouse;
    if WantsMouse then
      Send(#27'[?1000h'#27'[?1002h'#27'[?1006h')
    else
      Send(#27'[?1006l'#27'[?1002l'#27'[?1000l');
  end;
  Send(FPainter.Paint(Editor.View.Compose, Editor.Colors));
  FNeedsDrawing := False;
end;

procedure TTerminal.Bell;
begin
  Send(#7);
end;

// The second screen, pasted texts as a whole, and the focus
procedure TTerminal.EnterScreen;
begin
  Send(#27'[?1049h'#27'[?2004h'#27'[?1004h');
  if not FSawBackground then
    Send(#27']11;?'#7);
  FPainter.Forget;
  FMouseIsOn := False;
  FNeedsDrawing := True;
end;

procedure TTerminal.LeaveScreen;
begin
  Write(
    #27'[?1006l'#27'[?1002l'#27'[?1000l'#27'[?1004l'#27'[?2004l'#27'[0 q'#27'[0m'#27'[?25h'#27'[?1049l'
  );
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
