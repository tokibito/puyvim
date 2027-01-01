unit Puyvim.Web.Page;

// The page around the program. Puy has no terminal in the browser (docs/reports/FRICTION.md F-13), so the keys come from a pipe as
// the standard input, the page calls functions for what a terminal would tell, and is told the rest in escape sequences.

interface

uses
  Puy.Console,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Text.Registers,
  Puyvim.Tui.Frontend,
  System.SysUtils;

type
  // What the page has told
  TPage = class(TRefObject)
  private
    FHasAnswered: Boolean;
    FAnswer: string;
  public
    Size: TConsoleSize;
    // What the button Copy takes
    OnCopy: TFunc<string>;
    // Lets the page call `resize`, `clipboard` and `copy`
    constructor Create;
  end;

  TWebFrontend = class(TFrontend)
  private
    FPage: TPage;
    FToldInput: string;
  protected
    procedure Draw; override;
    function ScreenSize: TConsoleSize; override;
  public
    constructor Create(const Host: IHost; const Page: TPage);
    // Runs the editor until the user leaves it
    procedure Run(const Start: TProc);
    // False when none will come
    function WaitForKey: Boolean;
    procedure RunInteractive(const Shell, Command: string); override;
    procedure Suspend; override;
  end;

  // The clipboard of the browser, with the sequence OSC 52 of xterm
  TWebClipboard = class(TRefObject, IClipboard)
  private
    FPage: TPage;
    FSend: TProc<string>;
    // To know the kind of what this program has written
    FLast: TRegisterText;
  public
    constructor Create(const Page: TPage; const Send: TProc<string>);
    function TryRead(Primary: Boolean; out Text: TRegisterText): Boolean;
    procedure Write(Primary: Boolean; const Text: TRegisterText);
  end;

implementation

uses
  Puy.Browser,
  Puy.Tasks,
  Puyvim.Core.Engine.Session,
  Puyvim.Tui.Painter,
  Puyvim.Web.WebHost,
  System.JSON,
  System.NetEncoding;

const
  // The browser may ask the user first
  ClipboardTime = 30000;

{ TPage }

constructor TPage.Create;
begin
  inherited Create;
  Size.Columns := StrToIntDef(GetEnvironmentVariable('COLUMNS'), 80);
  Size.Rows := StrToIntDef(GetEnvironmentVariable('LINES'), 24);
  TBrowser.Expose(
    'resize',
    function(const Args: TJSONArray): TJSONValue
    begin
      Size.Columns := (Args[0] as TJSONNumber).AsInt;
      Size.Rows := (Args[1] as TJSONNumber).AsInt;
      Result := nil;
    end
  );
  // '' when the browser or the user refuses
  TBrowser.Expose(
    'clipboard',
    function(const Args: TJSONArray): TJSONValue
    begin
      FAnswer := (Args[0] as TJSONString).Value;
      FHasAnswered := True;
      Result := nil;
    end
  );
  TBrowser.Expose(
    'copy',
    function(const Args: TJSONArray): TJSONValue
    begin
      var Text := '';
      if Assigned(OnCopy) then
        Text := OnCopy();
      Result := TJSONString.Create(Text);
    end
  );
end;

{ TWebFrontend }

constructor TWebFrontend.Create(const Host: IHost; const Page: TPage);
begin
  inherited Create(Host);
  FPage := Page;
  FPainter.Depth := FindColorDepth('truecolor', '', False);
end;

function TWebFrontend.ScreenSize: TConsoleSize;
begin
  Result := FPage.Size;
end;

// The page has to know whether a letter is a command or may become Japanese
procedure TWebFrontend.Draw;
begin
  inherited Draw;
  var Input := 'commands';
  if Editor.Session.Mode in [TMode.Insert, TMode.Replace, TMode.CommandLine] then
    Input := 'text';
  if Input = FToldInput then
    Exit;
  FToldInput := Input;
  // A number that xterm does not use
  Send(#27']7770;' + Input + #7);
end;

procedure TWebFrontend.Run(const Start: TProc);
begin
  EnterScreen;
  try
    Start();
    while not Editor.Session.HasQuit do
      Editor.Step;
  finally
    StopReading;
    LeaveScreen;
  end;
end;

function TWebFrontend.WaitForKey: Boolean;
begin
  while (FDecoder.Keys.Count = 0) and not FHasEnded do
    Receive(1000);
  Result := FDecoder.Keys.Count > 0;
  FDecoder.Keys.Clear;
  StopReading;
end;

procedure TWebFrontend.RunInteractive(const Shell, Command: string);
begin
  raise EEditorError.Create(NoCommands);
end;

procedure TWebFrontend.Suspend;
begin
  raise EEditorError.Create('There is no shell to go back to in the browser');
end;

{ TWebClipboard }

constructor TWebClipboard.Create(const Page: TPage; const Send: TProc<string>);
begin
  inherited Create;
  FPage := Page;
  FSend := Send;
end;

function TWebClipboard.TryRead(Primary: Boolean; out Text: TRegisterText): Boolean;
begin
  Text := FLast;
  FPage.FHasAnswered := False;
  FSend(#27']52;c;?'#7);
  var Waited := 0;
  while not FPage.FHasAnswered and (Waited < ClipboardTime) do
  begin
    TTask.Select([TTask.After(10)]);
    Inc(Waited, 10);
  end;
  if FPage.FHasAnswered and (FPage.FAnswer <> '') then
  begin
    var Content := FPage.FAnswer.Replace(#13#10, #10);
    if Text.IsEmpty or (Text.AsText <> Content) then
      Text := TRegisterText.OfText(Content);
  end;
  Result := not Text.IsEmpty;
end;

procedure TWebClipboard.Write(Primary: Boolean; const Text: TRegisterText);
begin
  FLast := Text;
  // Without the line ends that the encoder puts into long texts
  var Encoded := TNetEncoding.Base64.Encode(Text.AsText).Replace(#13, '').Replace(#10, '');
  FSend(#27']52;c;' + Encoded + #7);
end;

end.
