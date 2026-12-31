unit Puyvim.Core.Regex.Syntax;

// Reads the patterns of Vim into a tree. The four levels of magic (`\v`, `\m`, `\M` and `\V`) differ only in which characters
// need a backslash, so NextToken takes care of them and nothing else has to know.

interface

uses
  Puyvim.Core.Regex.CharSets,
  System.SysUtils;

type
  EPatternError = class(Exception);

  TNodeKind = (
    Empty,
    Literal,
    AnyChar,
    CharSet,
    Newline,
    Sequence,
    Choice,
    Both,
    Group,
    Multi,
    LineStart,
    LineEnd,
    FileStart,
    FileEnd,
    WordStart,
    WordEnd,
    MatchStart,
    MatchEnd,
    Look,
    BackReference,
    AtCursor,
    InVisual,
    AtLine,
    AtCol,
    AtCell
  );

  TLookKind = (Ahead, NotAhead, Behind, NotBehind, Atomic);

  TNode = class(TRefObject)
    Kind: TNodeKind;
    Children: TArray<TNode>;
    // The set of CharSet
    Chars: TPatternSet;
    // The character of Literal; the number of Group (0 for one that does not count) and BackReference; the number of AtLine
    // and the like
    Value: Integer;
    // The bounds of Multi. For AtLine and the like, Min is -1, 0 or 1 for `<`, `=` and `>`
    Min: Integer;
    Max: Integer;
    Greedy: Boolean;
    Look: TLookKind;
    // For AnyChar: whether it takes the end of a line, too
    WithNewline: Boolean;
    constructor Create(AKind: TNodeKind; AValue: Integer = 0);
  end;

  TPatternTree = record
    Root: TNode;
    GroupCount: Integer;
    IgnoreCase: Boolean;
  end;

const
  Unlimited = MaxInt;

// LastReplacement is what `~` stands for
function ParsePattern(
  const Text: string;
  IgnoreCase: Boolean;
  const LastReplacement: string
): TPatternTree;
// Whether 'smartcase' takes the pattern as one with capital letters
function HasCapitals(const Text: string): Boolean;

implementation

uses
  Puyvim.Core.Chars.Widths,
  System.Math;

type
  TMagic = (Nothing, Little, Normal, Very);

  TToken = record
    Special: Boolean;
    Code: Integer;
    AtEnd: Boolean;
  end;

  TParser = class(TRefObject)
  private
    FText: string;
    FAt: Integer;
    FMagic: TMagic;
    FToken: TToken;
    FTokenStart: Integer;
    FGroups: Integer;
    FIgnoreCase: Boolean;
    FLastReplacement: string;
    FDepth: Integer;
    // Where `^` and `*` have or lose their meaning
    FAtBranchStart: Boolean;
    function IsSpecialAlone(C: Char): Boolean;
    procedure Next;
    function IsToken(C: Char): Boolean;
    function EndsBranch: Boolean;
    function DollarIsSpecial: Boolean;
    function ReadNumber(Base, MaxDigits: Integer): Integer;
    function ParseChoice: TNode;
    function ParseConcat: TNode;
    function ParseSequence: TNode;
    function ParseMulti(Atom: TNode): TNode;
    function ParseAtom: TNode;
    function ParseGroup(Counts: Boolean): TNode;
    function ParsePercent: TNode;
    function ParseUnderscore: TNode;
    function TryCollection(out Node: TNode): Boolean;
    function ParseOptionalSequence: TNode;
    function ParseEscapeInCollection(out Code: Integer): Boolean;
  public
    constructor Create(const Text: string; IgnoreCase: Boolean; const LastReplacement: string);
    function Parse: TPatternTree;
  end;

constructor TNode.Create(AKind: TNodeKind; AValue: Integer);
begin
  inherited Create;
  Kind := AKind;
  Value := AValue;
  Greedy := True;
end;

function HasCapitals(const Text: string): Boolean;
begin
  Result := False;
  var I := 1;
  while I <= Length(Text) do
  begin
    if Text[I] = '\' then
    begin
      Inc(I);
      if (I <= Length(Text)) and ((Text[I] = '_') or (Text[I] = '%')) then
        Inc(I);
    end
    else if Ord(Text[I]) <> LowerOf(Ord(Text[I])) then
      Exit(True);
    Inc(I);
  end;
end;

function ParsePattern(
  const Text: string;
  IgnoreCase: Boolean;
  const LastReplacement: string
): TPatternTree;
begin
  Result := TParser.Create(Text, IgnoreCase, LastReplacement).Parse;
end;

{ TParser }

constructor TParser.Create(const Text: string; IgnoreCase: Boolean; const LastReplacement: string);
begin
  inherited Create;
  FText := Text;
  FIgnoreCase := IgnoreCase;
  FLastReplacement := LastReplacement;
  FMagic := TMagic.Normal;
  FAtBranchStart := True;
end;

function TParser.Parse: TPatternTree;
begin
  // `\c` counts wherever it stands, also for the sets before it
  var I := 1;
  while I < Length(FText) do
  begin
    if FText[I] = '\' then
    begin
      if FText[I + 1] = 'c' then
        FIgnoreCase := True
      else if FText[I + 1] = 'C' then
        FIgnoreCase := False;
      Inc(I);
    end;
    Inc(I);
  end;
  Next;
  Result := Default(TPatternTree);
  Result.Root := ParseChoice;
  if not FToken.AtEnd then
    raise EPatternError.Create('E55: Unmatched \)');
  Result.GroupCount := FGroups;
  Result.IgnoreCase := FIgnoreCase;
end;

function TParser.IsSpecialAlone(C: Char): Boolean;
begin
  case FMagic of
    TMagic.Very:
      Result := (Ord(C) > 32) and (Ord(C) < 127) and not (C in ['0'..'9', 'a'..'z', 'A'..'Z', '_']);
    TMagic.Normal:
      Result := C in ['^', '$', '.', '*', '[', '~'];
    TMagic.Little:
      Result := C in ['^', '$'];
  else
    Result := C in ['^', '$'];
  end;
end;

procedure TParser.Next;
begin
  FToken := Default(TToken);
  while True do
  begin
    FTokenStart := FAt;
    if FAt >= Length(FText) then
    begin
      FToken.AtEnd := True;
      Exit;
    end;
    var C := FText[FAt + 1];
    if (C <> '\') or (FAt + 1 >= Length(FText)) then
    begin
      FToken.Code := CodePointAt(FText, FAt);
      Inc(FAt, IfThen(FToken.Code >= $10000, 2, 1));
      FToken.Special := (FToken.Code < 128) and IsSpecialAlone(C);
      Exit;
    end;
    C := FText[FAt + 2];
    Inc(FAt, 2);
    case C of
      'v': FMagic := TMagic.Very;
      'm': FMagic := TMagic.Normal;
      'M': FMagic := TMagic.Little;
      'V': FMagic := TMagic.Nothing;
      'c', 'C', 'Z': ;
    else
      begin
        FToken.Code := CodePointAt(FText, FAt - 1);
        if FToken.Code >= $10000 then
          Inc(FAt);
        FToken.Special := (FToken.Code < 128) and not IsSpecialAlone(C) and (C <> '\') and
            (C <> '/');
        Exit;
      end;
    end;
  end;
end;

function TParser.IsToken(C: Char): Boolean;
begin
  Result := FToken.Special and (FToken.Code = Ord(C));
end;

function TParser.EndsBranch: Boolean;
begin
  Result := FToken.AtEnd or IsToken('|') or IsToken('&') or IsToken(')');
end;

function TParser.DollarIsSpecial: Boolean;
begin
  if FMagic = TMagic.Very then
    Exit(True);
  var Rest := FText.Substring(FAt);
  while Rest.StartsWith('\c') or Rest.StartsWith('\C') or Rest.StartsWith('\Z') do
    Rest := Rest.Substring(2);
  Result := (Rest = '') or Rest.StartsWith('\|') or Rest.StartsWith('\&') or
      Rest.StartsWith('\)') or Rest.StartsWith('\n');
end;

function TParser.ReadNumber(Base, MaxDigits: Integer): Integer;
begin
  Result := 0;
  var Digits := 0;
  while (FAt < Length(FText)) and (Digits < MaxDigits) do
  begin
    var Digit := Pos(FText[FAt + 1].ToLower, '0123456789abcdef') - 1;
    if (Digit < 0) or (Digit >= Base) then
      Break;
    if Result < 100000000 then
      Result := Result * Base + Digit;
    Inc(FAt);
    Inc(Digits);
  end;
  if Digits = 0 then
    raise EPatternError.Create('E678: Invalid character after \%[dxouU]');
end;

function TParser.ParseChoice: TNode;
begin
  Inc(FDepth);
  if FDepth > 200 then
    raise EPatternError.Create('E51: Too many \(');
  Result := ParseConcat;
  if IsToken('|') then
  begin
    var Choice := TNode.Create(TNodeKind.Choice);
    Choice.Children := [Result];
    while IsToken('|') do
    begin
      Next;
      Choice.Children := Choice.Children + [ParseConcat];
    end;
    Result := Choice;
  end;
  Dec(FDepth);
end;

function TParser.ParseConcat: TNode;
begin
  Result := ParseSequence;
  while IsToken('&') do
  begin
    Next;
    var Both := TNode.Create(TNodeKind.Both);
    Both.Children := [Result, ParseSequence];
    Result := Both;
  end;
end;

function TParser.ParseSequence: TNode;
begin
  Result := TNode.Create(TNodeKind.Sequence);
  FAtBranchStart := True;
  while not EndsBranch do
  begin
    var Atom := ParseAtom;
    if Atom = nil then
      Continue;
    var StaysAtStart := (Atom.Kind = TNodeKind.LineStart) and FAtBranchStart;
    FAtBranchStart := False;
    while not StaysAtStart and FToken.Special and (Pos(Char(FToken.Code), '*+=?{@') > 0) do
    begin
      if (Atom.Kind = TNodeKind.Multi) and not IsToken('@') then
        raise EPatternError.Create('E61: Nested ' + Char(FToken.Code));
      Atom := ParseMulti(Atom);
    end;
    Result.Children := Result.Children + [Atom];
    // A star right after the caret is a star
    if StaysAtStart and IsToken('*') then
    begin
      Result.Children := Result.Children + [TNode.Create(TNodeKind.Literal, Ord('*'))];
      Next;
    end;
  end;
end;

function TParser.ParseMulti(Atom: TNode): TNode;
begin
  Result := TNode.Create(TNodeKind.Multi);
  Result.Children := [Atom];
  Result.Max := Unlimited;
  case Char(FToken.Code) of
    '*': ;
    '+':
      Result.Min := 1;
    '=', '?':
      Result.Max := 1;
    '@':
    begin
      // `\@123<=` limits how far to look back, which only makes it faster
      while (FAt < Length(FText)) and (FText[FAt + 1] in ['0'..'9']) do
        Inc(FAt);
      Result := TNode.Create(TNodeKind.Look);
      Result.Children := [Atom];
      var Rest := Copy(FText, FAt + 1, 2);
      if Rest.StartsWith('=') then
        Result.Look := TLookKind.Ahead
      else if Rest.StartsWith('!') then
        Result.Look := TLookKind.NotAhead
      else if Rest.StartsWith('>') then
        Result.Look := TLookKind.Atomic
      else if Rest = '<=' then
        Result.Look := TLookKind.Behind
      else if Rest = '<!' then
        Result.Look := TLookKind.NotBehind
      else
        raise EPatternError.Create('E59: Invalid character after \@');
      Inc(FAt, IfThen(Rest.StartsWith('<'), 2, 1));
    end;
    '{':
    begin
      if Copy(FText, FAt + 1, 1) = '-' then
      begin
        Result.Greedy := False;
        Inc(FAt);
      end;
      var HasDigits := False;
      var Numbers: array[0..1] of Integer := [-1, -1];
      var Index := 0;
      while (FAt < Length(FText)) and (FText[FAt + 1] <> '}') and (FText[FAt + 1] <> '\') do
      begin
        var C := FText[FAt + 1];
        if (C = ',') and (Index = 0) then
          Index := 1
        else if C in ['0'..'9'] then
        begin
          HasDigits := True;
          Numbers[Index] := Max(Numbers[Index], 0) * 10 + Ord(C) - 48;
        end
        else
          Break;
        Inc(FAt);
      end;
      if Copy(FText, FAt + 1, 2) = '\}' then
        Inc(FAt);
      if Copy(FText, FAt + 1, 1) <> '}' then
        raise EPatternError.Create('E554: Syntax error in \{...}');
      Inc(FAt);
      if HasDigits then
      begin
        if Numbers[0] >= 0 then
          Result.Min := Numbers[0];
        if Index = 0 then
          Result.Max := Result.Min
        else if Numbers[1] >= 0 then
          Result.Max := Numbers[1];
        if Result.Max < Result.Min then
        begin
          Result.Max := Result.Min;
          Result.Min := Numbers[1];
        end;
      end;
    end;
  end;
  Next;
end;

function TParser.ParseGroup(Counts: Boolean): TNode;
begin
  Result := TNode.Create(TNodeKind.Group);
  if Counts then
  begin
    if FGroups >= 9 then
      raise EPatternError.Create('E51: Too many \(');
    Inc(FGroups);
    Result.Value := FGroups;
  end;
  Next;
  Result.Children := [ParseChoice];
  if not IsToken(')') then
    raise EPatternError.Create('E54: Unmatched \(');
  FAtBranchStart := False;
end;

function TParser.ParseEscapeInCollection(out Code: Integer): Boolean;
begin
  // FAt is after the backslash
  Result := True;
  Code := Ord('\');
  if FAt >= Length(FText) then
    Exit;
  var C := FText[FAt + 1];
  Inc(FAt);
  case C of
    'e': Code := 27;
    't': Code := 9;
    'r': Code := 13;
    'b': Code := 8;
    'n': Result := False;
    '\', ']', '^', '-': Code := Ord(C);
    'd': Code := ReadNumber(10, 9);
    'o': Code := ReadNumber(8, 4);
    'x': Code := ReadNumber(16, 2);
    'u': Code := ReadNumber(16, 4);
    'U': Code := ReadNumber(16, 8);
  else
    // The backslash stands for itself
    Dec(FAt);
  end;
end;

function TParser.TryCollection(out Node: TNode): Boolean;
begin
  // FAt is after the `[`. Without an end, that is a normal character
  Node := nil;
  var Start := FAt;
  var Chars := TPatternSet.Create;
  var Negated := Copy(FText, FAt + 1, 1) = '^';
  if Negated then
    Inc(FAt);
  var First := True;
  var Last := -1;
  while True do
  begin
    if FAt >= Length(FText) then
    begin
      FAt := Start;
      Exit(False);
    end;
    var C := FText[FAt + 1];
    if (C = ']') and not First then
      Break;
    First := False;
    if (C = '[') and (Copy(FText, FAt + 2, 1) = ':') then
    begin
      var Close := FText.IndexOf(':]', FAt + 2);
      if Close > 0 then
      begin
        var Test := TestOfName(Copy(FText, FAt + 3, Close - FAt - 2));
        if Assigned(Test) then
        begin
          Chars.AddTest(Test);
          FAt := Close + 2;
          Last := -1;
          Continue;
        end;
      end;
    end;
    if (C = '-') and (Last >= 0) and (FAt + 1 < Length(FText)) and (FText[FAt + 2] <> ']') then
    begin
      Inc(FAt);
      var Final := CodePointAt(FText, FAt);
      Inc(FAt, IfThen(Final >= $10000, 2, 1));
      if (Final = Ord('\')) and not ParseEscapeInCollection(Final) then
        Final := 10;
      if Final < Last then
        raise EPatternError.Create('E944: Reverse range in character class');
      Chars.AddRange(Last, Final);
      Last := -1;
      Continue;
    end;
    var Code := CodePointAt(FText, FAt);
    Inc(FAt, IfThen(Code >= $10000, 2, 1));
    if (C = '\') and not ParseEscapeInCollection(Code) then
    begin
      Chars.WithNewline := True;
      Last := -1;
      Continue;
    end;
    Chars.AddRange(Code, Code);
    Last := Code;
  end;
  Inc(FAt);
  Chars.Seal(Negated, FIgnoreCase);
  Node := TNode.Create(TNodeKind.CharSet);
  Node.Chars := Chars;
  Result := True;
end;

function TParser.ParseOptionalSequence: TNode;
begin
  // `\%[abc]` is `\%(a\%(b\%(c\)\?\)\?\)\?`
  Next;
  var Atoms: TArray<TNode> := nil;
  while not (FToken.Code = Ord(']')) or FToken.AtEnd do
  begin
    if FToken.AtEnd then
      raise EPatternError.Create('E69: Missing ] after \%[');
    Atoms := Atoms + [ParseAtom];
  end;
  if Length(Atoms) = 0 then
    raise EPatternError.Create('E70: Empty \%[]');
  Result := nil;
  for var I := High(Atoms) downto 0 do
  begin
    var Sequence := TNode.Create(TNodeKind.Sequence);
    Sequence.Children := [Atoms[I]];
    if Result <> nil then
      Sequence.Children := Sequence.Children + [Result];
    Result := TNode.Create(TNodeKind.Multi);
    Result.Children := [Sequence];
    Result.Max := 1;
  end;
end;

function TParser.ParsePercent: TNode;
begin
  // FAt is after the `%`
  if FAt >= Length(FText) then
    raise EPatternError.Create('E71: Invalid character after \%');
  var C := FText[FAt + 1];
  Inc(FAt);
  case C of
    '^': Result := TNode.Create(TNodeKind.FileStart);
    '$': Result := TNode.Create(TNodeKind.FileEnd);
    '#': Result := TNode.Create(TNodeKind.AtCursor);
    'V': Result := TNode.Create(TNodeKind.InVisual);
    '(': Result := ParseGroup(False);
    '[': Result := ParseOptionalSequence;
    'd': Result := TNode.Create(TNodeKind.Literal, ReadNumber(10, 9));
    'o': Result := TNode.Create(TNodeKind.Literal, ReadNumber(8, 4));
    'x': Result := TNode.Create(TNodeKind.Literal, ReadNumber(16, 2));
    'u': Result := TNode.Create(TNodeKind.Literal, ReadNumber(16, 4));
    'U': Result := TNode.Create(TNodeKind.Literal, ReadNumber(16, 8));
    '<', '>', '0'..'9':
    begin
      var Side := 0;
      if C = '<' then
        Side := -1
      else if C = '>' then
        Side := 1
      else
        Dec(FAt);
      var Number := ReadNumber(10, 9);
      var Unit_ := Copy(FText, FAt + 1, 1);
      Inc(FAt);
      case Unit_ of
        'l': Result := TNode.Create(TNodeKind.AtLine, Number);
        'c': Result := TNode.Create(TNodeKind.AtCol, Number);
        'v': Result := TNode.Create(TNodeKind.AtCell, Number);
      else
        raise EPatternError.Create('E71: Invalid character after \%');
      end;
      Result.Min := Side;
    end;
  else
    raise EPatternError.Create('E71: Invalid character after \%');
  end;
end;

function TParser.ParseUnderscore: TNode;
begin
  if FAt >= Length(FText) then
    raise EPatternError.Create('E63: Invalid use of \_');
  var C := FText[FAt + 1];
  Inc(FAt);
  case C of
    '^':
      Exit(TNode.Create(TNodeKind.LineStart));
    '$':
      Exit(TNode.Create(TNodeKind.LineEnd));
    '.':
    begin
      Result := TNode.Create(TNodeKind.AnyChar);
      Result.WithNewline := True;
      Exit;
    end;
    '[':
      if TryCollection(Result) then
      begin
        Result.Chars.WithNewline := True;
        Exit;
      end;
  else
    begin
      var Chars := SetOfLetter(C);
      if Chars <> nil then
      begin
        Chars.WithNewline := True;
        Result := TNode.Create(TNodeKind.CharSet);
        Result.Chars := Chars;
        Exit;
      end;
    end;
  end;
  raise EPatternError.Create('E63: Invalid use of \_');
end;

function TParser.ParseAtom: TNode;
begin
  Result := nil;
  var Code := FToken.Code;
  if not FToken.Special then
    Result := TNode.Create(TNodeKind.Literal, Code)
  else
    case Char(Code) of
      '^':
        if FAtBranchStart or (FMagic = TMagic.Very) then
          Result := TNode.Create(TNodeKind.LineStart)
        else
          Result := TNode.Create(TNodeKind.Literal, Code);
      '$':
        if DollarIsSpecial then
          Result := TNode.Create(TNodeKind.LineEnd)
        else
          Result := TNode.Create(TNodeKind.Literal, Code);
      '.': Result := TNode.Create(TNodeKind.AnyChar);
      '<': Result := TNode.Create(TNodeKind.WordStart);
      '>': Result := TNode.Create(TNodeKind.WordEnd);
      '(': Result := ParseGroup(True);
      '%': Result := ParsePercent;
      '_': Result := ParseUnderscore;
      '[':
        if not TryCollection(Result) then
          Result := TNode.Create(TNodeKind.Literal, Code);
      'n':
      begin
        Result := TNode.Create(TNodeKind.Newline);
        Next;
        // A caret after it has its meaning again
        if FToken.Special and (FToken.Code = Ord('^')) then
          FAtBranchStart := True;
        if FAtBranchStart then
        begin
          var Sequence := TNode.Create(TNodeKind.Sequence);
          Sequence.Children := [Result, TNode.Create(TNodeKind.LineStart)];
          Result := Sequence;
          Next;
        end;
        Exit;
      end;
      'e': Result := TNode.Create(TNodeKind.Literal, 27);
      't': Result := TNode.Create(TNodeKind.Literal, 9);
      'r': Result := TNode.Create(TNodeKind.Literal, 13);
      'b': Result := TNode.Create(TNodeKind.Literal, 8);
      '1'..'9':
      begin
        if Code - 48 > FGroups then
          raise EPatternError.Create('E65: Illegal back reference');
        Result := TNode.Create(TNodeKind.BackReference, Code - 48);
      end;
      'z':
      begin
        case Copy(FText, FAt + 1, 1) of
          's': Result := TNode.Create(TNodeKind.MatchStart);
          'e': Result := TNode.Create(TNodeKind.MatchEnd);
        else
          raise EPatternError.Create('E68: Invalid character after \z');
        end;
        Inc(FAt);
      end;
      '~':
      begin
        Result := TNode.Create(TNodeKind.Sequence);
        for var C in FLastReplacement do
          Result.Children := Result.Children + [TNode.Create(TNodeKind.Literal, Ord(C))];
      end;
      '*':
        if FAtBranchStart then
          Result := TNode.Create(TNodeKind.Literal, Code)
        else
          raise EPatternError.Create('E61: Nested *');
      '+', '=', '?', '{', '@':
        raise EPatternError.Create(
          'E64: ' + IfThen(FMagic = TMagic.Very, '', '\') + Char(Code) + ' follows nothing'
        );
    else
      begin
        var Chars: TPatternSet := nil;
        if Char(Code) in ['a'..'z', 'A'..'Z'] then
          Chars := SetOfLetter(Char(Code));
        if Chars = nil then
          Result := TNode.Create(TNodeKind.Literal, Code)
        else
        begin
          Result := TNode.Create(TNodeKind.CharSet);
          Result.Chars := Chars;
        end;
      end;
    end;
  Next;
end;

end.
