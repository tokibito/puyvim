unit Puyvim.Tui.Frontend;

// What every terminal needs, in a window of the OS or in a web page: reads the keys and draws the frames.

interface

uses
  Puy.Console,
  Puy.Tasks,
  Puyvim.Core.Engine.Editor,
  Puyvim.Core.Engine.Host,
  Puyvim.Tui.KeyDecoder,
  Puyvim.Tui.Painter,
  System.SysUtils;

type
  TFrontend = class abstract(TRefObject, IFrontend)
  private
    FReading: IFuture<TBytes>;
    FNeedsDrawing: Boolean;
    FIdleSince: Int64;
    FCheckedAt: Int64;
    FMouseIsOn: Boolean;
    // Of the last KeyMouse. Not every mode asks for it, and it must not be left for the next one
    FReport: TMouseReport;
    FSawBackground: Boolean;
    procedure StartReading;
    procedure FollowSize;
  protected
    FHost: IHost;
    FDecoder: TKeyDecoder;
    FPainter: TPainter;
    // No more keys will come
    FHasEnded: Boolean;
    // Waits for bytes. False when the time is over
    function Receive(TimeoutMs: Integer): Boolean;
    // The keys belong to another program from now on
    procedure StopReading;
    procedure Draw; virtual;
    procedure EnterScreen;
    procedure LeaveScreen;
    // Zeros when it is not known
    function ScreenSize: TConsoleSize; virtual; abstract;
  public
    Editor: TEditor;
    constructor Create(const Host: IHost);
    destructor Destroy; override;
    procedure Send(const Text: string);
    { IFrontend }
    function ReadKey(TimeoutMs: Integer; out Key: Char): Boolean;
    function TakePaste: string;
    procedure RunInteractive(const Shell, Command: string); virtual; abstract;
    procedure Bell;
    procedure Suspend; virtual; abstract;
    function WasInterrupted: Boolean;
    function TakeMouse(out X, Y: Integer; out Action: Char): Boolean;
  end;

implementation

uses
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Session,
  System.Math;

const
  // How long an Esc may be the start of something longer
  EscapeTime = 50;
  // How often the size of the terminal and the other programs are looked after
  TickTime = 250;

constructor TFrontend.Create(const Host: IHost);
begin
  inherited Create;
  FHost := Host;
  FDecoder := TKeyDecoder.Create;
  FPainter := TPainter.Create;
  FNeedsDrawing := True;
end;

destructor TFrontend.Destroy;
begin
  FDecoder.Free;
  inherited;
end;

procedure TFrontend.Send(const Text: string);
begin
  var Bytes := TEncoding.UTF8.GetBytes(Text);
  TConsole.Output.WriteBuffer(Bytes, Length(Bytes));
  // The stream keeps text without a line end, and the frames have none
  Flush(Output);
end;

{ Reading }

procedure TFrontend.StartReading;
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

procedure TFrontend.StopReading;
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

function TFrontend.Receive(TimeoutMs: Integer): Boolean;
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

function TFrontend.ReadKey(TimeoutMs: Integer; out Key: Char): Boolean;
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
  if Key = KeyMouse then
    FReport := FDecoder.Mouse.Dequeue;
  FNeedsDrawing := True;
  FIdleSince := FHost.Ticks;
  Result := True;
end;

function TFrontend.TakePaste: string;
begin
  Result := '';
  if FDecoder.Pastes.Count > 0 then
    Result := FDecoder.Pastes.Dequeue;
end;

function TFrontend.TakeMouse(out X, Y: Integer; out Action: Char): Boolean;
begin
  X := FReport.X;
  Y := FReport.Y;
  Action := FReport.Action;
  Result := Action <> #0;
  FReport := Default(TMouseReport);
end;

function TFrontend.WasInterrupted: Boolean;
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

procedure TFrontend.FollowSize;
begin
  var Size := ScreenSize;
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

procedure TFrontend.Draw;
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

procedure TFrontend.Bell;
begin
  Send(#7);
end;

// The second screen, pasted texts as a whole, and the focus
procedure TFrontend.EnterScreen;
begin
  Send(#27'[?1049h'#27'[?2004h'#27'[?1004h');
  if not FSawBackground then
    Send(#27']11;?'#7);
  FPainter.Forget;
  FMouseIsOn := False;
  FNeedsDrawing := True;
end;

procedure TFrontend.LeaveScreen;
begin
  Write(
    #27'[?1006l'#27'[?1002l'#27'[?1000l'#27'[?1004l'#27'[?2004l'#27'[0 q'#27'[0m'#27'[?25h'#27'[?1049l'
  );
end;

end.
