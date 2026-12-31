unit Puyvim.Core.Tools.YankHistory;

// What was yanked, deleted and changed, kept in a file that several puyvims can use at the same time.

interface

uses
  Puyvim.Core.Engine.NormalMode,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Registers,
  System.Generics.Collections;

type
  TYankHistory = class
  private
    FSession: TSession;
    FNormal: TNormalMode;
    // The newest one first
    FEntries: TList<TRegisterText>;
    FPath: string;
    FLimit: Integer;
    // Where Ctrl-P and Ctrl-N are
    FIndex: Integer;
    FUnsaved: TList<TRegisterText>;
    procedure Add(const Entry: TRegisterText);
    function Insert(const Into: TList<TRegisterText>; const Entry: TRegisterText): Boolean;
    function ToText(const Entries: TList<TRegisterText>): string;
    procedure FromText(const Text: string; const Entries: TList<TRegisterText>);
  public
    constructor Create(
      const Session: TSession;
      const Normal: TNormalMode;
      const Path: string;
      Limit: Integer
    );
    destructor Destroy; override;
    procedure Load;
    // Writes what is new, together with what others have added
    procedure Save;
    // Empties the file, too
    procedure Clear;
    // Puts an older or a newer text in the place of the one that `p` has just put
    function Cycle(Older: Boolean): Boolean;
    procedure PutEntry(Index: Integer; Before: Boolean);
    property Entries: TList<TRegisterText> read FEntries;
    property Path: string read FPath;
  end;

  // The list to choose from
  TYankList = class(TRefObject, IOverlay)
  private
    FHistory: TYankHistory;
    FSession: TSession;
    FSelected: Integer;
    FNumber: string;
  public
    constructor Create(const Session: TSession; const History: TYankHistory);
    function HandleKey(Key: Char): Boolean;
    function Lines: TArray<string>;
    function Selected: Integer;
    function Title: string;
  end;

implementation

uses
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Engine.Operators,
  Puyvim.Core.Text.Files,
  System.Math,
  System.SysUtils;

const
  Header = '# puyvim yank history 1';
  // Longer texts stay in the registers only
  MaxLength = 1000000;

constructor TYankHistory.Create(
  const Session: TSession;
  const Normal: TNormalMode;
  const Path: string;
  Limit: Integer
);
begin
  inherited Create;
  FSession := Session;
  FNormal := Normal;
  FPath := Path;
  FLimit := Limit;
  FEntries := TList<TRegisterText>.Create;
  FUnsaved := TList<TRegisterText>.Create;
  Session.Registers.OnFilled := procedure(const Text: TRegisterText)
  begin
    Add(Text);
  end;
  Normal.OnCyclePaste := function(Older: Boolean): Boolean
  begin
    Result := Cycle(Older);
  end;
end;

destructor TYankHistory.Destroy;
begin
  FEntries.Free;
  FUnsaved.Free;
  inherited;
end;

function IsSame(const A, B: TRegisterText): Boolean;
begin
  Result := (A.Kind = B.Kind) and (Length(A.Lines) = Length(B.Lines)) and
      (string.Join(#10, A.Lines) = string.Join(#10, B.Lines));
end;

// At the front; one that was there already moves
function TYankHistory.Insert(const Into: TList<TRegisterText>; const Entry: TRegisterText): Boolean;
begin
  Result := False;
  if Entry.IsEmpty or
      ((Length(Entry.Lines) = 1) and (Entry.Lines[0] = '') and
      (Entry.Kind <> TRegisterKind.Lines)) then
    Exit;
  var Size := 0;
  for var Line in Entry.Lines do
    Inc(Size, Length(Line) + 1);
  if Size > MaxLength then
    Exit;
  for var I := Into.Count - 1 downto 0 do
    if IsSame(Into[I], Entry) then
      Into.Delete(I);
  Into.Insert(0, Entry);
  if Into.Count > FLimit then
    Into.DeleteRange(FLimit, Into.Count - FLimit);
  Result := True;
end;

procedure TYankHistory.Add(const Entry: TRegisterText);
begin
  if Insert(FEntries, Entry) then
    FUnsaved.Add(Entry);
end;

function Escaped(const Text: string): string;
begin
  Result := Text.Replace('\', '\\').Replace(#10, '\n').Replace(#13, '\r').Replace(#9, '\t');
end;

function Unescaped(const Text: string): string;
begin
  if Text.IndexOf('\') < 0 then
    Exit(Text);
  Result := '';
  var I := 1;
  while I <= Length(Text) do
  begin
    if (Text[I] = '\') and (I < Length(Text)) then
    begin
      Inc(I);
      case Text[I] of
        'n': Result := Result + #10;
        'r': Result := Result + #13;
        't': Result := Result + #9;
      else
        Result := Result + Text[I];
      end;
    end
    else
      Result := Result + Text[I];
    Inc(I);
  end;
end;

// One entry on each line: the kind, the width of a block, and the lines, with tabs in between
function TYankHistory.ToText(const Entries: TList<TRegisterText>): string;
begin
  Result := Header + #10;
  for var Entry in Entries do
  begin
    var Kind := 'c';
    if Entry.Kind = TRegisterKind.Lines then
      Kind := 'l'
    else if Entry.Kind = TRegisterKind.Block then
      Kind := 'b';
    var Parts: TArray<string> := [Kind, IntToStr(Entry.Width)];
    for var Line in Entry.Lines do
      Parts := Parts + [Escaped(Line)];
    Result := Result + string.Join(#9, Parts) + #10;
  end;
end;

procedure TYankHistory.FromText(const Text: string; const Entries: TList<TRegisterText>);
begin
  Entries.Clear;
  var Lines := SplitLines(Text.Replace(#13#10, #10));
  if Lines[0] <> Header then
    Exit;
  for var I := 1 to High(Lines) do
  begin
    var Parts := Lines[I].Split([#9]);
    if Length(Parts) < 3 then
      Continue;
    var Entry := Default(TRegisterText);
    if Parts[0] = 'l' then
      Entry.Kind := TRegisterKind.Lines
    else if Parts[0] = 'b' then
      Entry.Kind := TRegisterKind.Block;
    Entry.Width := StrToIntDef(Parts[1], 0);
    for var J := 2 to High(Parts) do
      Entry.Lines := Entry.Lines + [Unescaped(Parts[J])];
    Entries.Add(Entry);
    if Entries.Count >= FLimit then
      Break;
  end;
end;

procedure TYankHistory.Load;
begin
  var Bytes: TArray<Byte> := nil;
  try
    if FSession.Host.TryReadFile(FPath, Bytes) then
      FromText(TEncoding.UTF8.GetString(Bytes), FEntries);
  except
    on E: EHostError do
      FSession.Complain('The yank history cannot be read: ' + E.Message);
  end;
end;

procedure TYankHistory.Save;
begin
  if FUnsaved.Count = 0 then
    Exit;
  try
    FSession.Host.ChangePrivateFile(
      FPath,
      function(const Old: string): string
      begin
        // Another puyvim can have written in the meantime
        var All := TList<TRegisterText>.Create;
        try
          FromText(Old, All);
          for var Entry in FUnsaved do
            Insert(All, Entry);
          FEntries.Clear;
          FEntries.AddRange(All.ToArray);
          Result := ToText(All);
        finally
          All.Free;
        end;
      end
    );
    FUnsaved.Clear;
  except
    on E: EHostError do
      FSession.Complain('The yank history cannot be written: ' + E.Message);
  end;
end;

procedure TYankHistory.Clear;
begin
  FEntries.Clear;
  FUnsaved.Clear;
  try
    FSession.Host.ChangePrivateFile(
      FPath,
      function(const Old: string): string
      begin
        Result := Header + #10;
      end
    );
    FSession.Say('The yank history is empty now');
  except
    on E: EHostError do
      raise EEditorError.Create('The yank history cannot be written: ' + E.Message);
  end;
end;

function TYankHistory.Cycle(Older: Boolean): Boolean;
begin
  var Pasted := FSession.Pasted;
  // Something else has changed the text since
  if not Pasted.IsFresh or (Pasted.Version <> FSession.Document.Version) or
      (FEntries.Count = 0) then
    Exit(False);
  Result := True;
  if not Pasted.IsCycling then
    FIndex := 0;
  var Index := FIndex + 1;
  if not Older then
    Index := FIndex - 1;
  if (Index < 0) or (Index >= FEntries.Count) then
  begin
    if Older then
      FSession.Warn('This is the oldest text')
    else
      FSession.Warn('This is the newest text');
    Exit;
  end;
  FIndex := Index;
  // The new text takes the place of the old one in the same step, so that one `u` brings all back
  FSession.Document.Undo;
  FSession.Window.Cursor := Pasted.Cursor;
  var Options := Default(TPutOptions);
  Options.Before := Pasted.Before;
  Options.Count := Pasted.Count;
  Options.CursorBehind := Pasted.CursorBehind;
  FSession.IsQuiet := True;
  try
    PutText(FSession, FEntries[Index], Options);
  finally
    FSession.IsQuiet := False;
  end;
  FSession.MoveTo(FSession.Window.Cursor);
  Pasted.Version := FSession.Document.Version;
  Pasted.IsCycling := True;
  FSession.Pasted := Pasted;
  FSession.Say(Format('%d of %d', [Index + 1, FEntries.Count]));
end;

procedure TYankHistory.PutEntry(Index: Integer; Before: Boolean);
begin
  if (Index < 0) or (Index >= FEntries.Count) then
    Exit;
  FSession.Document.CloseStep;
  var Options := Default(TPutOptions);
  Options.Before := Before;
  Options.Count := 1;
  PutText(FSession, FEntries[Index], Options);
  FSession.MoveTo(FSession.Window.Cursor);
end;

{ TYankList }

constructor TYankList.Create(const Session: TSession; const History: TYankHistory);
begin
  inherited Create;
  FSession := Session;
  FHistory := History;
end;

function TYankList.HandleKey(Key: Char): Boolean;
begin
  Result := True;
  var Count := FHistory.Entries.Count;
  if Key in ['0'..'9'] then
  begin
    FNumber := FNumber + Key;
    FSelected := EnsureRange(StrToIntDef(FNumber, 1) - 1, 0, Max(0, Count - 1));
    Exit;
  end;
  FNumber := '';
  case Key of
    'j', KeyDown, #14: FSelected := Min(FSelected + 1, Max(0, Count - 1));
    'k', KeyUp, #16: FSelected := Max(FSelected - 1, 0);
    'g', KeyHome: FSelected := 0;
    'G', KeyEnd: FSelected := Max(0, Count - 1);
    Enter, 'p', 'P':
    begin
      FHistory.PutEntry(FSelected, Key = 'P');
      Result := False;
    end;
    Escape, 'q', #3:
      Result := False;
  end;
end;

function TYankList.Lines: TArray<string>;
begin
  Result := nil;
  for var I := 0 to FHistory.Entries.Count - 1 do
  begin
    var Entry := FHistory.Entries[I];
    var Kind := 'c';
    if Entry.Kind = TRegisterKind.Lines then
      Kind := 'l'
    else if Entry.Kind = TRegisterKind.Block then
      Kind := 'b';
    var Shown := ShowKeys(string.Join('^J', Entry.Lines));
    if Length(Entry.Lines) > 1 then
      Shown := Format('(%d lines) ', [Length(Entry.Lines)]) + Shown;
    Result := Result +
        [Format('%3d %s  ', [I + 1, Kind]) + Shown.Substring(0, Min(Length(Shown), 300))];
  end;
end;

function TYankList.Selected: Integer;
begin
  Result := FSelected;
end;

function TYankList.Title: string;
begin
  Result := 'Yank history   Enter/p: put after   P: put before   Esc: close';
end;

end.
