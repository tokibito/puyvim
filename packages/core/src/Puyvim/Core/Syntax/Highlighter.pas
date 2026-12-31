unit Puyvim.Core.Syntax.Highlighter;

// Gives the roles of the characters of a buffer. The state at the end of each line is kept, so that after a change only the lines
// are looked at again that can have become different.

interface

uses
  Puyvim.Core.Syntax.Languages,
  Puyvim.Core.Syntax.Roles,
  Puyvim.Core.Text.Buffer,
  Puyvim.Core.Text.Positions,
  System.Generics.Collections;

type
  THighlighter = class
  private
    FBuffer: TBuffer;
    FSyntax: TSyntax;
    FListener: Integer;
    // The state at the end of each line; -1 when it is not known
    FEnds: TList<Integer>;
    FRoles: TList<TArray<TRole>>;
    // All lines before it are done
    FNext: Integer;
    // After a change: the lines from here on are still right when the state before them comes out as FOldEnd
    FBehind: Integer;
    FOldEnd: Integer;
    // The lines before this one were done before the change
    FDoneTo: Integer;
    // A state is the list of the open regions
    FStates: TList<TArray<TSyntaxRule>>;
    FStateIds: TDictionary<string, Integer>;
    FLine: TTextLines;
    FGuessed: TDictionary<Integer, TArray<TRole>>;
    procedure Changed(First, OldCount, NewCount: Integer);
    function StateOf(const Regions: TArray<TSyntaxRule>): Integer;
    function Work(Line, StartState: Integer; out Roles: TArray<TRole>): Integer;
    procedure DoneOne(NewEnd: Integer);
    procedure Guess(Line: Integer);
  public
    // Longer lines get no colors behind this column
    MaxColumn: Integer;
    // Whether the operators and the tabs are shown in a color
    ShowsOperators: Boolean;
    constructor Create(const Buffer: TBuffer; const Syntax: TSyntax);
    destructor Destroy; override;
    function RolesOf(Line: Integer): TArray<TRole>;
    // Goes on with the lines that are not done. False when there are none left
    function Advance(Lines: Integer): Boolean;
    // How many lines were looked at; for tests
    property LinesDone: Integer read FNext;
  end;

implementation

uses
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Regex.Syntax,
  System.Math,
  System.SysUtils;

const
  // So many lines are done at once; further away the state is guessed first
  NearLines = 2000;
  GuessBefore = 200;

constructor THighlighter.Create(const Buffer: TBuffer; const Syntax: TSyntax);
begin
  inherited Create;
  FBuffer := Buffer;
  FSyntax := Syntax;
  MaxColumn := 3000;
  FEnds := TList<Integer>.Create;
  FRoles := TList<TArray<TRole>>.Create;
  for var I := 1 to Buffer.LineCount do
  begin
    FEnds.Add(-1);
    FRoles.Add(nil);
  end;
  FNext := 1;
  FStates := TList<TArray<TSyntaxRule>>.Create;
  FStates.Add(nil);
  FStateIds := TDictionary<string, Integer>.Create;
  FStateIds.Add('', 0);
  FLine := TTextLines.Create(['']);
  FGuessed := TDictionary<Integer, TArray<TRole>>.Create;
  FListener := Buffer.Listen(
    procedure(First, OldCount, NewCount: Integer)
    begin
      Changed(First, OldCount, NewCount);
    end
  );
end;

destructor THighlighter.Destroy;
begin
  FBuffer.Unlisten(FListener);
  FEnds.Free;
  FRoles.Free;
  FStates.Free;
  FStateIds.Free;
  FLine.Free;
  FGuessed.Free;
  inherited;
end;

procedure THighlighter.Changed(First, OldCount, NewCount: Integer);
begin
  FGuessed.Clear;
  var OldEnd := 0;
  if First + OldCount > 1 then
    OldEnd := FEnds[First + OldCount - 2];
  var Common := Min(OldCount, NewCount);
  if OldCount > Common then
  begin
    FEnds.DeleteRange(First - 1 + Common, OldCount - Common);
    FRoles.DeleteRange(First - 1 + Common, OldCount - Common);
  end
  else if NewCount > Common then
  begin
    var Ends: TArray<Integer> := nil;
    SetLength(Ends, NewCount - Common);
    var Roles: TArray<TArray<TRole>> := nil;
    SetLength(Roles, NewCount - Common);
    FEnds.InsertRange(First - 1 + Common, Ends);
    FRoles.InsertRange(First - 1 + Common, Roles);
  end;
  for var I := First - 1 to First + NewCount - 2 do
    FEnds[I] := -1;
  // A buffer always has a line
  while FEnds.Count < FBuffer.LineCount do
  begin
    FEnds.Add(-1);
    FRoles.Add(nil);
  end;
  while FEnds.Count > FBuffer.LineCount do
  begin
    FEnds.Delete(FEnds.Count - 1);
    FRoles.Delete(FRoles.Count - 1);
  end;
  var Shift := NewCount - OldCount;
  if FBehind > 0 then
  begin
    // An earlier change is not worked in yet: one area for both
    if First + OldCount > FBehind then
    begin
      FBehind := First + NewCount;
      FOldEnd := OldEnd;
    end
    else
      Inc(FBehind, Shift);
    if FDoneTo >= First + OldCount then
      Inc(FDoneTo, Shift)
    else
      FDoneTo := Min(FDoneTo, First);
    FNext := Min(FNext, First);
  end
  else if First < FNext then
  begin
    FDoneTo := Max(First, FNext + Shift);
    FBehind := First + NewCount;
    FOldEnd := OldEnd;
    // What came behind the known lines is not known
    if FBehind > FDoneTo then
      FBehind := 0;
    FNext := First;
  end;
end;

function THighlighter.StateOf(const Regions: TArray<TSyntaxRule>): Integer;
begin
  var Key := '';
  for var Region in Regions do
    for var I := 0 to High(FSyntax.Rules) do
      if FSyntax.Rules[I] = Region then
        Key := Key + Char(I + 1);
  if FStateIds.TryGetValue(Key, Result) then
    Exit;
  Result := FStates.Count;
  FStates.Add(Regions);
  FStateIds.Add(Key, Result);
end;

function THighlighter.Work(Line, StartState: Integer; out Roles: TArray<TRole>): Integer;
begin
  var Text := FBuffer.LineAt(Line);
  Roles := nil;
  SetLength(Roles, Length(Text));
  var Regions := FStates[Max(0, StartState)];
  var Limit := Length(Text);
  if Limit > MaxColumn then
  begin
    Limit := MaxColumn;
    Text := Text.Substring(0, Limit);
  end;
  FLine.SetSingle(Text);
  var Region: TSyntaxRule := nil;
  if Regions <> nil then
    Region := Regions[High(Regions)];
  var Context := FSyntax.ContextOf(Region);
  var Match := Default(TMatch);
  var Col := 0;
  // The state changes at most twice without a step forward: a guard against rules that match nothing
  var Idle := 0;
  try
    while Col <= Limit do
    begin
      if Region <> nil then
      begin
        var Role := Region.Role;
        if (Region.Skip <> nil) and (Col < Limit) and Region.Skip.CanStartWith(Text[Col + 1]) and
            Region.Skip.MatchAt(FLine, 1, Col, Match) and
            (Match.Whole.Last.Col > Col) then
        begin
          for var I := Col to Match.Whole.Last.Col - 1 do
            Roles[I] := Role;
          Col := Match.Whole.Last.Col;
          Continue;
        end;
        if Region.Stop.MatchAt(FLine, 1, Col, Match) and (Idle < 10) then
        begin
          if Region.HasEndRole then
            Role := Region.EndRole;
          for var I := Col to Match.Whole.Last.Col - 1 do
            Roles[I] := Role;
          if Match.Whole.Last.Col = Col then
            Inc(Idle)
          else
            Idle := 0;
          Col := Match.Whole.Last.Col;
          Regions := Copy(Regions, 0, High(Regions));
          Region := nil;
          if Regions <> nil then
            Region := Regions[High(Regions)];
          Context := FSyntax.ContextOf(Region);
          Continue;
        end;
      end;
      if Col >= Limit then
        Break;
      var C := Text[Col + 1];
      var Base := TRole.Plain;
      if Region <> nil then
        Base := Region.Role;
      // Words come before the rules, so that `if (` is not a function
      if Context.HasWords and FSyntax.IsWordPart(C) and
          ((Col = 0) or not FSyntax.IsWordPart(Text[Col])) then
      begin
        var Stop := Col;
        while (Stop < Limit) and FSyntax.IsWordPart(Text[Stop + 1]) do
          Inc(Stop);
        var Role := TRole.Plain;
        if FSyntax.TryWord(Copy(Text, Col + 1, Stop - Col), Role) then
        begin
          for var I := Col to Stop - 1 do
            Roles[I] := Role;
          Col := Stop;
          Idle := 0;
          Continue;
        end;
      end;
      var Found := False;
      for var Rule in Context.ByFirst[Min(Ord(C), 128)] do
      begin
        if (Rule.Role = TRole.Operator_) and not ShowsOperators and not Rule.IsRegion then
          Continue;
        if not Rule.Start.MatchAt(FLine, 1, Col, Match) or (Match.Whole.Last.Col <= Col) then
          Continue;
        var Role := Rule.Role;
        if Rule.HasEndRole then
          Role := Rule.EndRole;
        for var I := Col to Match.Whole.First.Col - 1 do
          Roles[I] := Base;
        for var I := Match.Whole.First.Col to Match.Whole.Last.Col - 1 do
          Roles[I] := Role;
        Col := Match.Whole.Last.Col;
        if Rule.IsRegion and (Length(Regions) < 50) then
        begin
          Regions := Regions + [Rule];
          Region := Rule;
          Context := FSyntax.ContextOf(Region);
        end;
        Found := True;
        Idle := 0;
        Break;
      end;
      if Found then
        Continue;
      if (Region <> nil) and Region.IsNested and Region.Start.MatchAt(FLine, 1, Col, Match) and
          (Match.Whole.Last.Col > Col) and (Length(Regions) < 50) then
      begin
        for var I := Col to Match.Whole.Last.Col - 1 do
          Roles[I] := Region.Role;
        Col := Match.Whole.Last.Col;
        Regions := Regions + [Region];
        Continue;
      end;
      // The rest of a word has nothing new
      if FSyntax.IsWordPart(C) and (Region = nil) then
        while (Col < Limit) and FSyntax.IsWordPart(Text[Col + 1]) do
          Inc(Col)
      else
      begin
        Roles[Col] := Base;
        Inc(Col);
      end;
      Idle := 0;
    end;
  except
    // A rule that takes too long is given up for this line
    on EPatternError do
      Regions := FStates[Max(0, StartState)];
  end;
  // Regions that cannot go on
  while (Regions <> nil) and Regions[High(Regions)].IsOneLine do
    Regions := Copy(Regions, 0, High(Regions));
  Result := StateOf(Regions);
end;

procedure THighlighter.DoneOne(NewEnd: Integer);
begin
  var Line := FNext;
  var OldEnd := FEnds[Line - 1];
  FEnds[Line - 1] := NewEnd;
  Inc(FNext);
  if FBehind = 0 then
    Exit;
  if FNext > FBehind then
  begin
    // This line was right for the old state, so its old end is what to compare with
    FBehind := FNext;
    FOldEnd := OldEnd;
  end;
  if FNext = FBehind then
  begin
    if NewEnd = FOldEnd then
    begin
      FNext := Max(FNext, FDoneTo);
      FBehind := 0;
    end
    else if FNext >= FDoneTo then
      FBehind := 0;
  end;
end;

procedure THighlighter.Guess(Line: Integer);
begin
  var State := 0;
  for var I := Max(1, Line - GuessBefore) to Min(FBuffer.LineCount, Line + 100) do
  begin
    var Roles: TArray<TRole> := nil;
    State := Work(I, State, Roles);
    if I >= Line then
      FGuessed.AddOrSetValue(I, Roles);
  end;
end;

function THighlighter.RolesOf(Line: Integer): TArray<TRole>;
begin
  if (Line < 1) or (Line > FEnds.Count) then
    Exit(nil);
  if Line - FNext > NearLines then
  begin
    if not FGuessed.ContainsKey(Line) then
      Guess(Line);
    Exit(FGuessed[Line]);
  end;
  while FNext <= Line do
    Advance(1);
  Result := FRoles[Line - 1];
end;

function THighlighter.Advance(Lines: Integer): Boolean;
begin
  for var I := 1 to Lines do
  begin
    if FNext > FEnds.Count then
      Exit(False);
    var Start := 0;
    if FNext > 1 then
      Start := FEnds[FNext - 2];
    var Roles: TArray<TRole> := nil;
    var Line := FNext;
    var NewEnd := Work(Line, Start, Roles);
    FRoles[Line - 1] := Roles;
    DoneOne(NewEnd);
  end;
  Result := FNext <= FEnds.Count;
  if not Result then
    FGuessed.Clear;
end;

end.
