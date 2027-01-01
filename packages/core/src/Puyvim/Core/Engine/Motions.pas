unit Puyvim.Core.Engine.Motions;

// The keys that move the cursor, alone, after an operator and in a visual area.

interface

uses
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Positions;

type
  TMotion = record
    Target: TPos;
    // Where the text begins when that is not the cursor, as for text objects
    HasStart: Boolean;
    Start: TPos;
    IsLines: Boolean;
    IsInclusive: Boolean;
    // The cell that `j` and `k` keep: as it was, that of the target, or the end of the line
    KeepsWant: Boolean;
    WantsEnd: Boolean;
    IsJump: Boolean;
    // Deleted text goes to the numbered registers even within a line
    IsLarge: Boolean;
    // `aw` and the like never change to whole lines
    IsObject: Boolean;
    // Up to the start of a line does not become up to the end of the one before
    KeepsBreak: Boolean;
  end;

  TMotionInput = record
    Key: Char;
    // At least 1
    Count: Integer;
    HasCount: Boolean;
    // The operator that waits for it, such as `d` or `gu`; '' for none
    Operator_: string;
  end;

  // Reads more keys of the command. The normal mode keeps them for `.`
  TKeyReader = reference to function: Char;
  // Reads a line, such as a pattern. False when the user has cancelled it
  TLineReader = reference to function(Prompt: Char; out Text: string): Boolean;

  TMotions = class
  private
    FSession: TSession;
    function Words(const Input: TMotionInput; Big: Boolean; Kind: Char): TMotion;
    function Across(const Input: TMotionInput; Forward, Wraps: Boolean): TMotion;
    function UpDown(const Input: TMotionInput; Lines: Integer): TMotion;
    function ScreenUpDown(const Input: TMotionInput; Forward: Boolean): TMotion;
    function FindChar(
      const Input: TMotionInput;
      const Target: string;
      Forward, Till, IsAgain: Boolean
    ): TMotion;
    function MarkMotion(Name: Char; IsLines: Boolean): TMotion;
    function UnderCursor(const Input: TMotionInput; Whole: Boolean): TMotion;
    function AfterG(const Input: TMotionInput; Key: Char; out Motion: TMotion): Boolean;
    function AfterBracket(const Input: TMotionInput; Key: Char): TMotion;
    function WindowLine(const Input: TMotionInput): TMotion;
  public
    ReadKey: TKeyReader;
    ReadLine_: TLineReader;
    constructor Create(const Session: TSession);
    // False when the key is not a motion. Raises ECommandAborted when it cannot move
    function TryRead(const Input: TMotionInput; out Motion: TMotion): Boolean;
    // `g` and Key; false when that is not a motion
    function TryReadG(const Input: TMotionInput; Key: Char; out Motion: TMotion): Boolean;
    // Text is what was typed after `/` or `?`: pattern, slash, offset
    function SearchFor(const Text: string; Forward: Boolean; Count: Integer): TMotion;
    function SearchAgain(Count: Integer; Reversed: Boolean; IsNew: Boolean = False): TMotion;
    // Moves the cursor of the window
    procedure Follow(const Motion: TMotion);
    // The position of a mark in this buffer; raises EEditorError when it is not set
    function MarkPos(Name: Char): TPos;
  end;

// Splits `pattern/offset` at the first slash that has no backslash and is not in a set
procedure SplitPattern(const Text: string; Delimiter: Char; out Pattern, Rest: string);

implementation

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Words,
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Screen.Viewport,
  Puyvim.Core.Screen.Windows,
  System.Math,
  System.SysUtils;

procedure SplitPattern(const Text: string; Delimiter: Char; out Pattern, Rest: string);
begin
  var I := 0;
  while I < Length(Text) do
  begin
    var C := Text[I + 1];
    if C = '\' then
      Inc(I)
    else if C = Delimiter then
      Break
    else if (C = '[') and ((I = 0) or (Text[I] <> '\')) then
    begin
      // A slash in a set belongs to the pattern, if the set has an end
      var Close := Text.IndexOf(']', I + 2);
      if (Copy(Text, I + 2, 1) = '^') and (Close = I + 2) then
        Close := Text.IndexOf(']', I + 3);
      if Close > 0 then
        I := Close;
    end;
    Inc(I);
  end;
  I := Min(I, Length(Text));
  Pattern := Text.Substring(0, I);
  Rest := Text.Substring(Min(I + 1, Length(Text)));
end;

constructor TMotions.Create(const Session: TSession);
begin
  inherited Create;
  FSession := Session;
end;

function ToPos(const Pos: TPos; IsInclusive: Boolean = False): TMotion;
begin
  Result := Default(TMotion);
  Result.Target := Pos;
  Result.IsInclusive := IsInclusive;
end;

function ToLine(Line: Integer; IsJump: Boolean): TMotion;
begin
  Result := Default(TMotion);
  Result.Target := TPos.At(Line, 0);
  Result.IsLines := True;
  Result.IsJump := IsJump;
end;

procedure TMotions.Follow(const Motion: TMotion);
begin
  if Motion.IsJump then
    FSession.Window.AddJump;
  if Motion.KeepsWant then
  begin
    FSession.MoveKeepingWant(Motion.Target.Line);
    Exit;
  end;
  FSession.MoveTo(Motion.Target);
  if Motion.WantsEnd then
    FSession.Window.Want := EndOfLine;
end;

function TMotions.Words(const Input: TMotionInput; Big: Boolean; Kind: Char): TMotion;
begin
  var Finder := TWordFinder.Create(FSession.Document, Big);
  var Pos := FSession.Window.Cursor;
  var IsChange := Input.Operator_ = 'c';
  // `cw` on a word changes up to its end, and does not take the blanks behind it
  if IsChange and (Kind = 'w') then
  begin
    if Finder.KindAt(Pos) <> ClassBlank then
    begin
      for var I := 1 to Input.Count do
        if not Finder.NextEnd(Pos, I = 1) then
        begin
          Pos := LastPos(FSession.Document);
          Break;
        end;
      Exit(ToPos(Pos, True));
    end;
  end;
  Result := ToPos(Pos, Kind in ['e', 'E']);
  for var I := 1 to Input.Count do
  begin
    var Moved := False;
    case Kind of
      'w': Moved := Finder.NextStart(Pos, (Input.Operator_ <> '') and (I = Input.Count));
      'e': Moved := Finder.NextEnd(Pos, False);
      'b': Moved := Finder.PreviousStart(Pos);
      'g': Moved := Finder.PreviousEnd(Pos);
    end;
    if Moved then
      Continue;
    // The end or the start of the buffer
    if Kind in ['w', 'e'] then
    begin
      Pos := LastPos(FSession.Document);
      if (Input.Operator_ <> '') and (Kind = 'w') then
        Pos.Col := FSession.Document.LengthOf(Pos.Line);
    end
    else
      Pos := TPos.At(1, 0);
    // With an operator, there is always the character under the cursor
    if TPos.At(Pos.Line, Min(Pos.Col, LastCol(FSession.Document.LineAt(Pos.Line)))).IsSame(
      FSession.Window.Cursor
    ) and
        ((Input.Operator_ = '') or not (Kind in ['w', 'e'])) then
      raise ECommandAborted.Create;
    Break;
  end;
  Result.Target := Pos;
  if Kind in ['e', 'g'] then
    Result.IsInclusive := True;
end;

function TMotions.Across(const Input: TMotionInput; Forward, Wraps: Boolean): TMotion;
begin
  var Pos := FSession.Window.Cursor;
  var Document := FSession.Document;
  for var I := 1 to Input.Count do
  begin
    var Text := Document.LineAt(Pos.Line);
    var Next := TPos.At(Pos.Line, NextCol(Text, Pos.Col));
    // Only operators and visual areas can have the end of the line in them
    var IsFree := (Input.Operator_ <> '') or FSession.Visual.IsActive or
        (FSession.Mode <> TMode.Normal);
    if Forward then
    begin
      if (Pos.Col >= Length(Text)) or (not IsFree and (Next.Col >= Length(Text))) then
      begin
        if Wraps and (Pos.Line < Document.LineCount) then
          Pos := TPos.At(Pos.Line + 1, 0)
        else
        begin
          if (I = 1) and (Input.Operator_ = '') then
            raise ECommandAborted.Create;
          Break;
        end;
      end
      else
        Pos := Next;
    end
    else if Pos.Col > 0 then
      Pos.Col := PrevCol(Text, Pos.Col)
    else if Wraps and (Pos.Line > 1) then
    begin
      Dec(Pos.Line);
      Pos.Col := LastCol(Document.LineAt(Pos.Line));
      // An operator takes the line break, too
      if (Input.Operator_ <> '') and (Document.LengthOf(Pos.Line) > 0) then
        Pos.Col := Document.LengthOf(Pos.Line);
    end
    else
    begin
      if (I = 1) and (Input.Operator_ = '') then
        raise ECommandAborted.Create;
      Break;
    end;
  end;
  Result := ToPos(Pos);
end;

function TMotions.UpDown(const Input: TMotionInput; Lines: Integer): TMotion;
begin
  var Line := FSession.Window.Cursor.Line;
  var Target := EnsureRange(Line + Lines, 1, FSession.Document.LineCount);
  if Target = Line then
    raise ECommandAborted.Create;
  Result := ToLine(Target, False);
  Result.Target.Col := Min(
    FSession.ColAt(Target, FSession.Window.Want),
    LastCol(FSession.Document.LineAt(Target))
  );
  Result.KeepsWant := True;
end;

function TMotions.ScreenUpDown(const Input: TMotionInput; Forward: Boolean): TMotion;
begin
  var Window := FSession.Window;
  if not Window.Options.Flag(TOption.Wrap) then
  begin
    Result := UpDown(Input, IfThen(Forward, Input.Count, -Input.Count));
    Result.IsLines := False;
    Exit;
  end;
  var Columns := TextWidth(Window);
  var Pos := Window.Cursor;
  var Cell := FSession.CellOf(Pos);
  if Window.Want <> EndOfLine then
    Cell := Max(Cell - Cell mod Columns, 0) + Window.Want mod Columns;
  for var I := 1 to Input.Count do
  begin
    if Forward then
    begin
      if Cell div Columns + 1 < RowsOf(Window, FSession.Widths, Pos.Line) then
        Inc(Cell, Columns)
      else if Pos.Line < FSession.Document.LineCount then
      begin
        Inc(Pos.Line);
        Cell := Cell mod Columns;
      end
      else if I = 1 then
        raise ECommandAborted.Create;
    end
    else if Cell >= Columns then
      Dec(Cell, Columns)
    else if Pos.Line > 1 then
    begin
      Dec(Pos.Line);
      Cell := Cell + (RowsOf(Window, FSession.Widths, Pos.Line) - 1) * Columns;
    end
    else if I = 1 then
      raise ECommandAborted.Create;
  end;
  Result := ToPos(
    TPos.At(
      Pos.Line,
      Min(FSession.ColAt(Pos.Line, Cell), LastCol(FSession.Document.LineAt(Pos.Line)))
    )
  );
end;

// The keys of `f` give one code point, so a hand is found whatever its skin tone is
function IsTarget(const Text: string; Col: Integer; const Target: string): Boolean;
begin
  var Found := Copy(Text, Col + 1, CharLength(Text, Col));
  Result := Found = Target;
  if not Result and Found.StartsWith(Target) then
    Result := not IsCombining(CodePointAt(Found, Length(Target)));
end;

function TMotions.FindChar(
  const Input: TMotionInput;
  const Target: string;
  Forward, Till, IsAgain: Boolean
): TMotion;
begin
  var Pos := FSession.Window.Cursor;
  var Text := FSession.Line;
  var Col := Pos.Col;
  var Count := Input.Count;
  // `;` after `t` would stay where it is
  if IsAgain and Till and (Count = 1) then
  begin
    var Next := NextCol(Text, Col);
    if not Forward then
      Next := PrevCol(Text, Col);
    if (Next <> Col) and (Copy(Text, Next + 1, Length(Target)) = Target) then
      Col := Next;
  end;
  while Count > 0 do
  begin
    var Next := IfThen(Forward, NextCol(Text, Col), PrevCol(Text, Col));
    if (Next = Col) or (Next >= Length(Text)) then
      raise ECommandAborted.Create;
    Col := Next;
    if IsTarget(Text, Col, Target) then
      Dec(Count);
  end;
  if Till then
    Col := IfThen(Forward, PrevCol(Text, Col), NextCol(Text, Col));
  Result := ToPos(TPos.At(Pos.Line, Col), Forward);
end;

function TMotions.MarkPos(Name: Char): TPos;
begin
  var Document := FSession.Document;
  Result := Default(TPos);
  case Name of
    'a'..'z': Result := Document.Marks[Name];
    'A'..'Z', '0'..'9':
    begin
      var Mark := Default(TJump);
      if FSession.GlobalMarks.TryGetValue(Name, Mark) and (Mark.Document = Document) then
        Result := Mark.Pos;
    end;
    '''', '`':
    begin
      Result := FSession.Window.PreviousJump;
      if not Result.IsSet then
        Result := TPos.At(1, 0);
    end;
    '[': Result := Document.ChangeStart;
    ']': Result := Document.ChangeEnd;
    '<':
      if FSession.LastVisual.Kind = TVisualKind.Lines then
        Result := TPos.At(Document.VisualStart.Line, 0)
      else
        Result := Document.VisualStart;
    '>':
    begin
      Result := Document.VisualEnd;
      if (FSession.LastVisual.Kind = TVisualKind.Lines) and Result.IsSet then
        Result.Col := MaxInt;
    end;
    '^': Result := Document.LastInsert;
    '.': Result := Document.LastChange;
    '"':
    begin
      Result := Document.LastExit;
      if not Result.IsSet then
        Result := TPos.At(1, 0);
    end;
    '{', '}', '(', ')':
    begin
      var Input := Default(TMotionInput);
      Input.Key := Name;
      Input.Count := 1;
      var Motion := Default(TMotion);
      TryRead(Input, Motion);
      Result := Motion.Target;
    end;
  end;
  if not Result.IsSet then
    raise EEditorError.Create('E20: Mark not set');
  if Result.Line > Document.LineCount then
    raise EEditorError.Create('E19: Mark has invalid line number');
  Result.Col := Min(Result.Col, Document.LengthOf(Result.Line));
end;

function TMotions.MarkMotion(Name: Char; IsLines: Boolean): TMotion;
begin
  if Name = Escape then
    raise ECommandAborted.Create;
  // A mark of another file shows that file
  var Mark := Default(TJump);
  if (Name in ['A'..'Z', '0'..'9']) and FSession.GlobalMarks.TryGetValue(Name, Mark) and
      (Mark.Document <> FSession.Document) then
  begin
    if Assigned(FSession.OnGoToDocument) then
      FSession.OnGoToDocument(Mark.Document);
  end;
  Result := ToPos(MarkPos(Name));
  Result.IsJump := True;
  if IsLines then
  begin
    Result.IsLines := True;
    Result.Target.Col := FSession.FirstNonBlank(Result.Target.Line);
  end;
end;

function TMotions.SearchFor(const Text: string; Forward: Boolean; Count: Integer): TMotion;
begin
  var Pattern := '';
  var Offset := '';
  var Delimiter := '?';
  if Forward then
    Delimiter := '/';
  SplitPattern(Text, Delimiter, Pattern, Offset);
  if Pattern = '' then
  begin
    if FSession.Search.Text = '' then
      raise EEditorError.Create('E35: No previous regular expression');
    // `//` keeps the offset, `//;` and others give a new one
    if not Text.StartsWith(Delimiter) then
      Offset := FSession.Search.Offset;
  end
  else
  begin
    FSession.Search.IsWord := False;
    FSession.Search.Text := Pattern;
    if not Forward then
      FSession.Search.Text := Pattern.Replace('\?', '?');
  end;
  var Second := '';
  var Semicolon := Offset.IndexOf(';');
  if Semicolon >= 0 then
  begin
    Second := Offset.Substring(Semicolon + 1);
    Offset := Offset.Substring(0, Semicolon);
  end;
  FSession.Search.Forward := Forward;
  FSession.Search.Offset := Offset;
  FSession.Registers.LastSearch := FSession.Search.Text;
  FSession.ShowsMatches := True;
  Result := SearchAgain(Count, False, True);
  if (Second <> '') and ((Second[1] = '/') or (Second[1] = '?')) then
  begin
    var Saved := FSession.Window.Cursor;
    FSession.Window.Cursor := Result.Target;
    try
      Result := SearchFor(Second.Substring(1), Second[1] = '/', 1);
    finally
      FSession.Window.Cursor := Saved;
    end;
  end;
end;

function TMotions.SearchAgain(Count: Integer; Reversed: Boolean; IsNew: Boolean): TMotion;
begin
  if FSession.Search.Text = '' then
    raise EEditorError.Create('E35: No previous regular expression');
  var Forward := FSession.Search.Forward <> Reversed;
  var Pattern := FSession.Compile(FSession.Search.Text);
  FSession.ShowsMatches := True;
  var Offset := FSession.Search.Offset;
  var Kind := #0;
  var Number := 0;
  if Offset <> '' then
  begin
    var Digits := Offset;
    if Offset[1] in ['e', 's', 'b'] then
    begin
      Kind := Offset[1];
      Digits := Offset.Substring(1);
    end
    else
      Kind := 'l';
    if (Digits = '+') or (Digits = '-') then
      Digits := Digits + '1';
    if not TryStrToInt(Digits.Replace('+', ''), Number) and (Digits <> '') then
      raise EEditorError.Create('E488: Trailing characters: ' + Digits);
  end;
  var Pos := FSession.Window.Cursor;
  var Document := FSession.Document;
  // With an offset, the search must not find the match that the cursor stands for already
  if (Kind = 'l') and not IsNew then
  begin
    Pos.Col := 0;
    if Forward then
      Pos.Col := Document.LengthOf(Pos.Line);
  end;
  var Match := Default(TMatch);
  for var I := 1 to Count do
  begin
    var Wrapped := False;
    var From := Pos;
    if Kind in ['s', 'b'] then
      Dec(From.Col, Number)
    else if Kind = 'e' then
    begin
      // The match that the cursor is in can end behind it
      From.Col := -1;
      if not Forward then
        From.Col := MaxInt;
    end;
    var Found := FSession.FindMatch(Pattern, From, Forward, False, Match, Wrapped);
    if Found and (Kind = 'e') then
    begin
      // The end counts for whether it is past the cursor
      var Tries := 0;
      while Found and (Tries < 1000) do
      begin
        var EndCol := Match.Whole.Last;
        if EndCol.Col > 0 then
          EndCol.Col := PrevCol(Document.LineAt(EndCol.Line), EndCol.Col);
        Inc(EndCol.Col, Number);
        if Wrapped or (Forward and Pos.IsBefore(EndCol)) or
            (not Forward and EndCol.IsBefore(Pos)) then
          Break;
        From := Match.Whole.First;
        Found := FSession.FindMatch(Pattern, From, Forward, False, Match, Wrapped);
        Inc(Tries);
      end;
    end;
    if not Found then
    begin
      if FSession.Options.Flag(TOption.Wrapscan) then
        raise EEditorError.Create('E486: Pattern not found: ' + FSession.Search.Text);
      if Forward then
        raise EEditorError.Create(
          'E385: Search hit BOTTOM without match for: ' + FSession.Search.Text
        );
      raise EEditorError.Create('E384: Search hit TOP without match for: ' + FSession.Search.Text);
    end;
    if Wrapped then
    begin
      if Forward then
        FSession.Warn('search hit BOTTOM, continuing at TOP')
      else
        FSession.Warn('search hit TOP, continuing at BOTTOM');
    end
    else
      FSession.Say(IfThen(Forward, '/', '?') + FSession.Search.Text);
    Pos := Match.Whole.First;
    if (Pos.Line <= Document.LineCount) and (Pos.Col >= Document.LengthOf(Pos.Line)) then
      Pos.Col := LastCol(Document.LineAt(Pos.Line));
  end;
  Result := ToPos(Match.Whole.First);
  case Kind of
    'l':
    begin
      Result := ToLine(EnsureRange(Match.Whole.First.Line + Number, 1, Document.LineCount), True);
      Result.Target.Col := FSession.FirstNonBlank(Result.Target.Line);
    end;
    'e':
    begin
      Result.Target := Match.Whole.Last;
      if Result.Target.Col > 0 then
        Result.Target.Col := PrevCol(Document.LineAt(Result.Target.Line), Result.Target.Col);
      Result.Target.Col := EnsureRange(
        Result.Target.Col + Number,
        0,
        Max(0, Document.LengthOf(Result.Target.Line) - 1)
      );
      Result.IsInclusive := True;
    end;
    's', 'b':
      Result.Target.Col := EnsureRange(
        Result.Target.Col + Number,
        0,
        Max(0, Document.LengthOf(Result.Target.Line) - 1)
      );
  end;
  Result.IsJump := True;
  Result.IsLarge := True;
end;

function EscapePattern(const Text: string): string;
begin
  Result := '';
  for var C in Text do
  begin
    if C in ['\', '.', '*', '[', '^', '$', '~', '/'] then
      Result := Result + '\';
    Result := Result + C;
  end;
end;

function TMotions.UnderCursor(const Input: TMotionInput; Whole: Boolean): TMotion;
begin
  // The word under the cursor or after it; without one, the characters that are not blank
  var Text := FSession.Line;
  var Col := FSession.Window.Cursor.Col;
  var First := Col;
  while (First < Length(Text)) and (CharClass(CodePointAt(Text, First)) < ClassWord) do
    First := NextCol(Text, First);
  if First >= Length(Text) then
  begin
    First := Col;
    while (First < Length(Text)) and (CharClass(CodePointAt(Text, First)) = ClassBlank) do
      First := NextCol(Text, First);
    if First >= Length(Text) then
      raise EEditorError.Create('E348: No string under cursor');
  end;
  var Kind := CharClass(CodePointAt(Text, First));
  while (First > 0) and (CharClass(CodePointAt(Text, PrevCol(Text, First))) = Kind) do
    First := PrevCol(Text, First);
  var Last := First;
  while (Last < Length(Text)) and (CharClass(CodePointAt(Text, Last)) = Kind) do
    Last := NextCol(Text, Last);
  var Word_ := Copy(Text, First + 1, Last - First);
  var Pattern := EscapePattern(Word_);
  if Whole and (Kind >= ClassWord) then
    Pattern := '\<' + Pattern + '\>';
  FSession.Search.Text := Pattern;
  FSession.Search.IsWord := True;
  FSession.Search.Forward := Input.Key <> '#';
  FSession.Search.Offset := '';
  FSession.Registers.LastSearch := Pattern;
  FSession.Histories[1].Remove(Pattern);
  FSession.Histories[1].Add(Pattern);
  var Saved := FSession.Window.Cursor;
  FSession.Window.Cursor.Col := First;
  try
    Result := SearchAgain(Input.Count, False);
  finally
    FSession.Window.Cursor := Saved;
  end;
end;

function TMotions.AfterG(const Input: TMotionInput; Key: Char; out Motion: TMotion): Boolean;
begin
  Result := True;
  Motion := Default(TMotion);
  var Window := FSession.Window;
  var Line := Window.Cursor.Line;
  case Key of
    'g', KeyHome:
    begin
      Motion := ToLine(
        EnsureRange(IfThen(Input.HasCount, Input.Count, 1), 1, FSession.Document.LineCount),
        True
      );
      Motion.Target.Col := FSession.FirstNonBlank(Motion.Target.Line);
    end;
    'e': Motion := Words(Input, False, 'g');
    'E': Motion := Words(Input, True, 'g');
    'j', KeyDown: Motion := ScreenUpDown(Input, True);
    'k', KeyUp: Motion := ScreenUpDown(Input, False);
    '_':
    begin
      var Target := Line + Input.Count - 1;
      if Target > FSession.Document.LineCount then
        raise ECommandAborted.Create;
      var Text := FSession.Document.LineAt(Target);
      Motion := ToPos(TPos.At(Target, LastCol(Text.TrimRight([' ', #9]))), True);
    end;
    '0', '^', '$', 'm':
    begin
      var Columns := TextWidth(Window);
      var First := Window.Left;
      if Window.Options.Flag(TOption.Wrap) then
      begin
        var Cell := FSession.CellOf(Window.Cursor);
        First := Cell - Cell mod Columns;
      end;
      case Key of
        '$': Inc(First, Columns - 1);
        'm': Inc(First, Columns div 2);
      end;
      var Text := FSession.Line;
      var Col := Min(FSession.ColAt(Line, First), LastCol(Text));
      if Key = '^' then
        while (Col < LastCol(Text)) and (Text[Col + 1] in [' ', #9]) do
          Inc(Col);
      Motion := ToPos(TPos.At(Line, Col), Key = '$');
    end;
    'M':
    begin
      var Percent := 50;
      if Input.HasCount then
        Percent := Min(100, Input.Count);
      var Text := FSession.Line;
      Motion := ToPos(
        TPos.At(
          Line,
          CharStart(Text, EnsureRange(Length(Text) * Percent div 100, 0, Max(0, Length(Text) - 1)))
        )
      );
    end;
    '*', '#':
    begin
      var Changed := Input;
      Changed.Key := Key;
      Motion := UnderCursor(Changed, False);
    end;
    'o':
      Motion := ToPos(TPos.At(1, 0));
  else
    Result := False;
  end;
end;

function TMotions.TryReadG(const Input: TMotionInput; Key: Char; out Motion: TMotion): Boolean;
begin
  Result := AfterG(Input, Key, Motion);
end;

function TMotions.AfterBracket(const Input: TMotionInput; Key: Char): TMotion;
begin
  var Forward := Input.Key = ']';
  var Document := FSession.Document;
  var Found := FSession.Window.Cursor;
  case Key of
    '(', '{', ')', '}':
    begin
      var Open := '(';
      var Close := ')';
      if Key in ['{', '}'] then
      begin
        Open := '{';
        Close := '}';
      end;
      if (Forward <> (Key = Close)) or
          not FindUnmatched(Document, Found, Open, Close, Forward, Input.Count, Found) then
        raise ECommandAborted.Create;
      Result := ToPos(Found);
    end;
    '[', ']':
    begin
      // `[[` and `]]`: a line that starts with `{`; `[]` and `][`: with `}`
      var Wanted := '{';
      if Key <> Input.Key then
        Wanted := '}';
      var Line := Found.Line;
      for var I := 1 to Input.Count do
      begin
        Inc(Line, IfThen(Forward, 1, -1));
        while (Line >= 1) and (Line <= Document.LineCount) and
            not Document.LineAt(Line).StartsWith(Wanted) do
          Inc(Line, IfThen(Forward, 1, -1));
      end;
      Line := EnsureRange(Line, 1, Document.LineCount);
      Result := ToPos(TPos.At(Line, 0));
      if Forward and (Line = Document.LineCount) and
          not Document.LineAt(Line).StartsWith(Wanted) then
        Result.Target.Col := LastCol(Document.LineAt(Line));
    end;
  else
    raise ECommandAborted.Create;
  end;
  Result.IsJump := True;
end;

function TMotions.WindowLine(const Input: TMotionInput): TMotion;
begin
  var Window := FSession.Window;
  var Keep := 0;
  if Input.Operator_ = '' then
    Keep := Min(Window.Options.Number(TOption.Scrolloff), (Window.Height - 1) div 2);
  var First := Window.Top;
  var Last := LastShown(Window, FSession.Widths);
  var Low := First;
  var High := Last;
  if First > 1 then
    Low := Min(First + Keep, Last);
  if Last < FSession.Document.LineCount then
    High := Max(Last - Keep, First);
  var Line := 1;
  case Input.Key of
    'H': Line := EnsureRange(First + Input.Count - 1, Low, High);
    'L': Line := EnsureRange(Last - Input.Count + 1, Low, High);
  else
    begin
      // The middle of the rows that have text
      Line := First;
      var Rows := 0;
      for var I := First to Last do
        Inc(Rows, RowsOf(Window, FSession.Widths, I));
      var Used := RowsOf(Window, FSession.Widths, Line);
      while (Line < Last) and (Used < (Rows + 1) div 2) do
      begin
        Inc(Line);
        Inc(Used, RowsOf(Window, FSession.Widths, Line));
      end;
    end;
  end;
  Result := ToLine(Line, True);
  Result.Target.Col := FSession.FirstNonBlank(Line);
end;

function TMotions.TryRead(const Input: TMotionInput; out Motion: TMotion): Boolean;
begin
  Result := True;
  Motion := Default(TMotion);
  var Document := FSession.Document;
  var Cursor := FSession.Window.Cursor;
  case Input.Key of
    'h', KeyLeft, #8, KeyBackspace, #127:
    begin
      var Wraps := (Input.Key in [#8, KeyBackspace, #127]) and
          FSession.Options.HasItem(TOption.Whichwrap, 'b');
      Motion := Across(Input, False, Wraps);
    end;
    'l', KeyRight, ' ':
      Motion := Across(
        Input,
        True,
        (Input.Key = ' ') and FSession.Options.HasItem(TOption.Whichwrap, 's')
      );
    'j', KeyDown, #10, #14:
      Motion := UpDown(Input, Input.Count);
    'k', KeyUp, #16:
      Motion := UpDown(Input, -Input.Count);
    '+', Enter, '-':
    begin
      Motion := UpDown(Input, IfThen(Input.Key = '-', -Input.Count, Input.Count));
      Motion.KeepsWant := False;
      Motion.Target.Col := FSession.FirstNonBlank(Motion.Target.Line);
    end;
    '_':
    begin
      if Input.Count > 1 then
        Motion := UpDown(Input, Input.Count - 1)
      else
        Motion := ToLine(Cursor.Line, False);
      Motion.KeepsWant := False;
      Motion.Target.Col := FSession.FirstNonBlank(Motion.Target.Line);
    end;
    'G', KeyControlRight:
      if Input.Key = 'G' then
      begin
        Motion := ToLine(
          EnsureRange(
            IfThen(Input.HasCount, Input.Count, Document.LineCount),
            1,
            Document.LineCount
          ),
          True
        );
        Motion.Target.Col := FSession.FirstNonBlank(Motion.Target.Line);
      end
      else
        Motion := Words(Input, True, 'w');
    'g':
      Result := AfterG(Input, ReadKey(), Motion);
    '0', KeyHome:
      Motion := ToPos(TPos.At(Cursor.Line, 0));
    '^':
      Motion := ToPos(TPos.At(Cursor.Line, FSession.FirstNonBlank(Cursor.Line)));
    '$', KeyEnd:
    begin
      var Line := Cursor.Line + Input.Count - 1;
      if Line > Document.LineCount then
      begin
        if Input.Operator_ <> '' then
          raise ECommandAborted.Create;
        Line := Document.LineCount;
        if Line = Cursor.Line then
          raise ECommandAborted.Create;
      end;
      Motion := ToPos(TPos.At(Line, LastCol(Document.LineAt(Line))), True);
      Motion.WantsEnd := True;
      if FSession.Visual.IsActive then
        Motion.Target.Col := Document.LengthOf(Line);
    end;
    '|':
      Motion := ToPos(
        TPos.At(
          Cursor.Line,
          Min(FSession.ColAt(Cursor.Line, Input.Count - 1), LastCol(FSession.Line))
        )
      );
    'w', KeyShiftRight: Motion := Words(Input, False, 'w');
    'W': Motion := Words(Input, True, 'w');
    'b', KeyShiftLeft: Motion := Words(Input, False, 'b');
    'B', KeyControlLeft: Motion := Words(Input, True, 'b');
    'e': Motion := Words(Input, False, 'e');
    'E': Motion := Words(Input, True, 'e');
    'f', 'F', 't', 'T':
    begin
      var Target: string := ReadKey();
      if Target = Escape then
        raise ECommandAborted.Create;
      if (Ord(Target[1]) >= $D800) and (Ord(Target[1]) < $DC00) then
        Target := Target + ReadKey();
      FSession.CharSearch.Target := Target;
      FSession.CharSearch.Forward := Input.Key in ['f', 't'];
      FSession.CharSearch.Till := Input.Key in ['t', 'T'];
      Motion := FindChar(
        Input,
        Target,
        FSession.CharSearch.Forward,
        FSession.CharSearch.Till,
        False
      );
    end;
    ';', ',':
    begin
      if FSession.CharSearch.Target = '' then
        raise ECommandAborted.Create;
      Motion := FindChar(
        Input,
        FSession.CharSearch.Target,
        FSession.CharSearch.Forward <> (Input.Key = ','),
        FSession.CharSearch.Till,
        True
      );
    end;
    '%':
    begin
      if Input.HasCount then
      begin
        if Input.Count > 100 then
          raise ECommandAborted.Create;
        Motion := ToLine(Max(1, (Input.Count * Document.LineCount + 99) div 100), True);
        Motion.Target.Col := FSession.FirstNonBlank(Motion.Target.Line);
      end
      else
      begin
        if not FindPartner(
          Document,
          Cursor,
          Document.Options.Text(TOption.Matchpairs),
          Motion.Target
        ) then
          raise ECommandAborted.Create;
        Motion.IsInclusive := True;
        Motion.IsJump := True;
      end;
      Motion.IsLarge := True;
    end;
    '(', ')':
    begin
      for var I := 1 to Input.Count do
      begin
        var Found := False;
        if Input.Key = ')' then
          Found := NextSentence(Document, Cursor, Motion.Target)
        else
          Found := PreviousSentence(Document, Cursor, Motion.Target);
        if not Found and ((Input.Operator_ = '') or (Input.Key = '(')) then
          raise ECommandAborted.Create;
        Cursor := Motion.Target;
      end;
      // An operator takes the last character of the buffer, too
      if (Input.Key = ')') and (Input.Operator_ <> '') and
          Motion.Target.IsSame(LastPos(Document)) then
        Motion.Target.Col := Document.LengthOf(Motion.Target.Line);
      Motion.IsJump := True;
      Motion.IsLarge := True;
    end;
    '{', '}':
    begin
      var Line := Cursor.Line;
      for var I := 1 to Input.Count do
      begin
        var Next := PreviousParagraph(Document, Line);
        if Input.Key = '}' then
          Next := NextParagraph(Document, Line);
        if (Next > Document.LineCount) or (Next < 1) then
        begin
          if I < Input.Count then
            raise ECommandAborted.Create;
          Line := Next;
          Break;
        end;
        Line := Next;
      end;
      Motion := ToPos(TPos.At(Max(1, Line), 0));
      if Line > Document.LineCount then
      begin
        Motion.Target := LastPos(Document);
        Motion.IsInclusive := True;
        if Motion.Target.IsSame(Cursor) and (Input.Operator_ = '') then
          raise ECommandAborted.Create;
      end
      else if Motion.Target.IsSame(Cursor) then
        raise ECommandAborted.Create;
      Motion.IsJump := True;
      Motion.IsLarge := True;
    end;
    '[', ']':
    begin
      var Key := ReadKey();
      Motion := AfterBracket(Input, Key);
    end;
    '''', '`':
    begin
      Motion := MarkMotion(ReadKey(), Input.Key = '''');
      Motion.IsLarge := Input.Key = '`';
    end;
    '/', '?':
    begin
      var Text := '';
      if not ReadLine_(Input.Key, Text) then
        raise ECommandAborted.Create;
      Motion := SearchFor(Text, Input.Key = '/', Input.Count);
    end;
    'n', 'N':
      Motion := SearchAgain(Input.Count, Input.Key = 'N');
    '*', '#':
      Motion := UnderCursor(Input, True);
    'H', 'L', 'M':
      Motion := WindowLine(Input);
  else
    Result := False;
  end;
end;

end.
