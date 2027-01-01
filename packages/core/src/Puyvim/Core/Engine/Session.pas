unit Puyvim.Core.Engine.Session;

// The state of the editor, which the units of commands work on.

interface

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Engine.Input,
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Screen.Windows,
  Puyvim.Core.Text.Documents,
  Puyvim.Core.Text.Positions,
  Puyvim.Core.Text.Registers,
  System.Generics.Collections,
  System.SysUtils;

type
  // An error that the user sees, such as `E486: Pattern not found: x`
  EEditorError = class(Exception);

  // The user pressed Ctrl-C while something long ran. It ends everything, also `:g`
  EStopped = class(Exception);

  // A command that cannot go on, without a word: a motion at the end of the buffer and the like
  ECommandAborted = class(Exception)
  public
    constructor Create;
  end;

  TMode = (Normal, Insert, Replace, Visual, CommandLine);
  TVisualKind = (Chars, Lines, Block);

  TVisualState = record
    IsActive: Boolean;
    Kind: TVisualKind;
    Start: TPos;
    // `$` in a block: every line up to its end
    ToEnd: Boolean;
    // The width of a block that `.` works on; 0 when the cursor decides
    Width: Integer;
  end;

  // What `.` does again
  TRepeat = record
    // The keys of the command without the count and the register, and what was typed in insert mode
    Keys: string;
    Count: Integer;
    HasCount: Boolean;
    Register_: Char;
    // The size of the visual area that it worked on
    IsVisual: Boolean;
    Kind: TVisualKind;
    LineCount: Integer;
    // Of the last line, or of the block, in cells
    Width: Integer;
    ToEnd: Boolean;
  end;

  TSearch = record
    Text: string;
    Forward: Boolean;
    // `*` takes the word as it is, whatever 'smartcase' says
    IsWord: Boolean;
    // What follows the slash after the pattern
    Offset: string;
  end;

  TCharSearch = record
    Target: string;
    Forward: Boolean;
    Till: Boolean;
  end;

  TMessageKind = (Info, Warning, Error);

  TSubstitution = record
    Pattern: string;
    Replacement: string;
    Flags: string;
    IsSet: Boolean;
  end;

  // Lines to show one screen after the other, such as those of `:reg`
  TListing = class
  public
    Lines: TList<string>;
    constructor Create;
    destructor Destroy; override;
  end;

  // The words that Ctrl-N and Ctrl-P go through
  TCompletion = record
    IsActive: Boolean;
    // The last one is what was typed
    Words: TArray<string>;
    Index: Integer;
    // Where the word begins
    Col: Integer;
  end;

  // Something that takes the keys in the place of normal mode while it is open, such as the buffer list
  IOverlay = interface
    // False when it is closed
    function HandleKey(Key: Char): Boolean;
    function Lines: TArray<string>;
    // The line that is chosen, from 0
    function Selected: Integer;
    function Title: string;
  end;

  TPasted = record
    // What the last command has put, for Ctrl-P right after it
    IsFresh: Boolean;
    Before: Boolean;
    Count: Integer;
    // Whether the cursor goes behind it, as with `gp`
    CursorBehind: Boolean;
    Version: Integer;
    // Where the cursor was before
    Cursor: TPos;
    // Ctrl-P or Ctrl-N was used
    IsCycling: Boolean;
  end;

  TSession = class
  private
    FNextNumber: Integer;
    FUses: Integer;
    FSteps: Integer;
    FWidths: TCharWidths;
    FTab: TTabPage;
    function GetWindow: TWindow;
    function GetDocument: TDocument;
  public
    Host: IHost;
    Input: TInput;
    // Asked by CheckStop. Input.Frontend is not there while keys are put aside
    Interrupter: IFrontend;
    // The options for new buffers and windows, and the ones that hold everywhere
    Options: TOptions;
    Registers: TRegisters;
    Documents: TList<TDocument>;
    Tabs: TList<TTabPage>;
    ScreenWidth: Integer;
    ScreenHeight: Integer;
    Mode: TMode;
    // For `mode()` of Vim: more of a command is to come
    IsPending: Boolean;
    // `.` runs
    IsRepeating: Boolean;
    // Ctrl-O in insert mode: the cursor can be behind the last character
    IsOneCommand: Boolean;
    Visual: TVisualState;
    LastVisual: TVisualState;
    Repeat_: TRepeat;
    Search: TSearch;
    // 'hlsearch' until `:noh`
    ShowsMatches: Boolean;
    CharSearch: TCharSearch;
    Substitution: TSubstitution;
    LastReplacement: string;
    LastShellCommand: string;
    LastMacro: Char;
    // The marks A to Z, which know their buffer
    GlobalMarks: TDictionary<Char, TJump>;
    RecordingTo: Char;
    Histories: array[0..1] of TList<string>;
    // The keys for an older and a newer text right after `p`
    OlderKey: Char;
    NewerKey: Char;
    Pasted: TPasted;
    // The line at the bottom
    Message_: string;
    MessageKind: TMessageKind;
    Listing: TListing;
    Overlay: IOverlay;
    Completion: TCompletion;
    // The command line while it is edited
    CommandPrompt: Char;
    CommandText: string;
    CommandCol: Integer;
    // Where the search that is being typed would go
    Preview: TMatch;
    HasPreview: Boolean;
    // What the user is asked right now
    Question: string;
    // What 'showcmd' shows
    PendingKeys: string;
    // Ctrl-L: everything is to be drawn anew
    NeedsRedraw: Boolean;
    HasQuit: Boolean;
    ExitCode: Integer;
    // The global commands (`:g`) do not report each change
    IsQuiet: Boolean;
    PreviousFolder: string;
    // Its name, or the one that `auto` has chosen
    ColorScheme: string;
    // Runs keys as normal mode does until all are used; set by the unit that has it
    OnRunKeys: reference to procedure(const Keys: string; MayBeMapped: Boolean);
    // Shows a buffer in the current window
    OnGoToDocument: reference to procedure(const Document: TDocument);
    // One command of normal mode, for Ctrl-O
    OnOneCommand: reference to procedure;
    // What KeyMouse asks for, in normal and insert mode
    OnMouse: reference to procedure;
    OnDocumentOpened: reference to procedure(const Document: TDocument);
    OnDocumentClosed: reference to procedure(const Document: TDocument);
    constructor Create(const AHost: IHost; const Frontend: IFrontend);
    destructor Destroy; override;
    // Without lines of a file; hidden until a window shows it
    function AddDocument(const Path: string): TDocument;
    function FindDocument(const Path: string): TDocument;
    function DocumentOfNumber(Number: Integer): TDocument;
    // How often the window was changed; for the buffer used last
    procedure CountUse(const Document: TDocument);
    function NewWindow(const Document: TDocument): TWindow;
    function IsShown(const Document: TDocument): Boolean;
    procedure SetTab(const Tab: TTabPage);
    // Gives the windows their places
    procedure Arrange;
    function AllWindows: TArray<TWindow>;
    procedure Say(const Text: string);
    procedure Warn(const Text: string);
    // Raises EStopped when the user wants to stop. For everything that may take long
    procedure CheckStop;
    procedure Complain(const Text: string);
    // Waits for one of Keys. Esc gives the last one of them
    function Ask(const Question, Keys: string): Char;
    // Shows them until a key is pressed; a single one goes to the bottom line
    procedure List(const Lines: TArray<string>);
    { The cursor }
    function Line: string;
    // Puts the cursor there and makes this the cell that `j` and `k` keep
    procedure MoveTo(const Pos: TPos);
    procedure MoveToLine(LineNo: Integer);
    // Keeps the wanted cell
    procedure MoveKeepingWant(LineNo: Integer);
    procedure RememberWant;
    // On a character, or one behind the last in insert mode
    procedure FixCursor;
    function FirstNonBlank(LineNo: Integer): Integer;
    function CellOf(const Pos: TPos): Integer;
    // The character that covers the cell
    function ColAt(LineNo, Cell: Integer): Integer;
    function IndentOf(LineNo: Integer): Integer;
    // White space of so many cells, with tabs unless 'expandtab' is set
    function IndentText(Cells: Integer): string;
    { The visual area }
    procedure VisualRange(out First, Last: TPos);
    // The cells of the block
    procedure BlockCells(out First, Last: Integer);
    procedure EndVisual;
    function Compile(const Pattern: string): TPattern;
    // Like `/`, but without moving. Whether the end of the buffer was passed is in Wrapped
    function FindMatch(
      const Pattern: TPattern;
      const From: TPos;
      Forward, AcceptHere: Boolean;
      out Match: TMatch;
      out Wrapped: Boolean
    ): Boolean;
    procedure CheckChangeable;
    // The current window. Never nil
    property Window: TWindow read GetWindow;
    property Document: TDocument read GetDocument;
    property TabPage: TTabPage read FTab;
    property Widths: TCharWidths read FWidths write FWidths;
  end;

implementation

uses
  Puyvim.Core.Regex.Syntax,
  System.Math;

constructor ECommandAborted.Create;
begin
  inherited Create('');
end;

constructor TListing.Create;
begin
  inherited Create;
  Lines := TList<string>.Create;
end;

destructor TListing.Destroy;
begin
  Lines.Free;
  inherited;
end;

constructor TSession.Create(const AHost: IHost; const Frontend: IFrontend);
begin
  inherited Create;
  Host := AHost;
  Input := TInput.Create;
  Input.Frontend := Frontend;
  Options := TOptions.Create;
  Registers := TRegisters.Create;
  Input.HasWork := function: Boolean
  begin
    Result := Registers.HasPending;
  end;
  Input.OnPause := procedure
  begin
    Registers.Flush;
  end;
  FWidths := TCharWidths.Create;
  Documents := TList<TDocument>.Create;
  Tabs := TList<TTabPage>.Create;
  GlobalMarks := TDictionary<Char, TJump>.Create;
  Histories[0] := TList<string>.Create;
  Histories[1] := TList<string>.Create;
  Listing := TListing.Create;
  ScreenWidth := 80;
  ScreenHeight := 24;
  Search.Forward := True;
  OlderKey := #16;
  NewerKey := #14;
  FTab := TTabPage.Create(NewWindow(AddDocument('')));
  Tabs.Add(FTab);
  Document.IsLoaded := True;
  CountUse(Document);
  Arrange;
end;

destructor TSession.Destroy;
begin
  for var Each in Tabs do
    Each.Free;
  Tabs.Free;
  for var Each in Documents do
    Each.Free;
  Documents.Free;
  GlobalMarks.Free;
  Histories[0].Free;
  Histories[1].Free;
  Listing.Free;
  Input.Free;
  inherited;
end;

function TSession.GetWindow: TWindow;
begin
  Result := FTab.Current;
end;

function TSession.GetDocument: TDocument;
begin
  Result := FTab.Current.Document;
end;

function TSession.AddDocument(const Path: string): TDocument;
begin
  Inc(FNextNumber);
  var New := TDocument.Create(FNextNumber, Options);
  New.Path := Path;
  New.OnStep := function: TPos
  begin
    if Document = New then
      Result := Window.Cursor
    else
      Result := New.Cursor;
  end;
  Documents.Add(New);
  Result := New;
end;

function TSession.FindDocument(const Path: string): TDocument;
begin
  for var Each in Documents do
    if (Each.Path = Path) and (Path <> '') then
      Exit(Each);
  Result := nil;
end;

function TSession.DocumentOfNumber(Number: Integer): TDocument;
begin
  for var Each in Documents do
    if Each.Number = Number then
      Exit(Each);
  Result := nil;
end;

procedure TSession.CountUse(const Document: TDocument);
begin
  Inc(FUses);
  Document.LastUse := FUses;
end;

function TSession.NewWindow(const Document: TDocument): TWindow;
begin
  Result := TWindow.Create(Document, Options);
end;

function TSession.AllWindows: TArray<TWindow>;
begin
  Result := nil;
  for var Each in Tabs do
    Result := Result + Each.Windows;
end;

function TSession.IsShown(const Document: TDocument): Boolean;
begin
  for var Each in AllWindows do
    if Each.Document = Document then
      Exit(True);
  Result := False;
end;

procedure TSession.SetTab(const Tab: TTabPage);
begin
  FTab := Tab;
  Arrange;
end;

procedure TSession.Arrange;
begin
  var HasTabLine := (Options.Number(TOption.Showtabline) = 2) or
      ((Options.Number(TOption.Showtabline) = 1) and (Tabs.Count > 1));
  var Top := Ord(HasTabLine);
  FTab.Arrange(
    0,
    Top,
    ScreenWidth,
    Max(2, ScreenHeight - Top - Options.Number(TOption.Cmdheight)),
    Options.Number(TOption.Laststatus)
  );
end;

procedure TSession.Say(const Text: string);
begin
  Message_ := Text;
  MessageKind := TMessageKind.Info;
end;

procedure TSession.Warn(const Text: string);
begin
  Message_ := Text;
  MessageKind := TMessageKind.Warning;
end;

procedure TSession.CheckStop;
begin
  Inc(FSteps);
  if (FSteps mod 256 = 0) and (Interrupter <> nil) and Interrupter.WasInterrupted then
    raise EStopped.Create('Interrupted');
end;

procedure TSession.Complain(const Text: string);
begin
  Message_ := Text;
  MessageKind := TMessageKind.Error;
end;

function TSession.Ask(const Question, Keys: string): Char;
begin
  Self.Question := Question;
  try
    repeat
      Result := Input.Next(TMapMode.None);
      if Input.HasEnded or (Result = Escape) then
        Result := Keys[Length(Keys)];
    until Keys.Contains(Result);
  finally
    Self.Question := '';
  end;
  Say('');
end;

procedure TSession.List(const Lines: TArray<string>);
begin
  if (Length(Lines) = 1) and (Listing.Lines.Count = 0) then
    Say(Lines[0])
  else
    Listing.Lines.AddRange(Lines);
end;

function TSession.Line: string;
begin
  Result := Document.LineAt(Window.Cursor.Line);
end;

procedure TSession.MoveTo(const Pos: TPos);
begin
  Window.Cursor := TPos.At(EnsureRange(Pos.Line, 1, Document.LineCount), Max(0, Pos.Col));
  FixCursor;
  RememberWant;
end;

procedure TSession.MoveToLine(LineNo: Integer);
begin
  LineNo := EnsureRange(LineNo, 1, Document.LineCount);
  MoveTo(TPos.At(LineNo, FirstNonBlank(LineNo)));
end;

procedure TSession.MoveKeepingWant(LineNo: Integer);
begin
  LineNo := EnsureRange(LineNo, 1, Document.LineCount);
  Window.Cursor := TPos.At(LineNo, ColAt(LineNo, Window.Want));
  FixCursor;
end;

procedure TSession.RememberWant;
begin
  Window.Want := CellOf(Window.Cursor);
  // On a tab the cursor stands at its end, unless a visual area goes to the left
  if (Mode in [TMode.Normal, TMode.Visual]) and (Window.Cursor.Col < Length(Line)) and
      (Line[Window.Cursor.Col + 1] = #9) and
      (not Visual.IsActive or Visual.Start.IsBefore(Window.Cursor)) then
    Inc(
      Window.Want,
      Widths.CharWidth(Line, Window.Cursor.Col, Window.Want, Document.Options.TabWidth) - 1
    );
end;

procedure TSession.FixCursor;
begin
  var Cursor := Window.Cursor;
  Cursor.Line := EnsureRange(Cursor.Line, 1, Document.LineCount);
  var Text := Document.LineAt(Cursor.Line);
  if Cursor.Col >= Length(Text) then
  begin
    // A visual area can have the end of the line in it
    if (Mode in [TMode.Insert, TMode.Replace]) or Visual.IsActive or IsOneCommand then
      Cursor.Col := Length(Text)
    else
      Cursor.Col := LastCol(Text);
  end
  else
    Cursor.Col := CharStart(Text, Cursor.Col);
  Window.Cursor := Cursor;
end;

function TSession.FirstNonBlank(LineNo: Integer): Integer;
begin
  var Text := Document.LineAt(LineNo);
  Result := 0;
  while (Result < Length(Text)) and (Text[Result + 1] in [' ', #9]) do
    Inc(Result);
  if (Result = Length(Text)) and (Result > 0) then
    Dec(Result);
end;

function TSession.CellOf(const Pos: TPos): Integer;
begin
  Result := Widths.CellOf(Document.LineAt(Pos.Line), Pos.Col, Document.Options.TabWidth);
end;

function TSession.ColAt(LineNo, Cell: Integer): Integer;
begin
  var Text := Document.LineAt(LineNo);
  if Cell = EndOfLine then
    Result := Length(Text)
  else
    Result := Widths.ColOfCell(Text, Cell, Document.Options.TabWidth);
end;

function TSession.IndentOf(LineNo: Integer): Integer;
begin
  var Text := Document.LineAt(LineNo);
  Result := 0;
  var TabWidth := Document.Options.TabWidth;
  for var C in Text do
    if C = ' ' then
      Inc(Result)
    else if C = #9 then
      Inc(Result, TabWidth - Result mod TabWidth)
    else
      Break;
end;

function TSession.IndentText(Cells: Integer): string;
begin
  if Document.Options.Flag(TOption.Expandtab) then
    Result := StringOfChar(' ', Cells)
  else
    Result := StringOfChar(Tab, Cells div Document.Options.TabWidth) +
        StringOfChar(' ', Cells mod Document.Options.TabWidth);
end;

procedure TSession.VisualRange(out First, Last: TPos);
begin
  First := Visual.Start;
  First.Line := EnsureRange(First.Line, 1, Document.LineCount);
  First.Col := Min(First.Col, Document.LengthOf(First.Line));
  Last := Window.Cursor;
  if Last.IsBefore(First) then
  begin
    var Other := First;
    First := Last;
    Last := Other;
  end;
end;

procedure TSession.BlockCells(out First, Last: Integer);
begin
  var TabWidth := Document.Options.TabWidth;
  if Visual.Width > 0 then
  begin
    First := CellOf(Visual.Start);
    Last := First + Visual.Width - 1;
    Exit;
  end;
  First := MaxInt;
  Last := 0;
  for var Pos in [Visual.Start, Window.Cursor] do
  begin
    var Text := Document.LineAt(Pos.Line);
    var Cell := Widths.CellOf(Text, Pos.Col, TabWidth);
    First := Min(First, Cell);
    Last := Max(Last, Cell + Max(1, Widths.CharWidth(Text, Pos.Col, Cell, TabWidth)) - 1);
  end;
end;

procedure TSession.EndVisual;
begin
  if not Visual.IsActive then
    Exit;
  if IsRepeating then
  begin
    // The area of `.` leaves the marks alone
    Visual := Default(TVisualState);
    Mode := TMode.Normal;
    Exit;
  end;
  LastVisual := Visual;
  Document.VisualStart := Visual.Start;
  Document.VisualEnd := Window.Cursor;
  if Window.Cursor.IsBefore(Visual.Start) then
  begin
    Document.VisualStart := Window.Cursor;
    Document.VisualEnd := Visual.Start;
  end;
  LastVisual.Start := Visual.Start;
  Visual := Default(TVisualState);
  Mode := TMode.Normal;
end;

function TSession.Compile(const Pattern: string): TPattern;
begin
  var IgnoreCase := Options.Flag(TOption.Ignorecase);
  if IgnoreCase and Options.Flag(TOption.Smartcase) and
      not (Search.IsWord and (Pattern = Search.Text)) and HasCapitals(Pattern) then
    IgnoreCase := False;
  try
    Result := TPattern.Create(Pattern, IgnoreCase, LastReplacement);
  except
    on E: EPatternError do
      raise EEditorError.Create(E.Message);
  end;
  Result.Context.Cursor := Window.Cursor;
  Result.Context.Widths := Widths;
  Result.Context.TabWidth := Document.Options.TabWidth;
  var Area := LastVisual;
  if Visual.IsActive then
    Area := Visual;
  var First := Document.VisualStart;
  var Last := Document.VisualEnd;
  if Visual.IsActive then
    VisualRange(First, Last);
  Result.Context.InVisual := function(const Pos: TPos): Boolean
  begin
    if (Pos.Line < First.Line) or (Pos.Line > Last.Line) then
      Exit(False);
    case Area.Kind of
      TVisualKind.Lines:
        Result := True;
      TVisualKind.Block:
      begin
        var Low := Min(CellOf(First), CellOf(Last));
        var High := Max(CellOf(First), CellOf(Last));
        var Cell := CellOf(Pos);
        Result := (Cell >= Low) and (Cell <= High);
      end;
    else
      Result := not Pos.IsBefore(First) and not Last.IsBefore(Pos);
    end;
  end;
end;

function TSession.FindMatch(
  const Pattern: TPattern;
  const From: TPos;
  Forward, AcceptHere: Boolean;
  out Match: TMatch;
  out Wrapped: Boolean
): Boolean;
begin
  Result := False;
  Wrapped := False;
  Match := Default(TMatch);
  var Count := Document.LineCount;
  try
    if Forward then
    begin
      // The line of the cursor is looked at twice: behind the cursor first, and before it in the end
      for var Offset := 0 to Count do
      begin
        var LineNo := From.Line + Offset;
        if LineNo > Count then
        begin
          if not Options.Flag(TOption.Wrapscan) then
            Exit;
          Wrapped := True;
          Dec(LineNo, Count);
        end;
        var Col := 0;
        var Text := Document.LineAt(LineNo);
        while Pattern.FindInLine(Document, LineNo, Col, Match) do
        begin
          var At := Match.Whole.First;
          // A match at the end of the line counts as one on the last character
          if (At.Line = LineNo) and (At.Col > 0) and (At.Col = Length(Text)) then
            At.Col := LastCol(Text);
          var IsPast := (Offset > 0) or From.IsBefore(At) or (AcceptHere and At.IsSame(From));
          if IsPast then
            Exit((Offset < Count) or not From.IsBefore(At));
          if Col >= Length(Text) then
            Break;
          // The search goes on behind a match at the cursor, but overlapping ones before it count
          if At.IsSame(From) and (Match.Whole.Last.Line = LineNo) and
              (Match.Whole.Last.Col > Match.Whole.First.Col) then
          begin
            Col := Match.Whole.Last.Col;
            Continue;
          end;
          Col := NextCol(
            Text,
            Max(Col, IfThen(At.Line = LineNo, Min(Match.Whole.First.Col, Length(Text) - 1), Col))
          );
        end;
      end;
      Exit;
    end;
    for var Offset := 0 to Count do
    begin
      var LineNo := From.Line - Offset;
      if LineNo < 1 then
      begin
        if not Options.Flag(TOption.Wrapscan) then
          Exit;
        Wrapped := True;
        Inc(LineNo, Count);
      end;
      var Text := Document.LineAt(LineNo);
      var Col := 0;
      var Best := Default(TMatch);
      var Found := False;
      while Pattern.FindInLine(Document, LineNo, Col, Match) do
      begin
        var At := Match.Whole.First;
        if (At.Line = LineNo) and (At.Col > 0) and (At.Col = Length(Text)) then
          At.Col := LastCol(Text);
        if (Offset = 0) and not At.IsBefore(From) and not (AcceptHere and At.IsSame(From)) then
          Break;
        Best := Match;
        Found := True;
        if Col >= Length(Text) then
          Break;
        Col := NextCol(
          Text,
          Max(Col, IfThen(At.Line = LineNo, Min(Match.Whole.First.Col, Length(Text) - 1), Col))
        );
      end;
      if Found then
      begin
        Match := Best;
        Exit(True);
      end;
    end;
  except
    on E: EPatternError do
      raise EEditorError.Create(E.Message);
  end;
end;

procedure TSession.CheckChangeable;
begin
  if Document.Options.Flag(TOption.Readonly) and not Document.IsModified and
      (Document.UndoCount = 0) then
    Warn('W10: Warning: Changing a readonly file');
end;

end.
