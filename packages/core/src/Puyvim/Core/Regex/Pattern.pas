unit Puyvim.Core.Regex.Pattern;

// Matches the patterns of Vim. The tree of Regex.Syntax becomes a small program that a backtracking machine runs, with a stack of
// its own, so that a long line cannot exhaust the stack of calls.

interface

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Regex.CharSets,
  Puyvim.Core.Regex.Syntax,
  Puyvim.Core.Text.Positions;

type
  TSpan = record
    First: TPos;
    // After the last character
    Last: TPos;
    function IsSet: Boolean;
  end;

  TMatch = record
    // Whole is what \zs and \ze leave
    Whole: TSpan;
    Groups: array[0..9] of TSpan;
    function IsEmpty: Boolean;
  end;

  // What a pattern may ask about the editor
  TPatternContext = record
    Cursor: TPos;
    Widths: TCharWidths;
    TabWidth: Integer;
    InVisual: reference to function(const Pos: TPos): Boolean;
  end;

  TOpcode = (
    Literal,
    LiteralFold,
    Any,
    OneOf,
    Newline,
    Save,
    Split,
    Jump,
    Repeat_,
    LoopStart,
    LoopNext,
    LoopEnter,
    LineStart,
    LineEnd,
    FileStart,
    FileEnd,
    WordStart,
    WordEnd,
    Look,
    BackReference,
    AtCursor,
    InVisual,
    AtNumber,
    Matched
  );

  TInstruction = record
    Code: TOpcode;
    A: Integer;
    B: Integer;
    Min: Integer;
    Max: Integer;
    Greedy: Boolean;
    Chars: TPatternSet;
  end;

  TPattern = class(TRefObject)
  private
    FProgram: TArray<TInstruction>;
    FCount: Integer;
    FRegisters: Integer;
    FIgnoreCase: Boolean;
    FText: string;
    // The characters a match can start with; 128 stands for all that are not ASCII
    FFirst: array[0..128] of Boolean;
    FAnyFirst: Boolean;
    FFirstLiteral: Char;
    FAnchored: Boolean;
    FSource: TLineSource;
    FLines: Integer;
    FSlots: TArray<Integer>;
    FStack: TArray<Integer>;
    FSteps: Integer;
    function Emit(Code: TOpcode; A: Integer = 0; B: Integer = 0): Integer;
    procedure Generate(const Node: TNode);
    procedure GenerateMulti(const Node: TNode);
    function CollectFirst(const Node: TNode): Boolean;
    function OneCharAt(const Instruction: TInstruction; const Line: string; Col: Integer): Boolean;
    function Run(Start: Integer; const From: TPos; StackBase: Integer; out Last: TPos): Boolean;
    function RunLook(
      const Instruction: TInstruction;
      Start: Integer;
      const At: TPos;
      StackBase: Integer;
      out Last: TPos
    ): Boolean;
    function CheckNumber(const Instruction: TInstruction; const At: TPos): Boolean;
  public
    Context: TPatternContext;
    // How much work a search may take before it gives up with EPatternError
    MaxSteps: Integer;
    constructor Create(const Text: string; IgnoreCase: Boolean; const LastReplacement: string = '');
    // Whether there is a match that starts right here
    function MatchAt(const Source: TLineSource; Line, Col: Integer; out Match: TMatch): Boolean;
    // The first match that starts in this line at FromCol or later
    function FindInLine(
      const Source: TLineSource;
      Line, FromCol: Integer;
      out Match: TMatch
    ): Boolean;
    function CanStartWith(C: Char): Boolean;
    property Text: string read FText;
  end;

implementation

uses
  System.Math,
  System.SysUtils;

const
  SlotStart = 20;
  SlotEnd = 22;
  SlotLoops = 24;
  // Entries of the stack: what to do, and four values
  EntrySize = 5;
  EntryChoice = 0;
  EntryRestore = 1;
  EntryShrink = 2;
  EntryGrow = 3;

function TSpan.IsSet: Boolean;
begin
  Result := First.Line > 0;
end;

function TMatch.IsEmpty: Boolean;
begin
  Result := Whole.First.IsSame(Whole.Last);
end;

{ TPattern: from the tree to the program }

constructor TPattern.Create(const Text: string; IgnoreCase: Boolean; const LastReplacement: string);
begin
  inherited Create;
  FText := Text;
  MaxSteps := 20000000;
  Context.TabWidth := 8;
  var Tree := ParsePattern(Text, IgnoreCase, LastReplacement);
  FIgnoreCase := Tree.IgnoreCase;
  FRegisters := SlotLoops;
  Emit(TOpcode.Save, 0);
  Generate(Tree.Root);
  Emit(TOpcode.Save, 2);
  Emit(TOpcode.Matched);
  SetLength(FSlots, FRegisters);
  SetLength(FStack, 1000);
  if CollectFirst(Tree.Root) then
    FAnyFirst := True;
  if (Length(Tree.Root.Children) > 0) and (Tree.Root.Kind = TNodeKind.Sequence) then
  begin
    var Head := Tree.Root.Children[0];
    FAnchored := Head.Kind = TNodeKind.LineStart;
    if (Head.Kind = TNodeKind.Literal) and (Head.Value < $10000) and not FIgnoreCase then
      FFirstLiteral := Char(Head.Value);
  end;
end;

function TPattern.CanStartWith(C: Char): Boolean;
begin
  Result := FAnyFirst or FFirst[Min(Ord(C), 128)];
end;

// Adds what Node can start with. True when it can be empty
function TPattern.CollectFirst(const Node: TNode): Boolean;
begin
  Result := False;
  case Node.Kind of
    TNodeKind.Literal:
    begin
      FFirst[Min(Node.Value, 128)] := True;
      if FIgnoreCase then
      begin
        FFirst[Min(LowerOf(Node.Value), 128)] := True;
        if Node.Value < 128 then
          FFirst[Ord(Char(Node.Value).ToUpper)] := True;
        // Some letters outside ASCII are the capitals of letters in it
        FFirst[128] := True;
      end;
    end;
    TNodeKind.Newline:
      FAnyFirst := True;
    TNodeKind.AnyChar:
    begin
      for var I := 0 to 128 do
        FFirst[I] := True;
      if Node.WithNewline then
        FAnyFirst := True;
    end;
    TNodeKind.CharSet:
    begin
      for var I := 0 to 127 do
        if Node.Chars.Has(I) then
          FFirst[I] := True;
      FFirst[128] := True;
      if Node.Chars.WithNewline then
        FAnyFirst := True;
    end;
    TNodeKind.Sequence:
    begin
      for var Child in Node.Children do
        if not CollectFirst(Child) then
          Exit(False);
      Result := True;
    end;
    TNodeKind.Choice:
      for var Child in Node.Children do
        if CollectFirst(Child) then
          Result := True;
    TNodeKind.Both:
      Result := CollectFirst(Node.Children[1]);
    TNodeKind.Group:
      Result := CollectFirst(Node.Children[0]);
    TNodeKind.Multi:
      Result := CollectFirst(Node.Children[0]) or (Node.Min = 0);
    TNodeKind.Look:
      if Node.Look = TLookKind.Atomic then
        Result := CollectFirst(Node.Children[0])
      else
        Result := True;
  else
    Result := True;
  end;
end;

function TPattern.Emit(Code: TOpcode; A, B: Integer): Integer;
begin
  if FCount >= Length(FProgram) then
    SetLength(FProgram, Max(16, FCount * 2));
  Result := FCount;
  FProgram[Result] := Default(TInstruction);
  FProgram[Result].Code := Code;
  FProgram[Result].A := A;
  FProgram[Result].B := B;
  Inc(FCount);
end;

procedure TPattern.Generate(const Node: TNode);
begin
  case Node.Kind of
    TNodeKind.Empty: ;
    TNodeKind.Literal:
      if Node.Value = 10 then
        // A line break in a string that is searched as one line
        Emit(TOpcode.Literal, 10)
      else if FIgnoreCase then
        Emit(TOpcode.LiteralFold, LowerOf(Node.Value))
      else
        Emit(TOpcode.Literal, Node.Value);
    TNodeKind.AnyChar:
      Emit(TOpcode.Any, Ord(Node.WithNewline));
    TNodeKind.CharSet:
    begin
      var At := Emit(TOpcode.OneOf, Ord(Node.Chars.WithNewline));
      FProgram[At].Chars := Node.Chars;
    end;
    TNodeKind.Newline:
      Emit(TOpcode.Newline);
    TNodeKind.Sequence:
      for var Child in Node.Children do
        Generate(Child);
    TNodeKind.Choice:
    begin
      var Ends: TArray<Integer> := nil;
      for var I := 0 to High(Node.Children) do
      begin
        if I = High(Node.Children) then
          Generate(Node.Children[I])
        else
        begin
          var Split := Emit(TOpcode.Split);
          FProgram[Split].A := FCount;
          Generate(Node.Children[I]);
          Ends := Ends + [Emit(TOpcode.Jump)];
          FProgram[Split].B := FCount;
        end;
      end;
      for var At in Ends do
        FProgram[At].A := FCount;
    end;
    TNodeKind.Both:
    begin
      var Look := Emit(TOpcode.Look, 0, Ord(TLookKind.Ahead));
      Generate(Node.Children[0]);
      Emit(TOpcode.Matched);
      FProgram[Look].A := FCount;
      Generate(Node.Children[1]);
    end;
    TNodeKind.Group:
      if Node.Value = 0 then
        Generate(Node.Children[0])
      else
      begin
        // Two slots for a position: the line and the column. Groups have the numbers from 1
        var Start := FRegisters;
        Inc(FRegisters, 4);
        Emit(TOpcode.Save, Start);
        Generate(Node.Children[0]);
        Emit(TOpcode.Save, Start + 2);
        // Where to find them
        FProgram[Emit(TOpcode.Jump, 0)].A := FCount;
        FProgram[FCount - 1].B := Node.Value * 1000 + Start;
      end;
    TNodeKind.Multi:
      GenerateMulti(Node);
    TNodeKind.LineStart: Emit(TOpcode.LineStart);
    TNodeKind.LineEnd: Emit(TOpcode.LineEnd);
    TNodeKind.FileStart: Emit(TOpcode.FileStart);
    TNodeKind.FileEnd: Emit(TOpcode.FileEnd);
    TNodeKind.WordStart: Emit(TOpcode.WordStart);
    TNodeKind.WordEnd: Emit(TOpcode.WordEnd);
    TNodeKind.MatchStart: Emit(TOpcode.Save, SlotStart);
    TNodeKind.MatchEnd: Emit(TOpcode.Save, SlotEnd);
    TNodeKind.Look:
    begin
      var Look := Emit(TOpcode.Look, 0, Ord(Node.Look));
      Generate(Node.Children[0]);
      Emit(TOpcode.Matched);
      FProgram[Look].A := FCount;
    end;
    TNodeKind.BackReference: Emit(TOpcode.BackReference, Node.Value);
    TNodeKind.AtCursor: Emit(TOpcode.AtCursor);
    TNodeKind.InVisual: Emit(TOpcode.InVisual);
    TNodeKind.AtLine, TNodeKind.AtCol, TNodeKind.AtCell:
    begin
      var At := Emit(TOpcode.AtNumber, Ord(Node.Kind), Node.Value);
      FProgram[At].Min := Node.Min;
    end;
  end;
end;

procedure TPattern.GenerateMulti(const Node: TNode);
begin
  var Child := Node.Children[0];
  var IsSimple := (Child.Kind = TNodeKind.Literal) or
      ((Child.Kind = TNodeKind.AnyChar) and not Child.WithNewline) or
      ((Child.Kind = TNodeKind.CharSet) and not Child.Chars.WithNewline);
  if IsSimple then
  begin
    // The instruction after it says what to repeat
    var At := Emit(TOpcode.Repeat_);
    FProgram[At].Min := Node.Min;
    FProgram[At].Max := Node.Max;
    FProgram[At].Greedy := Node.Greedy;
    Generate(Child);
    Exit;
  end;
  if (Node.Min = 0) and (Node.Max = 1) then
  begin
    var Split := Emit(TOpcode.Split);
    var Body := FCount;
    Generate(Child);
    FProgram[Split].A := Body;
    FProgram[Split].B := FCount;
    if not Node.Greedy then
    begin
      FProgram[Split].A := FCount;
      FProgram[Split].B := Body;
    end;
    Exit;
  end;
  // Three slots: how often, and where the last time started
  var Slot := FRegisters;
  Inc(FRegisters, 3);
  Emit(TOpcode.LoopStart, Slot);
  var Loop := Emit(TOpcode.LoopNext, Slot);
  FProgram[Loop].Min := Node.Min;
  FProgram[Loop].Max := Node.Max;
  FProgram[Loop].Greedy := Node.Greedy;
  Emit(TOpcode.LoopEnter, Slot);
  Generate(Child);
  Emit(TOpcode.Jump, Loop);
  FProgram[Loop].B := FCount;
end;

{ TPattern: the machine }

function TPattern.OneCharAt(
  const Instruction: TInstruction;
  const Line: string;
  Col: Integer
): Boolean;
begin
  if Col >= Length(Line) then
    Exit(False);
  case Instruction.Code of
    TOpcode.Any:
      Result := True;
    TOpcode.Literal:
      if Instruction.A < $D800 then
        Result := Ord(Line[Col + 1]) = Instruction.A
      else
        Result := CodePointAt(Line, Col) = Instruction.A;
    TOpcode.LiteralFold:
      Result := LowerOf(CodePointAt(Line, Col)) = Instruction.A;
  else
    Result := Instruction.Chars.Has(CodePointAt(Line, Col));
  end;
end;

// The code units that one matched character takes
function StepOver(const Instruction: TInstruction; const Line: string; Col: Integer): Integer;
begin
  if (Col + 1 >= Length(Line)) or (Ord(Line[Col + 2]) < $300) then
    Exit(1);
  // A literal can be a combining character itself, or be followed by one in the pattern
  if Instruction.Code in [TOpcode.Literal, TOpcode.LiteralFold] then
    Result := IfThen(Instruction.A >= $10000, 2, 1)
  else
    Result := CharLength(Line, Col);
end;

function TPattern.CheckNumber(const Instruction: TInstruction; const At: TPos): Boolean;
begin
  var Value := At.Line;
  if TNodeKind(Instruction.A) = TNodeKind.AtCol then
    Value := TEncoding.UTF8.GetByteCount(Copy(FSource.LineAt(At.Line), 1, At.Col)) + 1
  else if TNodeKind(Instruction.A) = TNodeKind.AtCell then
  begin
    if Context.Widths = nil then
      Context.Widths := TCharWidths.Create;
    Value := Context.Widths.CellOf(FSource.LineAt(At.Line), At.Col, Context.TabWidth) + 1;
  end;
  case Instruction.Min of
    -1: Result := Value < Instruction.B;
    1: Result := Value > Instruction.B;
  else
    Result := Value = Instruction.B;
  end;
end;

function TPattern.RunLook(
  const Instruction: TInstruction;
  Start: Integer;
  const At: TPos;
  StackBase: Integer;
  out Last: TPos
): Boolean;
begin
  var Kind := TLookKind(Instruction.B);
  Last := At;
  if Kind in [TLookKind.Ahead, TLookKind.NotAhead, TLookKind.Atomic] then
    Exit(Run(Start, At, StackBase, Last));
  // Behind: from a start before this position, a match that ends right here
  for var Line := At.Line downto Max(1, At.Line - 1) do
  begin
    var Text := FSource.LineAt(Line);
    var Col := Length(Text);
    if Line = At.Line then
      Col := At.Col;
    while True do
    begin
      if Run(Start, TPos.At(Line, Col), StackBase, Last) and Last.IsSame(At) then
        Exit(True);
      if Col = 0 then
        Break;
      Col := PrevCol(Text, Col);
    end;
  end;
  Result := False;
end;

function TPattern.Run(
  Start: Integer;
  const From: TPos;
  StackBase: Integer;
  out Last: TPos
): Boolean;
begin
  Result := False;
  var PC := Start;
  var LineNo := From.Line;
  var Col := From.Col;
  var Line := FSource.LineAt(LineNo);
  var Top := StackBase;
  Last := From;
  while True do
  begin
    Inc(FSteps);
    if FSteps > MaxSteps then
      raise EPatternError.Create('E363: the pattern takes too long');
    if Top + EntrySize * 4 > Length(FStack) then
      SetLength(FStack, Length(FStack) * 2);
    var Fail := False;
    case FProgram[PC].Code of
      TOpcode.Literal, TOpcode.LiteralFold, TOpcode.Any, TOpcode.OneOf:
        if OneCharAt(FProgram[PC], Line, Col) then
        begin
          Inc(Col, StepOver(FProgram[PC], Line, Col));
          Inc(PC);
        end
        else if (Col = Length(Line)) and (FProgram[PC].A = 1) and
            (FProgram[PC].Code in [TOpcode.Any, TOpcode.OneOf]) and (LineNo < FLines) then
        begin
          Inc(LineNo);
          Col := 0;
          Line := FSource.LineAt(LineNo);
          Inc(PC);
        end
        else
          Fail := True;
      TOpcode.Newline:
        if (Col = Length(Line)) and (LineNo < FLines) then
        begin
          Inc(LineNo);
          Col := 0;
          Line := FSource.LineAt(LineNo);
          Inc(PC);
        end
          // The last line has an end, too
        else if (Col = Length(Line)) and (LineNo = FLines) then
        begin
          Inc(LineNo);
          Col := 0;
          Line := '';
          Inc(PC);
        end
        else
          Fail := True;
      TOpcode.Save:
      begin
        var Slot := FProgram[PC].A;
        FStack[Top] := EntryRestore;
        FStack[Top + 1] := Slot;
        FStack[Top + 2] := FSlots[Slot];
        FStack[Top + 3] := FSlots[Slot + 1];
        Inc(Top, EntrySize);
        FSlots[Slot] := LineNo;
        FSlots[Slot + 1] := Col;
        Inc(PC);
      end;
      TOpcode.Split:
      begin
        FStack[Top] := EntryChoice;
        FStack[Top + 1] := FProgram[PC].B;
        FStack[Top + 2] := LineNo;
        FStack[Top + 3] := Col;
        Inc(Top, EntrySize);
        PC := FProgram[PC].A;
      end;
      TOpcode.Jump:
        PC := FProgram[PC].A;
      TOpcode.Repeat_:
      begin
        var Count := 0;
        var Wanted := FProgram[PC].Max;
        if not FProgram[PC].Greedy then
          Wanted := FProgram[PC].Min;
        var MinCol := Col;
        while (Count < Wanted) and OneCharAt(FProgram[PC + 1], Line, Col) do
        begin
          Inc(Col, StepOver(FProgram[PC + 1], Line, Col));
          Inc(Count);
          if Count = FProgram[PC].Min then
            MinCol := Col;
        end;
        Inc(FSteps, Count div 8);
        if Count < FProgram[PC].Min then
          Fail := True
        else
        begin
          if FProgram[PC].Greedy then
          begin
            if Col > MinCol then
            begin
              FStack[Top] := EntryShrink;
              FStack[Top + 1] := PC;
              FStack[Top + 2] := LineNo;
              FStack[Top + 3] := Col;
              FStack[Top + 4] := MinCol;
              Inc(Top, EntrySize);
            end;
          end
          else if Count < FProgram[PC].Max then
          begin
            FStack[Top] := EntryGrow;
            FStack[Top + 1] := PC;
            FStack[Top + 2] := LineNo;
            FStack[Top + 3] := Col;
            FStack[Top + 4] := Count;
            Inc(Top, EntrySize);
          end;
          Inc(PC, 2);
        end;
      end;
      TOpcode.LoopStart, TOpcode.LoopEnter:
      begin
        // Two entries, because an entry holds two of the three slots
        var Slot := FProgram[PC].A;
        FStack[Top] := EntryRestore;
        FStack[Top + 1] := Slot;
        FStack[Top + 2] := FSlots[Slot];
        FStack[Top + 3] := FSlots[Slot + 1];
        Inc(Top, EntrySize);
        FStack[Top] := EntryRestore;
        FStack[Top + 1] := Slot + 1;
        FStack[Top + 2] := FSlots[Slot + 1];
        FStack[Top + 3] := FSlots[Slot + 2];
        Inc(Top, EntrySize);
        if FProgram[PC].Code = TOpcode.LoopStart then
        begin
          FSlots[Slot] := 0;
          FSlots[Slot + 1] := -1;
        end
        else
        begin
          Inc(FSlots[Slot]);
          FSlots[Slot + 1] := LineNo;
          FSlots[Slot + 2] := Col;
        end;
        Inc(PC);
      end;
      TOpcode.LoopNext:
      begin
        var Slot := FProgram[PC].A;
        var Count := FSlots[Slot];
        var IsStuck := (FSlots[Slot + 1] = LineNo) and (FSlots[Slot + 2] = Col);
        if (Count >= FProgram[PC].Max) or IsStuck then
          PC := FProgram[PC].B
        else if Count < FProgram[PC].Min then
          Inc(PC)
        else
        begin
          FStack[Top] := EntryChoice;
          FStack[Top + 2] := LineNo;
          FStack[Top + 3] := Col;
          if FProgram[PC].Greedy then
          begin
            FStack[Top + 1] := FProgram[PC].B;
            Inc(PC);
          end
          else
          begin
            FStack[Top + 1] := PC + 1;
            PC := FProgram[PC].B;
          end;
          Inc(Top, EntrySize);
        end;
      end;
      TOpcode.LineStart:
        if Col = 0 then
          Inc(PC)
        else
          Fail := True;
      TOpcode.LineEnd:
        if Col = Length(Line) then
          Inc(PC)
        else
          Fail := True;
      TOpcode.FileStart:
        if (Col = 0) and (LineNo = 1) then
          Inc(PC)
        else
          Fail := True;
      TOpcode.FileEnd:
        if (Col = Length(Line)) and (LineNo = FLines) then
          Inc(PC)
        else
          Fail := True;
      TOpcode.WordStart:
        if (Col < Length(Line)) and IsWordChar(CodePointAt(Line, Col)) and
            ((Col = 0) or
            (CharClass(CodePointAt(Line, PrevCol(Line, Col))) <>
            CharClass(CodePointAt(Line, Col)))) then
          Inc(PC)
        else
          Fail := True;
      TOpcode.WordEnd:
      begin
        var Before := 0;
        if Col > 0 then
          Before := CodePointAt(Line, PrevCol(Line, Col));
        if (Col > 0) and IsWordChar(Before) and
            ((Col = Length(Line)) or (CharClass(CodePointAt(Line, Col)) <> CharClass(Before))) then
          Inc(PC)
        else
          Fail := True;
      end;
      TOpcode.Look:
      begin
        var Kind := TLookKind(FProgram[PC].B);
        var Stop := TPos.At(LineNo, Col);
        var Saved: TArray<Integer> := nil;
        if Kind in [TLookKind.NotAhead, TLookKind.NotBehind] then
          Saved := Copy(FSlots)
        else
          // What the inner run saves has to be taken back when this branch fails
          for var Slot := 0 to High(FSlots) do
          begin
            if Top + EntrySize * 4 > Length(FStack) then
              SetLength(FStack, Length(FStack) * 2);
            if Slot mod 2 = 0 then
            begin
              FStack[Top] := EntryRestore;
              FStack[Top + 1] := Slot;
              FStack[Top + 2] := FSlots[Slot];
              FStack[Top + 3] := FSlots[Min(Slot + 1, High(FSlots))];
              Inc(Top, EntrySize);
            end;
          end;
        var Found := RunLook(FProgram[PC], PC + 1, TPos.At(LineNo, Col), Top, Stop);
        if Saved <> nil then
        begin
          FSlots := Saved;
          Found := not Found;
        end;
        if not Found then
          Fail := True
        else
        begin
          if Kind = TLookKind.Atomic then
          begin
            if Stop.Line <> LineNo then
              Line := FSource.LineAt(Min(Stop.Line, FLines));
            LineNo := Stop.Line;
            Col := Stop.Col;
          end;
          PC := FProgram[PC].A;
        end;
      end;
      TOpcode.BackReference:
      begin
        var Slot := 0;
        for var I := 0 to FCount - 1 do
          if (FProgram[I].Code = TOpcode.Jump) and (FProgram[I].B div 1000 = FProgram[PC].A) then
            Slot := FProgram[I].B mod 1000;
        if (Slot > 0) and (FSlots[Slot + 2] > 0) and (FSlots[Slot] = FSlots[Slot + 2]) then
        begin
          var Text := Copy(
            FSource.LineAt(FSlots[Slot]),
            FSlots[Slot + 1] + 1,
            FSlots[Slot + 3] - FSlots[Slot + 1]
          );
          var Here := Copy(Line, Col + 1, Length(Text));
          if (Here = Text) or (FIgnoreCase and (Here.ToLower = Text.ToLower)) then
            Inc(Col, Length(Text))
          else
            Fail := True;
        end;
        Inc(PC);
      end;
      TOpcode.AtCursor:
        if Context.Cursor.IsSame(TPos.At(LineNo, Col)) then
          Inc(PC)
        else
          Fail := True;
      TOpcode.InVisual:
        if Assigned(Context.InVisual) and Context.InVisual(TPos.At(LineNo, Col)) then
          Inc(PC)
        else
          Fail := True;
      TOpcode.AtNumber:
        if CheckNumber(FProgram[PC], TPos.At(LineNo, Col)) then
          Inc(PC)
        else
          Fail := True;
      TOpcode.Matched:
      begin
        Last := TPos.At(LineNo, Col);
        Exit(True);
      end;
    end;
    if not Fail then
      Continue;
    // Back to the last choice
    while True do
    begin
      if Top = StackBase then
        Exit(False);
      Dec(Top, EntrySize);
      if FStack[Top] = EntryRestore then
      begin
        FSlots[FStack[Top + 1]] := FStack[Top + 2];
        if FStack[Top + 1] < High(FSlots) then
          FSlots[FStack[Top + 1] + 1] := FStack[Top + 3];
        Continue;
      end;
      PC := FStack[Top + 1];
      if FStack[Top + 2] <> LineNo then
      begin
        LineNo := FStack[Top + 2];
        Line := FSource.LineAt(LineNo);
      end;
      Col := FStack[Top + 3];
      if FStack[Top] = EntryShrink then
      begin
        Col := PrevCol(Line, Col);
        if Col > FStack[Top + 4] then
        begin
          FStack[Top + 3] := Col;
          Inc(Top, EntrySize);
        end;
        Inc(PC, 2);
      end
      else if FStack[Top] = EntryGrow then
      begin
        if not OneCharAt(FProgram[PC + 1], Line, Col) then
          Continue;
        Inc(Col, StepOver(FProgram[PC + 1], Line, Col));
        Inc(FStack[Top + 4]);
        if FStack[Top + 4] < FProgram[PC].Max then
        begin
          FStack[Top + 3] := Col;
          Inc(Top, EntrySize);
        end;
        Inc(PC, 2);
      end;
      Break;
    end;
  end;
end;

function TPattern.MatchAt(
  const Source: TLineSource;
  Line, Col: Integer;
  out Match: TMatch
): Boolean;
begin
  Match := Default(TMatch);
  FSource := Source;
  FLines := Source.LineCount;
  for var I := 0 to High(FSlots) do
    FSlots[I] := 0;
  var Last := TPos.At(Line, Col);
  Result := Run(0, Last, 0, Last);
  if not Result then
    Exit;
  Match.Whole.First := TPos.At(FSlots[0], FSlots[1]);
  Match.Whole.Last := TPos.At(FSlots[2], FSlots[3]);
  if FSlots[SlotStart] > 0 then
    Match.Whole.First := TPos.At(FSlots[SlotStart], FSlots[SlotStart + 1]);
  if FSlots[SlotEnd] > 0 then
    Match.Whole.Last := TPos.At(FSlots[SlotEnd], FSlots[SlotEnd + 1]);
  if Match.Whole.Last.IsBefore(Match.Whole.First) then
    Match.Whole.Last := Match.Whole.First;
  Match.Groups[0] := Match.Whole;
  for var I := 0 to FCount - 1 do
    if (FProgram[I].Code = TOpcode.Jump) and (FProgram[I].B > 0) then
    begin
      var Slot := FProgram[I].B mod 1000;
      if FSlots[Slot + 2] > 0 then
      begin
        Match.Groups[FProgram[I].B div 1000].First := TPos.At(FSlots[Slot], FSlots[Slot + 1]);
        Match.Groups[FProgram[I].B div 1000].Last := TPos.At(FSlots[Slot + 2], FSlots[Slot + 3]);
      end;
    end;
end;

function TPattern.FindInLine(
  const Source: TLineSource;
  Line, FromCol: Integer;
  out Match: TMatch
): Boolean;
begin
  FSteps := 0;
  Match := Default(TMatch);
  var Text := Source.LineAt(Line);
  if FAnchored then
    Exit((FromCol = 0) and MatchAt(Source, Line, 0, Match));
  var Col := FromCol;
  while Col <= Length(Text) do
  begin
    if FFirstLiteral <> #0 then
    begin
      Col := Text.IndexOf(FFirstLiteral, Col);
      if Col < 0 then
        Exit(False);
    end
    else if not FAnyFirst then
    begin
      while (Col < Length(Text)) and not FFirst[Min(Ord(Text[Col + 1]), 128)] do
        Inc(Col);
      if Col >= Length(Text) then
        Exit(False);
    end;
    if MatchAt(Source, Line, Col, Match) then
      Exit(True);
    if Col >= Length(Text) then
      Break;
    Col := NextCol(Text, Col);
  end;
  Result := False;
end;

end.
