unit Puyvim.Core.Engine.NormalMode;

// Reads the commands of normal and visual mode, one after the other.

interface

uses
  Puyvim.Core.Engine.Areas,
  Puyvim.Core.Engine.CommandLine,
  Puyvim.Core.Engine.ExCommands,
  Puyvim.Core.Engine.Files,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Engine.Input,
  Puyvim.Core.Engine.InsertMode,
  Puyvim.Core.Engine.Motions,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Positions,
  Puyvim.Core.Text.Registers;

type
  TNormalMode = class
  private
    FSession: TSession;
    FMotions: TMotions;
    FFiles: TFiles;
    FCommands: TExCommands;
    FInsert: TInsertMode;
    FLine: TCommandLineEditor;
    { The command that is read }
    FCount: Integer;
    FHasCount: Boolean;
    FRegister: Char;
    // What `.` needs: the keys after the count and the register
    FKeys: string;
    FIsRepeating: Boolean;
    FDepth: Integer;
    FCommands_: Integer;
    function ReadKey(Mode: TMapMode = TMapMode.None): Char;
    function ReadCount(Mode: TMapMode; First: Char): Char;
    procedure RunCommand;
    procedure RunNormalKey(Key: Char);
    procedure RunVisualKey(Key: Char);
    procedure RunG(Key: Char);
    procedure RunZ(Key: Char);
    procedure RunCtrlW;
    function IsOperator(Key: Char): Boolean;
    procedure RunOperator(const Name: string);
    // The motion is Key with the count that was read
    procedure RunOperatorWith(const Name: string; Key: Char);
    function AreaOf(const Name: string; const Motion: TMotion; Force: Char): TArea;
    // IsDouble: the operator itself was the motion, as in `yy`
    procedure Apply(
      const Name: string;
      const Area: TArea;
      IsLarge: Boolean;
      IsDouble: Boolean = False
    );
    procedure ApplyVisual(const Name: string);
    procedure ChangeAreaByTyping(const Area: TArea; IsLarge: Boolean);
    procedure InsertInBlock(const Area: TArea; Append: Boolean);
    procedure PlaceForUndo(const Area: TArea);
    procedure ShiftArea(const Area: TArea; Amount: Integer);
    procedure StartInsert(Opens: Integer; IsReplace: Boolean; Count: Integer);
    procedure CopyTypedToBlock(
      const Area: TArea;
      StartCol: Integer;
      const Before: string;
      Append: Boolean
    );
    procedure Remember;
    procedure RunAgain;
    procedure Put(Before, CursorBehind, FitIndent: Boolean);
    procedure PutOverVisual(Keep: Boolean);
    procedure ReplaceChar;
    procedure SwitchCase;
    procedure Join(WithBlanks: Boolean);
    procedure AddNumber(Amount: Int64; Grows: Boolean);
    procedure SetMark;
    procedure RunMacro;
    procedure Jump(Step: Integer);
    procedure GoToChange(Step: Integer);
    procedure Scroll(Lines: Integer);
    procedure ScrollHalf(Down: Boolean);
    procedure ScrollPage(Down: Boolean);
    procedure StartVisual(Kind: TVisualKind);
    procedure RunColon(const Start: string);
    procedure ShowPosition;
    procedure ShowCharacter;
    procedure OpenFileUnderCursor;
    procedure SelectAgain;
    procedure ShowCursorInWindow;
  public
    // Asked now and then whether the user wants to stop; Input.Frontend is not there while keys are put aside
    Interrupter: IFrontend;
    // `p` and Ctrl-P right after it: the text before or after in the history of yanks. False when it is not for them
    OnCyclePaste: reference to function(Older: Boolean): Boolean;
    OnTool: reference to procedure(Name: Char);
    OnMouse: reference to procedure;
    constructor Create(
      const Session: TSession;
      const Files: TFiles;
      const Commands: TExCommands;
      const Motions: TMotions
    );
    destructor Destroy; override;
    // Reads and runs one command. Errors become messages
    procedure RunOne;
    procedure RunKeys(const Keys: string; MayBeMapped: Boolean);
    procedure Undo(Redo: Boolean; Count: Integer);
    property Line: TCommandLineEditor read FLine;
    property Motions: TMotions read FMotions;
  end;

implementation

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Operators,
  Puyvim.Core.Engine.TextObjects,
  Puyvim.Core.Engine.Words,
  Puyvim.Core.Regex.Syntax,
  Puyvim.Core.Screen.Viewport,
  Puyvim.Core.Screen.Windows,
  Puyvim.Core.Text.Buffer,
  System.Character,
  System.Math,
  System.SysUtils;

constructor TNormalMode.Create(
  const Session: TSession;
  const Files: TFiles;
  const Commands: TExCommands;
  const Motions: TMotions
);
begin
  inherited Create;
  FSession := Session;
  FFiles := Files;
  FCommands := Commands;
  FMotions := Motions;
  FInsert := TInsertMode.Create(Session);
  FLine := TCommandLineEditor.Create(Session, Files, Commands);
  FMotions.ReadKey := function: Char
  begin
    Result := ReadKey;
  end;
  FMotions.ReadLine_ := function(Prompt: Char; out Text: string): Boolean
  begin
    Text := '';
    Result := FLine.Read(Prompt, Text);
    if Result then
      FKeys := FKeys + Text + Enter;
  end;
end;

destructor TNormalMode.Destroy;
begin
  FInsert.Free;
  FLine.Free;
  inherited;
end;

function TNormalMode.ReadKey(Mode: TMapMode): Char;
begin
  FSession.IsPending := True;
  Result := FSession.Input.Next(Mode);
  FKeys := FKeys + Result;
  FSession.PendingKeys := FSession.PendingKeys + ShowKeys(Result);
end;

// Reads digits, starting with First, and gives the key behind them
function TNormalMode.ReadCount(Mode: TMapMode; First: Char): Char;
begin
  Result := First;
  if not (Result in ['1'..'9']) then
    Exit;
  var Count := 0;
  while Result in ['0'..'9'] do
  begin
    Count := Min(Count, 99999999) * 10 + Ord(Result) - 48;
    // Digits are not a part of what `.` does again
    FKeys := Copy(FKeys, 1, Length(FKeys) - 1);
    Result := ReadKey(Mode);
  end;
  if FHasCount then
    FCount := Integer(Min(Int64(FCount) * Count, Int64(999999999)))
  else
    FCount := Count;
  FHasCount := True;
end;

procedure TNormalMode.Remember;
begin
  if FIsRepeating then
    Exit;
  var New := Default(TRepeat);
  New.Keys := FKeys;
  New.Count := FCount;
  New.HasCount := FHasCount;
  New.Register_ := FRegister;
  if FSession.Visual.IsActive then
  begin
    var Area := AreaOfVisual(FSession);
    New.IsVisual := True;
    New.Kind := FSession.Visual.Kind;
    New.LineCount := Area.LineCount;
    New.ToEnd := FSession.Visual.ToEnd;
    if Area.Kind = TRegisterKind.Block then
      New.Width := Area.LastCell - Area.FirstCell + 1
    else if New.LineCount = 1 then
      New.Width := FSession.CellOf(Area.Stop) - FSession.CellOf(Area.First)
    else
      New.Width := FSession.CellOf(Area.Stop);
  end;
  FSession.Repeat_ := New;
end;

procedure TNormalMode.RunAgain;
begin
  var What := FSession.Repeat_;
  if What.Keys = '' then
    raise ECommandAborted.Create;
  if FHasCount then
  begin
    What.Count := FCount;
    What.HasCount := True;
  end;
  // `"1p` goes on to the next register each time
  if What.Register_ in ['1'..'8'] then
    Inc(What.Register_);
  FSession.Repeat_ := What;
  if What.IsVisual then
  begin
    // An area of the same size from here
    var Session := FSession;
    var Cursor := Session.Window.Cursor;
    Session.Visual := Default(TVisualState);
    Session.Visual.IsActive := True;
    Session.Visual.Kind := What.Kind;
    Session.Visual.Start := Cursor;
    Session.Visual.ToEnd := What.ToEnd;
    if What.Kind = TVisualKind.Block then
      Session.Visual.Width := What.Width;
    var Last := Min(Session.Document.LineCount, Cursor.Line + What.LineCount - 1);
    var Cell := What.Width - 1;
    if (What.Kind = TVisualKind.Block) or (What.LineCount = 1) then
      Cell := Session.CellOf(Cursor) + What.Width - 1;
    if What.ToEnd then
      Cell := EndOfLine;
    Session.Window.Cursor := TPos.At(
      Last,
      Max(0, Min(Session.ColAt(Last, Cell), LastCol(Session.Document.LineAt(Last))))
    );
  end;
  var Keys := What.Keys;
  if What.HasCount and not What.IsVisual then
    Keys := IntToStr(What.Count) + Keys;
  if What.Register_ <> #0 then
    Keys := '"' + What.Register_ + Keys;
  if What.HasCount and What.IsVisual then
    Keys := IntToStr(What.Count) + Keys;
  FSession.Input.Stuff(Keys);
  FIsRepeating := True;
  FSession.IsRepeating := True;
  try
    RunCommand;
  finally
    FIsRepeating := False;
    FSession.EndVisual;
    FSession.IsRepeating := False;
  end;
end;

procedure TNormalMode.ShowCursorInWindow;
begin
  if not FSession.HasQuit then
    ShowCursor(FSession.Window, FSession.Widths);
end;

procedure TNormalMode.RunOne;
begin
  var Session := FSession;
  Inc(FDepth);
  Inc(FCommands_);
  try
    try
      // Long macros and `:g` can be stopped
      if (FCommands_ mod 256 = 0) and (Interrupter <> nil) and Interrupter.WasInterrupted then
      begin
        Session.Input.FlushUntyped;
        raise EEditorError.Create('Interrupted');
      end;
      Session.IsPending := False;
      Session.PendingKeys := '';
      RunCommand;
    except
      on ECommandAborted do
      begin
        Session.Input.FlushUntyped;
        if Session.Input.Frontend <> nil then
          Session.Input.Frontend.Bell;
      end;
      on E: EEditorError do
      begin
        Session.Complain(E.Message);
        Session.Input.FlushUntyped;
      end;
      on E: EPatternError do
      begin
        Session.Complain(E.Message);
        Session.Input.FlushUntyped;
      end;
    end;
  finally
    Dec(FDepth);
    Session.IsPending := False;
    Session.PendingKeys := '';
  end;
  if Session.HasQuit then
    Exit;
  Session.FixCursor;
  ShowCursorInWindow;
end;

procedure TNormalMode.RunKeys(const Keys: string; MayBeMapped: Boolean);
begin
  if FDepth > 200 then
    raise EEditorError.Create('E192: Recursive use of :normal too deep');
  var Session := FSession;
  var Saved := Session.Input.PutAside(Keys, MayBeMapped);
  var WasRepeating := FIsRepeating;
  FIsRepeating := False;
  var OldKeys := FKeys;
  try
    while not Session.Input.IsEmpty and not Session.HasQuit do
      RunOne;
  finally
    Session.Input.TakeBack(Saved);
    FIsRepeating := WasRepeating;
    FKeys := OldKeys;
  end;
end;

procedure TNormalMode.RunCommand;
begin
  var Session := FSession;
  FCount := 1;
  FHasCount := False;
  FRegister := #0;
  FKeys := '';
  var Mode := TMapMode.Normal;
  if Session.Visual.IsActive then
    Mode := TMapMode.Visual;
  var Key := Session.Input.Next(Mode);
  if Session.Input.TakeWasTyped then
    Session.Document.CloseStep;
  FKeys := Key;
  Session.PendingKeys := ShowKeys(Key);
  while True do
  begin
    if Key in ['1'..'9'] then
      Key := ReadCount(TMapMode.None, Key)
    else if Key = '"' then
    begin
      FRegister := ReadKey;
      if not TRegisters.IsValid(FRegister, False) then
        raise ECommandAborted.Create;
      FKeys := '';
      Key := ReadKey;
    end
    else
      Break;
  end;
  // Ctrl-P and Ctrl-N belong to the text that was just put
  if Session.Pasted.IsFresh then
  begin
    if ((Key = Session.OlderKey) or (Key = Session.NewerKey)) and Assigned(OnCyclePaste) and
        OnCyclePaste(Key = Session.OlderKey) then
      Exit;
    Session.Pasted.IsFresh := False;
  end;
  if Session.Visual.IsActive then
    RunVisualKey(Key)
  else
    RunNormalKey(Key);
end;

{ Operators }

function TNormalMode.IsOperator(Key: Char): Boolean;
begin
  Result := Key in ['d', 'c', 'y', '>', '<', '=', '!'];
end;

function TNormalMode.AreaOf(const Name: string; const Motion: TMotion; Force: Char): TArea;
begin
  var Session := FSession;
  var Document := Session.Document;
  var First := Session.Window.Cursor;
  if Motion.HasStart then
    First := Motion.Start;
  var Last := Motion.Target;
  if Last.IsBefore(First) then
  begin
    var Other := First;
    First := Last;
    Last := Other;
  end;
  if Force = #22 then
  begin
    Result := Default(TArea);
    Result.Kind := TRegisterKind.Block;
    Result.First := First;
    Result.Stop := Last;
    var A := Session.CellOf(First);
    var B := Session.CellOf(Last);
    Result.FirstCell := Min(A, B);
    Result.LastCell := Max(A, B);
    // It counts as a visual area
    Document.VisualStart := First;
    Document.VisualEnd := Last;
    Session.LastVisual := Default(TVisualState);
    Session.LastVisual.Kind := TVisualKind.Block;
    Session.LastVisual.Start := First;
    if not Motion.IsInclusive and not Motion.IsLines and (Result.LastCell > Result.FirstCell) then
      Dec(Result.LastCell);
    Exit;
  end;
  if (Motion.IsLines and (Force <> 'v')) or (Force = 'V') then
  begin
    Result := AreaOfLines(First.Line, Last.Line);
    // For the cursor and the marks
    Result.First.Col := First.Col;
    Exit;
  end;
  var IsInclusive := Motion.IsInclusive;
  if Force = 'v' then
    IsInclusive := not Motion.IsLines and not IsInclusive;
  if IsInclusive then
  begin
    var Text := Document.LineAt(Last.Line);
    if (Last.Col >= Length(Text)) and Motion.IsObject and (Last.Line > First.Line) then
    begin
      Result := AreaOfChars(First, TPos.At(Last.Line, Length(Text)));
      Exit;
    end;
    Last.Col := NextCol(Text, Last.Col);
  end
  else if (Last.Col = 0) and (Last.Line > First.Line) and (Force = #0) and
      not Motion.KeepsBreak then
  begin
    // Up to the start of a line is up to the end of the one before it
    Dec(Last.Line);
    Last.Col := Document.LengthOf(Last.Line);
    if First.Col <=
        Document.LengthOf(First.Line) - Length(Document.LineAt(First.Line).TrimLeft([' ', #9])) then
    begin
      Result := AreaOfLines(First.Line, Last.Line);
      Result.First.Col := First.Col;
      Exit;
    end;
  end;
  Result := AreaOfChars(First, Last);
  Result.WasInclusive := IsInclusive;
  // Deleting all that a few lines have, but for blanks, deletes the lines
  if (Name = 'd') and (Force = #0) and (Last.Line > First.Line) and
      (Document.LineAt(Last.Line).Substring(Last.Col).Trim([' ', #9]) = '') and
      (Copy(Document.LineAt(First.Line), 1, First.Col).Trim([' ', #9]) = '') then
    Result := AreaOfLines(First.Line, Last.Line);
end;

procedure TNormalMode.RunOperator(const Name: string);
begin
  var Key := ReadKey(TMapMode.Operator_);
  Key := ReadCount(TMapMode.Operator_, Key);
  var Force := #0;
  while Key in ['v', 'V', #22] do
  begin
    Force := Key;
    Key := ReadCount(TMapMode.Operator_, ReadKey(TMapMode.Operator_));
  end;
  if Key = Escape then
    raise ECommandAborted.Create;
  // The operator again means lines: `dd`, `guu` and `gugu`
  var Last := Name[Length(Name)];
  var IsDouble := Key = Last;
  if (Key = 'g') and (Name[1] = 'g') then
  begin
    var Second := ReadKey;
    if Second = Last then
      IsDouble := True
    else
    begin
      var Input := Default(TMotionInput);
      Input.Key := 'g';
      Input.Count := FCount;
      Input.HasCount := FHasCount;
      Input.Operator_ := Name;
      var Motion := Default(TMotion);
      if not FMotions.TryReadG(Input, Second, Motion) then
        raise ECommandAborted.Create;
      Apply(Name, AreaOf(Name, Motion, Force), Motion.IsLarge);
      Exit;
    end;
  end;
  if IsDouble then
  begin
    // Like the motion `_`, but as many lines as there are
    if (FCount > 1) and (FSession.Window.Cursor.Line = FSession.Document.LineCount) then
      raise ECommandAborted.Create;
    var Motion := Default(TMotion);
    Motion.IsLines := True;
    Motion.Target.Line := Min(
      FSession.Document.LineCount,
      FSession.Window.Cursor.Line + FCount - 1
    );
    Motion.Target.Col := FSession.FirstNonBlank(Motion.Target.Line);
    Apply(Name, AreaOf(Name, Motion, Force), False, True);
    Exit;
  end;
  if Key in ['i', 'a'] then
  begin
    var Input := Default(TObjectInput);
    Input.Inner := Key = 'i';
    Input.Key := ReadKey;
    Input.Count := FCount;
    var Motion := FindObject(FSession, Input);
    Apply(Name, AreaOf(Name, Motion, Force), False);
    Exit;
  end;
  if Force <> #0 then
  begin
    var Input := Default(TMotionInput);
    Input.Key := Key;
    Input.Count := FCount;
    Input.HasCount := FHasCount;
    Input.Operator_ := Name;
    var Motion := Default(TMotion);
    if not FMotions.TryRead(Input, Motion) then
      raise ECommandAborted.Create;
    Apply(Name, AreaOf(Name, Motion, Force), Motion.IsLarge);
    Exit;
  end;
  RunOperatorWith(Name, Key);
end;

procedure TNormalMode.RunOperatorWith(const Name: string; Key: Char);
begin
  var Input := Default(TMotionInput);
  Input.Key := Key;
  Input.Count := FCount;
  Input.HasCount := FHasCount;
  Input.Operator_ := Name;
  var Motion := Default(TMotion);
  var Document := FSession.Document;
  if not FMotions.TryRead(Input, Motion) then
    raise ECommandAborted.Create;
  if Document <> FSession.Document then
    raise ECommandAborted.Create;
  Apply(Name, AreaOf(Name, Motion, #0), Motion.IsLarge, Key = '_');
end;

procedure TNormalMode.Apply(
  const Name: string;
  const Area: TArea;
  IsLarge: Boolean;
  IsDouble: Boolean
);
begin
  var Session := FSession;
  var Document := Session.Document;
  var Cursor := Session.Window.Cursor;
  var IsEmpty := (Area.Kind = TRegisterKind.Chars) and Area.First.IsSame(Area.Stop) and
      not Area.HasBreak;
  // A block of one character at the end of its line has nothing in it
  if (Area.Kind = TRegisterKind.Block) and (Area.LineCount = 1) and
      (Area.FirstCell = Area.LastCell) then
    IsEmpty := BlockPiece(Session, Area.First.Line, Area).IsShort;
  if Name <> 'y' then
    Session.CheckChangeable;
  case Name of
    'y':
    begin
      YankArea(Session, Area, FRegister);
      if not IsDouble then
        Session.MoveTo(Area.First);
      if Area.Kind = TRegisterKind.Block then
        Session.MoveTo(TPos.At(Area.First.Line, Session.ColAt(Area.First.Line, Area.FirstCell)));
    end;
    'd':
    begin
      Remember;
      if (Area.Kind = TRegisterKind.Lines) and Document.IsEmpty then
        raise ECommandAborted.Create;
      if IsEmpty then
      begin
        Session.MoveTo(Area.First);
        Exit;
      end;
      PlaceForUndo(Area);
      DeleteArea(Session, Area, FRegister, IsLarge);
      if Area.Kind = TRegisterKind.Lines then
        Session.MoveToLine(Session.Window.Cursor.Line)
      else
        Session.MoveTo(Session.Window.Cursor);
    end;
    'c':
      ChangeAreaByTyping(Area, IsLarge);
    '>', '<':
    begin
      Remember;
      var Amount := 1;
      if Session.Visual.IsActive then
        Amount := FCount;
      if Name = '<' then
        Amount := -Amount;
      ShiftArea(Area, Amount);
    end;
    '=':
    begin
      Remember;
      IndentLines(Session, Area.First.Line, Area.Stop.Line);
      Session.MoveToLine(Area.First.Line);
    end;
    'gu', 'gU', 'g~':
    begin
      Remember;
      if not IsEmpty then
        ChangeCase(Session, Area, Name[2]);
      if Area.Kind = TRegisterKind.Block then
        Session.MoveTo(TPos.At(Area.First.Line, Session.ColAt(Area.First.Line, Area.FirstCell)))
      else
        Session.MoveTo(Area.First);
    end;
    'gq', 'gw':
    begin
      Remember;
      var Last := FormatLines(Session, Area.First.Line, Area.Stop.Line);
      Document.ChangeStart := Area.First;
      if Name = 'gw' then
        Session.MoveTo(Cursor)
      else
        Session.MoveToLine(Last);
      Document.AddChangeMark(TPos.At(Area.Stop.Line, 0));
    end;
    '!':
    begin
      var Start: string := '.';
      if Area.First.Line <> Cursor.Line then
        Start := IntToStr(Area.First.Line);
      var Text := Start;
      if Area.LineCount > 1 then
        Text := Text + ',.+' + IntToStr(Area.LineCount - 1);
      if Area.First.Line <> Cursor.Line then
        Text := IntToStr(Area.First.Line) + ',' + IntToStr(Area.Stop.Line);
      RunColon(Text + '!');
    end;
  end;
end;

// Where undo brings the cursor back to
procedure TNormalMode.PlaceForUndo(const Area: TArea);
begin
  FSession.Window.Cursor := Area.First;
end;

procedure TNormalMode.ShiftArea(const Area: TArea; Amount: Integer);
begin
  var Session := FSession;
  var Document := Session.Document;
  if Area.Kind = TRegisterKind.Block then
  begin
    ShiftBlock(Session, Area, Amount);
    var Start := TPos.At(Area.First.Line, Session.ColAt(Area.First.Line, Area.FirstCell));
    Session.MoveTo(Start);
    Document.SetChanged(Start, TPos.At(Area.Stop.Line, LastCol(Document.LineAt(Area.Stop.Line))));
  end
  else
  begin
    PlaceForUndo(Area);
    ShiftLines(Session, Area.First.Line, Area.Stop.Line, Amount);
    Document.ChangeStart := Area.First;
    Session.MoveToLine(Area.First.Line);
  end;
  Document.AddChangeMark(TPos.At(Area.First.Line, 0));
end;

procedure TNormalMode.StartInsert(Opens: Integer; IsReplace: Boolean; Count: Integer);
begin
  var Session := FSession;
  Session.IsPending := False;
  Session.Say('');
  var Start := Default(TInsertStart);
  Start.Count := Count;
  Start.Opens := Opens;
  Start.IsReplace := IsReplace;
  var Keys := FKeys;
  var Again := FIsRepeating;
  FInsert.Run(Start);
  if Again then
    Exit;
  // What came after an arrow key is an insertion of its own
  if FInsert.HasMoved then
  begin
    if FInsert.Typed = '' then
      Exit;
    Keys := 'i';
    if IsReplace then
      Keys := 'R';
    Session.Repeat_ := Default(TRepeat);
    Session.Repeat_.Count := 1;
  end;
  Session.Repeat_.Keys := Keys + FInsert.Typed + Escape;
end;

procedure TNormalMode.CopyTypedToBlock(
  const Area: TArea;
  StartCol: Integer;
  const Before: string;
  Append: Boolean
);
begin
  var Session := FSession;
  var Document := Session.Document;
  // Only text that stayed in the line goes to the others
  if FInsert.HasMoved or FInsert.Text.Contains(#10) or (FInsert.Text = '') then
    Exit;
  var Now_ := Document.LineAt(Area.First.Line);
  var New := Copy(Now_, StartCol + 1, Length(Now_) - Length(Before));
  if New = '' then
    Exit;
  for var Line := Area.First.Line + 1 to Area.Stop.Line do
  begin
    var Text := Document.LineAt(Line);
    if Append and Area.ToEnd then
    begin
      Document.SetLine(Line, Text + New);
      Continue;
    end;
    var Where := Area;
    if Append then
    begin
      Where.FirstCell := Area.LastCell + 1;
      Where.LastCell := Where.FirstCell;
    end;
    var Width := Session.CellOf(TPos.At(Line, MaxInt));
    if Append and (Width < Where.FirstCell) then
      Text := Text + StringOfChar(' ', Where.FirstCell - Width)
    else if not Append and (Width < Where.FirstCell) then
      // Too short for the block
      Continue;
    var Col := Session.ColAt(Line, Where.FirstCell);
    if Text <> Document.LineAt(Line) then
      Col := Length(Text);
    // A tab over the border is split into blanks
    var Cell := Session.CellOf(TPos.At(Line, Col));
    if (Col < Length(Text)) and (Cell < Where.FirstCell) then
    begin
      var Piece := BlockPiece(Session, Line, Where);
      Document.SetLine(Line, Piece.Before + New + Piece.Middle + Piece.After);
    end
    else
      Document.SetLine(Line, Copy(Text, 1, Col) + New + Text.Substring(Col));
  end;
  Document.AddChangeMark(TPos.At(Area.Stop.Line, StartCol));
end;

procedure TNormalMode.ChangeAreaByTyping(const Area: TArea; IsLarge: Boolean);
begin
  var Session := FSession;
  var Document := Session.Document;
  Remember;
  var Keys := FKeys;
  Session.EndVisual;
  case Area.Kind of
    TRegisterKind.Lines:
    begin
      var Indent := '';
      if Document.Options.Flag(TOption.Autoindent) then
        Indent := Session.IndentText(Session.IndentOf(Area.First.Line));
      if not Document.IsEmpty then
        Session.Registers.Delete(FRegister, TextOf(Session, Area), False);
      PlaceForUndo(Area);
      if Area.LineCount > 1 then
        Document.DeleteLines(Area.First.Line + 1, Area.LineCount - 1);
      Document.SetLine(Area.First.Line, Indent);
      Session.Window.Cursor := TPos.At(Area.First.Line, Length(Indent));
      Document.AddChangeMark(TPos.At(Area.First.Line, 0));
    end;
    TRegisterKind.Block:
    begin
      DeleteArea(Session, Area, FRegister, IsLarge);
      var Col := Session.Window.Cursor.Col;
      var Before := Document.LineAt(Area.First.Line);
      FKeys := Keys;
      StartInsert(0, False, 1);
      var Where := Area;
      Where.ToEnd := False;
      CopyTypedToBlock(Where, Col, Before, False);
      if Area.ToEnd then
        // Lines that end where the block began were cut there and get the text, too
        for var Line := Area.First.Line + 1 to Area.Stop.Line do
          if (Session.CellOf(TPos.At(Line, MaxInt)) = Area.FirstCell) and not FInsert.HasMoved and
              not FInsert.Text.Contains(#10) then
            Document.SetLine(Line, Document.LineAt(Line) + FInsert.Text);
      Exit;
    end;
  else
    if not Area.First.IsSame(Area.Stop) or Area.HasBreak then
    begin
      PlaceForUndo(Area);
      DeleteArea(Session, Area, FRegister, IsLarge);
    end
    else
    begin
      if Area.WasInclusive then
        Session.Registers.Delete(FRegister, TextOf(Session, Area), False);
      Session.Window.Cursor := Area.First;
    end;
  end;
  FKeys := Keys;
  StartInsert(0, False, 1);
end;

{ Visual mode }

procedure TNormalMode.StartVisual(Kind: TVisualKind);
begin
  var Session := FSession;
  if Session.Visual.IsActive then
  begin
    if Session.Visual.Kind = Kind then
      Session.EndVisual
    else
      Session.Visual.Kind := Kind;
    Exit;
  end;
  Session.Say('');
  Session.Visual := Default(TVisualState);
  Session.Visual.IsActive := True;
  Session.Visual.Kind := Kind;
  Session.Visual.Start := Session.Window.Cursor;
  Session.Mode := TMode.Visual;
  // A count selects as much as the last time, or so many characters
  if FHasCount and (Kind = TVisualKind.Chars) then
    Session.MoveTo(
      TPos.At(
        Session.Window.Cursor.Line,
        Min(LastCol(Session.Line), Session.Window.Cursor.Col + FCount - 1)
      )
    )
  else if FHasCount and (Kind = TVisualKind.Lines) then
    Session.MoveKeepingWant(Session.Window.Cursor.Line + FCount - 1);
end;

procedure TNormalMode.SelectAgain;
begin
  var Session := FSession;
  var Document := Session.Document;
  if not Document.VisualStart.IsSet then
    raise ECommandAborted.Create;
  var Old := Session.LastVisual;
  var First := Document.VisualStart;
  var Last := Document.VisualEnd;
  if Session.Visual.IsActive then
  begin
    // The two areas change places
    Session.EndVisual;
  end;
  Session.Visual := Old;
  Session.Visual.IsActive := True;
  Session.Mode := TMode.Visual;
  Session.Visual.Start := First;
  Session.MoveTo(Last);
  if Old.ToEnd then
    Session.Window.Want := EndOfLine;
end;

procedure TNormalMode.ApplyVisual(const Name: string);
begin
  var Session := FSession;
  var Area := AreaOfVisual(Session);
  if FIsRepeating and (Area.Kind = TRegisterKind.Lines) then
    Area.First.Col := Session.Visual.Start.Col;
  // The last line has no break behind it
  if (Name = 'd') or (Name = 'c') or (Name = 'y') then
    if Area.HasBreak and (Area.Stop.Line = Session.Document.LineCount) then
      Area.HasBreak := False;
  if Name = 'c' then
  begin
    ChangeAreaByTyping(Area, False);
    Exit;
  end;
  // The operators see normal mode, but `.` has to know the size of the area
  if Name <> 'y' then
    Remember;
  var WasRepeating := FIsRepeating;
  var Amount := FCount;
  Session.EndVisual;
  FIsRepeating := True;
  try
    if Name = 'y' then
    begin
      YankArea(Session, Area, FRegister);
      if Area.Kind = TRegisterKind.Block then
        Session.MoveTo(TPos.At(Area.First.Line, Session.ColAt(Area.First.Line, Area.FirstCell)))
      else if Area.Kind = TRegisterKind.Lines then
      begin
        Session.MoveTo(Area.First);
      end
      else
        Session.MoveTo(Area.First);
    end
    else if (Name = '>') or (Name = '<') then
    begin
      Session.CheckChangeable;
      if Name = '<' then
        Amount := -Amount;
      ShiftArea(Area, Amount);
    end
    else
    begin
      Apply(Name, Area, False);
    end;
  finally
    FIsRepeating := WasRepeating;
  end;
end;

procedure TNormalMode.InsertInBlock(const Area: TArea; Append: Boolean);
begin
  var Session := FSession;
  var Document := Session.Document;
  Remember;
  Session.EndVisual;
  var Line := Area.First.Line;
  var Text := Document.LineAt(Line);
  var Cell := Area.FirstCell;
  if Append then
    Cell := Area.LastCell + 1;
  var Width := Session.CellOf(TPos.At(Line, MaxInt));
  if Append and Area.ToEnd then
    Session.Window.Cursor := TPos.At(Line, Length(Text))
  else
  begin
    if Append and (Width < Cell) then
      Document.SetLine(Line, Text + StringOfChar(' ', Cell - Width))
    else if Append and (Session.CellOf(TPos.At(Line, Session.ColAt(Line, Cell))) < Cell) then
    begin
      // In the middle of a tab
      if Width > Cell then
      begin
        var Where := Area;
        Where.ToEnd := False;
        Where.FirstCell := Cell;
        Where.LastCell := Cell;
        var Piece := BlockPiece(Session, Line, Where);
        Document.SetLine(Line, Piece.Before + Piece.Middle + Piece.After);
      end;
    end;
    Session.Window.Cursor := TPos.At(Line, Session.ColAt(Line, Cell));
  end;
  var Col := Session.Window.Cursor.Col;
  var Before := Document.LineAt(Line);
  StartInsert(0, False, 1);
  CopyTypedToBlock(Area, Col, Before, Append);
  if not FInsert.HasMoved and not FInsert.Text.Contains(#10) and (FInsert.Text <> '') then
    Session.MoveTo(TPos.At(Line, Session.ColAt(Line, Area.FirstCell)));
end;

procedure TNormalMode.PutOverVisual(Keep: Boolean);
begin
  var Session := FSession;
  var Text := Session.Registers.Read(FRegister);
  if Text.IsEmpty then
  begin
    // Nothing takes the place of the area
    if Keep then
      FRegister := '_';
    ApplyVisual('d');
    Exit;
  end;
  Remember;
  var Area := AreaOfVisual(Session);
  var Document := Session.Document;
  if Area.HasBreak and (Area.Stop.Line = Document.LineCount) then
    Area.HasBreak := False;
  Session.EndVisual;
  var Count := FCount;
  // Whether the text goes behind what is left
  var AtEnd := False;
  case Area.Kind of
    TRegisterKind.Lines: AtEnd := Area.Stop.Line >= Document.LineCount;
    TRegisterKind.Chars: AtEnd := not Area.HasBreak and
        (Area.Stop.Col >= Document.LengthOf(Area.Stop.Line));
    TRegisterKind.Block:
      AtEnd := Session.CellOf(TPos.At(Area.First.Line, MaxInt)) <= Area.LastCell + 1;
  end;
  var WasAll := (Area.Kind = TRegisterKind.Lines) and (Area.LineCount >= Document.LineCount);
  if Keep then
    DeleteArea(Session, Area, '_', False)
  else
    DeleteArea(Session, Area, #0, False);
  // A piece of one line goes into every line of a block, and takes the place of whole lines as a line
  var IsRepeated := (Area.Kind = TRegisterKind.Block) and (Text.Kind = TRegisterKind.Chars) and
      (Length(Text.Lines) = 1);
  if IsRepeated then
  begin
    var Piece := Text.Lines[0];
    Text.Kind := TRegisterKind.Block;
    Text.Width := Session.Widths.TextWidth(Piece);
    for var I := 2 to Area.LineCount do
      Text.Lines := Text.Lines + [Piece];
  end
  else if Area.Kind = TRegisterKind.Lines then
    Text.Kind := TRegisterKind.Lines;
  var Options := Default(TPutOptions);
  Options.Count := Count;
  Options.Before := not AtEnd;
  if (Area.Kind <> TRegisterKind.Lines) and (Text.Kind = TRegisterKind.Lines) then
  begin
    // Lines in the middle of a line break it
    var Cursor := Session.Window.Cursor;
    var Line := Document.LineAt(Cursor.Line);
    Document.ReplaceLines(Cursor.Line, 1, [Copy(Line, 1, Cursor.Col), Line.Substring(Cursor.Col)]);
    Options.Before := False;
  end
  else if AtEnd then
    Session.Window.Cursor.Col := Max(0, LastCol(Session.Line));
  PutText(Session, Text, Options);
  if WasAll and (Text.Kind = TRegisterKind.Lines) then
  begin
    // The empty line that stood for the buffer
    var Top := Session.Window.Cursor.Line;
    if Options.Before then
      Document.DeleteLines(Document.LineCount, 1)
    else
    begin
      Document.DeleteLines(1, 1);
      Dec(Top);
    end;
    Session.Window.Cursor.Line := Max(1, Top);
    Document.AddChangeMark(TPos.At(2, 0));
  end;
  if IsRepeated then
  begin
    // As if only the first line had got the text
    Session.Window.Cursor.Col := Max(0, Document.ChangeStart.Col + Length(Text.Lines[0]) - 1);
    Document.AddChangeMark(TPos.At(Document.ChangeEnd.Line, 0));
    Document.ChangeEnd := Session.Window.Cursor;
  end;
  Document.VisualStart := Document.ChangeStart;
  Document.VisualEnd := Document.ChangeEnd;
  Session.MoveTo(Session.Window.Cursor);
end;

procedure TNormalMode.RunVisualKey(Key: Char);
begin
  var Session := FSession;
  case Key of
    Escape, #3:
    begin
      Session.EndVisual;
      Exit;
    end;
    'v':
      StartVisual(TVisualKind.Chars);
    'V':
      StartVisual(TVisualKind.Lines);
    #22, #17:
    begin
      StartVisual(TVisualKind.Block);
      Session.Visual.ToEnd := Session.Visual.IsActive and (Session.Window.Want = EndOfLine);
    end;
    'o', 'O':
    begin
      var Cursor := Session.Window.Cursor;
      if (Key = 'O') and (Session.Visual.Kind = TVisualKind.Block) then
      begin
        // Only the sides change
        var A := Session.CellOf(Cursor);
        var B := Session.CellOf(Session.Visual.Start);
        Session.Visual.Start.Col := Session.ColAt(Session.Visual.Start.Line, A);
        Session.MoveTo(TPos.At(Cursor.Line, Session.ColAt(Cursor.Line, B)));
      end
      else
      begin
        var Start := Session.Visual.Start;
        Session.Visual.Start := Cursor;
        Session.MoveTo(Start);
      end;
    end;
    'd', 'x', KeyDelete:
      ApplyVisual('d');
    'X', 'D':
    begin
      if (Session.Visual.Kind = TVisualKind.Block) and (Key = 'D') then
        Session.Visual.ToEnd := True
      else if Session.Visual.Kind <> TVisualKind.Block then
        Session.Visual.Kind := TVisualKind.Lines;
      ApplyVisual('d');
    end;
    'y':
      ApplyVisual('y');
    'Y':
    begin
      if Session.Visual.Kind <> TVisualKind.Block then
        Session.Visual.Kind := TVisualKind.Lines;
      ApplyVisual('y');
    end;
    'c', 's':
      ApplyVisual('c');
    'C', 'S', 'R':
    begin
      if (Session.Visual.Kind = TVisualKind.Block) and (Key = 'C') then
        Session.Visual.ToEnd := True
      else
        Session.Visual.Kind := TVisualKind.Lines;
      ApplyVisual('c');
    end;
    '>', '<', '=':
      ApplyVisual(Key);
    'u': ApplyVisual('gu');
    'U': ApplyVisual('gU');
    '~': ApplyVisual('g~');
    '!':
      RunColon('''<,''>!');
    ':':
      RunColon('''<,''>');
    'r':
    begin
      var New: string := ReadKey;
      if New = Escape then
      begin
        Session.EndVisual;
        Exit;
      end;
      if (Ord(New[1]) >= $D800) and (Ord(New[1]) < $DC00) then
        New := New + ReadKey;
      Remember;
      var Area := AreaOfVisual(Session);
      Session.EndVisual;
      if New = Enter then
        New := #13;
      ReplaceChars(Session, Area, New);
      if Area.Kind = TRegisterKind.Block then
        Session.MoveTo(TPos.At(Area.First.Line, Session.ColAt(Area.First.Line, Area.FirstCell)))
      else
        Session.MoveTo(Area.First);
    end;
    'J':
    begin
      Remember;
      Join(True);
    end;
    'p', 'P':
      PutOverVisual(Key = 'P');
    'I', 'A':
    begin
      var Area := AreaOfVisual(Session);
      var WasBackwards := Session.Window.Cursor.IsBefore(Session.Visual.Start);
      if Session.Visual.Kind = TVisualKind.Block then
        InsertInBlock(Area, Key = 'A')
      else if Key = 'I' then
      begin
        Remember;
        Session.EndVisual;
        Session.Document.VisualStart.Col := 0;
        Session.Window.Cursor := TPos.At(Area.First.Line, 0);
        StartInsert(0, False, 1);
      end
      else
      begin
        Remember;
        Session.EndVisual;
        Session.Window.Cursor := Area.Stop;
        if WasBackwards then
          Session.Window.Cursor.Col := 0
        else
          // Behind the end of the area, also when it has whole lines
          if Area.Kind = TRegisterKind.Lines then
            Session.Window.Cursor.Col := Min(
              NextCol(Session.Document.LineAt(Area.Stop.Line), Session.Document.VisualEnd.Col),
              Session.Document.LengthOf(Area.Stop.Line)
            );
        if not WasBackwards and
            (Session.Document.VisualEnd.Col >= Session.Document.LengthOf(Area.Stop.Line)) then
          // `$` goes one too far
          Session.Window.Cursor.Col := LastCol(Session.Document.LineAt(Area.Stop.Line));
        Session.Document.VisualStart.Col := 0;
        StartInsert(0, False, 1);
      end;
    end;
    #1, #24:
      AddNumber(IfThen(Key = #1, FCount, -FCount), False);
    'i', 'a':
    begin
      var Input := Default(TObjectInput);
      Input.Inner := Key = 'i';
      Input.Key := ReadKey;
      Input.Count := FCount;
      Session.VisualRange(Input.First, Input.Last);
      Input.HasArea := not Input.First.IsSame(Input.Last);
      var IsBackwards := Session.Window.Cursor.IsBefore(Session.Visual.Start);
      var Motion := FindObject(Session, Input);
      if not Motion.IsInclusive and not Motion.IsLines then
        raise ECommandAborted.Create;
      if Motion.IsLines and (Session.Visual.Kind <> TVisualKind.Lines) then
        Session.Visual.Kind := TVisualKind.Lines
      else if not Motion.IsLines and (Session.Visual.Kind = TVisualKind.Lines) then
        Session.Visual.Kind := TVisualKind.Chars;
      if IsBackwards and Input.HasArea then
      begin
        Session.Visual.Start := Motion.Target;
        Session.MoveTo(Motion.Start);
      end
      else
      begin
        Session.Visual.Start := Motion.Start;
        Session.MoveTo(Motion.Target);
      end;
    end;
    'g':
    begin
      var Second := ReadKey;
      case Second of
        'v': SelectAgain;
        'u', 'U', '~', 'q', 'w', '?': ApplyVisual('g' + Second);
        'J':
        begin
          Remember;
          Join(False);
        end;
        #1, #24: AddNumber(IfThen(Second = #1, FCount, -FCount), True);
        #7: ShowPosition;
      else
        begin
          var Input := Default(TMotionInput);
          Input.Key := 'g';
          Input.Count := FCount;
          Input.HasCount := FHasCount;
          var Motion := Default(TMotion);
          if not FMotions.TryReadG(Input, Second, Motion) then
            raise ECommandAborted.Create;
          FMotions.Follow(Motion);
        end;
      end;
    end;
    'm', #4, #21, #6, #2, #5, #25, KeyPageUp, KeyPageDown, KeyMouse, 'z', 'q', '@', #12, #7:
      RunNormalKey(Key);
    '&':
      raise ECommandAborted.Create;
  else
    begin
      var Input := Default(TMotionInput);
      Input.Key := Key;
      Input.Count := FCount;
      Input.HasCount := FHasCount;
      var Motion := Default(TMotion);
      if not FMotions.TryRead(Input, Motion) then
        raise ECommandAborted.Create;
      FMotions.Follow(Motion);
      if Key in ['$', KeyEnd] then
        Session.Visual.ToEnd := Session.Visual.Kind = TVisualKind.Block
      else if not Motion.KeepsWant then
        Session.Visual.ToEnd := False;
    end;
  end;
end;

{ Single commands }

procedure TNormalMode.Undo(Redo: Boolean; Count: Integer);
begin
  var Session := FSession;
  var Document := Session.Document;
  for var I := 1 to Count do
  begin
    var Step := Default(TUndoResult);
    if Redo then
      Step := Document.Redo
    else
      Step := Document.Undo;
    if not Step.Done then
    begin
      if I = 1 then
        if Redo then
          Session.Say('Already at newest change')
        else
          Session.Say('Already at oldest change');
      Exit;
    end;
    if Step.ToFirstNonBlank then
      Session.MoveToLine(Step.Cursor.Line)
    else
      Session.MoveTo(Step.Cursor);
    var Text := IntToStr(Step.ChangeCount) + ' change' + IfThen(Step.ChangeCount = 1, '', 's');
    if Step.LinesAdded = 1 then
      Text := '1 more line'
    else if Step.LinesAdded = -1 then
      Text := '1 line less'
    else if Step.LinesAdded > 1 then
      Text := IntToStr(Step.LinesAdded) + ' more lines'
    else if Step.LinesAdded < -1 then
      Text := IntToStr(-Step.LinesAdded) + ' fewer lines';
    Session.Say(
      Text + '; ' + IfThen(Redo, 'after', 'before') + ' #' +
          IntToStr(Document.UndoCount + Ord(not Redo))
    );
  end;
end;

procedure TNormalMode.Put(Before, CursorBehind, FitIndent: Boolean);
begin
  var Session := FSession;
  if FRegister = '.' then
  begin
    // As if it was typed
    if Session.Registers.LastInserted = '' then
      raise EEditorError.Create('E29: No inserted text yet');
  end;
  var Text := Session.Registers.Read(FRegister);
  if Text.IsEmpty then
    raise EEditorError.Create(
      'E353: Nothing in register ' + IfThen(FRegister = #0, '"', FRegister)
    );
  Session.CheckChangeable;
  Remember;
  var Options := Default(TPutOptions);
  Options.Before := Before;
  Options.Count := FCount;
  Options.CursorBehind := CursorBehind;
  Options.FitIndent := FitIndent;
  var Cursor_ := Session.Window.Cursor;
  PutText(Session, Text, Options);
  if CursorBehind then
  begin
    // The end of the line is a place for the cursor only while it is typed there
    var Cursor := Session.Window.Cursor;
    Session.MoveTo(Cursor);
  end
  else
    Session.MoveTo(Session.Window.Cursor);
  if FRegister = '.' then
  begin
    // As if it was typed
    Inc(Session.Document.ChangeEnd.Col);
    Session.Document.LastInsert := Session.Document.ChangeEnd;
  end;
  Session.Pasted := Default(TPasted);
  Session.Pasted.IsFresh := True;
  Session.Pasted.Before := Before;
  Session.Pasted.Count := FCount;
  Session.Pasted.CursorBehind := CursorBehind;
  Session.Pasted.Version := Session.Document.Version;
  Session.Pasted.Cursor := Cursor_;
end;

procedure TNormalMode.ReplaceChar;
begin
  var Session := FSession;
  var New: string := ReadKey;
  if New = Escape then
    raise ECommandAborted.Create;
  var IsLiteral := New = #22;
  if IsLiteral then
    New := ReadKey;
  if (Ord(New[1]) >= $D800) and (Ord(New[1]) < $DC00) then
    New := New + ReadKey;
  if New = #5 then
    New := ''
  else if IsSpecialKey(New[1]) then
    raise ECommandAborted.Create;
  var Cursor := Session.Window.Cursor;
  var Line := Session.Line;
  var Stop := Cursor.Col;
  for var I := 1 to FCount do
  begin
    if Stop >= Length(Line) then
      raise ECommandAborted.Create;
    Stop := NextCol(Line, Stop);
  end;
  Session.CheckChangeable;
  Remember;
  var Document := Session.Document;
  if (New = Enter) and not IsLiteral then
  begin
    // One line break, however many characters
    var Indent := '';
    var Tail := Line.Substring(Stop);
    if Document.Options.Flag(TOption.Autoindent) then
    begin
      Indent := Session.IndentText(Session.IndentOf(Cursor.Line));
      Tail := Tail.TrimLeft([' ', #9]);
    end;
    Document.ReplaceLines(Cursor.Line, 1, [Copy(Line, 1, Cursor.Col), Indent + Tail]);
    Session.MoveTo(TPos.At(Cursor.Line + 1, Max(0, Length(Indent) - 1)));
    Document.SetChanged(Cursor, Session.Window.Cursor);
    Document.ChangeEnd.Col := Length(Indent);
    Document.LastInsert := Document.ChangeEnd;
    Document.AddChangeMark(Cursor);
    Exit;
  end;
  var Fill := '';
  for var I := 1 to FCount do
    Fill := Fill + New;
  Document.SetLine(Cursor.Line, Copy(Line, 1, Cursor.Col) + Fill + Line.Substring(Stop));
  Session.MoveTo(TPos.At(Cursor.Line, Cursor.Col + Length(Fill) - Length(New)));
  Document.SetChanged(Cursor, Session.Window.Cursor);
  Document.AddChangeMark(Session.Window.Cursor);
end;

procedure TNormalMode.SwitchCase;
begin
  var Session := FSession;
  var Cursor := Session.Window.Cursor;
  var Line := Session.Line;
  if Line = '' then
    raise ECommandAborted.Create;
  Remember;
  var Stop := Cursor.Col;
  for var I := 1 to FCount do
    if Stop < Length(Line) then
      Stop := NextCol(Line, Stop);
  var Version := Session.Document.Version;
  var OldStart := Session.Document.ChangeStart;
  var OldEnd := Session.Document.ChangeEnd;
  ChangeCase(Session, AreaOfChars(Cursor, TPos.At(Cursor.Line, Stop)), '~');
  Session.MoveTo(TPos.At(Cursor.Line, Stop));
  if Session.Document.Version = Version then
    Session.Document.SetChanged(OldStart, OldEnd)
  else
    Session.Document.ChangeEnd.Col := PrevCol(Session.Line, Session.Window.Cursor.Col);
end;

procedure TNormalMode.Join(WithBlanks: Boolean);
begin
  var Session := FSession;
  var First := Session.Window.Cursor.Line;
  var Count := Max(2, FCount);
  var WasVisual := Session.Visual.IsActive;
  if WasVisual then
  begin
    var Area := AreaOfVisual(Session);
    First := Area.First.Line;
    Count := Max(2, Area.LineCount);
    Session.EndVisual;
    Session.Window.Cursor := Area.First;
  end;
  if First >= Session.Document.LineCount then
  begin
    // One line is joined to itself when more were asked for
    if FCount > 2 then
      Session.MoveTo(TPos.At(First, 0));
    raise ECommandAborted.Create;
  end;
  if not WasVisual then
    Remember;
  Count := Min(Count, Session.Document.LineCount - First + 1);
  Session.CheckChangeable;
  JoinLines(Session, First, Count, WithBlanks);
  Session.MoveTo(Session.Window.Cursor);
end;

procedure TNormalMode.AddNumber(Amount: Int64; Grows: Boolean);
begin
  var Session := FSession;
  var Col := 0;
  Remember;
  if Session.Visual.IsActive then
  begin
    var Area := AreaOfVisual(Session);
    Session.EndVisual;
    var Step := Amount;
    var First := Default(TPos);
    for var Line := Area.First.Line to Area.Stop.Line do
    begin
      var From := 0;
      var Stop := -1;
      if Area.Kind = TRegisterKind.Block then
      begin
        From := Session.ColAt(Line, Area.FirstCell);
        if not Area.ToEnd then
          Stop := NextCol(Session.Document.LineAt(Line), Session.ColAt(Line, Area.LastCell));
      end
      else if Area.Kind = TRegisterKind.Chars then
      begin
        if Line = Area.First.Line then
          From := Area.First.Col;
        if Line = Area.Stop.Line then
          Stop := Area.Stop.Col;
      end;
      if AddToNumber(Session, Line, From, Stop, Amount, True, Col) then
      begin
        if not First.IsSet then
          First := Session.Document.ChangeStart;
        if Grows then
          Inc(Amount, Step);
      end;
    end;
    if First.IsSet then
    begin
      Session.Document.ChangeStart := First;
      Session.Document.AddChangeMark(TPos.At(Area.First.Line, 0));
    end;
    if Area.Kind = TRegisterKind.Block then
      Session.MoveTo(TPos.At(Area.First.Line, Session.ColAt(Area.First.Line, Area.FirstCell)))
    else
      Session.MoveTo(Area.First);
    Exit;
  end;
  if not AddToNumber(
    Session,
    Session.Window.Cursor.Line,
    Session.Window.Cursor.Col,
    -1,
    Amount,
    False,
    Col
  ) then
    raise ECommandAborted.Create;
  Session.MoveTo(TPos.At(Session.Window.Cursor.Line, Col));
end;

procedure TNormalMode.SetMark;
begin
  var Session := FSession;
  var Name := ReadKey;
  var Cursor := Session.Window.Cursor;
  case Name of
    'a'..'z': Session.Document.Marks[Name] := Cursor;
    'A'..'Z':
    begin
      var Mark := Default(TJump);
      Mark.Document := Session.Document;
      Mark.Pos := Cursor;
      Session.GlobalMarks.AddOrSetValue(Name, Mark);
    end;
    '''', '`': Session.Window.AddJump;
    '[': Session.Document.ChangeStart := Cursor;
    ']': Session.Document.ChangeEnd := Cursor;
    '<': Session.Document.VisualStart := Cursor;
    '>': Session.Document.VisualEnd := Cursor;
    '"': Session.Document.LastExit := Cursor;
  else
    raise ECommandAborted.Create;
  end;
end;

procedure TNormalMode.RunMacro;
begin
  var Session := FSession;
  var Name := ReadKey;
  if Name = '@' then
  begin
    Name := Session.LastMacro;
    if Name = #0 then
      raise EEditorError.Create('E748: No previously used register');
  end;
  if Name = ':' then
  begin
    var Line := Session.Registers.LastCommand;
    if Line = '' then
      raise EEditorError.Create('E30: No previous command line');
    Session.LastMacro := ':';
    for var I := 1 to FCount do
      FCommands.Execute(Line);
    Exit;
  end;
  if not TRegisters.IsValid(Name, False) then
    raise ECommandAborted.Create;
  var Text := Session.Registers.Read(Name);
  if Text.IsEmpty then
    raise ECommandAborted.Create;
  Session.LastMacro := Name;
  var Keys := string.Join(#10, Text.Lines);
  if Text.Kind = TRegisterKind.Lines then
    Keys := Keys + #10;
  var All := TStringBuilder.Create;
  try
    for var I := 1 to FCount do
      All.Append(Keys);
    Session.Input.Push(All.ToString, True);
  finally
    All.Free;
  end;
end;

procedure TNormalMode.Jump(Step: Integer);
begin
  var Session := FSession;
  var Window := Session.Window;
  var Index := Window.JumpIndex + Step;
  if (Index < 0) or (Index >= Window.Jumps.Count) then
    raise ECommandAborted.Create;
  // The way back: where the jump starts is remembered once
  if Window.JumpIndex >= Window.Jumps.Count then
  begin
    var Before := Window.Jumps.Count;
    Window.AddJump;
    // An older entry of this line has gone
    Dec(Index, Before + 1 - Window.Jumps.Count);
    if Index < 0 then
      raise ECommandAborted.Create;
  end;
  Window.JumpIndex := Index;
  var Target := Window.Jumps[Index];
  if Target.Document <> Session.Document then
  begin
    var Kept := Window.Jumps.ToArray;
    FFiles.Show(Target.Document, False);
    Window.Jumps.Clear;
    Window.Jumps.AddRange(Kept);
    Window.JumpIndex := Index;
  end;
  Session.MoveTo(Target.Pos);
end;

procedure TNormalMode.GoToChange(Step: Integer);
begin
  var Session := FSession;
  var Changes := Session.Document.Changes;
  var Window := Session.Window;
  if Changes.Count = 0 then
    raise EEditorError.Create('E664: Changelist is empty');
  var Index := Min(Window.ChangeIndex, Changes.Count);
  if (Step < 0) and (Index = 0) then
    raise EEditorError.Create('E662: At start of changelist');
  if (Step > 0) and (Index >= Changes.Count - 1) then
    raise EEditorError.Create('E663: At end of changelist');
  Index := EnsureRange(Index + Step, 0, Changes.Count - 1);
  Window.ChangeIndex := Index;
  Session.MoveTo(Changes[Index]);
end;

procedure TNormalMode.Scroll(Lines: Integer);
begin
  var Session := FSession;
  var Window := Session.Window;
  var Count := Session.Document.LineCount;
  var Top := EnsureRange(Window.Top + Lines, 1, Count);
  if Top = Window.Top then
    raise ECommandAborted.Create;
  Window.Top := Top;
  var Old := Window.Cursor.Line;
  KeepCursorInside(Window, Session.Widths);
  if Window.Cursor.Line <> Old then
    Session.MoveKeepingWant(Window.Cursor.Line);
end;

procedure TNormalMode.ScrollHalf(Down: Boolean);
begin
  var Session := FSession;
  var Window := Session.Window;
  if FHasCount then
    Window.Options.Assign(
      TOptionLayer.SetHere,
      TOption.Scroll,
      IntToStr(Min(FCount, Window.Height))
    );
  var Lines := Window.Options.Number(TOption.Scroll);
  if Lines = 0 then
    Lines := Max(1, Window.Height div 2);
  var Count := Session.Document.LineCount;
  var Line := Window.Cursor.Line;
  if (Down and (Line = Count)) or (not Down and (Line = 1)) then
    raise ECommandAborted.Create;
  if Down then
  begin
    // The window stops with the last line at its bottom
    var Limit := Max(Window.Top, TopFor(Window, Session.Widths, Count, Window.Height));
    Window.Top := Min(Window.Top + Lines, Limit);
    Line := Min(Line + Lines, Count);
  end
  else
  begin
    Window.Top := Max(1, Window.Top - Lines);
    Line := Max(1, Line - Lines);
  end;
  Window.Cursor.Line := Line;
  KeepCursorInside(Window, Session.Widths);
  Line := Window.Cursor.Line;
  if Session.Options.Flag(TOption.Startofline) then
    Session.MoveToLine(Line)
  else
    Session.MoveKeepingWant(Line);
end;

procedure TNormalMode.ScrollPage(Down: Boolean);
begin
  var Session := FSession;
  var Window := Session.Window;
  var Count := Session.Document.LineCount;

  for var I := 1 to FCount do
    if Down then
    begin
      if Window.Top >= Count then
        Break;
      begin
        var Last := LastShown(Window, Session.Widths);
        if Last < Count then
          Window.Top := Max(Window.Top + 1, Last - 1)
        else
          Window.Top := Count;
      end;
    end
    else
    begin
      if Window.Top = 1 then
      begin
        if I = 1 then
          raise ECommandAborted.Create;
        Break;
      end;
      Window.Top := TopFor(Window, Session.Widths, Min(Count, Window.Top + 1), Window.Height);
    end;
  KeepCursorInside(Window, Session.Widths);
  if Session.Options.Flag(TOption.Startofline) then
    Session.MoveToLine(Window.Cursor.Line)
  else
    Session.MoveKeepingWant(Window.Cursor.Line);
  if Down then
  begin
    Window.PinnedTop := Window.Top;
    Window.PinnedLine := Window.Cursor.Line;
  end;
end;

procedure TNormalMode.RunColon(const Start: string);
begin
  var Session := FSession;
  var WasVisual := Session.Visual.IsActive;
  if WasVisual then
    Session.EndVisual;
  var Text := Start;
  if FHasCount and (Start = '') then
  begin
    Text := '.';
    if FCount > 1 then
      Text := Text + ',.+' + IntToStr(FCount - 1);
  end;
  if not FLine.Read(':', Text) then
  begin
    Session.Say('');
    Exit;
  end;
  if Text.Trim = '' then
    Exit;
  var Line := Text;
  // `:` and `@:` alone do not replace what is to be repeated
  if not Line.StartsWith('@') then
    Session.Registers.LastCommand := Line;
  FCommands.Execute(Line);
end;

procedure TNormalMode.ShowPosition;
begin
  var Session := FSession;
  var Cursor := Session.Window.Cursor;
  var Bytes := 0;
  var Words := 0;
  var Before := 0;
  for var Line := 1 to Session.Document.LineCount do
  begin
    var Text := Session.Document.LineAt(Line);
    if Line = Cursor.Line then
      Before := Bytes + TEncoding.UTF8.GetByteCount(Copy(Text, 1, Cursor.Col)) + 1;
    Inc(Bytes, TEncoding.UTF8.GetByteCount(Text) + 1);
    for var Part in Text.Replace(#9, ' ').Split([' ']) do
      Inc(Words, Ord(Part <> ''));
  end;
  Session.Say(
    Format(
      'Col %d of %d; Line %d of %d; Words %d; Byte %d of %d',
      [
        Session.CellOf(Cursor) + 1,
        Session.Widths.TextWidth(Session.Line),
        Cursor.Line,
        Session.Document.LineCount,
        Words,
        Before,
        Bytes
      ]
    )
  );
end;

procedure TNormalMode.ShowCharacter;
begin
  var Line := FSession.Line;
  var Col := FSession.Window.Cursor.Col;
  if Col >= Length(Line) then
  begin
    FSession.Say('NUL');
    Exit;
  end;
  var Text := '';
  var Stop := NextCol(Line, Col);
  while Col < Stop do
  begin
    var Code := CodePointAt(Line, Col);
    Text := Text +
        Format(
          '<%s> %d, Hex %s ',
          [IfThen(Code < 32, ControlText(Code), CodePointToString(Code)), Code, IntToHex(Code, 2)]
        );
    Inc(Col, IfThen(Code >= $10000, 2, 1));
  end;
  FSession.Say(Text.Trim);
end;

procedure TNormalMode.OpenFileUnderCursor;
begin
  var Line := FSession.Line;
  var First := FSession.Window.Cursor.Col;
  var IsPart: TFunc<Integer, Boolean> := function(Col: Integer): Boolean
  begin
    Result := (Col < Length(Line)) and
        not (Line[Col + 1] in
        [' ', #9, '"', '''', '<', '>', '(', ')', '[', ']', ',', ';', '|', '`']);
  end;
  if not IsPart(First) then
    raise EEditorError.Create('E446: No file name under cursor');
  var Stop := First;
  while (First > 0) and IsPart(First - 1) do
    Dec(First);
  while IsPart(Stop) do
    Inc(Stop);
  var Name := Copy(Line, First + 1, Stop - First).TrimRight([':', '.']);
  // Next to the file it stands in, or in the working directory
  for var Folder in [ExtractFileDir(FSession.Document.Path), FSession.Host.CurrentFolder] do
  begin
    var Path := FSession.Host.FullPath(Name);
    if (Name[1] <> '/') and (Name[1] <> '~') and (Folder <> '') then
      Path := FSession.Host.FullPath(Folder + '/' + Name);
    if FSession.Host.StampOf(Path) <> '' then
    begin
      FFiles.Edit(Path, False);
      Exit;
    end;
  end;
  raise EEditorError.Create('E447: Can''t find file "' + Name + '" in path');
end;

procedure TNormalMode.RunG(Key: Char);
begin
  var Session := FSession;
  case Key of
    'u', 'U', '~', 'q', 'w', '?':
    begin
      if Key = '?' then
        raise ECommandAborted.Create;
      RunOperator('g' + Key);
    end;
    'J':
      Join(False);
    'v':
      SelectAgain;
    'i':
    begin
      Remember;
      if Session.Document.LastInsert.IsSet then
        Session.Window.Cursor := TPos.At(
          Min(Session.Document.LastInsert.Line, Session.Document.LineCount),
          0
        );
      Session.Window.Cursor.Col := Min(Session.Document.LastInsert.Col, Length(Session.Line));
      StartInsert(0, False, FCount);
    end;
    'I':
    begin
      Remember;
      Session.Window.Cursor.Col := 0;
      StartInsert(0, False, FCount);
    end;
    'p', 'P':
      Put(Key = 'P', True, False);
    ';':
      GoToChange(-FCount);
    ',':
      GoToChange(FCount);
    '&':
    begin
      var What := Session.Substitution;
      if not What.IsSet then
        raise EEditorError.Create('E35: No previous regular expression');
      FCommands.Execute('%s//~/&');
    end;
    'a':
      ShowCharacter;
    #7:
      ShowPosition;
    'f', 'F':
      OpenFileUnderCursor;
    't':
      if FHasCount then
        FCommands.Execute('tabnext ' + IntToStr(FCount))
      else
        FCommands.ShowTab(1);
    'T':
      FCommands.ShowTab(-FCount);
    'Q':
      raise EEditorError.Create('E319: Sorry, the command is not available in this version');
  else
    begin
      var Input := Default(TMotionInput);
      Input.Key := 'g';
      Input.Count := FCount;
      Input.HasCount := FHasCount;
      var Motion := Default(TMotion);
      if not FMotions.TryReadG(Input, Key, Motion) then
        raise ECommandAborted.Create;
      FMotions.Follow(Motion);
    end;
  end;
end;

procedure TNormalMode.RunZ(Key: Char);
begin
  var Session := FSession;
  var Window := Session.Window;
  if FHasCount and (Key in ['z', 't', 'b', Enter, '.', '-']) then
    Session.MoveKeepingWant(FCount);
  var Line := Window.Cursor.Line;
  var Keep := Min(Window.Options.Number(TOption.Scrolloff), (Window.Height - 1) div 2);
  case Key of
    't', Enter:
      Window.Top := Max(1, Line - Keep);
    'z', '.':
      Window.Top := TopFor(Window, Session.Widths, Line, (Window.Height + 1) div 2);
    'b', '-':
      Window.Top := TopFor(
        Window,
        Session.Widths,
        Min(Session.Document.LineCount, Line + Keep),
        Window.Height
      );
    'h', KeyLeft:
      Window.Left := Max(0, Window.Left - FCount);
    'l', KeyRight:
      Inc(Window.Left, FCount);
    'H':
      Window.Left := Max(0, Window.Left - FCount * TextWidth(Window) div 2);
    'L':
      Inc(Window.Left, FCount * TextWidth(Window) div 2);
    's':
      Window.Left := Session.CellOf(Window.Cursor);
    'e':
      Window.Left := Max(0, Session.CellOf(Window.Cursor) - TextWidth(Window) + 1);
  else
    raise ECommandAborted.Create;
  end;
  if Key in [Enter, '.', '-'] then
    Session.MoveToLine(Line);
  if Key in ['h', 'l', 'H', 'L', KeyLeft, KeyRight] then
  begin
    // The cursor stays in what is shown
    var Cell := Session.CellOf(Window.Cursor);
    var Last := Window.Left + TextWidth(Window) - 1;
    if Cell < Window.Left then
      Session.MoveTo(TPos.At(Line, Session.ColAt(Line, Window.Left)))
    else if Cell > Last then
      Session.MoveTo(TPos.At(Line, Session.ColAt(Line, Last)));
  end;
end;

procedure TNormalMode.RunCtrlW;
begin
  var Session := FSession;
  var Key := ReadCount(TMapMode.None, ReadKey);
  var Tab := Session.TabPage;
  var Window := Session.Window;
  var Next: TWindow := nil;
  // With Ctrl held, most letters mean the same
  if Key in [#1..#26] then
    if Key <> Enter then
      Key := Char(Ord(Key) + 96);
  case Key of
    's', 'S': FCommands.Execute(IfThen(FHasCount, IntToStr(FCount), '') + 'split');
    'v': FCommands.Execute(IfThen(FHasCount, IntToStr(FCount), '') + 'vsplit');
    'n': FCommands.Execute('new');
    'q': FCommands.CloseWindow(False, True);
    'c': FCommands.CloseWindow(False, False);
    'o': FCommands.Execute('only');
    'w', 'W', 't', 'b', 'p', 'h', 'j', 'k', 'l', KeyLeft, KeyRight, KeyUp, KeyDown:
    begin
      var All := Tab.Windows;
      var Index := 0;
      while All[Index] <> Window do
        Inc(Index);
      case Key of
        'w':
          if FHasCount then
            Next := All[Min(FCount, Length(All)) - 1]
          else
            Next := All[(Index + 1) mod Length(All)];
        'W': Next := All[(Index + High(All)) mod Length(All)];
        't': Next := All[0];
        'b': Next := All[High(All)];
        'p': Next := Tab.Previous;
      else
        begin
          var Direction := Key;
          case Key of
            KeyLeft: Direction := 'h';
            KeyRight: Direction := 'l';
            KeyUp: Direction := 'k';
            KeyDown: Direction := 'j';
          end;
          for var I := 1 to FCount do
          begin
            Next := Tab.Neighbour(Direction);
            if Next = nil then
              Break;
            Tab.Current := Next;
          end;
          Exit;
        end;
      end;
      if Next = nil then
        raise ECommandAborted.Create;
      Tab.Current := Next;
      Session.CountUse(Session.Document);
      Session.Registers.FileName := FFiles.ShortPath(Session.Document.Path);
    end;
    'H', 'J', 'K', 'L':
      Tab.MoveToEdge(Key);
    'x', 'r', 'R':
    begin
      var All := Tab.Windows;
      var Index := 0;
      while All[Index] <> Window do
        Inc(Index);
      if Length(All) < 2 then
        raise ECommandAborted.Create;
      if Index = High(All) then
        Dec(Index);
      Tab.Exchange(All[Index], All[Index + 1]);
    end;
    '=': Tab.MakeEqual;
    '+': Tab.Resize(Window, False, Window.Height + FCount);
    '-': Tab.Resize(Window, False, Window.Height - FCount);
    '>': Tab.Resize(Window, True, Window.Width + FCount);
    '<': Tab.Resize(Window, True, Window.Width - FCount);
    '_': Tab.Resize(Window, False, IfThen(FHasCount, FCount, 10000));
    '|': Tab.Resize(Window, True, IfThen(FHasCount, FCount, 10000));
    'T':
    begin
      if Length(Tab.Windows) = 1 then
        raise ECommandAborted.Create;
      var New := Session.NewWindow(Session.Document);
      New.Cursor := Window.Cursor;
      Tab.Close(Window);
      var Added := TTabPage.Create(New);
      Session.Tabs.Insert(Session.Tabs.IndexOf(Tab) + 1, Added);
      Session.SetTab(Added);
    end;
    'g':
    begin
      var Second := ReadKey;
      if Second = 't' then
        FCommands.ShowTab(1)
      else if Second = 'T' then
        FCommands.ShowTab(-1)
      else
        raise ECommandAborted.Create;
    end;
    Escape: ;
  else
    raise ECommandAborted.Create;
  end;
end;

procedure TNormalMode.RunNormalKey(Key: Char);
begin
  var Session := FSession;
  if IsOperator(Key) then
  begin
    RunOperator(Key);
    Exit;
  end;
  case Key of
    'x', KeyDelete, 'X':
    begin
      if Session.Line = '' then
      begin
        // An empty line has nothing to delete, but `.` does it again
        Remember;
        Exit;
      end;
      if Key = 'X' then
        RunOperatorWith('d', 'h')
      else
        RunOperatorWith('d', 'l');
    end;
    'D':
      RunOperatorWith('d', '$');
    'C':
      RunOperatorWith('c', '$');
    'Y':
    begin
      var Line := Session.Window.Cursor.Line;
      Apply(
        'y',
        AreaOfLines(Line, Min(Session.Document.LineCount, Line + FCount - 1)),
        False,
        True
      );
    end;
    's':
      if Session.Line = '' then
        ChangeAreaByTyping(AreaOfChars(Session.Window.Cursor, Session.Window.Cursor), False)
      else
        RunOperatorWith('c', 'l');
    'S':
    begin
      var Line := Session.Window.Cursor.Line;
      ChangeAreaByTyping(
        AreaOfLines(Line, Min(Session.Document.LineCount, Line + FCount - 1)),
        False
      );
    end;
    'i', KeyInsert:
    begin
      Remember;
      StartInsert(0, False, FCount);
    end;
    'I':
    begin
      Remember;
      var Line := Session.Line;
      Session.Window.Cursor.Col := Length(Line) - Length(Line.TrimLeft([' ', #9]));
      StartInsert(0, False, FCount);
    end;
    'a':
    begin
      Remember;
      Session.Window.Cursor.Col := NextCol(Session.Line, Session.Window.Cursor.Col);
      StartInsert(0, False, FCount);
    end;
    'A':
    begin
      Remember;
      Session.Window.Cursor.Col := Length(Session.Line);
      StartInsert(0, False, FCount);
    end;
    'o', 'O':
    begin
      Session.CheckChangeable;
      Remember;
      Session.Mode := TMode.Insert;
      FInsert.OpenLine(Key = 'o');
      StartInsert(1, False, FCount);
    end;
    'R':
    begin
      Remember;
      StartInsert(0, True, FCount);
    end;
    'r':
      ReplaceChar;
    '~':
      if Session.Options.Flag(TOption.Tildeop) then
        RunOperator('g~')
      else
        SwitchCase;
    'J':
      Join(True);
    'u':
      Undo(False, FCount);
    #18:
      Undo(True, FCount);
    'U':
    begin
      var Pos := Default(TPos);
      if not Session.Document.UndoLine(Pos) then
        raise ECommandAborted.Create;
      Session.MoveTo(Pos);
    end;
    '.':
      RunAgain;
    'p', 'P':
      Put(Key = 'P', False, False);
    'v': StartVisual(TVisualKind.Chars);
    'V': StartVisual(TVisualKind.Lines);
    #22, #17: StartVisual(TVisualKind.Block);
    'm': SetMark;
    '@': RunMacro;
    'q':
      if Session.Input.IsRecording then
      begin
        var Text := Session.Input.StopRecording(1);
        var Name := Session.RecordingTo;
        Session.RecordingTo := #0;
        Session.Registers.Write(Name, TRegisterText.OfText(Text));
        Session.Say('');
      end
      else
      begin
        var Name := ReadKey;
        if not (Name in ['a'..'z', 'A'..'Z', '0'..'9', '"']) then
          raise ECommandAborted.Create;
        Session.RecordingTo := Name;
        Session.Input.StartRecording;
      end;
    '&':
    begin
      Remember;
      FCommands.Execute('s');
    end;
    ':': RunColon('');
    #1, #24:
      AddNumber(IfThen(Key = #1, FCount, -FCount), False);
    'g':
      RunG(ReadKey);
    'z':
      RunZ(ReadKey);
    'Z':
    begin
      var Second := ReadKey;
      if Second = 'Z' then
        FCommands.Execute('x')
      else if Second = 'Q' then
        FCommands.Execute('q!')
      else
        raise ECommandAborted.Create;
    end;
    #23: RunCtrlW;
    #4, #21: ScrollHalf(Key = #4);
    #6, KeyPageDown, KeyShiftDown: ScrollPage(True);
    #2, KeyPageUp, KeyShiftUp: ScrollPage(False);
    #5: Scroll(FCount);
    #25: Scroll(-FCount);
    #15: Jump(-FCount);
    Tab: Jump(FCount);
    #7:
      FCommands.Execute('file');
    #12:
      Session.NeedsRedraw := True;
    #30:
      if FHasCount then
        FCommands.Execute('buffer ' + IntToStr(FCount))
      else
        FCommands.Execute('buffer #');
    '[', ']':
    begin
      var Second := ReadKey;
      if Second in ['p', 'P'] then
        Put((Second = 'P') or (Key = '['), False, True)
      else
      begin
        Session.Input.Stuff(Second);
        var Input := Default(TMotionInput);
        Input.Key := Key;
        Input.Count := FCount;
        Input.HasCount := FHasCount;
        var Motion := Default(TMotion);
        FMotions.TryRead(Input, Motion);
        FMotions.Follow(Motion);
      end;
    end;
    KeyPaste:
      if Session.Input.Pasted.Count > 0 then
      begin
        // As if it was typed in insert mode before the cursor
        var Text := Session.Input.Pasted.Dequeue;
        var Options := Default(TPutOptions);
        Options.Before := True;
        Options.Count := 1;
        Options.CursorBehind := True;
        Session.CheckChangeable;
        PutText(Session, TRegisterText.OfChars(Text), Options);
        Session.MoveTo(Session.Window.Cursor);
      end;
    #26:
      if Session.Input.Frontend <> nil then
        Session.Input.Frontend.Suspend;
    KeyTool:
      if Assigned(OnTool) then
        OnTool(ReadKey);
    KeyMouse:
      if Assigned(OnMouse) then
        OnMouse();
    #0: ;
    Escape, #3:
      if Session.Input.HasEnded then
        Exit;
  else
    begin
      var Input := Default(TMotionInput);
      Input.Key := Key;
      Input.Count := FCount;
      Input.HasCount := FHasCount;
      var Motion := Default(TMotion);
      if not FMotions.TryRead(Input, Motion) then
        raise ECommandAborted.Create;
      FMotions.Follow(Motion);
    end;
  end;
end;

end.
