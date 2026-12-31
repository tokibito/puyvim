unit Puyvim.Core.Support;

// For the tests: an editor without a screen, and what it shows.

interface

uses
  Puyvim.Core.Engine.Editor,
  Puyvim.Core.Engine.MemoryHost;

type
  TBench = class
  private
    procedure Start(const AHost: TMemoryHost; const Config: string);
  public
    Host: TMemoryHost;
    Editor: TEditor;
    // Config is the text of config.toml
    constructor Create(const Config: string = '');
    // With the files of another one, as after a new start
    constructor CreateOn(const AHost: TMemoryHost; const Config: string);
    destructor Destroy; override;
    procedure Open(const Paths: TArray<string>);
    // In the notation of Vim
    procedure Feed(const Keys: string);
    // The lines of the current buffer with `|` in between
    function Text: string;
    function Message_: string;
    // `line,column`
    function Cursor: string;
    function Row(Y: Integer): string;
    function LastRow: string;
  end;

implementation

uses
  Puyvim.Core.Config.Keys,
  System.SysUtils;

constructor TBench.Create(const Config: string);
begin
  inherited Create;
  Start(TMemoryHost.Create, Config);
end;

constructor TBench.CreateOn(const AHost: TMemoryHost; const Config: string);
begin
  inherited Create;
  Start(AHost, Config);
end;

procedure TBench.Start(const AHost: TMemoryHost; const Config: string);
begin
  Host := AHost;
  if Config <> '' then
    Host.PutFile('/config/config.toml', Config);
  Editor := TEditor.Create(Host, nil);
  Editor.LoadSettings('');
end;

destructor TBench.Destroy;
begin
  Editor.Free;
  inherited;
end;

procedure TBench.Open(const Paths: TArray<string>);
begin
  var What := Default(TOpening);
  What.Paths := Paths;
  Editor.Open(What);
end;

procedure TBench.Feed(const Keys: string);
begin
  Editor.Feed(ParseKeys(Keys));
end;

function TBench.Text: string;
begin
  var Document := Editor.Session.Document;
  Result := string.Join('|', Document.Slice(1, Document.LineCount));
end;

function TBench.Message_: string;
begin
  Result := Editor.Session.Message_;
end;

function TBench.Cursor: string;
begin
  Result := Format('%d,%d', [Editor.Session.Window.Cursor.Line, Editor.Session.Window.Cursor.Col]);
end;

function TBench.Row(Y: Integer): string;
begin
  Result := Editor.View.Compose.RowText(Y);
end;

function TBench.LastRow: string;
begin
  Result := Row(Editor.Session.ScreenHeight - 1);
end;

end.
