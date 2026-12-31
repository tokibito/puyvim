unit Puyvim.Core.Engine.Operators;

// What the commands do to a text, apart from how they are typed.

interface

uses
  Puyvim.Core.Engine.Areas,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Positions,
  Puyvim.Core.Text.Registers;

type
  TPutOptions = record
    Before: Boolean;
    Count: Integer;
    // `gp` and `gP`
    CursorBehind: Boolean;
    // `]p`: with the indent of the line of the cursor
    FitIndent: Boolean;
  end;

procedure YankArea(const Session: TSession; const Area: TArea; Register_: Char);
// Large: see TRegisters.Delete
procedure DeleteArea(const Session: TSession; const Area: TArea; Register_: Char; Large: Boolean);
procedure PutText(const Session: TSession; const Text: TRegisterText; const Options: TPutOptions);
// Amount steps to the right, or to the left when it is negative
procedure ShiftLines(const Session: TSession; First, Last, Amount: Integer);
procedure ShiftBlock(const Session: TSession; const Area: TArea; Amount: Integer);
procedure IndentLines(const Session: TSession; First, Last: Integer);
// Kind is `u`, `U` or `~`
procedure ChangeCase(const Session: TSession; const Area: TArea; Kind: Char);
// Count lines become one. WithBlanks: `J` and not `gJ`
procedure JoinLines(const Session: TSession; First, Count: Integer; WithBlanks: Boolean);
// `gq`. The result is the last line of the new text
function FormatLines(const Session: TSession; First, Last: Integer): Integer;
// Ctrl-A and Ctrl-X. False when there is no number
function AddToNumber(
  const Session: TSession;
  Line, FromCol, StopCol: Integer;
  Amount: Int64;
  InArea: Boolean;
  out Col: Integer
): Boolean;
// `r`: every character of the area
procedure ReplaceChars(const Session: TSession; const Area: TArea; const New: string);
procedure FilterLines(const Session: TSession; First, Last: Integer; const Command: string);
// How often and how many lines, when it is worth to be told
procedure ReportLines(const Session: TSession; Count: Integer; const Text: string);
function ShellOf(const Session: TSession): string;

implementation

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Indents,
  Puyvim.Core.Text.Files,
  System.Character,
  System.Math,
  System.SysUtils;

procedure ReportLines(const Session: TSession; Count: Integer; const Text: string);
begin
  if not Session.IsQuiet and (Count > Session.Options.Number(TOption.Report)) then
    Session.Say(Format(Text, [Count]));
end;

function ShellOf(const Session: TSession): string;
begin
  Result := Session.Options.Text(TOption.Shell);
end;

// IsYank: '] is behind the last character of whole lines
procedure MarkArea(const Session: TSession; const Area: TArea; IsYank: Boolean = False);
begin
  var Document := Session.Document;
  var Last := Area.Stop;
  var First := Area.First;
  case Area.Kind of
    TRegisterKind.Chars:
      if not Area.HasBreak or IsYank then
        Last.Col := Max(0, PrevCol(Document.LineAt(Last.Line), Last.Col));
    TRegisterKind.Lines:
    begin
      First.Col := 0;
      Last.Col := LastCol(Document.LineAt(Last.Line));
      if IsYank then
        Last.Col := MaxInt;
    end;
  end;
  Document.SetChanged(First, Last);
end;

procedure YankArea(const Session: TSession; const Area: TArea; Register_: Char);
begin
  Session.Registers.Yank(Register_, TextOf(Session, Area));
  MarkArea(Session, Area, True);
  if Area.Kind = TRegisterKind.Block then
    ReportLines(Session, Area.LineCount, 'block of %d lines yanked')
  else if Area.Kind = TRegisterKind.Lines then
    ReportLines(Session, Area.LineCount, '%d lines yanked');
end;

procedure DeleteArea(const Session: TSession; const Area: TArea; Register_: Char; Large: Boolean);
begin
  Session.Registers.Delete(Register_, TextOf(Session, Area), Large);
  var Count := Session.Document.LineCount;
  RemoveArea(Session, Area);
  var Cursor := Session.Window.Cursor;
  if Area.Kind <> TRegisterKind.Block then
    // Lines that were the last ones leave the marks behind the end
    Cursor := Area.First;
  Session.Document.SetChanged(Cursor, Cursor);
  if Area.Kind = TRegisterKind.Block then
    Session.Document.ChangeEnd := TPos.At(Area.Stop.Line, Cursor.Col);
  if (Area.Kind = TRegisterKind.Chars) and (Area.LineCount > 1) then
    Cursor := TPos.At(Cursor.Line + 1, 0);
  Session.Document.AddChangeMark(Cursor);
  if Count - Session.Document.LineCount > 0 then
    ReportLines(Session, Count - Session.Document.LineCount, '%d fewer lines');
end;

procedure PutBlock(const Session: TSession; const Text: TRegisterText; const Options: TPutOptions);
begin
  var Document := Session.Document;
  var Cursor := Session.Window.Cursor;
  var TabWidth := Document.Options.TabWidth;
  var Line := Document.LineAt(Cursor.Line);
  var Cell := Session.CellOf(Cursor);
  if not Options.Before and (Line <> '') then
    Inc(Cell, Session.Widths.CharWidth(Line, Cursor.Col, Cell, TabWidth));
  var Count := Length(Text.Lines);
  var Missing := Cursor.Line + Count - 1 - Document.LineCount;
  if Missing > 0 then
  begin
    var Empty: TArray<string> := nil;
    SetLength(Empty, Missing);
    for var I := 0 to High(Empty) do
      Empty[I] := '';
    Document.InsertLines(Document.LineCount, Empty);
  end;
  var LastCol_ := 0;
  var FirstCol := 0;
  for var I := 0 to Count - 1 do
  begin
    var Area := Default(TArea);
    Area.Kind := TRegisterKind.Block;
    Area.FirstCell := Cell;
    Area.LastCell := Cell;
    var Old := Document.LineAt(Cursor.Line + I);
    var Piece := BlockPiece(Session, Cursor.Line + I, Area);
    var Head := Piece.Before;
    var Rest := Piece.Middle + Piece.After;
    if Piece.IsShort then
      Rest := '';
    if Piece.IsShort then
      Head := Head + StringOfChar(' ', Cell - Session.Widths.CellOf(Old, Length(Old), TabWidth))
    else if Length(Head) + Length(Rest) = Length(Old) then
      Rest := Old.Substring(Length(Head));
    var Padded := Text.Lines[I] +
        StringOfChar(' ', Max(0, Text.Width - Session.Widths.TextWidth(Text.Lines[I])));
    var Insert := '';
    for var N := 1 to Options.Count do
      if (N = Options.Count) and (Rest = '') then
        Insert := Insert + Text.Lines[I]
      else
        Insert := Insert + Padded;
    Document.SetLine(Cursor.Line + I, Head + Insert + Rest);
    if I = 0 then
      FirstCol := Length(Head);
    LastCol_ := Length(Head) + Length(Insert);
  end;
  var Last := TPos.At(Cursor.Line + Count - 1, LastCol_);
  Document.SetChanged(TPos.At(Cursor.Line, FirstCol), TPos.At(Last.Line, Max(0, LastCol_ - 1)));
  if Options.CursorBehind then
    Session.Window.Cursor := Last
  else
    Session.Window.Cursor := TPos.At(Cursor.Line, FirstCol);
end;

procedure PutText(const Session: TSession; const Text: TRegisterText; const Options: TPutOptions);
begin
  var Document := Session.Document;
  var Cursor := Session.Window.Cursor;
  if Text.IsEmpty then
    Exit;
  if Text.Kind = TRegisterKind.Block then
  begin
    PutBlock(Session, Text, Options);
    Document.AddChangeMark(Document.ChangeStart);
    Exit;
  end;
  if Text.Kind = TRegisterKind.Lines then
  begin
    var Lines := Copy(Text.Lines);
    if Options.FitIndent then
    begin
      var Shift := Session.IndentOf(Cursor.Line);
      var TabWidth := Document.Options.TabWidth;
      var OldFirst := 0;
      for var I := 0 to High(Lines) do
      begin
        var Trimmed := Lines[I].TrimLeft([' ', #9]);
        var Indent := Session.Widths.CellOf(Lines[I], Length(Lines[I]) - Length(Trimmed), TabWidth);
        if I = 0 then
          OldFirst := Indent;
        if Trimmed <> '' then
          Lines[I] := Session.IndentText(Max(0, Indent - OldFirst + Shift)) + Trimmed;
      end;
    end;
    var All: TArray<string> := nil;
    for var N := 1 to Options.Count do
      All := All + Lines;
    var After := Cursor.Line - Ord(Options.Before);
    Document.InsertLines(After, All);
    var Last := After + Length(All);
    Document.SetChanged(TPos.At(After + 1, 0), TPos.At(Last, LastCol(Document.LineAt(Last))));
    if Options.CursorBehind then
      Session.Window.Cursor := TPos.At(Min(Last + 1, Document.LineCount), 0)
    else
      Session.Window.Cursor := TPos.At(After + 1, Session.FirstNonBlank(After + 1));
    if Options.CursorBehind and (Last = Document.LineCount) then
      Session.Window.Cursor := TPos.At(Last, 0);
    Document.AddChangeMark(TPos.At(After + 1, 0));
    ReportLines(Session, Length(All), '%d more lines');
    Exit;
  end;
  // Characters, maybe with line breaks
  var Line := Document.LineAt(Cursor.Line);
  var Col := Cursor.Col;
  if not Options.Before then
    Col := NextCol(Line, Col);
  var Joined := string.Join(#10, Text.Lines);
  var Whole := '';
  for var N := 1 to Options.Count do
    Whole := Whole + Joined;
  var Parts := SplitLines(Whole);
  var Tail := Line.Substring(Col);
  Parts[0] := Copy(Line, 1, Col) + Parts[0];
  var Behind := TPos.At(Cursor.Line + High(Parts), Length(Parts[High(Parts)]));
  Parts[High(Parts)] := Parts[High(Parts)] + Tail;
  Document.ReplaceLines(Cursor.Line, 1, Parts);
  var Last := TPos.At(Behind.Line, PrevCol(Document.LineAt(Behind.Line), Behind.Col));
  Document.SetChanged(TPos.At(Cursor.Line, Col), Last);
  Document.AddChangeMark(TPos.At(Cursor.Line, Col));
  if Options.CursorBehind then
    Session.Window.Cursor := Behind
  else if Length(Parts) > 1 then
    Session.Window.Cursor := TPos.At(Cursor.Line, Col)
  else
    Session.Window.Cursor := Last;
  ReportLines(Session, High(Parts), '%d more lines');
end;

procedure ShiftLines(const Session: TSession; First, Last, Amount: Integer);
begin
  var Document := Session.Document;
  var Step := Document.Options.IndentWidth;
  for var Line := First to Last do
  begin
    var Text := Document.LineAt(Line);
    if Text = '' then
      Continue;
    var Indent := Session.IndentOf(Line);
    if Session.Options.Flag(TOption.Shiftround) then
    begin
      if Amount > 0 then
        Indent := (Indent div Step + Amount) * Step
      else
        Indent := ((Indent + Step - 1) div Step + Amount) * Step;
    end
    else
      Inc(Indent, Amount * Step);
    var New := Session.IndentText(Max(0, Indent)) + Text.TrimLeft([' ', #9]);
    if New <> Text then
      Document.SetLine(Line, New);
  end;
  Document.SetChanged(TPos.At(First, 0), TPos.At(Last, Max(0, Document.LengthOf(Last) - 1)));
  if Last - First + 1 > Session.Options.Number(TOption.Report) then
    Session.Say(
      Format(
        '%d lines %sed %d time%s',
        [
          Last - First + 1,
          IfThen(Amount > 0, '>', '<'),
          Abs(Amount),
          IfThen(Abs(Amount) = 1, '', 's')
        ]
      )
    );
end;

procedure ShiftBlock(const Session: TSession; const Area: TArea; Amount: Integer);
begin
  var Document := Session.Document;
  var Cells := Abs(Amount) * Document.Options.IndentWidth;
  for var Line := Area.First.Line to Area.Stop.Line do
  begin
    var Text := Document.LineAt(Line);
    if (Text = '') or (Session.CellOf(TPos.At(Line, MaxInt)) < Area.FirstCell) then
      Continue;
    var Col := Session.ColAt(Line, Area.FirstCell);
    // The blanks before the block are written anew, too
    if Amount > 0 then
      while (Col > 0) and (Text[Col] in [' ', #9]) do
        Dec(Col);
    var Stop := Col;
    while (Stop < Length(Text)) and (Text[Stop + 1] in [' ', #9]) do
      Inc(Stop);
    var TabWidth := Document.Options.TabWidth;
    var Start := Session.Widths.CellOf(Text, Col, TabWidth);
    var Blanks := Session.Widths.CellOf(Text, Stop, TabWidth) - Start;
    if Amount > 0 then
      Inc(Blanks, Cells)
    else
      Blanks := Max(0, Blanks - Cells);
    var Fill := StringOfChar(' ', Blanks);
    if not Document.Options.Flag(TOption.Expandtab) then
    begin
      Fill := '';
      var Cell := Start;
      while (Cell div TabWidth + 1) * TabWidth <= Start + Blanks do
      begin
        Fill := Fill + #9;
        Cell := (Cell div TabWidth + 1) * TabWidth;
      end;
      Fill := Fill + StringOfChar(' ', Start + Blanks - Cell);
    end;
    Document.SetLine(Line, Copy(Text, 1, Col) + Fill + Text.Substring(Stop));
  end;
end;

procedure IndentLines(const Session: TSession; First, Last: Integer);
begin
  var Document := Session.Document;
  for var Line := First to Last do
  begin
    var Text := Document.LineAt(Line);
    var Trimmed := Text.TrimLeft([' ', #9]);
    var New := '';
    if Trimmed <> '' then
      New := Session.IndentText(WantedIndent(Session, Line)) + Trimmed;
    if New <> Text then
      Document.SetLine(Line, New);
  end;
  Document.SetChanged(TPos.At(First, 0), TPos.At(Last, 0));
end;

procedure ChangeCase(const Session: TSession; const Area: TArea; Kind: Char);
begin
  var Version := Session.Document.Version;
  ChangeArea(
    Session,
    Area,
    function(const Text: string): string
    begin
      case Kind of
        'u': Result := Text.ToLower;
        'U': Result := Text.ToUpper;
      else
        begin
          Result := '';
          for var C in Text do
            if C.IsUpper then
              Result := Result + C.ToLower
            else
              Result := Result + C.ToUpper;
        end;
      end;
    end
  );
  MarkArea(Session, Area);
  if Session.Document.Version <> Version then
    Session.Document.AddChangeMark(Area.First);
end;

procedure JoinLines(const Session: TSession; First, Count: Integer; WithBlanks: Boolean);
begin
  var Document := Session.Document;
  var Text := Document.LineAt(First);
  var FirstLength := Length(Text);
  var Col := FirstLength;
  for var Line := First + 1 to First + Count - 1 do
  begin
    var Next := Document.LineAt(Line);
    Col := Length(Text);
    var Above := Document.LineAt(Line - 1).TrimRight([' ', #9]);
    if WithBlanks then
    begin
      Next := Next.TrimLeft([' ', #9]);
      if (Next <> '') and (Next[1] <> ')') and (Text <> '') then
      begin
        var Last := Text[Length(Text)];
        // Between wide characters nothing goes, as with the flags of 'formatoptions' that Vim has for them
        if Last <> #9 then
        begin
          if Last = ' ' then
          begin
            if Session.Options.Flag(TOption.Joinspaces) and (Above <> '') and (Length(Text) > 1) and
                (Text[Length(Text) - 1] in ['.', '!', '?']) then
              Text := Text + ' ';
          end
          else if Session.Options.Flag(TOption.Joinspaces) and (Above <> '') and
              (Last in ['.', '!', '?']) then
            Text := Text + '  '
          else
            Text := Text + ' ';
        end;
      end;
      Text := Text + Next;
    end
    else
      Text := Text + Next;
  end;
  Document.ReplaceLines(First, Count, [Text]);
  Document.SetChanged(TPos.At(First, FirstLength), TPos.At(First, Length(Text)));
  Session.Window.Cursor := TPos.At(First, Col);
  Document.AddChangeMark(TPos.At(First + 1, 0));
end;

// The start of a comment that every line has, such as `// `
function LeaderOf(const Text: string): string;
begin
  var Trimmed := Text.TrimLeft([' ', #9]);
  Result := '';
  for var Mark in ['///', '//', '#', '--', '*', '>', '%'] do
    if Trimmed.StartsWith(Mark) then
    begin
      Result := Mark;
      if (Mark = '*') and not Trimmed.StartsWith('* ') then
        Result := '';
      if (Mark = '#') and not Trimmed.StartsWith('# ') and (Trimmed <> '#') then
        Result := '';
      if (Mark = '--') and not Trimmed.StartsWith('-- ') then
        Result := '';
      Exit;
    end;
end;

function SplitBlanks(const Text: string): TArray<string>;
begin
  Result := nil;
  for var Word_ in Text.Replace(#9, ' ').Split([' ']) do
    if Word_ <> '' then
      Result := Result + [Word_];
end;

function FormatLines(const Session: TSession; First, Last: Integer): Integer;
begin
  var Document := Session.Document;
  var Width := Document.Options.Number(TOption.Textwidth);
  if Width = 0 then
    Width := Min(79, Session.Window.Width - 1);
  var New: TArray<string> := nil;
  var Line := First;
  while Line <= Last do
  begin
    var Text := Document.LineAt(Line);
    var Leader := LeaderOf(Text);
    var Body := Text.TrimLeft([' ', #9]).Substring(Length(Leader)).Trim([' ', #9]);
    if Body = '' then
    begin
      New := New + [Text.TrimRight([' ', #9])];
      Inc(Line);
      Continue;
    end;
    var Indent := Session.IndentText(Session.IndentOf(Line));
    var Head := Indent;
    if Leader <> '' then
      Head := Head + Leader + ' ';
    var FirstHead := Head;
    // The second line gives the indent of the rest
    var Words: TArray<string> := SplitBlanks(Body);
    Inc(Line);
    if not Document.Options.Flag(TOption.Autoindent) and (Leader = '') then
      Head := '';
    while Line <= Last do
    begin
      Text := Document.LineAt(Line);
      Body := Text.TrimLeft([' ', #9]);
      if (LeaderOf(Text) <> Leader) or (Body.Substring(Length(Leader)).Trim([' ', #9]) = '') then
        Break;
      Words := Words +
          SplitBlanks(Body.Substring(Length(Leader)));
      Inc(Line);
    end;
    var Current := FirstHead;
    var IsStart := True;
    for var Word_ in Words do
    begin
      if not IsStart and
          (Session.Widths.TextWidth(Current) + 1 + Session.Widths.TextWidth(Word_) > Width) then
      begin
        New := New + [Current];
        Current := Head;
        IsStart := True;
      end;
      if not IsStart then
      begin
        Current := Current + ' ';
        if Session.Options.Flag(TOption.Joinspaces) and (Length(Current) > 1) and
            (Current[Length(Current) - 1] in ['.', '!', '?']) then
          Current := Current + ' ';
      end;
      Current := Current + Word_;
      IsStart := False;
    end;
    New := New + [Current];
  end;
  Document.ReplaceLines(First, Last - First + 1, New);
  Result := First + Length(New) - 1;
  Document.SetChanged(TPos.At(First, 0), TPos.At(Result, 0));
end;

function IsDigitOf(C: Char; Base: Integer): Boolean;
begin
  case Base of
    2: Result := C in ['0', '1'];
    16: Result := C in ['0'..'9', 'a'..'f', 'A'..'F'];
  else
    Result := C in ['0'..'9'];
  end;
end;

function AddToNumber(
  const Session: TSession;
  Line, FromCol, StopCol: Integer;
  Amount: Int64;
  InArea: Boolean;
  out Col: Integer
): Boolean;
begin
  var Document := Session.Document;
  var Text := Document.LineAt(Line);
  Col := FromCol;
  Result := False;
  if StopCol < 0 then
    StopCol := Length(Text);
  var HasHex := Document.Options.HasItem(TOption.Nrformats, 'hex');
  var HasBin := Document.Options.HasItem(TOption.Nrformats, 'bin');
  // The first number that ends at the cursor or behind it
  var First := 0;
  var I := 0;
  if InArea then
    I := FromCol;
  var Base := 10;
  var Stop := 0;
  while I < StopCol do
  begin
    if not (Text[I + 1] in ['0'..'9']) then
    begin
      Inc(I);
      Continue;
    end;
    First := I;
    Base := 10;
    var Digits := I;
    if (Text[I + 1] = '0') and (I + 2 < Length(Text)) then
    begin
      if HasHex and (Text[I + 2] in ['x', 'X']) and IsDigitOf(Text[I + 3], 16) then
        Base := 16
      else if HasBin and (Text[I + 2] in ['b', 'B']) and IsDigitOf(Text[I + 3], 2) then
        Base := 2;
      if Base <> 10 then
        Inc(Digits, 2);
    end;
    Stop := Digits;
    while (Stop < StopCol) and IsDigitOf(Text[Stop + 1], Base) do
      Inc(Stop);
    if Stop > FromCol then
      Break;
    I := Stop;
  end;
  if I >= StopCol then
    Exit;
  var New := '';
  if Base = 10 then
  begin
    var IsNegative := (First > 0) and (Text[First] = '-') and (not InArea or (First > FromCol));
    // A minus behind a word is a hyphen
    if IsNegative and InArea and (First - 1 < FromCol) then
      IsNegative := False;
    var Digits := Copy(Text, First + 1, Stop - First);
    var Value: Int64 := 0;
    if not TryStrToInt64(Digits, Value) then
      Exit;
    if IsNegative then
    begin
      Value := -Value;
      Dec(First);
    end;
    Value := Value + Amount;
    New := IntToStr(Abs(Value));
    // Leading zeros stay
    if Digits.StartsWith('0') and (Length(Digits) > 1) then
      New := New.PadLeft(Length(Digits), '0');
    if Value < 0 then
      New := '-' + New;
  end
  else
  begin
    var Digits := Copy(Text, First + 3, Stop - First - 2);
    var Value: UInt64 := 0;
    for var C in Digits do
      Value := Value * UInt64(Base) + UInt64(Pos(C.ToLower, '0123456789abcdef') - 1);
    if Amount >= 0 then
      Value := Value + UInt64(Amount)
    else
      Value := Value - UInt64(-Amount);
    while Value > 0 do
    begin
      New := '0123456789abcdef'[Integer(Value mod UInt64(Base)) + 1] + New;
      Value := Value div UInt64(Base);
    end;
    New := New.PadLeft(Length(Digits), '0');
    if (Digits.ToUpper = Digits) and (Digits.ToLower <> Digits) then
      New := New.ToUpper;
    New := Copy(Text, First + 1, 2) + New;
  end;
  Document.SetLine(Line, Copy(Text, 1, First) + New + Text.Substring(Stop));
  Col := First + Length(New) - 1;
  Document.SetChanged(TPos.At(Line, First), TPos.At(Line, Col));
  Document.AddChangeMark(TPos.At(Line, Col));
  Result := True;
end;

procedure ReplaceChars(const Session: TSession; const Area: TArea; const New: string);
begin
  var Document := Session.Document;
  if Area.Kind = TRegisterKind.Block then
  begin
    for var Line := Area.First.Line to Area.Stop.Line do
    begin
      var Piece := BlockPiece(Session, Line, Area);
      if Piece.IsShort then
        Continue;
      var Middle := '';
      for var I := 1 to Session.Widths.TextWidth(Piece.Middle) div
          Max(1, Session.Widths.TextWidth(New)) do
        Middle := Middle + New;
      // A wide character does not fit into what is left
      Middle := Middle +
          StringOfChar(
            ' ',
            Max(0, Session.Widths.TextWidth(Piece.Middle) - Session.Widths.TextWidth(Middle))
          );
      Document.SetLine(Line, Piece.Before + Middle + Piece.After);
    end;
  end
  else
    ChangeArea(
      Session,
      Area,
      function(const Text: string): string
      begin
        Result := '';
        var Col := 0;
        while Col < Length(Text) do
        begin
          Result := Result + New;
          Col := NextCol(Text, Col);
        end;
      end
    );
  MarkArea(Session, Area);
  Document.AddChangeMark(Area.First);
end;

procedure FilterLines(const Session: TSession; First, Last: Integer; const Command: string);
begin
  var Document := Session.Document;
  var Output := '';
  var Input := string.Join(#10, Document.Slice(First, Last)) + #10;
  var Code := Session.Host.RunFilter(ShellOf(Session), Command, Input, Output);
  Output := Output.Replace(#13#10, #10);
  var Lines: TArray<string> := nil;
  if Output <> '' then
  begin
    Lines := SplitLines(Output);
    if Output.EndsWith(#10) then
      SetLength(Lines, High(Lines));
  end;
  if Lines = nil then
    Document.DeleteLines(First, Last - First + 1)
  else
    Document.ReplaceLines(First, Last - First + 1, Lines);
  Document.SetChanged(
    TPos.At(Min(First, Document.LineCount), 0),
    TPos.At(Max(First, First + High(Lines)), 0)
  );
  Session.Window.Cursor := TPos.At(Min(First, Document.LineCount), 0);
  if Code <> 0 then
    Session.Complain('shell returned ' + IntToStr(Code))
  else
    ReportLines(Session, Last - First + 1, '%d lines filtered');
end;

end.
