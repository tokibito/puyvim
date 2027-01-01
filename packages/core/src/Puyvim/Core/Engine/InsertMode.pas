unit Puyvim.Core.Engine.InsertMode;

// Insert and replace mode, from the first key to Esc.

interface

uses
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Positions,
  Puyvim.Core.Text.Registers;

type
  TInsertStart = record
    // How often the text goes in
    Count: Integer;
    IsReplace: Boolean;
    // Each time on a line of its own, as after `o`: 1 below, -1 above, 0 not
    Opens: Integer;
  end;

  TInsertMode = class
  private
    FSession: TSession;
    FStart: TPos;
    // The keys for `.`, with what came out of registers as text
    FTyped: string;
    FText: string;
    // Arrow keys and the like began a new insertion
    FHasMoved: Boolean;
    FReplaced: TArray<string>;
    // For '.
    FChangedLine: Integer;
    // A line that has only the indent the editor has made
    FIndentedLine: Integer;
    FIsReplace: Boolean;
    // True when it ends the insertion
    function HandleKey(Key: Char): Boolean;
    procedure InsertText(const Text: string);
    procedure TypeText(const Text: string);
    procedure TypeChar(Key: Char);
    procedure BreakLine(WithIndent: Boolean);
    procedure WrapLine;
    procedure FitIndent;
    procedure DropEmptyIndent;
    procedure InsertTab;
    procedure DeleteBack(Key: Char);
    procedure Shift(Left: Boolean);
    procedure InsertRegister;
    procedure InsertLiteral;
    procedure CopyFrom(LineOffset: Integer);
    procedure Move(Key: Char);
    procedure Complete(Forward: Boolean);
    function CollectWords(const Base: string; Forward: Boolean): TArray<string>;
    procedure OneCommand;
    procedure RestartAt;
    procedure UseMouse;
  public
    constructor Create(const Session: TSession);
    // The cursor is where the text goes
    procedure Run(const Start: TInsertStart);
    // An empty line below or above the cursor, with the cursor on it
    procedure OpenLine(Below: Boolean);
    property Typed: string read FTyped;
    property HasMoved: Boolean read FHasMoved;
    property Text: string read FText;
  end;

implementation

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Indents,
  Puyvim.Core.Engine.Input,
  Puyvim.Core.Engine.Operators,
  Puyvim.Core.Engine.Words,
  Puyvim.Core.Text.Files,
  System.Character,
  System.Generics.Collections,
  System.Math,
  System.SysUtils;

type
  TAddWords = reference to procedure(const Document: TLineSource; Line, FromCol, ToCol: Integer);

const
  // A line break without an indent, after Ctrl-V in FTyped
  RawBreak = #10;

constructor TInsertMode.Create(const Session: TSession);
begin
  inherited Create;
  FSession := Session;
end;

procedure TInsertMode.RestartAt;
begin
  FSession.Document.CloseStep;
  FStart := FSession.Window.Cursor;
  FTyped := '';
  FText := '';
  FHasMoved := True;
  FReplaced := nil;
end;

// Puts text without line breaks at the cursor
procedure TInsertMode.InsertText(const Text: string);
begin
  if Text = '' then
    Exit;
  var Cursor := FSession.Window.Cursor;
  var Line := FSession.Line;
  var Behind := Cursor.Col;
  if FIsReplace then
  begin
    // Each new character takes the place of one, up to the end of the line
    var Col := 0;
    while Col < Length(Text) do
    begin
      var Next := NextCol(Line, Behind);
      FReplaced := FReplaced + [Copy(Line, Behind + 1, Next - Behind)];
      Behind := Next;
      Col := NextCol(Text, Col);
    end;
  end;
  FSession.Document.SetLine(Cursor.Line, Copy(Line, 1, Cursor.Col) + Text + Line.Substring(Behind));
  Inc(FSession.Window.Cursor.Col, Length(Text));
  FText := FText + Text;
  FChangedLine := Cursor.Line;
end;

procedure TInsertMode.DropEmptyIndent;
begin
  // An indent that nothing was typed behind goes away
  if (FIndentedLine = FSession.Window.Cursor.Line) and (FSession.Line.Trim([' ', #9]) = '') and
      (FSession.Line <> '') then
  begin
    FSession.Document.SetLine(FIndentedLine, '');
    FChangedLine := FIndentedLine;
    FSession.Window.Cursor.Col := 0;
  end;
  FIndentedLine := 0;
end;

procedure TInsertMode.BreakLine(WithIndent: Boolean);
begin
  var Document := FSession.Document;
  var Cursor := FSession.Window.Cursor;
  var Line := FSession.Line;
  if FIsReplace then
  begin
    // Enter replaces nothing
    FReplaced := FReplaced + [#10];
  end;
  var Head := Copy(Line, 1, Cursor.Col);
  var Tail := Line.Substring(Cursor.Col);
  var Indent := '';
  var HasIndent := WithIndent and Document.Options.Flag(TOption.Autoindent);
  if HasIndent then
  begin
    var Col := 0;
    while (Col < Length(Head)) and (Head[Col + 1] in [' ', #9]) do
      Inc(Col);
    Indent := Copy(Head, 1, Col);
    Tail := Tail.TrimLeft([' ', #9]);
    if (FIndentedLine = Cursor.Line) and (Head.Trim([' ', #9]) = '') then
      Head := '';
  end;
  Document.ReplaceLines(Cursor.Line, 1, [Head, Indent + Tail]);
  FChangedLine := Cursor.Line;
  FSession.Window.Cursor := TPos.At(Cursor.Line + 1, Length(Indent));
  FIndentedLine := 0;
  if HasIndent then
  begin
    if Document.Options.Flag(TOption.Smartindent) and (Head.Trim <> '') then
      FitIndent;
    FIndentedLine := Cursor.Line + 1;
  end;
  FText := FText + #10;
end;

procedure TInsertMode.FitIndent;
begin
  var Line := FSession.Window.Cursor.Line;
  var Text := FSession.Line;
  var Trimmed := Text.TrimLeft([' ', #9]);
  var New := FSession.IndentText(WantedIndent(FSession, Line)) + Trimmed;
  if New = Text then
    Exit;
  var Behind := Length(Text) - FSession.Window.Cursor.Col;
  FSession.Document.SetLine(Line, New);
  FSession.Window.Cursor.Col := Max(0, Length(New) - Behind);
end;

procedure TInsertMode.OpenLine(Below: Boolean);
begin
  var Document := FSession.Document;
  var Line := FSession.Window.Cursor.Line;
  var Indent := '';
  if Document.Options.Flag(TOption.Autoindent) then
    Indent := FSession.IndentText(FSession.IndentOf(Line));
  Document.InsertLines(Line - Ord(not Below), [Indent]);
  if Below then
    Inc(Line);
  FSession.Window.Cursor := TPos.At(Line, Length(Indent));
  if Document.Options.Flag(TOption.Autoindent) then
  begin
    if Below and Document.Options.Flag(TOption.Smartindent) then
      FitIndent;
    FIndentedLine := Line;
  end;
end;

// Breaks the line at a blank when it has become longer than 'textwidth'
procedure TInsertMode.WrapLine;
begin
  var Width := FSession.Document.Options.Number(TOption.Textwidth);
  if (Width = 0) or not FSession.Document.Options.Text(TOption.Formatoptions).Contains('t') then
    Exit;
  while FSession.CellOf(FSession.Window.Cursor) >= Width do
  begin
    var Line := FSession.Line;
    var Cursor := FSession.Window.Cursor;
    // The last blank that leaves the text before it short enough
    var At := -1;
    var First := FSession.FirstNonBlank(Cursor.Line);
    for var Col := First + 1 to Cursor.Col - 1 do
      if (Line[Col + 1] in [' ', #9]) and not (Line[Col] in [' ', #9]) then
        if (At < 0) or (FSession.CellOf(TPos.At(Cursor.Line, Col)) <= Width) then
          At := Col;
    if At < 0 then
      Exit;
    var Behind := At;
    while (Behind < Length(Line)) and (Line[Behind + 1] in [' ', #9]) do
      Inc(Behind);
    if Behind > Cursor.Col then
      Exit;
    var Indent := '';
    if FSession.Document.Options.Flag(TOption.Autoindent) then
      Indent := FSession.IndentText(FSession.IndentOf(Cursor.Line));
    FSession.Document.ReplaceLines(
      Cursor.Line,
      1,
      [Copy(Line, 1, At), Indent + Line.Substring(Behind)]
    );
    FSession.Window.Cursor := TPos.At(Cursor.Line + 1, Length(Indent) + Cursor.Col - Behind);
  end;
end;

procedure TInsertMode.TypeChar(Key: Char);
begin
  // The two halves of a character outside the first plane come one after the other
  var Text: string := Key;
  if (Ord(Key) >= $D800) and (Ord(Key) < $DC00) then
    Text := Text + FSession.Input.Next(TMapMode.None);
  if not (Key in [' ', #9]) and not FIsReplace then
    WrapLine;
  InsertText(Text);
  FTyped := FTyped + Text;
  if Key <> ' ' then
    FIndentedLine := 0;
  if FSession.Document.Options.Flag(TOption.Smartindent) and not FIsReplace then
  begin
    var Head := Copy(FSession.Line, 1, FSession.Window.Cursor.Col).TrimLeft([' ', #9]);
    if ((Length(Head) = 1) or Head[Length(Head)].IsLetter) and EndsBlock(FSession, Head) then
      FitIndent;
  end;
end;

// Text that is not typed key by key: no indent, no wrapping
procedure TInsertMode.TypeText(const Text: string);
begin
  var Parts := SplitLines(Text);
  if (Length(Parts) > 1) and not FIsReplace then
  begin
    // In one change, because a paste can be long
    var Cursor := FSession.Window.Cursor;
    var Line := FSession.Line;
    var Tail := Line.Substring(Cursor.Col);
    Parts[0] := Copy(Line, 1, Cursor.Col) + Parts[0];
    var Col := Length(Parts[High(Parts)]);
    Parts[High(Parts)] := Parts[High(Parts)] + Tail;
    FSession.Document.ReplaceLines(Cursor.Line, 1, Parts);
    FChangedLine := Cursor.Line;
    FSession.Window.Cursor := TPos.At(Cursor.Line + High(Parts), Col);
    FText := FText + Text;
  end
  else
    for var I := 0 to High(Parts) do
    begin
      if I > 0 then
        BreakLine(False);
      InsertText(Parts[I]);
    end;
  FIndentedLine := 0;
  for var C in Text do
    if (C < ' ') or IsSpecialKey(C) then
      FTyped := FTyped + #22 + C
    else
      FTyped := FTyped + C;
end;

procedure TInsertMode.InsertTab;
begin
  FTyped := FTyped + Tab;
  FIndentedLine := 0;
  var Options := FSession.Document.Options;
  var Cell := FSession.CellOf(FSession.Window.Cursor);
  var Step := Options.SoftTabWidth;
  if FSession.Options.Flag(TOption.Smarttab) and
      (Copy(FSession.Line, 1, FSession.Window.Cursor.Col).Trim([' ', #9]) = '') then
    Step := Options.IndentWidth;
  if (Step = 0) and not Options.Flag(TOption.Expandtab) then
  begin
    InsertText(Tab);
    Exit;
  end;
  if Step = 0 then
    Step := Options.TabWidth;
  var Wanted := (Cell div Step + 1) * Step;
  if Options.Flag(TOption.Expandtab) then
  begin
    InsertText(StringOfChar(' ', Wanted - Cell));
    Exit;
  end;
  // Blanks before the cursor become tabs as far as they reach
  var Line := FSession.Line;
  var Col := FSession.Window.Cursor.Col;
  while (Col > 0) and (Line[Col] = ' ') do
    Dec(Col);
  var From := FSession.CellOf(TPos.At(FSession.Window.Cursor.Line, Col));
  var TabWidth := Options.TabWidth;
  var Fill := '';
  while (From div TabWidth + 1) * TabWidth <= Wanted do
  begin
    Fill := Fill + Tab;
    From := (From div TabWidth + 1) * TabWidth;
  end;
  Fill := Fill + StringOfChar(' ', Wanted - From);
  var Cursor := FSession.Window.Cursor;
  FSession.Document.SetLine(Cursor.Line, Copy(Line, 1, Col) + Fill + Line.Substring(Cursor.Col));
  FSession.Window.Cursor.Col := Col + Length(Fill);
end;

// Backspace, Ctrl-W and Ctrl-U
procedure TInsertMode.DeleteBack(Key: Char);
begin
  var Document := FSession.Document;
  var Cursor := FSession.Window.Cursor;
  var Options := FSession.Options;
  FTyped := FTyped + Key;
  if FIsReplace then
  begin
    // The text that was there comes back
    if FReplaced = nil then
    begin
      // Nothing to bring back: only the cursor goes
      var Finder := TWordFinder.Create(Document, False);
      if (Cursor.Col = 0) and (Cursor.Line > 1) then
        FSession.Window.Cursor := TPos.At(Cursor.Line - 1, Document.LengthOf(Cursor.Line - 1))
      else if Cursor.Col > 0 then
      begin
        case Key of
          KeyBackspace: Cursor.Col := PrevCol(FSession.Line, Cursor.Col);
          #23:
            if Finder.PreviousStart(Cursor) then
              Cursor.Col := Cursor.Col * Ord(Cursor.Line = FSession.Window.Cursor.Line);
        else
          Cursor.Col := 0;
        end;
        FSession.Window.Cursor.Col := Cursor.Col;
      end;
      Exit;
    end;
    var Times := 1;
    if Key = #21 then
      Times := Length(FReplaced)
    else if Key = #23 then
    begin
      // A word and the blanks behind it
      var Text := FSession.Line;
      var At := Cursor.Col;
      Times := 0;
      while (At > 0) and (Times < Length(FReplaced)) and (Text[At] in [' ', #9]) do
      begin
        Dec(At);
        Inc(Times);
      end;
      var Kind := CharClass(CodePointAt(Text, PrevCol(Text, At)));
      while (At > 0) and (Times < Length(FReplaced)) and
          (CharClass(CodePointAt(Text, PrevCol(Text, At))) = Kind) do
      begin
        At := PrevCol(Text, At);
        Inc(Times);
      end;
    end;
    while (Times > 0) and (FReplaced <> nil) do
    begin
      var Old := FReplaced[High(FReplaced)];
      SetLength(FReplaced, High(FReplaced));
      Cursor := FSession.Window.Cursor;
      var Line := FSession.Line;
      if Old = #10 then
      begin
        var Above := Document.LineAt(Cursor.Line - 1);
        Document.ReplaceLines(Cursor.Line - 1, 2, [Above + Line]);
        FSession.Window.Cursor := TPos.At(Cursor.Line - 1, Length(Above));
      end
      else
      begin
        var Col := PrevCol(Line, Cursor.Col);
        Document.SetLine(Cursor.Line, Copy(Line, 1, Col) + Old + Line.Substring(Cursor.Col));
        FSession.Window.Cursor.Col := Col;
      end;
      Dec(Times);
    end;
    Exit;
  end;
  var Line := FSession.Line;
  if Cursor.Col = 0 then
  begin
    if (Cursor.Line = 1) or not Options.HasItem(TOption.Backspace, 'eol') then
      Exit;
    var Above := Document.LineAt(Cursor.Line - 1);
    Document.ReplaceLines(Cursor.Line - 1, 2, [Above + Line]);
    FSession.Window.Cursor := TPos.At(Cursor.Line - 1, Length(Above));
    FText := Copy(FText, 1, Length(FText) - 1);
    if FSession.Window.Cursor.IsBefore(FStart) then
      FStart := FSession.Window.Cursor;
    Exit;
  end;
  var Limit := 0;
  if FStart.Line = Cursor.Line then
    if FStart.Col < Cursor.Col then
      Limit := FStart.Col
    else if not Options.HasItem(TOption.Backspace, 'start') then
      Exit;
  var Col := Cursor.Col;
  case Key of
    KeyBackspace:
    begin
      var Step := Document.Options.SoftTabWidth;
      if (Step > 0) and (Line[Col] in [' ', #9]) then
      begin
        // Blanks go up to the last stop
        var Cell := FSession.CellOf(Cursor);
        var Wanted := (Cell - 1) div Step * Step;
        while (Col > 0) and (Line[Col] in [' ', #9]) and
            (FSession.CellOf(TPos.At(Cursor.Line, Col)) > Wanted) do
          Dec(Col);
        if FSession.CellOf(TPos.At(Cursor.Line, Col)) < Wanted then
        begin
          Line := Copy(Line, 1, Col) +
              StringOfChar(' ', Wanted - FSession.CellOf(TPos.At(Cursor.Line, Col))) +
              Line.Substring(Cursor.Col);
          Document.SetLine(Cursor.Line, Line);
          FSession.Window.Cursor.Col := FSession.ColAt(Cursor.Line, Wanted);
          Exit;
        end;
      end
      else
        Col := PrevCol(Line, Col);
    end;
    #23:
    begin
      while (Col > Limit) and (Line[Col] in [' ', #9]) do
        Dec(Col);
      if Col > Limit then
      begin
        var Kind := CharClass(CodePointAt(Line, PrevCol(Line, Col)));
        while (Col > Limit) and (CharClass(CodePointAt(Line, PrevCol(Line, Col))) = Kind) do
          Col := PrevCol(Line, Col);
      end;
    end;
  else
    begin
      Col := Limit;
    end;
  end;
  Document.SetLine(Cursor.Line, Copy(Line, 1, Col) + Line.Substring(Cursor.Col));
  FSession.Window.Cursor.Col := Col;
  FText := Copy(FText, 1, Max(0, Length(FText) - (Cursor.Col - Col)));
  if FSession.Window.Cursor.IsBefore(FStart) then
    FStart := FSession.Window.Cursor;
end;

// Ctrl-T and Ctrl-D
procedure TInsertMode.Shift(Left: Boolean);
begin
  var Cursor := FSession.Window.Cursor;
  var Text := FSession.Line;
  var Step := FSession.Document.Options.IndentWidth;
  var Indent := FSession.IndentOf(Cursor.Line);
  if Left then
  begin
    FTyped := FTyped + #4;
    Indent := Max(0, (Indent - 1) div Step * Step);
  end
  else
  begin
    FTyped := FTyped + #20;
    Indent := (Indent div Step + 1) * Step;
  end;
  var New := FSession.IndentText(Indent) + Text.TrimLeft([' ', #9]);
  if New = Text then
    Exit;
  FSession.Document.SetLine(Cursor.Line, New);
  FSession.Window.Cursor.Col := Max(0, Cursor.Col + Length(New) - Length(Text));
end;

procedure TInsertMode.InsertRegister;
begin
  FSession.PendingKeys := '^R';
  var Name := FSession.Input.Next(TMapMode.None);
  // Ctrl-R Ctrl-R and the others only change how the text goes in, which is always as it is here
  if Name in [#18, #15, #16] then
    Name := FSession.Input.Next(TMapMode.None);
  var Text := '';
  if Name = #23 then
  begin
    var Finder := TWordFinder.Create(FSession.Document, False);
    if Finder.KindAt(FSession.Window.Cursor) <> ClassBlank then
      Text := '';
  end
  else if TRegisters.IsValid(Name, False) then
  begin
    var Content := FSession.Registers.Read(Name);
    if not Content.IsEmpty then
      Text := Content.AsText;
  end;
  if Text <> '' then
    TypeText(Text);
end;

// Ctrl-V: the next key as it is, or a number
procedure TInsertMode.InsertLiteral;
begin
  FSession.PendingKeys := '^V';
  var Input := FSession.Input;
  var Key := Input.Next(TMapMode.None);
  if Key = RawBreak then
  begin
    FTyped := FTyped + #22 + RawBreak;
    BreakLine(False);
    Exit;
  end;
  var Base := 10;
  var MaxDigits := 3;
  var Digits := '';
  case Key of
    'x', 'X':
    begin
      Base := 16;
      MaxDigits := 2;
    end;
    'u':
    begin
      Base := 16;
      MaxDigits := 4;
    end;
    'U':
    begin
      Base := 16;
      MaxDigits := 8;
    end;
    'o', 'O':
    begin
      Base := 8;
      MaxDigits := 3;
    end;
    '0'..'9':
      Digits := Key;
  else
    begin
      var Text: string := Key;
      if IsSpecialKey(Key) then
        Text := ShowKeys(Key);
      InsertText(Text);
      FTyped := FTyped + #22 + Key;
      Exit;
    end;
  end;
  var Next := #0;
  while Length(Digits) < MaxDigits do
  begin
    Next := Input.Next(TMapMode.None);
    if Pos(Next.ToLower, Copy('0123456789abcdef', 1, Base)) = 0 then
      Break;
    Digits := Digits + Next;
    Next := #0;
  end;
  if (Next <> #0) and not Input.HasEnded then
    Input.Push(Next, True);
  var Code := 0;
  for var C in Digits do
    Code := Code * Base + Pos(C.ToLower, '0123456789abcdef') - 1;
  if Digits <> '' then
    TypeText(CodePointToString(Min(Code, $10FFFF)));
end;

// Ctrl-E and Ctrl-Y: the character below or above the cursor
procedure TInsertMode.CopyFrom(LineOffset: Integer);
begin
  var Cursor := FSession.Window.Cursor;
  var Line := Cursor.Line + LineOffset;
  if (Line < 1) or (Line > FSession.Document.LineCount) then
    Exit;
  var Text := FSession.Document.LineAt(Line);
  var Col := FSession.ColAt(Line, FSession.CellOf(Cursor));
  if Col < Length(Text) then
    TypeText(Copy(Text, Col + 1, CharLength(Text, Col)));
end;

procedure TInsertMode.Move(Key: Char);
begin
  DropEmptyIndent;
  var Cursor := FSession.Window.Cursor;
  var Document := FSession.Document;
  case Key of
    KeyLeft:
      if Cursor.Col > 0 then
        FSession.MoveTo(TPos.At(Cursor.Line, PrevCol(FSession.Line, Cursor.Col)));
    KeyRight:
      FSession.MoveTo(TPos.At(Cursor.Line, NextCol(FSession.Line, Cursor.Col)));
    KeyUp, KeyDown, KeyPageUp, KeyPageDown:
    begin
      var Amount := 1;
      if Key in [KeyPageUp, KeyPageDown] then
        Amount := Max(1, FSession.Window.Height - 2);
      if Key in [KeyUp, KeyPageUp] then
        Amount := -Amount;
      if not FHasMoved then
        FSession.RememberWant;
      FSession.MoveKeepingWant(EnsureRange(Cursor.Line + Amount, 1, Document.LineCount));
    end;
    KeyHome:
      FSession.MoveTo(TPos.At(Cursor.Line, 0));
    KeyEnd:
    begin
      FSession.MoveTo(TPos.At(Cursor.Line, MaxInt));
      FSession.Window.Want := MaxInt;
    end;
    KeyControlLeft, KeyShiftLeft, KeyControlRight, KeyShiftRight:
    begin
      var Finder := TWordFinder.Create(Document, False);
      if Key in [KeyControlLeft, KeyShiftLeft] then
        Finder.PreviousStart(Cursor)
      else
        Finder.NextStart(Cursor, False);
      FSession.MoveTo(Cursor);
    end;
  end;
end;

function TInsertMode.CollectWords(const Base: string; Forward: Boolean): TArray<string>;
begin
  var Found := TDictionary<string, Boolean>.Create;
  try
    var Cursor := FSession.Window.Cursor;
    var Add: TAddWords := procedure(
      const Document: TLineSource;
      Line: Integer;
      FromCol, ToCol: Integer
    )
    begin
      var Text := Document.LineAt(Line);
      if (Base <> '') and (Text.IndexOf(Base) < 0) then
        Exit;
      var Words: TArray<string> := nil;
      var Col := 0;
      while Col < Length(Text) do
      begin
        var Stop := Col;
        while (Stop < Length(Text)) and IsWordChar(CodePointAt(Text, Stop)) do
          Stop := NextCol(Text, Stop);
        if Stop > Col then
        begin
          if (Col >= FromCol) and (Col < ToCol) and (Stop - Col > Length(Base)) and
              (Copy(Text, Col + 1, Length(Base)) = Base) then
            Words := Words + [Copy(Text, Col + 1, Stop - Col)];
          Col := Stop;
        end
        else
          Col := NextCol(Text, Col);
      end;
      if Forward then
        for var I := 0 to High(Words) do
          Found.TryAdd(Words[I], True)
      else
        for var I := High(Words) downto 0 do
          Found.TryAdd(Words[I], True);
    end;
    var Document := FSession.Document;
    var Count := Document.LineCount;
    var Start := Cursor.Col - Length(Base);
    // Around the buffer once, away from the cursor
    if Forward then
      Add(Document, Cursor.Line, Cursor.Col, MaxInt)
    else
      Add(Document, Cursor.Line, 0, Start);
    for var I := 1 to Count - 1 do
      if Forward then
        Add(Document, (Cursor.Line - 1 + I) mod Count + 1, 0, MaxInt)
      else
        Add(Document, (Cursor.Line - 1 - I + Count) mod Count + 1, 0, MaxInt);
    if Forward then
      Add(Document, Cursor.Line, 0, Start)
    else
      Add(Document, Cursor.Line, Cursor.Col, MaxInt);
    for var Other in FSession.Documents do
      if (Other <> Document) and Other.IsLoaded then
        for var Line := 1 to Other.LineCount do
          Add(Other, Line, 0, MaxInt);
    Result := Found.Keys.ToArray;
  finally
    Found.Free;
  end;
end;

procedure TInsertMode.Complete(Forward: Boolean);
begin
  var Cursor := FSession.Window.Cursor;
  if not FSession.Completion.IsActive then
  begin
    var Line := FSession.Line;
    var Col := Cursor.Col;
    while (Col > 0) and IsWordChar(CodePointAt(Line, PrevCol(Line, Col))) do
      Col := PrevCol(Line, Col);
    var Base := Copy(Line, Col + 1, Cursor.Col - Col);
    var Words := CollectWords(Base, Forward);
    if Words = nil then
    begin
      FSession.Complain('E486: Pattern not found');
      Exit;
    end;
    // The list is in the order of Ctrl-N, with the typed text at its end
    if not Forward then
    begin
      var Turned: TArray<string> := nil;
      for var I := High(Words) downto 0 do
        Turned := Turned + [Words[I]];
      Words := Turned;
    end;
    FSession.Completion := Default(TCompletion);
    FSession.Completion.IsActive := True;
    FSession.Completion.Words := Words + [Base];
    FSession.Completion.Col := Col;
    FSession.Completion.Index := High(FSession.Completion.Words);
  end;
  var Count := Length(FSession.Completion.Words);
  if Forward then
    FSession.Completion.Index := (FSession.Completion.Index + 1) mod Count
  else
    FSession.Completion.Index := (FSession.Completion.Index + Count - 1) mod Count;
  var New := FSession.Completion.Words[FSession.Completion.Index];
  var Line := FSession.Line;
  var Col := FSession.Completion.Col;
  // For `.`: the old word goes and the new one comes
  var Old := Copy(Line, Col + 1, Cursor.Col - Col);
  var Same := 0;
  while (Same < Length(Old)) and (Same < Length(New)) and (Old[Same + 1] = New[Same + 1]) do
    Inc(Same);
  FTyped := FTyped + StringOfChar(KeyBackspace, Length(Old) - Same) + New.Substring(Same);
  FText := Copy(FText, 1, Max(0, Length(FText) - (Length(Old) - Same))) + New.Substring(Same);
  FSession.Document.SetLine(Cursor.Line, Copy(Line, 1, Col) + New + Line.Substring(Cursor.Col));
  FSession.Window.Cursor.Col := Col + Length(New);
end;

procedure TInsertMode.UseMouse;
begin
  var Window := FSession.Window;
  var Before := Window.Cursor;
  var Document := FSession.Document;
  FSession.OnMouse();
  FSession.FixCursor;
  if (FSession.Window = Window) and Before.IsSame(Window.Cursor) then
    Exit;
  // The click may have gone to another window, but what was typed belongs to this one
  var Line := Document.LineAt(Before.Line);
  if (FIndentedLine = Before.Line) and (Line <> '') and (Line.Trim([' ', #9]) = '') then
    Document.SetLine(Before.Line, '');
  FIndentedLine := 0;
  Document.CloseStep;
  FSession.FixCursor;
  RestartAt;
end;

// Ctrl-O
procedure TInsertMode.OneCommand;
begin
  DropEmptyIndent;
  var Old := FSession.Mode;
  var WasAtEnd := (FSession.Window.Cursor.Col >= Length(FSession.Line)) and (FSession.Line <> '');
  FSession.Mode := TMode.Normal;
  if WasAtEnd then
    FSession.FixCursor;
  var Before := FSession.Window.Cursor;
  FSession.RememberWant;
  FSession.IsOneCommand := True;
  try
    FSession.OnOneCommand();
  finally
    FSession.IsOneCommand := False;
    FSession.Mode := Old;
  end;
  if WasAtEnd and FSession.Window.Cursor.IsSame(Before) then
    FSession.Window.Cursor.Col := Length(FSession.Line);
  RestartAt;
end;

function TInsertMode.HandleKey(Key: Char): Boolean;
begin
  Result := False;
  if FSession.Completion.IsActive and not (Key in [#14, #16]) then
  begin
    FSession.Completion.IsActive := False;
    if Key = #25 then
      Exit;
    if Key = #5 then
    begin
      FSession.Completion.IsActive := True;
      FSession.Completion.Index := High(FSession.Completion.Words) - 1;
      Complete(True);
      FSession.Completion.IsActive := False;
      Exit;
    end;
  end;
  case Key of
    Escape, #3:
      Result := True;
    KeyBackspace, #8, #127:
      DeleteBack(KeyBackspace);
    #23, #21:
      DeleteBack(Key);
    #20, #4:
      Shift(Key = #4);
    #18:
      InsertRegister;
    #22, #17:
      InsertLiteral;
    #15:
      OneCommand;
    #1:
      TypeText(FSession.Registers.LastInserted);
    #0:
    begin
      TypeText(FSession.Registers.LastInserted);
      Result := True;
    end;
    #5:
      CopyFrom(1);
    #25:
      CopyFrom(-1);
    #14:
      Complete(True);
    #16:
      Complete(False);
    Enter, #10:
    begin
      FTyped := FTyped + Enter;
      BreakLine(True);
    end;
    Tab:
      InsertTab;
    KeyDelete:
    begin
      var Cursor := FSession.Window.Cursor;
      var Line := FSession.Line;
      FTyped := FTyped + Key;
      if Cursor.Col < Length(Line) then
        FSession.Document.SetLine(
          Cursor.Line,
          Copy(Line, 1, Cursor.Col) + Line.Substring(NextCol(Line, Cursor.Col))
        )
      else if Cursor.Line < FSession.Document.LineCount then
        FSession.Document.ReplaceLines(
          Cursor.Line,
          2,
          [Line + FSession.Document.LineAt(Cursor.Line + 1)]
        );
    end;
    KeyInsert:
    begin
      FIsReplace := not FIsReplace;
      FSession.Mode := TMode.Insert;
      if FIsReplace then
        FSession.Mode := TMode.Replace;
      FReplaced := nil;
    end;
    KeyPaste:
      if FSession.Input.Pasted.Count > 0 then
        TypeText(FSession.Input.Pasted.Dequeue);
    KeyLeft, KeyRight, KeyUp, KeyDown, KeyPageUp, KeyPageDown, KeyHome, KeyEnd, KeyControlLeft, KeyControlRight, KeyShiftLeft, KeyShiftRight:
    begin
      var Before := FSession.Window.Cursor;
      Move(Key);
      if not Before.IsSame(FSession.Window.Cursor) then
        RestartAt;
    end;
    #7:
      // `Ctrl-G u` begins a new step for undo
      if FSession.Input.Next(TMapMode.None) = 'u' then
        FSession.Document.CloseStep;
    KeyMouse:
      UseMouse;
    KeyF1..KeyF12, #24, #29: ;
  else
    TypeChar(Key);
  end;
end;

procedure TInsertMode.Run(const Start: TInsertStart);
begin
  var Session := FSession;
  FTyped := '';
  FText := '';
  FHasMoved := False;
  FReplaced := nil;
  FIsReplace := Start.IsReplace;
  FChangedLine := 0;
  FStart := Session.Window.Cursor;
  Session.Mode := TMode.Insert;
  if FIsReplace then
    Session.Mode := TMode.Replace;
  var First := FStart;
  try
    repeat
      Session.PendingKeys := '';
    until HandleKey(Session.Input.Next(TMapMode.Insert));
    // The same text again as often as the count says
    if not FHasMoved then
    begin
      var Typed := FTyped;
      var Text := FText;
      for var I := 2 to Start.Count do
      begin
        if Start.Opens <> 0 then
        begin
          DropEmptyIndent;
          OpenLine(True);
        end;
        Session.Input.Stuff(Typed);
        while Session.Input.HasStuffed do
          HandleKey(Session.Input.Next(TMapMode.None));
      end;
      FTyped := Typed;
      FText := Text;
    end
    else
      First := FStart;
    DropEmptyIndent;
    if FText <> '' then
      Session.Registers.LastInserted := FText;
    var Cursor := Session.Window.Cursor;
    Session.Document.LastInsert := Cursor;
    if Start.Opens <> 0 then
      First.Col := 0;
    First.Col := Min(First.Col, Session.Document.LengthOf(First.Line));
    Session.Document.SetChanged(First, TPos.At(Cursor.Line, Max(0, Cursor.Col)));
    if (FTyped <> '') or (Start.Opens <> 0) then
    begin
      if FChangedLine = 0 then
        FChangedLine := Cursor.Line;
      Session.Document.AddChangeMark(TPos.At(FChangedLine, PrevCol(Session.Line, Cursor.Col)));
    end;
  finally
    Session.Completion := Default(TCompletion);
    Session.Mode := TMode.Normal;
  end;
  // Back onto the last character that was typed
  if Session.Window.Cursor.Col > 0 then
    Session.Window.Cursor.Col := PrevCol(Session.Line, Session.Window.Cursor.Col);
  Session.RememberWant;
end;

end.
