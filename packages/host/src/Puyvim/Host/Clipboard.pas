unit Puyvim.Host.Clipboard;

// The clipboard, through the programs that the OS or the desktop has for it.

interface

uses
  Puyvim.Core.Text.Registers;

type
  TSystemClipboard = class(TRefObject, IClipboard)
  private
    FReader: TArray<string>;
    FWriter: TArray<string>;
    // For the selection of X11 and Wayland, which `"*` stands for
    FPrimaryReader: TArray<string>;
    FPrimaryWriter: TArray<string>;
    // What this program has written last, to know its kind again
    FLast: array[Boolean] of TRegisterText;
    procedure FindTools;
  public
    constructor Create;
    function IsAvailable: Boolean;
    function TryRead(Primary: Boolean; out Text: TRegisterText): Boolean;
    procedure Write(Primary: Boolean; const Text: TRegisterText);
  end;

implementation

uses
  Puy.Process,
  Puyvim.Core.Chars.Encodings,
  Puyvim.Host.SystemHost,
  System.IOUtils,
  System.SysUtils;

constructor TSystemClipboard.Create;
begin
  inherited Create;
  FindTools;
end;

function HasProgram(const Name: string): Boolean;
begin
  for var Folder in GetEnvironmentVariable('PATH').Split([':']) do
    if (Folder <> '') and TFile.Exists(TPath.Combine(Folder, Name)) then
      Exit(True);
  Result := False;
end;

procedure TSystemClipboard.FindTools;
begin
  if IsWindows then
  begin
    // PowerShell keeps all characters, unlike clip.exe
    FReader := [
      'powershell',
      '-NoProfile',
      '-Command',
      '[Console]::OutputEncoding=[Text.Encoding]::UTF8; [Console]::Out.Write((Get-Clipboard -Raw))'
    ];
    FWriter := [
      'powershell',
      '-NoProfile',
      '-Command',
      '[Console]::InputEncoding=[Text.Encoding]::UTF8; Set-Clipboard -Value ([Console]::In.ReadToEnd())'
    ];
  end
  else if TOSVersion.Platform = TOSVersion.TPlatform.pfMacOS then
  begin
    FReader := ['pbpaste'];
    FWriter := ['pbcopy'];
  end
  else if (GetEnvironmentVariable('WAYLAND_DISPLAY') <> '') and HasProgram('wl-copy') then
  begin
    FReader := ['wl-paste', '--no-newline'];
    FWriter := ['wl-copy'];
    FPrimaryReader := FReader + ['--primary'];
    FPrimaryWriter := FWriter + ['--primary'];
  end
  else if (GetEnvironmentVariable('DISPLAY') <> '') and HasProgram('xclip') then
  begin
    FReader := ['xclip', '-selection', 'clipboard', '-out'];
    FWriter := ['xclip', '-selection', 'clipboard', '-in'];
    FPrimaryReader := ['xclip', '-selection', 'primary', '-out'];
    FPrimaryWriter := ['xclip', '-selection', 'primary', '-in'];
  end
  else if (GetEnvironmentVariable('DISPLAY') <> '') and HasProgram('xsel') then
  begin
    FReader := ['xsel', '--clipboard', '--output'];
    FWriter := ['xsel', '--clipboard', '--input'];
    FPrimaryReader := ['xsel', '--primary', '--output'];
    FPrimaryWriter := ['xsel', '--primary', '--input'];
  end;
  if FPrimaryReader = nil then
  begin
    FPrimaryReader := FReader;
    FPrimaryWriter := FWriter;
  end;
end;

function TSystemClipboard.IsAvailable: Boolean;
begin
  Result := FReader <> nil;
end;

function TSystemClipboard.TryRead(Primary: Boolean; out Text: TRegisterText): Boolean;
begin
  Text := FLast[Primary];
  var Command := FReader;
  if Primary then
    Command := FPrimaryReader;
  // Without a clipboard, the registers still work within the program
  if Command = nil then
    Exit(not Text.IsEmpty);
  try
    var Written := TCommand.Create(Command[0])
        .Args(Copy(Command, 1, Length(Command)))
        .Stdin(TStdio.Null)
        .Output(False);
    if not Written.Status.Success then
      Exit(False);
    var Content := '';
    if not TryDecode(Written.Stdout, TTextEncoding.Utf8, Content) then
      Exit(False);
    Content := Content.Replace(#13#10, #10);
    if Text.IsEmpty or (Text.AsText <> Content) then
      Text := TRegisterText.OfText(Content);
    Result := Content <> '';
  except
    on EInOutError do
      Result := not Text.IsEmpty;
  end;
end;

procedure TSystemClipboard.Write(Primary: Boolean; const Text: TRegisterText);
begin
  FLast[Primary] := Text;
  // Where there is only one, both names mean it
  if KeyEquals(FPrimaryWriter, FWriter) then
    FLast[not Primary] := Text;
  var Command := FWriter;
  if Primary then
    Command := FPrimaryWriter;
  if Command = nil then
    Exit;
  try
    // xclip and wl-copy go on in the background with the text, so their output must not be waited for
    TCommand.Create(Command[0])
        .Args(Copy(Command, 1, Length(Command)))
        .Input(Text.AsText)
        .Stdout(TStdio.Null)
        .Stderr(TStdio.Null)
        .Status;
  except
    on EInOutError do
    begin
      // The text is still in FLast
    end;
  end;
end;

end.
