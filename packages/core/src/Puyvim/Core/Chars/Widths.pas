unit Puyvim.Core.Chars.Widths;

// Characters in a string of UTF-16: where they start, how wide they are, which kind they are.
// Columns count the code units of the string from 0.

interface

type
  // A display with a font of its own can override CodePointWidth
  TCharWidths = class(TRefObject)
  private
    FAmbiguousDouble: Boolean;
  public
    // 0 for what is drawn on the character before it, else 1 or 2
    function CodePointWidth(Code: Integer): Integer; virtual;
    // The cells of the character that starts at Col, which is at the cell AtCell of its line (for tabs)
    function CharWidth(const S: string; Col, AtCell, TabWidth: Integer): Integer;
    // The first cell of the character at Col
    function CellOf(const S: string; Col, TabWidth: Integer): Integer;
    // The character that covers the cell; the length of S when the line is shorter
    function ColOfCell(const S: string; Cell, TabWidth: Integer): Integer;
    function TextWidth(const S: string): Integer;
    property AmbiguousDouble: Boolean read FAmbiguousDouble write FAmbiguousDouble;
  end;

const
  ClassBlank = 0;
  ClassPunctuation = 1;
  ClassWord = 2;

function CodePointAt(const S: string; Col: Integer): Integer;
function CodePointToString(Code: Integer): string;
function IsCombining(Code: Integer): Boolean;
// Whether the character at Col is wide only through what follows its first code point: U+FE0F, which asks for the picture instead
// of the text, a skin tone, or the second letter of a flag. Terminals differ in how many cells they give to these
function IsWideEmoji(const S: string; Col: Integer): Boolean;
// The code units of the character at Col with those combined with it; 0 at the end
function CharLength(const S: string; Col: Integer): Integer;
function NextCol(const S: string; Col: Integer): Integer;
// Where the character before Col starts; 0 at the start
function PrevCol(const S: string; Col: Integer): Integer;
// Where the character starts that Col is a part of
function CharStart(const S: string; Col: Integer): Integer;
// Where the last character starts; 0 for an empty line
function LastCol(const S: string): Integer;
// What the motions over words tell apart: blank, punctuation, word, and one value for each script written without spaces
function CharClass(Code: Integer): Integer;
function IsWordChar(Code: Integer): Boolean;
// The text for a control character, such as `^A`; '' for others
function ControlText(Code: Integer): string;

implementation

uses
  Puyvim.Core.Chars.WidthTables,
  System.SysUtils;

function InRanges(const Ranges: array of Integer; Code: Integer): Boolean;
begin
  var Low := 0;
  var High := Length(Ranges) div 2 - 1;
  while Low <= High do
  begin
    var Middle := (Low + High) div 2;
    if Code < Ranges[Middle * 2] then
      High := Middle - 1
    else if Code > Ranges[Middle * 2 + 1] then
      Low := Middle + 1
    else
      Exit(True);
  end;
  Result := False;
end;

function CodePointAt(const S: string; Col: Integer): Integer;
begin
  if (Col < 0) or (Col >= Length(S)) then
    Exit(0);
  Result := Ord(S[Col + 1]);
  if (Result >= $D800) and (Result < $DC00) and (Col + 1 < Length(S)) then
  begin
    var Low := Ord(S[Col + 2]);
    if (Low >= $DC00) and (Low < $E000) then
      Result := $10000 + (Result - $D800) * $400 + (Low - $DC00);
  end;
end;

function CodePointToString(Code: Integer): string;
begin
  if Code >= $10000 then
    Result := Char($D800 + (Code - $10000) div $400) + Char($DC00 + (Code - $10000) mod $400)
  else
    Result := Char(Code);
end;

function IsCombining(Code: Integer): Boolean;
begin
  Result := (Code >= $300) and InRanges(CombiningRanges, Code);
end;

function IsFlagLetter(Code: Integer): Boolean;
begin
  Result := (Code >= $1F1E6) and (Code <= $1F1FF);
end;

function IsSkinTone(Code: Integer): Boolean;
begin
  Result := (Code >= $1F3FB) and (Code <= $1F3FF);
end;

// Whether Code at Col and the code point after it are one picture: two letters of a flag, or a person with a skin tone
function IsPair(const S: string; Col, Code: Integer): Boolean;
begin
  var Next := Col + IfThen(Code >= $10000, 2, 1);
  // All that can come second starts with this half
  if (Next >= Length(S)) or (Ord(S[Next + 1]) <> $D83C) then
    Exit(False);
  var Second := CodePointAt(S, Next);
  Result := (IsFlagLetter(Code) and IsFlagLetter(Second)) or
      (IsSkinTone(Second) and InRanges(SkinToneBaseRanges, Code));
end;

function IsWideEmoji(const S: string; Col: Integer): Boolean;
begin
  var Code := CodePointAt(S, Col);
  if IsPair(S, Col, Code) then
    Exit(True);
  var Next := Col + IfThen(Code >= $10000, 2, 1);
  Result := (Next < Length(S)) and (Ord(S[Next + 1]) = $FE0F) and InRanges(EmojiStyleRanges, Code);
end;

function CharLength(const S: string; Col: Integer): Integer;
begin
  if Col >= Length(S) then
    Exit(0);
  if (Col + 1 < Length(S)) and (Ord(S[Col + 1]) < $300) and (Ord(S[Col + 2]) < $300) then
    Exit(1);
  var First := CodePointAt(S, Col);
  Result := IfThen(First >= $10000, 2, 1);
  if IsPair(S, Col, First) then
    Inc(Result, 2);
  while Col + Result < Length(S) do
  begin
    var Code := CodePointAt(S, Col + Result);
    if not IsCombining(Code) then
      Break;
    Inc(Result, IfThen(Code >= $10000, 2, 1));
  end;
end;

function NextCol(const S: string; Col: Integer): Integer;
begin
  Result := Col + CharLength(S, Col);
end;

function CharStart(const S: string; Col: Integer): Integer;
begin
  Result := Col;
  if Result >= Length(S) then
    Exit(Length(S));
  while Result > 0 do
  begin
    var Code := Ord(S[Result + 1]);
    if Code < $300 then
      Break;
    if (Code >= $DC00) and (Code < $E000) then
      Dec(Result)
    else if IsCombining(CodePointAt(S, Result)) then
      Dec(Result)
    else
    begin
      Code := CodePointAt(S, Result);
      if IsFlagLetter(Code) then
      begin
        // The letters pair up from the first one on
        var First := Result;
        while (First >= 2) and IsFlagLetter(CodePointAt(S, First - 2)) do
          Dec(First, 2);
        if (Result - First) mod 4 = 2 then
          Dec(Result, 2);
      end
      else if IsSkinTone(Code) then
      begin
        var Base := Result - 1;
        if (Base > 0) and (Ord(S[Base + 1]) >= $DC00) and (Ord(S[Base + 1]) < $E000) then
          Dec(Base);
        if IsPair(S, Base, CodePointAt(S, Base)) then
          Result := Base;
      end;
      Break;
    end;
  end;
end;

function PrevCol(const S: string; Col: Integer): Integer;
begin
  Result := IfThen(Col <= 0, 0, CharStart(S, Col - 1));
end;

function LastCol(const S: string): Integer;
begin
  Result := PrevCol(S, Length(S));
end;

function CharClass(Code: Integer): Integer;
begin
  if Code < $100 then
  begin
    if (Code = 32) or (Code = 9) or (Code = 0) or (Code = $A0) then
      Exit(ClassBlank);
    if IsWordChar(Code) then
      Exit(ClassWord);
    Exit(ClassPunctuation);
  end;
  case Code of
    $1680, $2000..$200B, $2028, $2029, $202F, $205F, $3000:
      Result := ClassBlank;
    $37E, $387, $55A..$55F, $589, $5BE, $5C0, $5C3, $5F3, $5F4, $60C, $61B, $61F, $66A..$66D, $6D4, $700..$70D, $964, $965, $970, $E4F, $E5A, $E5B, $104A..$104F, $10FB, $1361..$1368, $200C..$2027, $202A..$202E, $2030..$205E, $2060..$206F, $20A0..$2121, $2123..$27FF, $2900..$2998, $29D8..$29DB, $29FC, $29FD, $2E00..$2E7F, $3001..$3020, $3030, $303D, $FD3E, $FD3F, $FE30..$FE6B, $FF00..$FF0F, $FF1A..$FF20, $FF3B..$FF40, $FF5B..$FF65, $1D000..$1D24F, $1D400..$1D7FF, $1F000..$1FAFF:
      Result := IfThen(
        ((Code >= $1F000) or (Code < $2E00)) and InRanges(WideRanges, Code),
        3,
        ClassPunctuation
      );
    $2070..$207F:
      Result := $2070;
    $2080..$2094:
      Result := $2080;
    $2800..$28FF:
      Result := $2800;
    $3040..$309F:
      Result := $3040;
    $30A0..$30FF:
      Result := $30A0;
    $3300..$9FFF, $F900..$FAFF, $20000..$2FA1F:
      Result := $4E00;
    $AC00..$D7A3:
      Result := $AC00;
  else
    Result := ClassWord;
  end;
end;

function IsWordChar(Code: Integer): Boolean;
begin
  if Code < $80 then
    Result := ((Code >= 97) and (Code <= 122)) or ((Code >= 65) and (Code <= 90)) or
        ((Code >= 48) and (Code <= 57)) or (Code = 95)
  else if Code < $100 then
    Result := (Code >= $C0) or (Code = $B5)
  else
    Result := CharClass(Code) >= ClassWord;
end;

function ControlText(Code: Integer): string;
begin
  if Code < 32 then
    Result := '^' + Char(Code + 64)
  else if Code = 127 then
    Result := '^?'
  else
    Result := '';
end;

{ TCharWidths }

function TCharWidths.CodePointWidth(Code: Integer): Integer;
begin
  if Code < 32 then
    Exit(2);
  if Code < 127 then
    Exit(1);
  if Code < $A0 then
    Exit(IfThen(Code = 127, 2, 4));
  if IsCombining(Code) then
    Exit(0);
  if (Code >= $1100) and InRanges(WideRanges, Code) then
    Exit(2);
  Result := IfThen(FAmbiguousDouble and InRanges(AmbiguousRanges, Code), 2, 1);
end;

function TCharWidths.CharWidth(const S: string; Col, AtCell, TabWidth: Integer): Integer;
begin
  if Col >= Length(S) then
    Exit(0);
  var Code := Ord(S[Col + 1]);
  if (Code >= 32) and (Code < 127) and ((Col + 1 >= Length(S)) or (Ord(S[Col + 2]) <> $FE0F)) then
    Exit(1);
  if Code = 9 then
    Exit(TabWidth - AtCell mod TabWidth);
  Result := CodePointWidth(CodePointAt(S, Col));
  // A combining character at the start of a line has nothing to be drawn on
  if Result = 0 then
    Result := 1
  else if (Result = 1) and IsWideEmoji(S, Col) then
    Result := 2;
end;

function TCharWidths.CellOf(const S: string; Col, TabWidth: Integer): Integer;
begin
  Result := 0;
  var At := 0;
  var Count := Length(S);
  while (At < Col) and (At < Count) do
  begin
    // Nearly all characters: one cell, and nothing combined with them
    var Code := Ord(S[At + 1]);
    if (Code >= 32) and (Code < 127) and ((At + 1 >= Count) or (Ord(S[At + 2]) < $300)) then
    begin
      Inc(Result);
      Inc(At);
      Continue;
    end;
    var Next := At + CharLength(S, At);
    if Next > Col then
      Break;
    Inc(Result, CharWidth(S, At, Result, TabWidth));
    At := Next;
  end;
end;

function TCharWidths.ColOfCell(const S: string; Cell, TabWidth: Integer): Integer;
begin
  Result := 0;
  var At := 0;
  var Count := Length(S);
  while Result < Count do
  begin
    var Code := Ord(S[Result + 1]);
    if (Code >= 32) and (Code < 127) and ((Result + 1 >= Count) or (Ord(S[Result + 2]) < $300)) then
    begin
      if At >= Cell then
        Break;
      Inc(At);
      Inc(Result);
      Continue;
    end;
    Inc(At, CharWidth(S, Result, At, TabWidth));
    if At > Cell then
      Break;
    Inc(Result, CharLength(S, Result));
  end;
end;

function TCharWidths.TextWidth(const S: string): Integer;
begin
  Result := CellOf(S, Length(S), 8);
end;

end.
