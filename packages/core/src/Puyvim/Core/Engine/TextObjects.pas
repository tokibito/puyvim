unit Puyvim.Core.Engine.TextObjects;

// What follows `i` and `a` after an operator or in a visual area.

interface

uses
  Puyvim.Core.Engine.Motions,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Positions;

type
  TObjectInput = record
    Key: Char;
    // `i` instead of `a`
    Inner: Boolean;
    Count: Integer;
    // The area that is to grow, when a visual area is longer than a character
    HasArea: Boolean;
    First: TPos;
    Last: TPos;
  end;

// Raises ECommandAborted when there is no such object here
function FindObject(const Session: TSession; const Input: TObjectInput): TMotion;

implementation

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Engine.Words,
  System.Math,
  System.SysUtils;

function Between(const First, Last: TPos): TMotion;
begin
  Result := Default(TMotion);
  Result.HasStart := True;
  Result.Start := First;
  Result.Target := Last;
  Result.IsInclusive := True;
  Result.IsObject := True;
end;

function Lines(First, Last: Integer): TMotion;
begin
  Result := Between(TPos.At(First, 0), TPos.At(Last, 0));
  Result.IsLines := True;
end;

{ Words }

// The run of characters of one kind around Col
procedure RunAt(const Finder: TWordFinder; const Pos: TPos; out First, Last: Integer);
begin
  var Text := Finder.Source.LineAt(Pos.Line);
  First := Pos.Col;
  Last := Pos.Col;
  var Kind := Finder.KindAt(Pos);
  while (First > 0) and (Finder.KindAt(TPos.At(Pos.Line, PrevCol(Text, First))) = Kind) do
    First := PrevCol(Text, First);
  while (NextCol(Text, Last) < Length(Text)) and
      (Finder.KindAt(TPos.At(Pos.Line, NextCol(Text, Last))) = Kind) do
    Last := NextCol(Text, Last);
end;

function WordObject(const Session: TSession; const Input: TObjectInput): TMotion;
begin
  var Finder := TWordFinder.Create(Session.Document, Input.Key = 'W');
  var Pos := Session.Window.Cursor;
  // When the count is too high, the cursor stays at the end
  var Fail: TProc := procedure
  begin
    if not Session.Visual.IsActive then
      Session.MoveTo(LastPos(Session.Document));
    raise ECommandAborted.Create;
  end;
  var First := 0;
  var Last := 0;
  if Input.HasArea and Pos.IsSame(Input.First) and not Input.First.IsSame(Input.Last) then
  begin
    // The area grows to the left
    var At := Pos;
    for var I := 1 to Input.Count do
    begin
      if not Finder.StepBack(At) then
        raise ECommandAborted.Create;
      var Low := 0;
      RunAt(Finder, At, Low, Last);
      var WasBlank := Finder.KindAt(At) = ClassBlank;
      At.Col := Low;
      if not Input.Inner then
      begin
        // A word with the blanks of one side
        var Before := At;
        if (At.Col > 0) and Finder.StepBack(Before) and
            (WasBlank or (Finder.KindAt(Before) = ClassBlank)) then
        begin
          RunAt(Finder, Before, Low, Last);
          At := TPos.At(Before.Line, Low);
        end;
      end;
    end;
    Exit(Between(At, Input.Last));
  end;
  var Start := Pos;
  var At := Pos;
  if Input.HasArea then
  begin
    Start := Input.First;
    At := Input.Last;
    if not Finder.StepForward(At) then
      raise ECommandAborted.Create;
    if (At.Col >= Session.Document.LengthOf(At.Line)) and (At.Col > 0) and
        not Finder.StepForward(At) then
      raise ECommandAborted.Create;
  end;
  RunAt(Finder, At, First, Last);
  if not Input.HasArea then
    Start.Col := First;
  var Stop := TPos.At(At.Line, Last);
  var StartsBlank := Finder.KindAt(At) = ClassBlank;
  var HasBlanksBehind := False;
  for var I := 1 to Input.Count do
  begin
    if I > 1 then
    begin
      At := TPos.At(Stop.Line, NextCol(Session.Document.LineAt(Stop.Line), Stop.Col));
      if At.Col >= Session.Document.LengthOf(At.Line) then
      begin
        if At.Line >= Session.Document.LineCount then
          Fail();
        At := TPos.At(At.Line + 1, 0);
      end;
      RunAt(Finder, At, First, Last);
      Stop := TPos.At(At.Line, Last);
    end;
    if Input.Inner then
      Continue;
    // Two runs: blanks and a word, or a word and blanks
    var Next := TPos.At(Stop.Line, NextCol(Session.Document.LineAt(Stop.Line), Stop.Col));
    var IsAtEnd := Next.Col >= Session.Document.LengthOf(Next.Line);
    if Finder.KindAt(At) = ClassBlank then
    begin
      if IsAtEnd then
      begin
        // The blanks at the end of a line go with the first word of the next one
        if Next.Line >= Session.Document.LineCount then
          Fail();
        Next := TPos.At(Next.Line + 1, 0);
        while (Finder.KindAt(Next) = ClassBlank) and not Finder.IsEmptyLine(Next) do
          if not Finder.StepForward(Next) then
            Fail();
      end;
      RunAt(Finder, Next, First, Last);
      Stop := TPos.At(Next.Line, Last);
    end
    else
    begin
      HasBlanksBehind := not IsAtEnd and (Finder.KindAt(Next) = ClassBlank);
      if HasBlanksBehind then
      begin
        RunAt(Finder, Next, First, Last);
        Stop := TPos.At(Next.Line, Last);
      end;
    end;
  end;
  // Without blanks behind, those before the word
  if not Input.Inner and not StartsBlank and not HasBlanksBehind and not Input.HasArea and
      (Start.Col > 0) then
  begin
    var Before := TPos.At(Start.Line, PrevCol(Session.Document.LineAt(Start.Line), Start.Col));
    if Finder.KindAt(Before) = ClassBlank then
    begin
      RunAt(Finder, Before, First, Last);
      // Not the indent
      if First > 0 then
        Start.Col := First;
    end;
  end;
  Result := Between(Start, Stop);
end;

{ Sentences and paragraphs }

function SentenceObject(const Session: TSession; const Input: TObjectInput): TMotion;
var
  Document: TLineSource;
  Finder: TWordFinder;
  // The part that comes next: a sentence, or the blanks behind one
  At: TPos;
  InBlanks: Boolean;

  function NextStart(const From: TPos): TPos;
  begin
    // Behind the last character when no sentence follows
    if not NextSentence(Document, From, Result) then
      Exit(TPos.At(Document.LineCount, Length(Document.LineAt(Document.LineCount))));
    var Again := Result;
    if PreviousSentence(Document, TPos.At(Result.Line, Result.Col + 1), Again) and
        Again.IsSame(Result) then
      Exit;
    Result.Col := Length(Document.LineAt(Result.Line));
  end;

  // The last character before the next sentence that is not blank
  function TextEnd(const From: TPos): TPos;
  begin
    Result := NextStart(From);
    Finder.StepBack(Result);
    while (Finder.KindAt(Result) = ClassBlank) and From.IsBefore(Result) and
        not Finder.IsEmptyLine(Result) do
      Finder.StepBack(Result);
  end;

  // Behind the last character of a sentence: the next line when nothing follows in this one
  function Behind(const Last: TPos): TPos;
  begin
    Result := TPos.At(Last.Line, NextCol(Document.LineAt(Last.Line), Last.Col));
    if (Result.Col >= Length(Document.LineAt(Last.Line))) and (Last.Line < Document.LineCount) then
      Result := TPos.At(Last.Line + 1, 0);
  end;

  // Goes on to the part behind the one at At
  procedure Take;
  begin
    var Next := NextStart(At);
    if InBlanks then
      At := Next
    else
    begin
      At := Behind(TextEnd(At));
      if At.IsBefore(Next) then
      begin
        InBlanks := True;
        Exit;
      end;
      At := Next;
    end;
    InBlanks := False;
  end;

begin
  Document := Session.Document;
  Finder := TWordFinder.Create(Document, True);
  var Pos := Session.Window.Cursor;
  if Input.HasArea then
  begin
    Pos := Input.Last;
    if not Finder.StepForward(Pos) then
      raise ECommandAborted.Create;
    if (Pos.Col >= Length(Document.LineAt(Pos.Line))) and (Pos.Col > 0) and
        (Pos.Line < Document.LineCount) then
      Pos := TPos.At(Pos.Line + 1, 0);
  end;
  // Of some empty lines, the last one
  while Finder.IsEmptyLine(Pos) and (Pos.Line < Document.LineCount) and
      (Document.LineAt(Pos.Line + 1) = '') do
    Inc(Pos.Line);
  At := Pos;
  InBlanks := False;
  if not Finder.IsEmptyLine(Pos) then
  begin
    var Found := Pos;
    if PreviousSentence(Document, TPos.At(Pos.Line, Pos.Col + 1), Found) then
      At := Found;
    InBlanks := TextEnd(At).IsBefore(Pos) and not Finder.IsEmptyLine(At);
    if InBlanks then
      At := Behind(TextEnd(At));
  end;
  var First := At;
  var StartsBlank := InBlanks;
  var HasBlanks := InBlanks;
  for var I := 1 to Input.Count do
  begin
    Take;
    if Input.Inner then
      Continue;
    if StartsBlank then
      Take
    else
    begin
      HasBlanks := InBlanks;
      if InBlanks then
        Take;
    end;
  end;
  // Without blanks behind, those before
  if not Input.Inner and not HasBlanks and not Input.HasArea then
    while (First.Col > 0) and
        (Finder.KindAt(TPos.At(First.Line, PrevCol(Document.LineAt(First.Line), First.Col))) =
        ClassBlank) do
      First.Col := PrevCol(Document.LineAt(First.Line), First.Col);
  if Input.HasArea then
    First := Input.First;
  if Session.Visual.IsActive then
  begin
    Finder.StepBack(At);
    Exit(Between(First, At));
  end;
  Result := Between(First, At);
  Result.IsInclusive := False;
end;

function ParagraphObject(const Session: TSession; const Input: TObjectInput): TMotion;
var
  Document: TLineSource;
  Last: Integer;

  function IsBlank(Line: Integer): Boolean;
  begin
    Result := Document.LineAt(Line).Trim([' ', #9]) = '';
  end;

  procedure EndRun;
  begin
    while (Last < Document.LineCount) and (IsBlank(Last + 1) = IsBlank(Last)) do
      Inc(Last);
  end;

begin
  Document := Session.Document;
  var First := Session.Window.Cursor.Line;
  Last := First;
  if Input.HasArea and (Input.First.Line <> Input.Last.Line) then
  begin
    First := Input.First.Line;
    Last := Input.Last.Line + 1;
    if Last > Document.LineCount then
      raise ECommandAborted.Create;
  end
  else
    while (First > 1) and (IsBlank(First - 1) = IsBlank(Last)) do
      Dec(First);
  var StartsBlank := IsBlank(Last);
  var HasBlanks := StartsBlank;
  for var I := 1 to Input.Count do
  begin
    if I > 1 then
    begin
      if Last >= Document.LineCount then
        raise ECommandAborted.Create;
      Inc(Last);
    end;
    EndRun;
    if Input.Inner then
      Continue;
    if Last < Document.LineCount then
    begin
      Inc(Last);
      EndRun;
      HasBlanks := True;
    end
    else if IsBlank(Last) then
      raise ECommandAborted.Create
    else
      HasBlanks := StartsBlank;
  end;
  if not Input.Inner and not HasBlanks and not Input.HasArea then
    while (First > 1) and IsBlank(First - 1) do
      Dec(First);
  Result := Lines(First, Last);
end;

{ Brackets }

function BracketObject(
  const Session: TSession;
  const Input: TObjectInput;
  Open, Close: Char
): TMotion;
begin
  var Document := Session.Document;
  var Pos := Session.Window.Cursor;
  var First := Pos;
  var Last := Pos;
  var Char_ := Copy(Document.LineAt(Pos.Line), Pos.Col + 1, 1);
  var HasArea := Input.HasArea and not Input.First.IsSame(Input.Last);
  var Count := Input.Count;
  if HasArea then
    First := Input.First
  else if Char_ = Open then
    Dec(Count)
  else if Char_ = Close then
  begin
    if not FindPartner(Document, Pos, Open + ':' + Close, First) then
      raise ECommandAborted.Create;
    Dec(Count);
  end;
  while Count > 0 do
  begin
    var Outer := First;
    if not FindUnmatched(Document, First, Open, Close, False, 1, Outer) then
    begin
      // Not inside: the next pair
      if HasArea or not First.IsSame(Pos) then
        raise ECommandAborted.Create;
      Outer.Col := Document.LineAt(Outer.Line).IndexOf(Open, Pos.Col);
      while (Outer.Col < 0) and (Outer.Line < Document.LineCount) do
      begin
        Inc(Outer.Line);
        Outer.Col := Document.LineAt(Outer.Line).IndexOf(Open);
      end;
      if Outer.Col < 0 then
        raise ECommandAborted.Create;
      Count := 1;
    end;
    First := Outer;
    Dec(Count);
  end;
  if not FindUnmatched(Document, First, Open, Close, True, 1, Last) then
    raise ECommandAborted.Create;
  if HasArea and Input.Inner then
  begin
    // The inner text is chosen already: the brackets around it
    var Inside := TPos.At(First.Line, First.Col + 1);
    if Input.First.IsSame(Inside) and Input.Last.IsSame(TPos.At(Last.Line, Last.Col - 1)) then
    begin
      var Outer := First;
      if FindUnmatched(Document, First, Open, Close, False, 1, Outer) then
      begin
        First := Outer;
        FindUnmatched(Document, First, Open, Close, True, 1, Last);
      end;
    end;
  end;
  if not Input.Inner then
    Exit(Between(First, Last));
  // The text inside. Line breaks right behind the first and before the last bracket do not count
  Inc(First.Col);
  if First.Col >= Document.LengthOf(First.Line) then
  begin
    if First.Line < Last.Line then
      First := TPos.At(First.Line + 1, 0);
  end;
  if First.IsSame(Last) then
  begin
    Result := Between(First, Last);
    Result.IsInclusive := False;
    Exit;
  end;
  if (Last.Line > First.Line) and
      (Copy(Document.LineAt(Last.Line), 1, Last.Col).Trim([' ', #9]) = '') then
  begin
    var Stop := Last.Line - 1;
    Result := Between(First, TPos.At(Stop, Document.LengthOf(Stop)));
    // Only whole lines are left
    if (First.Col = 0) and not Session.Visual.IsActive then
      Exit(Lines(First.Line, Stop));
    if First.Col = 0 then
      Result.Target.Col := Document.LengthOf(Stop);
    Exit;
  end;
  if Last.Col = 0 then
  begin
    Result := Between(First, Last);
    Result.IsInclusive := False;
    Exit;
  end;
  Result := Between(First, TPos.At(Last.Line, PrevCol(Document.LineAt(Last.Line), Last.Col)));
end;

{ Quotes }

function QuoteObject(const Session: TSession; const Input: TObjectInput): TMotion;
begin
  var Text := Session.Line;
  var Col := Session.Window.Cursor.Col;
  var Quotes: TArray<Integer> := nil;
  var I := 0;
  while I < Length(Text) do
  begin
    if (Text[I + 1] = '\') and (Length(Quotes) mod 2 = 1) then
      Inc(I)
    else if Text[I + 1] = Input.Key then
      Quotes := Quotes + [I];
    Inc(I);
  end;
  var First := -1;
  var Last := -1;
  if (Col < Length(Text)) and (Text[Col + 1] = Input.Key) then
  begin
    // On a quote: pairs count from the start of the line
    for var J := 0 to Length(Quotes) div 2 - 1 do
      if (Quotes[J * 2] <= Col) and (Quotes[J * 2 + 1] >= Col) then
      begin
        First := Quotes[J * 2];
        Last := Quotes[J * 2 + 1];
      end;
  end
  else
  begin
    // Between two quotes, or before the next pair
    for var Quote in Quotes do
      if Quote < Col then
        First := Quote
      else if Last < 0 then
        Last := Quote;
    if (First < 0) and (Last >= 0) then
    begin
      First := Last;
      Last := -1;
      for var Quote in Quotes do
        if (Quote > First) and (Last < 0) then
          Last := Quote;
    end;
  end;
  if (First < 0) or (Last < 0) then
    raise ECommandAborted.Create;
  var Line := Session.Window.Cursor.Line;
  if Input.Inner and (Input.Count < 2) then
  begin
    Result := Between(TPos.At(Line, First + 1), TPos.At(Line, Last - 1));
    if Last = First + 1 then
    begin
      Result.Target.Col := Last;
      Result.IsInclusive := False;
    end;
    Exit;
  end;
  if not Input.Inner then
  begin
    var Behind := Last + 1;
    while (Behind < Length(Text)) and (Text[Behind + 1] in [' ', #9]) do
      Inc(Behind);
    if Behind > Last + 1 then
      Last := Behind - 1
    else
      while (First > 0) and (Text[First] in [' ', #9]) do
        Dec(First);
  end;
  Result := Between(TPos.At(Line, First), TPos.At(Line, Last));
end;

{ Tags }

type
  TTag = record
    Name: string;
    IsEnd: Boolean;
    First: TPos;
    // The `>`
    Last: TPos;
  end;

// All tags of the buffer from Line on that do not close themselves
function TagsFrom(const Source: TLineSource; FirstLine, LastLine: Integer): TArray<TTag>;
begin
  Result := nil;
  for var Line := FirstLine to LastLine do
  begin
    var Text := Source.LineAt(Line);
    var At := Text.IndexOf('<');
    while At >= 0 do
    begin
      var I := At + 1;
      var Tag := Default(TTag);
      Tag.First := TPos.At(Line, At);
      if (I < Length(Text)) and (Text[I + 1] = '/') then
      begin
        Tag.IsEnd := True;
        Inc(I);
      end;
      var NameStart := I;
      while (I < Length(Text)) and not (Text[I + 1] in [' ', #9, '>', '/', '<']) do
        Inc(I);
      Tag.Name := Text.Substring(NameStart, I - NameStart);
      if (Tag.Name <> '') and not (Tag.Name[1] in ['!', '?', '=']) then
      begin
        // The `>` can be some lines below, and a string can have one
        var CloseLine := Line;
        var CloseText := Text;
        var Quote := #0;
        var IsFound := False;
        while not IsFound do
        begin
          while (I < Length(CloseText)) and not IsFound do
          begin
            var C := CloseText[I + 1];
            if Quote <> #0 then
            begin
              if C = Quote then
                Quote := #0;
            end
            else if C in ['"', ''''] then
              Quote := C
            else if C = '>' then
              IsFound := True;
            if not IsFound then
              Inc(I);
          end;
          if IsFound or (CloseLine >= Source.LineCount) or (CloseLine > Line + 50) then
            Break;
          Inc(CloseLine);
          CloseText := Source.LineAt(CloseLine);
          I := 0;
        end;
        if IsFound then
        begin
          Tag.Last := TPos.At(CloseLine, I);
          if Tag.IsEnd or (I = 0) or (CloseText[I] <> '/') then
            Result := Result + [Tag];
        end;
      end;
      At := Text.IndexOf('<', At + 1);
    end;
  end;
end;

function TagObject(const Session: TSession; const Input: TObjectInput): TMotion;
begin
  var Document := Session.Document;
  var Pos := Session.Window.Cursor;
  if (Copy(Document.LineAt(Pos.Line), 1, Pos.Col + 1).Trim([' ', #9]) = '') then
    Pos.Col := Max(Pos.Col, Session.FirstNonBlank(Pos.Line));
  var AreaFirst := Pos;
  var AreaLast := Pos;
  if Input.HasArea then
  begin
    AreaFirst := Input.First;
    AreaLast := Input.Last;
  end;
  var Tags := TagsFrom(Document, 1, Document.LineCount);
  var Left := Input.Count;
  // The end tags that come after the cursor, from the inside to the outside
  var Open: TArray<Integer> := nil;
  for var I := 0 to High(Tags) do
  begin
    if not Tags[I].IsEnd then
    begin
      Open := Open + [I];
      Continue;
    end;
    // Tags without an end, such as <br>, are dropped
    var J := High(Open);
    while (J >= 0) and (Tags[Open[J]].Name.ToLower <> Tags[I].Name.ToLower) do
      Dec(J);
    if J < 0 then
      Continue;
    var Start := Tags[Open[J]];
    Open := Copy(Open, 0, J);
    if AreaFirst.IsBefore(Start.First) or Tags[I].Last.IsBefore(AreaLast) then
      Continue;
    if Input.HasArea and Input.Inner then
    begin
      var InnerFirst := TPos.At(Start.Last.Line, Start.Last.Col + 1);
      // The text inside is chosen already: the tags, too
      if AreaFirst.IsSame(InnerFirst) and (Tags[I].First.Line = AreaLast.Line) and
          (AreaLast.Col = Tags[I].First.Col - 1) then
      begin
        Dec(Left);
        if Left = 0 then
          Exit(Between(Start.First, Tags[I].Last));
        Continue;
      end;
    end;
    if Input.HasArea and not Input.Inner and AreaFirst.IsSame(Start.First) and
        AreaLast.IsSame(Tags[I].Last) then
      Continue;
    Dec(Left);
    if Left > 0 then
      Continue;
    if not Input.Inner then
      Exit(Between(Start.First, Tags[I].Last));
    var First := TPos.At(Start.Last.Line, Start.Last.Col + 1);
    var Last := Tags[I].First;
    if First.IsSame(Last) then
    begin
      Result := Between(First, Last);
      Result.IsInclusive := False;
      Exit;
    end;
    if Last.Col > 0 then
      Exit(Between(First, TPos.At(Last.Line, PrevCol(Document.LineAt(Last.Line), Last.Col))));
    if Session.Visual.IsActive then
      Exit(Between(First, TPos.At(Last.Line - 1, Document.LengthOf(Last.Line - 1))));
    Result := Between(First, Last);
    Result.IsInclusive := False;
    // The line break before the end tag is a part of the text
    Result.KeepsBreak := True;
    Exit;
  end;
  raise ECommandAborted.Create;
end;

function FindObject(const Session: TSession; const Input: TObjectInput): TMotion;
begin
  case Input.Key of
    'w', 'W': Result := WordObject(Session, Input);
    's': Result := SentenceObject(Session, Input);
    'p': Result := ParagraphObject(Session, Input);
    '(', ')', 'b': Result := BracketObject(Session, Input, '(', ')');
    '{', '}', 'B': Result := BracketObject(Session, Input, '{', '}');
    '[', ']': Result := BracketObject(Session, Input, '[', ']');
    '<', '>': Result := BracketObject(Session, Input, '<', '>');
    '"', '''', '`': Result := QuoteObject(Session, Input);
    't': Result := TagObject(Session, Input);
  else
    raise ECommandAborted.Create;
  end;
end;

end.
