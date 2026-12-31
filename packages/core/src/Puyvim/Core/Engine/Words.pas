unit Puyvim.Core.Engine.Words;

// Words, sentences, paragraphs and pairs of brackets in a text. All of these look only at the lines, not at the editor.

interface

uses
  Puyvim.Core.Text.Positions;

type
  // Big: words that only blanks separate (WORDs)
  TWordFinder = record
    Source: TLineSource;
    Big: Boolean;
    class function Create(const ASource: TLineSource; ABig: Boolean): TWordFinder; static;
    // The kind of the character there; the end of a line is blank
    function KindAt(const Pos: TPos): Integer;
    function IsEmptyLine(const Pos: TPos): Boolean;
    // One character on; the end of a line is a position of its own. False at the end of the text
    function StepForward(var Pos: TPos): Boolean;
    // One character back, without the ends of lines that are not empty
    function StepBack(var Pos: TPos): Boolean;
    // `w`. StopAtLineEnd: do not go on to the next line after a word. False when nothing follows
    function NextStart(var Pos: TPos; StopAtLineEnd: Boolean): Boolean;
    // `e`. StayInWord: a cursor at the end of a word stays there, as for `cw`
    function NextEnd(var Pos: TPos; StayInWord: Boolean): Boolean;
    function PreviousStart(var Pos: TPos): Boolean;
    function PreviousEnd(var Pos: TPos): Boolean;
  end;

type
  // Some lines of a text, with the numbers they have there. The others look empty
  TNearLines = class(TLineSource)
  private
    FSource: TLineSource;
    FFirst: Integer;
    FLast: Integer;
  public
    constructor Create(const Source: TLineSource; First, Last: Integer);
    function LineCount: Integer; override;
    function LineAt(Line: Integer): string; override;
  end;

function LastPos(const Source: TLineSource): TPos;
// The start of the sentence after Pos, or of the one before it
function NextSentence(const Source: TLineSource; const Pos: TPos; out Found: TPos): Boolean;
function PreviousSentence(const Source: TLineSource; const Pos: TPos; out Found: TPos): Boolean;
function NextParagraph(const Source: TLineSource; Line: Integer): Integer;
function PreviousParagraph(const Source: TLineSource; Line: Integer): Integer;
// `%`: the partner of the bracket at Pos or after it in the line. Pairs is the option 'matchpairs'
function FindPartner(
  const Source: TLineSource;
  const Pos: TPos;
  const Pairs: string;
  out Found: TPos
): Boolean;
// The Count-th bracket around Pos that has no partner in between: Open or Close is wanted
function FindUnmatched(
  const Source: TLineSource;
  const Pos: TPos;
  Open, Close: Char;
  Forward: Boolean;
  Count: Integer;
  out Found: TPos
): Boolean;

implementation

uses
  Puyvim.Core.Chars.Widths,
  System.Math,
  System.SysUtils;

constructor TNearLines.Create(const Source: TLineSource; First, Last: Integer);
begin
  inherited Create;
  FSource := Source;
  FFirst := First;
  FLast := Last;
end;

function TNearLines.LineCount: Integer;
begin
  Result := Min(FLast, FSource.LineCount);
end;

function TNearLines.LineAt(Line: Integer): string;
begin
  Result := '';
  if Line >= FFirst then
    Result := FSource.LineAt(Line);
end;

{ TWordFinder }

class function TWordFinder.Create(const ASource: TLineSource; ABig: Boolean): TWordFinder;
begin
  Result := Default(TWordFinder);
  Result.Source := ASource;
  Result.Big := ABig;
end;

function TWordFinder.KindAt(const Pos: TPos): Integer;
begin
  var Text := Source.LineAt(Pos.Line);
  if Pos.Col >= Length(Text) then
    Exit(ClassBlank);
  Result := CharClass(CodePointAt(Text, Pos.Col));
  if Big then
    Result := Min(Result, 1);
end;

function TWordFinder.IsEmptyLine(const Pos: TPos): Boolean;
begin
  Result := Source.LineAt(Pos.Line) = '';
end;

function TWordFinder.StepForward(var Pos: TPos): Boolean;
begin
  var Text := Source.LineAt(Pos.Line);
  if Pos.Col < Length(Text) then
    Pos.Col := NextCol(Text, Pos.Col)
  else if Pos.Line < Source.LineCount then
    Pos := TPos.At(Pos.Line + 1, 0)
  else
    Exit(False);
  Result := True;
end;

function TWordFinder.StepBack(var Pos: TPos): Boolean;
begin
  if Pos.Col > 0 then
    Pos.Col := PrevCol(Source.LineAt(Pos.Line), Pos.Col)
  else if Pos.Line > 1 then
    Pos := TPos.At(Pos.Line - 1, LastCol(Source.LineAt(Pos.Line - 1)))
  else
    Exit(False);
  Result := True;
end;

function TWordFinder.NextStart(var Pos: TPos; StopAtLineEnd: Boolean): Boolean;
begin
  var Start := Pos;
  var Kind := KindAt(Pos);
  if Kind <> ClassBlank then
    while (KindAt(Pos) = Kind) and (Pos.Line = Start.Line) do
      StepForward(Pos);
  if StopAtLineEnd and (Pos.Col >= Length(Source.LineAt(Pos.Line))) and (Pos.Line = Start.Line) and
      not IsEmptyLine(Pos) then
    Exit(True);
  // From an empty line, an operator goes to the next line
  if StopAtLineEnd and IsEmptyLine(Pos) and (Pos.Line = Start.Line) then
    Exit(StepForward(Pos));
  while KindAt(Pos) = ClassBlank do
  begin
    if IsEmptyLine(Pos) and (Pos.Line <> Start.Line) then
      Break;
    if not StepForward(Pos) then
      Exit(False);
    if StopAtLineEnd and (Pos.Line = Start.Line) and
        (Pos.Col >= Length(Source.LineAt(Pos.Line))) then
      Exit(True);
  end;
  Result := True;
end;

function TWordFinder.NextEnd(var Pos: TPos; StayInWord: Boolean): Boolean;
begin
  if not StayInWord or (KindAt(Pos) = ClassBlank) then
  begin
    if not StepForward(Pos) then
      Exit(False);
    while KindAt(Pos) = ClassBlank do
      if not StepForward(Pos) then
        Exit(False);
  end;
  var Kind := KindAt(Pos);
  var Text := Source.LineAt(Pos.Line);
  while True do
  begin
    var Next := TPos.At(Pos.Line, NextCol(Text, Pos.Col));
    if (Next.Col >= Length(Text)) or (KindAt(Next) <> Kind) then
      Break;
    Pos := Next;
  end;
  Result := True;
end;

function TWordFinder.PreviousStart(var Pos: TPos): Boolean;
begin
  if not StepBack(Pos) then
    Exit(False);
  while (KindAt(Pos) = ClassBlank) and not IsEmptyLine(Pos) do
    if not StepBack(Pos) then
      Exit(True);
  var Kind := KindAt(Pos);
  while Pos.Col > 0 do
  begin
    var Before := TPos.At(Pos.Line, PrevCol(Source.LineAt(Pos.Line), Pos.Col));
    if KindAt(Before) <> Kind then
      Break;
    Pos := Before;
  end;
  Result := True;
end;

function TWordFinder.PreviousEnd(var Pos: TPos): Boolean;
begin
  var Start := Pos;
  var Kind := KindAt(Pos);
  if Kind <> ClassBlank then
  begin
    while (Pos.Line = Start.Line) and (KindAt(Pos) = Kind) do
      if not StepBack(Pos) then
        Exit(not Pos.IsSame(Start));
  end
  else if not StepBack(Pos) then
    Exit(False);
  while (KindAt(Pos) = ClassBlank) and not (IsEmptyLine(Pos) and (Pos.Line <> Start.Line)) do
    if not StepBack(Pos) then
      Break;
  Result := True;
end;

{ Sentences and paragraphs }

function LastPos(const Source: TLineSource): TPos;
begin
  Result := TPos.At(Source.LineCount, LastCol(Source.LineAt(Source.LineCount)));
end;

// The columns where a sentence starts in the line
function SentenceStarts(const Source: TLineSource; Line: Integer): TArray<Integer>;
begin
  Result := nil;
  var Text := Source.LineAt(Line);
  if Text = '' then
  begin
    // The first empty line after a paragraph
    if (Line = 1) or (Source.LineAt(Line - 1) <> '') then
      Result := [0];
    Exit;
  end;
  // Whether a sentence has ended before the text at Col
  var HasEnded := (Line = 1) or (Source.LineAt(Line - 1) = '');
  if not HasEnded then
  begin
    // The end of the last line that is not blank counts
    var Above := Line - 1;
    while (Above > 0) and (Source.LineAt(Above).Trim = '') and (Source.LineAt(Above) <> '') do
      Dec(Above);
    if Above = 0 then
      HasEnded := True
    else
    begin
      var Before := Source.LineAt(Above);
      if Before = '' then
        HasEnded := True
      else if Length(Before.TrimRight) = Length(Before) then
      begin
        var I := Length(Before);
        while (I > 0) and (Before[I] in [')', ']', '"', '''']) do
          Dec(I);
        HasEnded := (I > 0) and (Before[I] in ['.', '!', '?']);
      end
      else
      begin
        var Trimmed := Before.TrimRight;
        var I := Length(Trimmed);
        while (I > 0) and (Trimmed[I] in [')', ']', '"', '''']) do
          Dec(I);
        HasEnded := (I > 0) and (Trimmed[I] in ['.', '!', '?']);
      end;
    end;
  end;
  var Col := 0;
  // A paragraph starts with its first line, blanks included
  if (Line = 1) or (Source.LineAt(Line - 1) = '') then
  begin
    Result := [0];
    HasEnded := False;
  end;
  while Col < Length(Text) do
  begin
    var C := Text[Col + 1];
    if C in [' ', #9] then
      Inc(Col)
    else
    begin
      if HasEnded then
        Result := Result + [Col];
      HasEnded := False;
      // To the next end: a point, closing brackets and a blank
      while Col < Length(Text) do
      begin
        if Text[Col + 1] in ['.', '!', '?'] then
        begin
          var Behind := Col + 1;
          while (Behind < Length(Text)) and (Text[Behind + 1] in [')', ']', '"', '''']) do
            Inc(Behind);
          if (Behind >= Length(Text)) or (Text[Behind + 1] in [' ', #9]) then
          begin
            HasEnded := True;
            Col := Behind;
            Break;
          end;
        end;
        Inc(Col);
      end;
    end;
  end;
end;

function NextSentence(const Source: TLineSource; const Pos: TPos; out Found: TPos): Boolean;
begin
  Found := LastPos(Source);
  for var Line := Pos.Line to Source.LineCount do
    for var Col in SentenceStarts(Source, Line) do
      if (Line > Pos.Line) or (Col > Pos.Col) then
      begin
        Found := TPos.At(Line, Col);
        Exit(True);
      end;
  Result := Pos.IsBefore(Found);
end;

function PreviousSentence(const Source: TLineSource; const Pos: TPos; out Found: TPos): Boolean;
begin
  Found := TPos.At(1, 0);
  for var Line := Pos.Line downto 1 do
  begin
    var Starts := SentenceStarts(Source, Line);
    for var I := High(Starts) downto 0 do
      if (Line < Pos.Line) or (Starts[I] < Pos.Col) then
      begin
        Found := TPos.At(Line, Starts[I]);
        Exit(True);
      end;
  end;
  Result := Found.IsBefore(Pos);
end;

function NextParagraph(const Source: TLineSource; Line: Integer): Integer;
begin
  Result := Line;
  while (Result <= Source.LineCount) and (Source.LineAt(Result) = '') do
    Inc(Result);
  while (Result <= Source.LineCount) and (Source.LineAt(Result) <> '') do
    Inc(Result);
end;

function PreviousParagraph(const Source: TLineSource; Line: Integer): Integer;
begin
  Result := Line;
  while (Result >= 1) and (Source.LineAt(Result) = '') do
    Dec(Result);
  while (Result >= 1) and (Source.LineAt(Result) <> '') do
    Dec(Result);
end;

{ Brackets }

// Which characters of the line are between double quotes. Nothing is when the quotes do not come in pairs
function QuotedMask(const Text: string): TArray<Boolean>;
begin
  Result := nil;
  if Text.IndexOf('"') < 0 then
    Exit;
  SetLength(Result, Length(Text));
  var Inside := False;
  for var I := 1 to Length(Text) do
  begin
    if (Text[I] = '"') and ((I = 1) or (Text[I - 1] <> '\')) then
      Inside := not Inside;
    Result[I - 1] := Inside;
  end;
  if Inside then
    Result := nil;
end;

function Scan(
  const Source: TLineSource;
  const From: TPos;
  Same, Other: Char;
  Forward: Boolean;
  Depth: Integer;
  out Found: TPos
): Boolean;
begin
  Result := False;
  Found := From;
  var Step := -1;
  if Forward then
    Step := 1;
  var Line := From.Line;
  var Text := Source.LineAt(Line);
  var Mask := QuotedMask(Text);
  // A search that starts inside quotes stays with what is inside
  var Wanted := (Mask <> nil) and (From.Col < Length(Mask)) and Mask[From.Col];
  var Col := From.Col + Step;
  while True do
  begin
    while (Col >= 0) and (Col < Length(Text)) do
    begin
      var C := Text[Col + 1];
      if ((C = Same) or (C = Other)) and ((Mask = nil) or (Mask[Col] = Wanted)) then
      begin
        if C = Same then
          Inc(Depth)
        else
          Dec(Depth);
        if Depth = 0 then
        begin
          Found := TPos.At(Line, Col);
          Exit(True);
        end;
      end;
      Inc(Col, Step);
    end;
    Inc(Line, Step);
    if (Line < 1) or (Line > Source.LineCount) then
      Exit(False);
    Text := Source.LineAt(Line);
    Mask := QuotedMask(Text);
    Col := 0;
    if not Forward then
      Col := Length(Text) - 1;
  end;
end;

function FindPartner(
  const Source: TLineSource;
  const Pos: TPos;
  const Pairs: string;
  out Found: TPos
): Boolean;
begin
  Found := Pos;
  Result := False;
  var Text := Source.LineAt(Pos.Line);
  for var Col := Pos.Col to Length(Text) - 1 do
  begin
    // The two ends of a comment of C
    if (Copy(Text, Col + 1, 2) = '/*') or
        ((Text[Col + 1] = '*') and (Col > Pos.Col - 1) and (Copy(Text, Col + 1, 2) = '*/')) then
    begin
      if Text[Col + 1] = '/' then
      begin
        var Line := Pos.Line;
        var At := Text.IndexOf('*/', Col + 2);
        while (At < 0) and (Line < Source.LineCount) do
        begin
          Inc(Line);
          At := Source.LineAt(Line).IndexOf('*/');
        end;
        Found := TPos.At(Line, At + 1);
        Exit(At >= 0);
      end;
      var Line := Pos.Line;
      var At := Text.Substring(0, Col).LastIndexOf('/*');
      while (At < 0) and (Line > 1) do
      begin
        Dec(Line);
        At := Source.LineAt(Line).LastIndexOf('/*');
      end;
      Found := TPos.At(Line, At);
      Exit(At >= 0);
    end;
    for var Pair in Pairs.Split([',']) do
      if Length(Pair) = 3 then
      begin
        if Text[Col + 1] = Pair[1] then
          Exit(Scan(Source, TPos.At(Pos.Line, Col), Pair[1], Pair[3], True, 1, Found));
        if Text[Col + 1] = Pair[3] then
          Exit(Scan(Source, TPos.At(Pos.Line, Col), Pair[3], Pair[1], False, 1, Found));
      end;
  end;
end;

function FindUnmatched(
  const Source: TLineSource;
  const Pos: TPos;
  Open, Close: Char;
  Forward: Boolean;
  Count: Integer;
  out Found: TPos
): Boolean;
begin
  Found := Pos;
  Result := False;
  var From := Pos;
  // As many as there are
  for var I := 1 to Count do
  begin
    var Next := From;
    if Forward and not Scan(Source, From, Open, Close, True, 1, Next) then
      Exit;
    if not Forward and not Scan(Source, From, Close, Open, False, 1, Next) then
      Exit;
    From := Next;
    Found := Next;
    Result := True;
  end;
end;

end.
