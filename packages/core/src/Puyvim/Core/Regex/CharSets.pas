unit Puyvim.Core.Regex.CharSets;

// Sets of characters: `\w`, `[a-z]` and the like.

interface

type
  TCharTest = reference to function(Code: Integer): Boolean;

  TPatternSet = class(TRefObject)
  private
    FLow: array[0..255] of Boolean;
    FRanges: TArray<Integer>;
    FTests: TArray<TCharTest>;
    FNegated: Boolean;
    FSealed: Boolean;
    FIgnoreCase: Boolean;
    function Search(Code: Integer): Boolean;
  public
    // Whether the end of a line is in it, too
    WithNewline: Boolean;
    procedure AddRange(First, Last: Integer);
    procedure AddTest(const Test: TCharTest);
    // Nothing can be added after this
    procedure Seal(Negated, IgnoreCase: Boolean);
    function Has(Code: Integer): Boolean;
  end;

// The set of a letter after a backslash, such as `w` or `D`; nil for other letters
function SetOfLetter(Letter: Char): TPatternSet;
// The test for a name as in `[:alpha:]`; nil when there is none
function TestOfName(const Name: string): TCharTest;
function LowerOf(Code: Integer): Integer;

implementation

uses
  Puyvim.Core.Chars.Widths,
  System.Character;

function LowerOf(Code: Integer): Integer;
begin
  if Code < 128 then
  begin
    if (Code >= 65) and (Code <= 90) then
      Result := Code + 32
    else
      Result := Code;
  end
  else if Code < $10000 then
    Result := Ord(Char(Code).ToLower)
  else
    Result := Code;
end;

function UpperOf(Code: Integer): Integer;
begin
  if Code < $10000 then
    Result := Ord(Char(Code).ToUpper)
  else
    Result := Code;
end;

function Between(Code: Integer; First, Last: Char): Boolean;
begin
  Result := (Code >= Ord(First)) and (Code <= Ord(Last));
end;

function IsAlpha(Code: Integer): Boolean;
begin
  Result := Between(Code, 'a', 'z') or Between(Code, 'A', 'Z');
end;

function IsDigit(Code: Integer): Boolean;
begin
  Result := Between(Code, '0', '9');
end;

function IsPrintable(Code: Integer): Boolean;
begin
  Result := ((Code >= 32) and (Code < 127)) or (Code >= 160);
end;

function IsFileChar(Code: Integer): Boolean;
begin
  Result := IsAlpha(Code) or IsDigit(Code) or (Code >= 160) or
      ((Code < 128) and (Pos(Char(Code), '/.-_+,#$%~=') > 0));
end;

function TestOfLetter(Letter: Char): TCharTest;
begin
  case Letter of
    's': Result := function(C: Integer): Boolean
    begin
      Result := (C = 32) or (C = 9)
    end;
    'd': Result := function(C: Integer): Boolean
    begin
      Result := IsDigit(C)
    end;
    'w': Result := function(C: Integer): Boolean
    begin
      Result := IsAlpha(C) or IsDigit(C) or (C = 95)
    end;
    'h': Result := function(C: Integer): Boolean
    begin
      Result := IsAlpha(C) or (C = 95)
    end;
    'a': Result := function(C: Integer): Boolean
    begin
      Result := IsAlpha(C)
    end;
    'l': Result := function(C: Integer): Boolean
    begin
      Result := Between(C, 'a', 'z')
    end;
    'u': Result := function(C: Integer): Boolean
    begin
      Result := Between(C, 'A', 'Z')
    end;
    'o': Result := function(C: Integer): Boolean
    begin
      Result := Between(C, '0', '7')
    end;
    'x': Result := function(C: Integer): Boolean
    begin
      Result := IsDigit(C) or Between(C, 'a', 'f') or Between(C, 'A', 'F')
    end;
  else
    Result := nil;
  end;
end;

function SetOfLetter(Letter: Char): TPatternSet;
begin
  Result := nil;
  var Test: TCharTest := nil;
  var Negated := False;
  case Letter of
    // Without digits for the capital forms
    'i', 'k': Test := function(C: Integer): Boolean
    begin
      Result := IsWordChar(C)
    end;
    'I', 'K': Test := function(C: Integer): Boolean
    begin
      Result := IsWordChar(C) and not IsDigit(C)
    end;
    'f': Test := function(C: Integer): Boolean
    begin
      Result := IsFileChar(C)
    end;
    'F': Test := function(C: Integer): Boolean
    begin
      Result := IsFileChar(C) and not IsDigit(C)
    end;
    'p': Test := function(C: Integer): Boolean
    begin
      Result := IsPrintable(C)
    end;
    'P': Test := function(C: Integer): Boolean
    begin
      Result := IsPrintable(C) and not IsDigit(C)
    end;
  else
    begin
      Test := TestOfLetter(Letter.ToLower);
      Negated := Letter.IsUpper;
    end;
  end;
  if not Assigned(Test) then
    Exit;
  Result := TPatternSet.Create;
  Result.AddTest(Test);
  Result.Seal(Negated, False);
end;

function TestOfName(const Name: string): TCharTest;
begin
  case Name of
    'alpha': Result := function(C: Integer): Boolean
    begin
      Result := IsAlpha(C)
    end;
    'digit': Result := function(C: Integer): Boolean
    begin
      Result := IsDigit(C)
    end;
    'alnum': Result := function(C: Integer): Boolean
    begin
      Result := IsAlpha(C) or IsDigit(C)
    end;
    'lower': Result := function(C: Integer): Boolean
    begin
      Result := Between(C, 'a', 'z') or ((C >= 128) and (UpperOf(C) <> C))
    end;
    'upper': Result := function(C: Integer): Boolean
    begin
      Result := Between(C, 'A', 'Z') or ((C >= 128) and (LowerOf(C) <> C))
    end;
    'punct': Result := function(C: Integer): Boolean
    begin
      Result := (C > 32) and (C < 127) and not IsAlpha(C) and not IsDigit(C)
    end;
    'space': Result := function(C: Integer): Boolean
    begin
      Result := (C = 32) or ((C >= 9) and (C <= 13))
    end;
    'blank': Result := function(C: Integer): Boolean
    begin
      Result := (C = 32) or (C = 9)
    end;
    'xdigit': Result := function(C: Integer): Boolean
    begin
      Result := IsDigit(C) or Between(C, 'a', 'f') or Between(C, 'A', 'F')
    end;
    'cntrl': Result := function(C: Integer): Boolean
    begin
      Result := (C < 32) or (C = 127)
    end;
    'print': Result := function(C: Integer): Boolean
    begin
      Result := IsPrintable(C)
    end;
    'graph': Result := function(C: Integer): Boolean
    begin
      Result := (C > 32) and (C < 127)
    end;
    'return': Result := function(C: Integer): Boolean
    begin
      Result := C = 13
    end;
    'tab': Result := function(C: Integer): Boolean
    begin
      Result := C = 9
    end;
    'escape': Result := function(C: Integer): Boolean
    begin
      Result := C = 27
    end;
    'backspace': Result := function(C: Integer): Boolean
    begin
      Result := C = 8
    end;
    'ident', 'keyword': Result := function(C: Integer): Boolean
    begin
      Result := IsWordChar(C)
    end;
    'fname': Result := function(C: Integer): Boolean
    begin
      Result := IsFileChar(C)
    end;
  else
    Result := nil;
  end;
end;

procedure TPatternSet.AddRange(First, Last: Integer);
begin
  FRanges := FRanges + [First, Last];
end;

procedure TPatternSet.AddTest(const Test: TCharTest);
begin
  FTests := FTests + [Test];
end;

function TPatternSet.Search(Code: Integer): Boolean;
begin
  for var I := 0 to Length(FRanges) div 2 - 1 do
    if (Code >= FRanges[I * 2]) and (Code <= FRanges[I * 2 + 1]) then
      Exit(True);
  for var Test in FTests do
    if Test(Code) then
      Exit(True);
  Result := False;
end;

procedure TPatternSet.Seal(Negated, IgnoreCase: Boolean);
begin
  FNegated := Negated;
  FIgnoreCase := IgnoreCase;
  for var Code := 0 to 255 do
  begin
    var Found := Search(Code);
    if IgnoreCase and not Found then
      Found := Search(LowerOf(Code)) or Search(UpperOf(Code));
    FLow[Code] := Found <> Negated;
  end;
  FSealed := True;
end;

function TPatternSet.Has(Code: Integer): Boolean;
begin
  if Code < 256 then
    Exit(FLow[Code]);
  Result := Search(Code);
  if FIgnoreCase and not Result then
    Result := Search(LowerOf(Code)) or Search(UpperOf(Code));
  Result := Result <> FNegated;
end;

end.
