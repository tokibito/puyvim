unit Puyvim.Core.Engine.ExCommands;

// What the commands after `:` do.

interface

uses
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.ExRanges,
  Puyvim.Core.Engine.Files,
  Puyvim.Core.Engine.Motions,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Screen.Windows,
  Puyvim.Core.Text.Documents,
  Puyvim.Core.Text.Registers;

type
  TExCommands = class
  private
    FSession: TSession;
    FFiles: TFiles;
    FMotions: TMotions;
    FArguments: TArray<string>;
    FArgumentIndex: Integer;
    FGlobalDepth: Integer;
    procedure Run(const Command: TExCommand);
    function RunFileCommand(const Command: TExCommand): Boolean;
    function RunTextCommand(const Command: TExCommand): Boolean;
    function RunWindowCommand(const Command: TExCommand): Boolean;
    function RunOtherCommand(const Command: TExCommand): Boolean;
    procedure RunSubstitute(const Command: TExCommand);
    procedure RunGlobal(const Command: TExCommand);
    procedure RunSet(const Text: string; IsLocal, IsGlobal: Boolean);
    procedure SetOne(const Item: string; IsLocal, IsGlobal: Boolean);
    procedure RunSort(const Command: TExCommand);
    procedure RunShell(const Command: TExCommand);
    procedure RunMoveOrCopy(const Command: TExCommand; IsMove: Boolean);
    procedure RunWrite(const Command: TExCommand);
    procedure RunRead(const Command: TExCommand);
    procedure RunQuit(Force: Boolean);
    procedure RunBuffer(const Command: TExCommand);
    procedure RunRetab(const Command: TExCommand);
    procedure Split(const Command: TExCommand; Vertical: Boolean; const Document: TDocument);
    procedure NewTab(const Path: string);
    procedure GoToTab(Index: Integer);
    procedure CloseTab(Index: Integer; Force: Boolean);
    procedure ListRegisters(const Names: string);
    procedure ListMarks(const Names: string);
    procedure ListBuffers(All: Boolean);
    procedure ListJumps;
    procedure ListChanges;
    procedure ShowInWindow(const Lines: TArray<string>);
    procedure NeedArgument(const Path: string);
    procedure CheckRange(const Command: TExCommand);
    // With `%` and `#` as the names of the files
    function Expand(const Text: string; ForShell: Boolean): string;
    procedure ApplyOption(Option: TOption; const Value: string; IsLocal, IsGlobal: Boolean);
    function FindBuffer(const Text: string): TDocument;
    procedure PutLines(const Command: TExCommand; const Text: TRegisterText);
    function NextListed(Step: Integer): TDocument;
  public
    // Set by the owner: the scheme of this name, the tools and so on. False when there is none
    OnColorScheme: reference to function(const Name: string): Boolean;
    OnFileType: reference to procedure(const Document: TDocument);
    OnYankHistory: reference to procedure(const Argument: string);
    OnUndo: reference to procedure(Redo: Boolean; Count: Integer);
    VersionText: string;
    constructor Create(const Session: TSession; const Files: TFiles; const Motions: TMotions);
    // Raises EEditorError
    procedure Execute(const Line: string);
    // Closes the window, and the program with the last one
    procedure CloseWindow(Force, MayQuit: Boolean);
    procedure SetArguments(const Paths: TArray<string>);
    function OptionText(Option: TOption): string;
    function FileArgument(const Text: string): string;
    procedure ShowTab(Offset: Integer);
  end;

implementation

// Some calls give more than is needed here
{$WARN unused-variable OFF}

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Engine.Areas,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Engine.Operators,
  Puyvim.Core.Engine.Substitutes,
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Regex.Syntax,
  Puyvim.Core.Text.Buffer,
  Puyvim.Core.Text.Files,
  Puyvim.Core.Text.Positions,
  System.Character,
  System.Generics.Collections,
  System.Generics.Defaults,
  System.Math,
  System.SysUtils;

function IsOneOf(const Text: string; const Names: array of string): Boolean;
begin
  Result := False;
  for var Name in Names do
    if Name = Text then
      Exit(True);
end;

constructor TExCommands.Create(
  const Session: TSession;
  const Files: TFiles;
  const Motions: TMotions
);
begin
  inherited Create;
  FSession := Session;
  FFiles := Files;
  FMotions := Motions;
end;

procedure TExCommands.Execute(const Line: string);
begin
  var Text := Line;
  repeat
    var Rest := '';
    var Command := ParseCommand(FSession, FMotions, Text, Rest);
    Run(Command);
    Text := Rest;
  until (Text.Trim = '') or FSession.HasQuit;
end;

procedure TExCommands.CheckRange(const Command: TExCommand);
begin
  if (Command.Last > FSession.Document.LineCount) or (Command.First < 0) then
    raise EEditorError.Create('E16: Invalid range');
end;

procedure TExCommands.Run(const Command: TExCommand);
begin
  // Only some commands know a line 0
  if (Command.RangeCount > 0) and (Command.First = 0) and
      not IsOneOf(Command.Name, ['', 'put', 'read', 'tabnext', 'tabmove', 'tabnew', 'tabedit']) then
  begin
    var Changed := Command;
    Changed.First := 1;
    Changed.Last := Max(1, Command.Last);
    Run(Changed);
    Exit;
  end;
  if Command.Name = '' then
  begin
    // A range alone goes to its line
    if Command.RangeCount > 0 then
    begin
      if FGlobalDepth = 0 then
        FSession.Window.AddJump;
      FSession.MoveToLine(Command.Last);
    end;
    Exit;
  end;
  if (Command.RangeCount > 0) and
      not (IsOneOf(
        Command.Name,
        [
          'undo',
          'redo',
          'tabnext',
          'tabprevious',
          'tabNext',
          'tabmove',
          'tabclose',
          'split',
          'vsplit',
          'new',
          'vnew',
          'buffer',
          'bnext',
          'bprevious',
          'bNext',
          'bdelete',
          'bwipeout',
          'quit',
          'close',
          'next'
        ]
      )) then
    CheckRange(Command);
  if not RunTextCommand(Command) and not RunFileCommand(Command) and
      not RunWindowCommand(Command) and not RunOtherCommand(Command) then
    raise EEditorError.Create(
      'E319: Sorry, the command is not available in this version: ' + Command.Name
    );
end;

function TExCommands.Expand(const Text: string; ForShell: Boolean): string;
begin
  Result := '';
  var I := 1;
  while I <= Length(Text) do
  begin
    var C := Text[I];
    if (C = '\') and (I < Length(Text)) and (Text[I + 1] in ['%', '#', '!']) then
    begin
      Inc(I);
      Result := Result + Text[I];
    end
    else if (C = '!') and ForShell then
      Result := Result + FSession.LastShellCommand
    else if C in ['%', '#'] then
    begin
      var Path := '';
      if C = '%' then
        Path := FSession.Document.Path
      else if FSession.Window.Alternate <> nil then
        Path := FSession.Window.Alternate.Path;
      if Path = '' then
      begin
        if C = '%' then
          raise EEditorError.Create(
            'E499: Empty file name for ''%'' or ''#'', only works with ":p:h"'
          );
        raise EEditorError.Create('E194: No alternate file name to substitute for ''#''');
      end;
      var Name := FFiles.ShortPath(Path);
      // `:p`, `:h`, `:t`, `:r` and `:e` change the name
      while (I + 2 <= Length(Text)) and (Text[I + 1] = ':') and
          (Text[I + 2] in ['p', 'h', 't', 'r', 'e']) do
      begin
        case Text[I + 2] of
          'p': Name := Path;
          'h':
          begin
            Name := ExtractFileDir(Name);
            if Name = '' then
              Name := '.';
          end;
          't': Name := ExtractFileName(Name);
          'r': Name := ChangeFileExt(Name, '');
          'e': Name := ExtractFileExt(Name).TrimLeft(['.']);
        end;
        Inc(I, 2);
      end;
      Result := Result + Name;
    end
    else
      Result := Result + C;
    Inc(I);
  end;
end;

function TExCommands.FileArgument(const Text: string): string;
begin
  Result := Expand(Text.Trim, False).Replace('\ ', ' ');
end;

{ Text }

procedure TExCommands.PutLines(const Command: TExCommand; const Text: TRegisterText);
begin
  if Text.IsEmpty then
    raise EEditorError.Create('E353: Nothing in register');
  var Lines := Text.Lines;
  var After := Command.Last;
  if Command.HasBang then
    Dec(After);
  FSession.Document.InsertLines(Max(0, After), Lines);
  var Last := Max(0, After) + Length(Lines);
  FSession.Document.SetChanged(
    TPos.At(Max(0, After) + 1, 0),
    TPos.At(Last, LastCol(Lines[High(Lines)]))
  );
  FSession.Document.AddChangeMark(TPos.At(Max(0, After) + 1, 0));
  FSession.MoveToLine(Last);
end;

procedure TExCommands.RunMoveOrCopy(const Command: TExCommand; IsMove: Boolean);
begin
  var Rest := '';
  var Target := ParseCommand(FSession, FMotions, Command.Argument, Rest);
  if (Target.RangeCount = 0) or (Target.Name <> '') then
    raise EEditorError.Create('E14: Invalid address');
  var After := Target.Last;
  if (After < 0) or (After > FSession.Document.LineCount) then
    raise EEditorError.Create('E16: Invalid range');
  var Document := FSession.Document;
  var Lines := Document.Slice(Command.First, Command.Last);
  if not IsMove then
  begin
    Document.InsertLines(After, Lines);
    Document.AddChangeMark(TPos.At(After + 1, 0));
    FSession.MoveToLine(After + Length(Lines));
    Document.SetChanged(TPos.At(After + 1, 0), TPos.At(After + Length(Lines), 0));
    Exit;
  end;
  if (After >= Command.First) and (After < Command.Last) then
    raise EEditorError.Create('E134: Cannot move a range of lines into itself');
  if (After = Command.Last) or (After = Command.First - 1) then
  begin
    FSession.MoveToLine(Command.Last);
    Exit;
  end;
  // The marks of the lines go with them
  var OldInsert := Document.LastInsert;
  var Moved := Default(TNamedMarks);
  for var Name := 'a' to 'z' do
    Moved[Name] := Document.Marks[Name];
  if After > Command.Last then
  begin
    Document.InsertLines(After, Lines);
    Document.DeleteLines(Command.First, Length(Lines));
    Dec(After, Length(Lines));
  end
  else
  begin
    Document.InsertLines(After, Lines);
    Document.DeleteLines(Command.First + Length(Lines), Length(Lines));
  end;
  if (OldInsert.Line >= Command.First) and (OldInsert.Line <= Command.Last) then
    Document.LastInsert := TPos.At(After + 1 + OldInsert.Line - Command.First, OldInsert.Col);
  for var Name := 'a' to 'z' do
    if (Moved[Name].Line >= Command.First) and (Moved[Name].Line <= Command.Last) then
      Document.Marks[Name] := TPos.At(
        After + 1 + Moved[Name].Line - Command.First,
        Moved[Name].Col
      );
  Document.AddChangeMark(TPos.At(Min(Command.First, After + 1), 0));
  Document.SetChanged(TPos.At(After + 1, 0), TPos.At(After + Length(Lines), 0));
  FSession.MoveToLine(After + Length(Lines));
end;

procedure TExCommands.RunSubstitute(const Command: TExCommand);
begin
  var Rest := '';
  var Argument := Command.Argument;
  if Command.Name = '&&' then
    Argument := '&' + Argument;
  var What := ParseSubstitution(FSession, Argument, Rest);
  if Command.Name = '~' then
    What.Pattern := FSession.Search.Text;
  FSession.Substitution := What;
  FSession.ShowsMatches := True;
  var First := Command.First;
  var Last := Command.Last;
  var Count := 0;
  if Rest <> '' then
  begin
    if not TryStrToInt(Rest, Count) or (Count <= 0) then
      raise EEditorError.Create('E488: Trailing characters: ' + Rest);
    First := Last;
    Last := Min(FSession.Document.LineCount, First + Count - 1);
  end;
  // Only joining: `:join!`
  if (What.Pattern = '\n') and (What.Replacement = '') and
      (What.Flags.Replace('g', '').Replace('e', '') = '') then
  begin
    Last := Min(FSession.Document.LineCount, Last + 1);
    if Last > First then
      JoinLines(FSession, First, Last - First + 1, False);
    FSession.MoveTo(FSession.Window.Cursor);
    Exit;
  end;
  var Counts := Default(TSubstituteCounts);
  Counts.EndLine := Last;
  Substitute(FSession, First, Last, What, Counts);
  if Counts.Matches > 0 then
    FSession.Document.SetChanged(TPos.At(First, 0), TPos.At(Counts.EndLine, 0));
  if (Counts.FirstLine > 0) and not What.Flags.Contains('n') then
    FSession.Document.AddChangeMark(TPos.At(Counts.FirstLine, 0));
  if Counts.Matches = 0 then
  begin
    if (FGlobalDepth = 0) and not What.Flags.Contains('e') and not What.Flags.Contains('c') then
      raise EEditorError.Create('E486: Pattern not found: ' + What.Pattern);
    Exit;
  end;
  if What.Flags.Contains('n') then
  begin
    FSession.Say(
      Format(
        '%d match%s on %d line%s',
        [
          Counts.Matches,
          IfThen(Counts.Matches = 1, '', 'es'),
          Counts.Lines,
          IfThen(Counts.Lines = 1, '', 's')
        ]
      )
    );
    Exit;
  end;
  if Counts.IsQuit then
    FSession.RememberWant
  else
    FSession.MoveToLine(Counts.LastLine);
  if (Counts.Matches > FSession.Options.Number(TOption.Report)) and (FGlobalDepth = 0) then
    FSession.Say(
      Format(
        '%d substitutions on %d line%s',
        [Counts.Matches, Counts.Lines, IfThen(Counts.Lines = 1, '', 's')]
      )
    );
end;

procedure TExCommands.RunGlobal(const Command: TExCommand);
begin
  if FGlobalDepth > 0 then
    raise EEditorError.Create('E147: Cannot do :global recursive with a range');
  if Command.Argument = '' then
    raise EEditorError.Create('E148: Regular expression missing from global');
  var Delimiter := Command.Argument[1];
  var Pattern := '';
  var Rest := '';
  SplitPattern(Command.Argument.Substring(1), Delimiter, Pattern, Rest);
  if Pattern = '' then
    Pattern := FSession.Search.Text
  else
    Pattern := Pattern.Replace('\' + Delimiter, Delimiter);
  if Pattern = '' then
    raise EEditorError.Create('E35: No previous regular expression');
  FSession.Search.Text := Pattern;
  FSession.Search.Offset := '';
  FSession.Registers.LastSearch := Pattern;
  FSession.ShowsMatches := True;
  var IsInverse := (Command.Name = 'vglobal') or Command.HasBang;
  var First := Command.First;
  var Last := Command.Last;
  var Document := FSession.Document;
  if Command.RangeCount = 0 then
  begin
    First := 1;
    Last := Document.LineCount;
  end;
  var Compiled := FSession.Compile(Pattern);
  var Lines := TList<Integer>.Create;
  var OldCount := Document.LineCount;
  try
    try
      for var Line := First to Last do
      begin
        var Match := Default(TMatch);
        if Compiled.FindInLine(Document, Line, 0, Match) <> IsInverse then
          Lines.Add(Line);
      end;
    except
      on E: EPatternError do
        raise EEditorError.Create(E.Message);
    end;
    if Lines.Count = 0 then
    begin
      if IsInverse then
        FSession.Complain('E538: Pattern found in every line: ' + Pattern)
      else
        FSession.Complain('E486: Pattern not found: ' + Pattern);
      Exit;
    end;
    if Rest.Trim = '' then
      Rest := 'print';
    FSession.Window.AddJump;
    // The lines that are still to come move with the changes. Nearly always all of them move by the same number
    var Index := 0;
    var Offset := 0;
    var Listener := Document.Listen(
      procedure(FirstLine, Old, New: Integer)
      begin
        if (Old = New) or (Index >= Lines.Count) then
          Exit;
        if FirstLine + Old <= Lines[Index] + Offset then
        begin
          Inc(Offset, New - Old);
          Exit;
        end;
        for var I := Index to Lines.Count - 1 do
        begin
          var Line := Lines[I] + Offset;
          if (Line >= FirstLine + New) and (Line < FirstLine + Old) then
            // Deleted; 0 with the offset in it
            Lines[I] := -1000000000
          else if Line >= FirstLine + Old then
            Lines[I] := Lines[I] + New - Old;
        end;
      end
    );
    Inc(FGlobalDepth);
    FSession.IsQuiet := True;
    try
      while Index < Lines.Count do
      begin
        FSession.CheckStop;
        var Line := Lines[Index] + Offset;
        Inc(Index);
        if Line < 1 then
          Continue;
        FSession.Window.Cursor := TPos.At(Line, 0);
        FSession.FixCursor;
        Execute(Rest);
        if FSession.HasQuit or (FSession.Document <> Document) then
          Break;
      end;
    finally
      Dec(FGlobalDepth);
      FSession.IsQuiet := False;
      Document.Unlisten(Listener);
    end;
  finally
    Lines.Free;
  end;
  FSession.FixCursor;
  FSession.MoveTo(TPos.At(FSession.Window.Cursor.Line, FSession.Window.Cursor.Col));
  var Change := Document.LineCount - OldCount;
  if Change > 0 then
    ReportLines(FSession, Change, '%d more lines')
  else
    ReportLines(FSession, -Change, '%d fewer lines');
end;

type
  TSortLine = record
    Text: string;
    Key: string;
    Number: Double;
    HasNumber: Boolean;
  end;

procedure TExCommands.RunSort(const Command: TExCommand);
begin
  var Argument := Command.Argument;
  var Flags := '';
  var Pattern: TPattern := nil;
  while Argument <> '' do
  begin
    if Argument[1] in ['n', 'f', 'x', 'o', 'b', 'i', 'u', 'r', ' '] then
    begin
      Flags := Flags + Argument[1];
      Argument := Argument.Substring(1);
    end
    else if not Argument[1].IsLetterOrDigit then
    begin
      var Text := '';
      var Rest := '';
      SplitPattern(Argument.Substring(1), Argument[1], Text, Rest);
      if Text = '' then
        Text := FSession.Search.Text;
      Pattern := FSession.Compile(Text);
      Argument := Rest;
    end
    else
      raise EEditorError.Create('E474: Invalid argument');
  end;
  var First := Command.First;
  var Last := Command.Last;
  if Command.RangeCount = 0 then
  begin
    First := 1;
    Last := FSession.Document.LineCount;
  end;
  var Lines := TList<TSortLine>.Create;
  try
    for var LineNo := First to Last do
    begin
      var Item := Default(TSortLine);
      Item.Text := FSession.Document.LineAt(LineNo);
      Item.Key := Item.Text;
      if Pattern <> nil then
      begin
        var Match := Default(TMatch);
        if Pattern.FindInLine(FSession.Document, LineNo, 0, Match) then
          if Flags.Contains('r') then
            Item.Key := Copy(
              Item.Text,
              Match.Whole.First.Col + 1,
              Match.Whole.Last.Col - Match.Whole.First.Col
            )
          else
            Item.Key := Item.Text.Substring(Match.Whole.Last.Col)
        else if Flags.Contains('r') then
          Item.Key := '';
      end;
      if Flags.Contains('i') then
        Item.Key := Item.Key.ToLower;
      if Flags.Contains('n') or Flags.Contains('x') then
      begin
        var I := 0;
        while (I < Length(Item.Key)) and not (Item.Key[I + 1] in ['0'..'9']) and
            not (Flags.Contains('x') and (Item.Key[I + 1] in ['a'..'f', 'A'..'F'])) do
          Inc(I);
        if I < Length(Item.Key) then
        begin
          Item.HasNumber := True;
          var Base := IfThen(Flags.Contains('x'), 16, 10);
          var IsNegative := (I > 0) and (Item.Key[I] = '-');
          if (Base = 16) and Item.Key.Substring(I).ToLower.StartsWith('0x') then
            Inc(I, 2);
          while I < Length(Item.Key) do
          begin
            var Digit := Pos(Item.Key[I + 1].ToLower, Copy('0123456789abcdef', 1, Base)) - 1;
            if Digit < 0 then
              Break;
            Item.Number := Item.Number * Base + Digit;
            Inc(I);
          end;
          if IsNegative then
            Item.Number := -Item.Number;
        end;
      end;
      Lines.Add(Item);
    end;
    var ByNumber := Flags.Contains('n') or Flags.Contains('x');
    var CompareLines: TComparison<TSortLine> := function(const A, B: TSortLine): Integer
    begin
      if ByNumber then
      begin
        Result := Ord(A.HasNumber) - Ord(B.HasNumber);
        if (Result = 0) and A.HasNumber then
          Result := Ord(A.Number > B.Number) - Ord(A.Number < B.Number);
      end
      else
        Result := CompareStr(A.Key, B.Key);
      if Command.HasBang then
        Result := -Result;
    end;
    Lines.Sort(TComparer<TSortLine>.Construct(CompareLines));
    var New: TArray<string> := nil;
    SetLength(New, Lines.Count);
    var Count := 0;
    for var I := 0 to Lines.Count - 1 do
    begin
      if Flags.Contains('u') and (I > 0) and (CompareLines(Lines[I - 1], Lines[I]) = 0) then
        Continue;
      New[Count] := Lines[I].Text;
      Inc(Count);
    end;
    SetLength(New, Count);
    FSession.Document.ReplaceLines(First, Last - First + 1, New);
    FSession.Document.AddChangeMark(TPos.At(First, 0));
    ReportLines(FSession, Last - First + 1 - Count, '%d fewer lines');
  finally
    Lines.Free;
  end;
  FSession.MoveToLine(First);
end;

procedure TExCommands.RunRetab(const Command: TExCommand);
begin
  var Document := FSession.Document;
  var First := Command.First;
  var Last := Command.Last;
  if Command.RangeCount = 0 then
  begin
    First := 1;
    Last := Document.LineCount;
  end;
  var OldTab := Document.Options.TabWidth;
  var FirstChanged := 0;
  // The cursor on a tab is at its end
  var Cursor := FSession.Window.Cursor;
  var Cell_ := FSession.CellOf(Cursor);
  Inc(Cell_, Max(0, FSession.Widths.CharWidth(FSession.Line, Cursor.Col, Cell_, OldTab) - 1));
  var NewTab := StrToIntDef(Command.Argument, OldTab);
  for var Line := First to Last do
  begin
    var Text := Document.LineAt(Line);
    if (Text.IndexOf(Tab) < 0) and not Command.HasBang then
      Continue;
    var New := '';
    var Cell := 0;
    var I := 1;
    while I <= Length(Text) do
    begin
      // A run of blanks that has a tab in it is written anew
      var Stop := I;
      var HasTab := Command.HasBang;
      var StopCell := Cell;
      while (Stop <= Length(Text)) and (Text[Stop] in [' ', Tab]) do
      begin
        if Text[Stop] = Tab then
        begin
          HasTab := True;
          StopCell := (StopCell div OldTab + 1) * OldTab;
        end
        else
          Inc(StopCell);
        Inc(Stop);
      end;
      if Stop > I then
      begin
        if not HasTab then
          New := New + Copy(Text, I, Stop - I)
        else if Document.Options.Flag(TOption.Expandtab) then
          New := New + StringOfChar(' ', StopCell - Cell)
        else
        begin
          while (Cell div NewTab + 1) * NewTab <= StopCell do
          begin
            New := New + Tab;
            Cell := (Cell div NewTab + 1) * NewTab;
          end;
          New := New + StringOfChar(' ', StopCell - Cell);
        end;
        Cell := StopCell;
        I := Stop;
      end
      else
      begin
        var Count := CharLength(Text, I - 1);
        New := New + Copy(Text, I, Count);
        Inc(Cell, FSession.Widths.CharWidth(Text, I - 1, Cell, OldTab));
        Inc(I, Count);
      end;
    end;
    if New <> Text then
    begin
      Document.SetLine(Line, New);
      if FirstChanged = 0 then
        FirstChanged := Line;
    end;
  end;
  if FirstChanged > 0 then
    Document.AddChangeMark(TPos.At(FirstChanged, 0));
  FSession.MoveTo(TPos.At(Cursor.Line, FSession.ColAt(Cursor.Line, Cell_)));
  if Command.Argument <> '' then
    ApplyOption(TOption.Tabstop, IntToStr(NewTab), True, False);
end;

function TExCommands.RunTextCommand(const Command: TExCommand): Boolean;
begin
  Result := True;
  var Document := FSession.Document;
  var Register_ := #0;
  var Amount := 0;
  var First := Command.First;
  var Last := Command.Last;
  if IsOneOf(
    Command.Name,
    ['delete', 'yank', 'put', '<', '>', 'join', 'print', 'Print', 'number', '#', 'list']
  ) then
  begin
    // `[x] [count]`
    var Argument := Command.Argument;
    if (Argument <> '') and (IsOneOf(Command.Name, ['delete', 'yank', 'put'])) and
        not (Argument[1] in ['0'..'9']) then
    begin
      Register_ := Argument[1];
      if not TRegisters.IsValid(Register_, Command.Name <> 'put') then
        raise EEditorError.Create('E488: Trailing characters: ' + Argument);
      Argument := Argument.Substring(1).Trim;
    end;
    while (IsOneOf(Command.Name, ['<', '>'])) and Argument.StartsWith(Command.Name) do
    begin
      Inc(Amount);
      Argument := Argument.Substring(1);
    end;
    var Count := 0;
    if Argument <> '' then
    begin
      if not TryStrToInt(Argument.Trim, Count) then
        raise EEditorError.Create('E488: Trailing characters: ' + Argument);
      if Count <= 0 then
        raise EEditorError.Create('E939: Positive count required');
      First := Last;
      Last := Min(Document.LineCount, First + Count - 1);
      if Command.Name = 'join' then
        Last := Min(Document.LineCount, First + Max(1, Count - 1));
    end
    else if (Command.Name = 'join') and (First = Last) then
      Last := Min(Document.LineCount, First + 1);
  end;
  case Command.Name of
    'delete':
    begin
      if Document.IsEmpty then
        raise EEditorError.Create('E749: Empty buffer');
      DeleteArea(FSession, AreaOfLines(Max(1, First), Last), Register_, False);
      FSession.MoveToLine(FSession.Window.Cursor.Line);
    end;
    'yank':
      YankArea(FSession, AreaOfLines(First, Last), Register_);
    'put':
      PutLines(Command, FSession.Registers.Read(Register_));
    'move':
      RunMoveOrCopy(Command, True);
    't', 'copy':
      RunMoveOrCopy(Command, False);
    '>', '<':
    begin
      ShiftLines(FSession, First, Last, IfThen(Command.Name = '>', 1 + Amount, -1 - Amount));
      Document.AddChangeMark(TPos.At(First, 0));
      FSession.MoveToLine(Last);
    end;
    'join':
    begin
      if Last > First then
      begin
        JoinLines(FSession, First, Last - First + 1, not Command.HasBang);
        FSession.MoveToLine(First);
      end
      else
        FSession.MoveKeepingWant(First);
    end;
    'print', 'Print', 'number', '#', 'list':
    begin
      for var Line := First to Last do
      begin
        var Text := Document.LineAt(Line);
        if Command.Name = 'list' then
          Text := ShowKeys(Text) + '$';
        if (IsOneOf(Command.Name, ['number', '#'])) or
            FSession.Window.Options.Flag(TOption.Number) then
          Text := Format('%3d ', [Line]) + Text;
        FSession.List([Text]);
      end;
      FSession.MoveToLine(Last);
    end;
    'substitute', '&', '&&', '~':
      RunSubstitute(Command);
    'global', 'vglobal':
      RunGlobal(Command);
    'normal':
    begin
      if Command.Argument = '' then
        raise EEditorError.Create('E471: Argument required');
      if Command.RangeCount = 0 then
        FSession.OnRunKeys(Command.Argument, not Command.HasBang)
      else
        for var Line := First to Last do
        begin
          // When the lines have become fewer, on the last one
          FSession.Window.Cursor := TPos.At(Min(Line, FSession.Document.LineCount), 0);
          FSession.OnRunKeys(Command.Argument, not Command.HasBang);
        end;
    end;
    'sort':
      RunSort(Command);
    'retab':
      RunRetab(Command);
    '=':
      FSession.Say(IntToStr(IfThen(Command.RangeCount = 0, Document.LineCount, Last)));
    'k', 'mark':
    begin
      if (Length(Command.Argument) <> 1) or not (Command.Argument[1] in ['a'..'z', 'A'..'Z']) then
        raise EEditorError.Create('E191: Argument must be a letter or forward/backward quote');
      if Command.Argument[1] in ['a'..'z'] then
        Document.Marks[Command.Argument[1]] := TPos.At(Last, FSession.FirstNonBlank(Last))
      else
      begin
        var Mark := Default(TJump);
        Mark.Document := Document;
        Mark.Pos := TPos.At(Last, 0);
        FSession.GlobalMarks.AddOrSetValue(Command.Argument[1], Mark);
      end;
    end;
    'delmarks':
      if Command.HasBang then
      begin
        for var Name := 'a' to 'z' do
          Document.Marks[Name] := Default(TPos);
      end
      else
      begin
        if Command.Argument = '' then
          raise EEditorError.Create('E471: Argument required');
        var I := 1;
        while I <= Length(Command.Argument) do
        begin
          var From := Command.Argument[I];
          var To_ := From;
          if (I + 2 <= Length(Command.Argument)) and (Command.Argument[I + 1] = '-') then
          begin
            To_ := Command.Argument[I + 2];
            Inc(I, 2);
          end;
          for var Name := From to To_ do
            if Name in ['a'..'z'] then
              Document.Marks[Name] := Default(TPos)
            else
              FSession.GlobalMarks.Remove(Name);
          Inc(I);
        end;
      end;
    'undo':
      if (Command.RangeCount > 0) or (Command.Argument <> '') then
        raise EEditorError.Create('E830: Undo number ' + Command.Argument + ' not found')
      else
        OnUndo(False, 1);
    'redo':
      OnUndo(True, 1);
    '!':
      RunShell(Command);
    '@':
    begin
      var Name := '"';
      if Command.Argument <> '' then
        Name := Command.Argument[1];
      var Text := FSession.Registers.Read(Name);
      if Name = '@' then
        Text := FSession.Registers.Read(FSession.LastMacro);
      for var Line in Text.Lines do
        Execute(Line);
    end;
  else
    Result := False;
  end;
end;

procedure TExCommands.RunShell(const Command: TExCommand);
begin
  if (Command.Argument = '') and (Command.RangeCount = 0) then
    raise EEditorError.Create('E471: Argument required');
  var Text := Expand(Command.Argument, True);
  FSession.LastShellCommand := Text;
  if Command.RangeCount > 0 then
  begin
    FilterLines(FSession, Max(1, Command.First), Command.Last, Text);
    FSession.MoveToLine(FSession.Window.Cursor.Line);
  end
  else if FSession.Input.Frontend <> nil then
    FSession.Input.Frontend.RunInteractive(ShellOf(FSession), Text);
end;

{ Files and buffers }

procedure TExCommands.RunWrite(const Command: TExCommand);
begin
  var Argument := Command.Argument;
  if Argument.StartsWith('!') then
  begin
    // To a command
    var Text := Expand(Argument.Substring(1).Trim, True);
    FSession.LastShellCommand := Text;
    var First := Command.First;
    var Last := Command.Last;
    if Command.RangeCount = 0 then
    begin
      First := 1;
      Last := FSession.Document.LineCount;
    end;
    var Output := '';
    var Code := FSession.Host.RunFilter(
      ShellOf(FSession),
      Text,
      string.Join(#10, FSession.Document.Slice(First, Last)) + #10,
      Output
    );
    if Output <> '' then
      FSession.List(SplitLines(Output.TrimRight([#10, #13])));
    if Code <> 0 then
      FSession.Complain('shell returned ' + IntToStr(Code));
    Exit;
  end;
  var Options := Default(TWriteOptions);
  Options.Force := Command.HasBang;
  if Argument.StartsWith('>>') then
  begin
    Options.Append := True;
    Argument := Argument.Substring(2).Trim;
  end;
  if Command.RangeCount > 0 then
  begin
    Options.First := Command.First;
    Options.Last := Command.Last;
  end;
  if Argument.StartsWith('++') then
  begin
    var Blank := Argument.IndexOf(' ');
    if Blank < 0 then
      Blank := Length(Argument);
    var Item := Argument.Substring(2, Blank - 2);
    Argument := Argument.Substring(Blank).Trim;
    if Item.StartsWith('enc=') then
      ApplyOption(TOption.Fileencoding, Item.Substring(4), True, False)
    else if Item.StartsWith('ff=') then
      ApplyOption(TOption.Fileformat, Item.Substring(3), True, False)
    else
      raise EEditorError.Create('E474: Invalid argument');
  end;
  FFiles.Write(FSession.Document, FileArgument(Argument), Options);
end;

procedure TExCommands.RunRead(const Command: TExCommand);
begin
  var Lines: TArray<string> := nil;
  if Command.Argument.StartsWith('!') then
  begin
    var Text := Expand(Command.Argument.Substring(1).Trim, True);
    FSession.LastShellCommand := Text;
    var Output := '';
    var Code := FSession.Host.RunFilter(ShellOf(FSession), Text, '', Output);
    Output := Output.Replace(#13#10, #10);
    if Output.EndsWith(#10) then
      Output := Output.Substring(0, Length(Output) - 1);
    if Output <> '' then
      Lines := SplitLines(Output);
    if Code <> 0 then
      FSession.Complain('shell returned ' + IntToStr(Code));
  end
  else
  begin
    var Path := FileArgument(Command.Argument);
    if Path = '' then
      Path := FSession.Document.Path;
    if Path = '' then
      raise EEditorError.Create('E32: No file name');
    Lines := FFiles.ReadText(Path);
  end;
  if Lines = nil then
    Exit;
  FSession.Document.InsertLines(Command.Last, Lines);
  FSession.Document.SetChanged(
    TPos.At(Command.Last + 1, 0),
    TPos.At(Command.Last + Length(Lines), 0)
  );
  FSession.MoveToLine(Command.Last + 1);
end;

procedure TExCommands.SetArguments(const Paths: TArray<string>);
begin
  FArguments := Paths;
  FArgumentIndex := 0;
end;

procedure TExCommands.CloseWindow(Force, MayQuit: Boolean);
begin
  var Document := FSession.Document;
  var IsLast := (FSession.Tabs.Count = 1) and (Length(FSession.TabPage.Windows) = 1);
  if IsLast and not MayQuit then
    raise EEditorError.Create('E444: Cannot close last window');
  var Shown := 0;
  for var Window in FSession.AllWindows do
    if Window.Document = Document then
      Inc(Shown);
  if (Shown = 1) and Document.IsModified and not Force and
      not (FSession.Options.Flag(TOption.Hidden) and not IsLast) then
    raise EEditorError.Create('E37: No write since last change (add ! to override)');
  if IsLast then
  begin
    if not Force then
      for var Other in FSession.Documents do
        if Other.IsModified and (Other <> Document) then
        begin
          FFiles.Show(Other, True);
          raise EEditorError.Create(
            'E162: No write since last change for buffer "' + FFiles.DisplayName(Other) + '"'
          );
        end;
    FSession.HasQuit := True;
    Exit;
  end;
  if Length(FSession.TabPage.Windows) > 1 then
  begin
    FSession.TabPage.Close(FSession.Window);
    FSession.Arrange;
  end
  else
  begin
    var Tab := FSession.TabPage;
    var Index := FSession.Tabs.IndexOf(Tab);
    FSession.Tabs.Delete(Index);
    FSession.SetTab(FSession.Tabs[Min(Index, FSession.Tabs.Count - 1)]);
    Tab.Free;
  end;
  if Force and Document.IsModified and not FSession.IsShown(Document) and
      not FSession.Options.Flag(TOption.Hidden) then
  begin
    FFiles.DropSwap(Document);
    Document.IsLoaded := False;
    Document.Load(nil);
  end;
end;

procedure TExCommands.RunQuit(Force: Boolean);
begin
  if not Force then
    for var Document in FSession.Documents do
      if Document.IsModified then
      begin
        if Document <> FSession.Document then
          raise EEditorError.Create(
            'E162: No write since last change for buffer "' + FFiles.DisplayName(Document) + '"'
          );
        raise EEditorError.Create('E37: No write since last change (add ! to override)');
      end;
  FSession.HasQuit := True;
end;

function TExCommands.FindBuffer(const Text: string): TDocument;
begin
  var Number := 0;
  if TryStrToInt(Text, Number) then
  begin
    Result := FSession.DocumentOfNumber(Number);
    if Result = nil then
      raise EEditorError.Create('E86: Buffer ' + Text + ' does not exist');
    Exit;
  end;
  if Text = '%' then
    Exit(FSession.Document);
  if Text = '#' then
  begin
    if FSession.Window.Alternate = nil then
      raise EEditorError.Create('E23: No alternate file');
    Exit(FSession.Window.Alternate);
  end;
  Result := FSession.FindDocument(FSession.Host.FullPath(Text));
  if Result <> nil then
    Exit;
  for var Document in FSession.Documents do
    if Document.IsListed and FFiles.ShortPath(Document.Path).Contains(Text) then
    begin
      if Result <> nil then
        raise EEditorError.Create('E93: More than one match for ' + Text);
      Result := Document;
    end;
  if Result = nil then
    raise EEditorError.Create('E94: No matching buffer for ' + Text);
end;

function TExCommands.NextListed(Step: Integer): TDocument;
begin
  var Listed: TArray<TDocument> := nil;
  var Index := -1;
  for var Document in FSession.Documents do
    if Document.IsListed or (Document = FSession.Document) then
    begin
      if Document = FSession.Document then
        Index := Length(Listed);
      Listed := Listed + [Document];
    end;
  var Count := Length(Listed);
  Result := Listed[((Index + Step) mod Count + Count) mod Count];
end;

procedure TExCommands.RunBuffer(const Command: TExCommand);
begin
  var Count := 1;
  if Command.RangeCount > 0 then
    Count := Command.Last;
  if Command.Argument <> '' then
    Count := StrToIntDef(Command.Argument, Count);
  case Command.Name of
    'buffer', 'sbuffer':
    begin
      var Document := FSession.Document;
      if Command.Argument <> '' then
        Document := FindBuffer(Command.Argument)
      else if Command.RangeCount > 0 then
        Document := FindBuffer(IntToStr(Command.Last));
      if Command.Name = 'sbuffer' then
        Split(Default(TExCommand), False, Document)
      else
        FFiles.Show(Document, Command.HasBang);
    end;
    'bnext':
      FFiles.Show(NextListed(Count), Command.HasBang);
    'bprevious', 'bNext':
      FFiles.Show(NextListed(-Count), Command.HasBang);
    'bfirst', 'brewind', 'blast':
    begin
      var Found: TDocument := nil;
      for var Document in FSession.Documents do
        if Document.IsListed and ((Found = nil) or (Command.Name = 'blast')) then
          Found := Document;
      if Found <> nil then
        FFiles.Show(Found, Command.HasBang);
    end;
    'bmodified':
    begin
      for var Document in FSession.Documents do
        if Document.IsModified and (Document <> FSession.Document) then
        begin
          FFiles.Show(Document, Command.HasBang);
          Exit;
        end;
      raise EEditorError.Create('E84: No modified buffer found');
    end;
    'bdelete', 'bwipeout', 'bunload':
    begin
      var Wanted: TArray<TDocument> := nil;
      if Command.Argument <> '' then
        for var Name in Command.Argument.Split([' ']) do
        begin
          if Name <> '' then
            Wanted := Wanted + [FindBuffer(Name)];
        end
      else if Command.RangeCount > 0 then
        for var Number := Command.First to Command.Last do
        begin
          var Document := FSession.DocumentOfNumber(Number);
          if Document <> nil then
            Wanted := Wanted + [Document];
        end
      else
        Wanted := [FSession.Document];
      for var Document in Wanted do
        FFiles.Close(Document, Command.HasBang, Command.Name = 'bwipeout');
    end;
  end;
end;

procedure TExCommands.NeedArgument(const Path: string);
begin
  if Path = '' then
    raise EEditorError.Create('E471: Argument required');
end;

function TExCommands.RunFileCommand(const Command: TExCommand): Boolean;
begin
  Result := True;
  case Command.Name of
    'write':
      RunWrite(Command);
    'update':
      if FSession.Document.IsModified then
        RunWrite(Command);
    'wq', 'xit', 'exit':
    begin
      if (Command.Name = 'wq') or FSession.Document.IsModified or (Command.Argument <> '') then
        RunWrite(Command);
      CloseWindow(Command.HasBang, True);
    end;
    'quit':
      CloseWindow(Command.HasBang, True);
    'close':
      CloseWindow(Command.HasBang, False);
    'hide':
    begin
      var Old := FSession.Options.Text(TOption.Hidden);
      FSession.Options.Assign(TOptionLayer.SetEverywhere, TOption.Hidden, '1');
      try
        CloseWindow(False, False);
      finally
        FSession.Options.Assign(TOptionLayer.SetEverywhere, TOption.Hidden, Old);
      end;
    end;
    'qall', 'quitall':
      RunQuit(Command.HasBang);
    'wall':
      FFiles.WriteAll(Command.HasBang);
    'wqall', 'xall':
    begin
      FFiles.WriteAll(Command.HasBang);
      RunQuit(Command.HasBang);
    end;
    'edit', 'ex', 'view':
    begin
      var Argument := Command.Argument;
      var Encoding := '';
      var Ending := '';
      var GoTo_ := '';
      while Argument.StartsWith('+') do
      begin
        var Blank := Argument.IndexOf(' ');
        if Blank < 0 then
          Blank := Length(Argument);
        var Item := Argument.Substring(0, Blank);
        Argument := Argument.Substring(Blank).Trim;
        if Item.StartsWith('++enc=') then
          Encoding := Item.Substring(6)
        else if Item.StartsWith('++ff=') then
          Ending := Item.Substring(5)
        else if not Item.StartsWith('++') then
          GoTo_ := Item.Substring(1)
        else
          raise EEditorError.Create('E474: Invalid argument: ' + Item);
      end;
      var Path := FileArgument(Argument);
      if (Encoding <> '') or (Ending <> '') then
      begin
        var Document := FSession.Document;
        if Path <> '' then
          Document := FFiles.DocumentOf(Path);
        if Document.IsModified and not Command.HasBang then
          raise EEditorError.Create('E37: No write since last change (add ! to override)');
        Document.ForcedEncoding := Encoding;
        Document.ForcedEnding := Ending;
        if Document = FSession.Document then
          FFiles.Reload(Document)
        else
        begin
          Document.IsLoaded := False;
          FFiles.Show(Document, Command.HasBang);
        end;
      end
      else
        FFiles.Edit(Path, Command.HasBang);
      if Command.Name = 'view' then
        FSession.Document.Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '1');
      if GoTo_ <> '' then
        Execute(GoTo_);
    end;
    'enew':
    begin
      var Document := FSession.AddDocument('');
      Document.IsLoaded := True;
      FFiles.Show(Document, Command.HasBang);
    end;
    'read':
      RunRead(Command);
    'saveas':
    begin
      NeedArgument(Command.Argument);
      var Options := Default(TWriteOptions);
      Options.Force := Command.HasBang;
      var Path := FSession.Host.FullPath(FileArgument(Command.Argument));
      var Document := FSession.Document;
      FFiles.Write(Document, Path, Options);
      if Document.Path <> Path then
      begin
        FFiles.DropSwap(Document);
        Document.Path := Path;
        Document.Stamp := FSession.Host.StampOf(Path);
        Document.IsNew := False;
        Document.MarkSaved;
        FSession.Registers.FileName := FFiles.ShortPath(Path);
        if Assigned(FSession.OnDocumentOpened) then
          FSession.OnDocumentOpened(Document);
      end;
    end;
    'file':
    begin
      if Command.Argument <> '' then
      begin
        FSession.Document.Path := FSession.Host.FullPath(FileArgument(Command.Argument));
        FSession.Document.Stamp := '';
        FSession.Registers.FileName := FFiles.ShortPath(FSession.Document.Path);
      end;
      var Document := FSession.Document;
      FSession.Say(
        Format(
          '"%s"%s%s %d lines --%d%%--',
          [
            FFiles.DisplayName(Document),
            IfThen(Document.IsModified, ' [Modified]', ''),
            IfThen(Document.IsNew, ' [New]', ''),
            Document.LineCount,
            FSession.Window.Cursor.Line * 100 div Document.LineCount
          ]
        )
      );
    end;
    'buffer', 'sbuffer', 'bnext', 'bprevious', 'bNext', 'bfirst', 'brewind', 'blast', 'bmodified', 'bdelete', 'bwipeout', 'bunload':
      RunBuffer(Command);
    'ls', 'files', 'buffers':
      ListBuffers(Command.HasBang);
    'args':
    begin
      var Text := '';
      for var I := 0 to High(FArguments) do
        if I = FArgumentIndex then
          Text := Text + '[' + FArguments[I] + '] '
        else
          Text := Text + FArguments[I] + ' ';
      FSession.Say(Text.Trim);
    end;
    'next', 'previous', 'Next', 'first', 'rewind', 'last':
    begin
      var Step := 1;
      if IsOneOf(Command.Name, ['previous', 'Next']) then
        Step := -1;
      var Index := FArgumentIndex + Step;
      if IsOneOf(Command.Name, ['first', 'rewind']) then
        Index := 0
      else if Command.Name = 'last' then
        Index := High(FArguments);
      if Length(FArguments) < 2 then
        raise EEditorError.Create('E163: There is only one file to edit');
      if Index < 0 then
        raise EEditorError.Create('E164: Cannot go before first file');
      if Index > High(FArguments) then
        raise EEditorError.Create('E165: Cannot go beyond last file');
      FFiles.Edit(FArguments[Index], Command.HasBang);
      FArgumentIndex := Index;
    end;
    'recover':
    begin
      FSession.Document.IsLoaded := False;
      FFiles.Load(FSession.Document);
    end;
  else
    Result := False;
  end;
end;

{ Windows and tab pages }

procedure TExCommands.Split(
  const Command: TExCommand;
  Vertical: Boolean;
  const Document: TDocument
);
begin
  var Old := FSession.Window;
  var Shown := Document;
  var IsNew := False;
  if Shown = nil then
  begin
    Shown := Old.Document;
    if IsOneOf(Command.Name, ['new', 'vnew']) then
    begin
      if Command.Argument = '' then
      begin
        Shown := FSession.AddDocument('');
        Shown.IsLoaded := True;
      end
      else
        Shown := FFiles.DocumentOf(FileArgument(Command.Argument));
      IsNew := True;
    end
    else if Command.Argument <> '' then
    begin
      Shown := FFiles.DocumentOf(FileArgument(Command.Argument));
      IsNew := True;
    end;
  end
  else
    IsNew := True;
  if (Vertical and (Old.Width < 5)) or (not Vertical and (Old.Height < 3)) then
    raise EEditorError.Create('E36: Not enough room');
  Old.Document.Cursor := Old.Cursor;
  FFiles.Load(Shown);
  var Window := FSession.NewWindow(Shown);
  var After := FSession.Options.Flag(TOption.Splitbelow);
  if Vertical then
    After := FSession.Options.Flag(TOption.Splitright);
  if not IsNew then
  begin
    Window.Cursor := Old.Cursor;
    Window.Want := Old.Want;
    Window.Top := Old.Top;
    Window.Jumps.AddRange(Old.Jumps.ToArray);
    Window.JumpIndex := Old.JumpIndex;
    Window.Alternate := Old.Alternate;
    Window.Options.CopyFrom(Old.Options);
    Window.Options.AssignAll(TOptionLayer.SetHere, Old.Options.Layer(TOptionLayer.SetHere));
  end
  else
    Window.Alternate := Old.Document;
  var Size := 0;
  if Command.RangeCount > 0 then
    Size := Command.Last;
  FSession.TabPage.SplitWindow(Window, Vertical, After, Size);
  FSession.Arrange;
  FSession.CountUse(Shown);
  FSession.Registers.FileName := FFiles.ShortPath(Shown.Path);
  if Command.Name = 'sview' then
    Shown.Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '1');
end;

procedure TExCommands.NewTab(const Path: string);
begin
  var Document: TDocument := nil;
  if Path = '' then
  begin
    Document := FSession.AddDocument('');
    Document.IsLoaded := True;
  end
  else
    Document := FFiles.DocumentOf(Path);
  FFiles.Load(Document);
  FSession.Window.Document.Cursor := FSession.Window.Cursor;
  var Tab := TTabPage.Create(FSession.NewWindow(Document));
  FSession.Tabs.Insert(FSession.Tabs.IndexOf(FSession.TabPage) + 1, Tab);
  FSession.SetTab(Tab);
  FSession.CountUse(Document);
  FSession.Registers.FileName := FFiles.ShortPath(Document.Path);
end;

procedure TExCommands.GoToTab(Index: Integer);
begin
  FSession.SetTab(FSession.Tabs[Index]);
  FSession.CountUse(FSession.Document);
  FSession.Registers.FileName := FFiles.ShortPath(FSession.Document.Path);
end;

procedure TExCommands.ShowTab(Offset: Integer);
begin
  var Count := FSession.Tabs.Count;
  GoToTab(((FSession.Tabs.IndexOf(FSession.TabPage) + Offset) mod Count + Count) mod Count);
end;

procedure TExCommands.CloseTab(Index: Integer; Force: Boolean);
begin
  if FSession.Tabs.Count = 1 then
    raise EEditorError.Create('E784: Cannot close last tab page');
  var Tab := FSession.Tabs[Index];
  if not Force and not FSession.Options.Flag(TOption.Hidden) then
    for var Window in Tab.Windows do
      if Window.Document.IsModified then
        raise EEditorError.Create('E37: No write since last change (add ! to override)');
  FSession.Tabs.Delete(Index);
  if Tab = FSession.TabPage then
    GoToTab(Min(Index, FSession.Tabs.Count - 1));
  Tab.Free;
  FSession.Arrange;
end;

function TExCommands.RunWindowCommand(const Command: TExCommand): Boolean;
begin
  Result := True;
  var Tabs := FSession.Tabs;
  var Current := Tabs.IndexOf(FSession.TabPage);
  var HasNumber := (Command.RangeCount > 0) or (Command.Argument <> '');
  var Number := Command.Last;
  case Command.Name of
    'split', 'new', 'sview':
      Split(Command, False, nil);
    'vsplit', 'vnew':
      Split(Command, True, nil);
    'only':
    begin
      for var Window in FSession.TabPage.Windows do
        if Window <> FSession.Window then
        begin
          if Window.Document.IsModified and not Command.HasBang and
              not FSession.Options.Flag(TOption.Hidden) and
              (Window.Document <> FSession.Document) then
            raise EEditorError.Create('E445: Other window contains changes');
          FSession.TabPage.Close(Window);
        end;
      FSession.Arrange;
    end;
    'tabnew', 'tabedit':
      NewTab(FileArgument(Command.Argument));
    'tabnext':
    begin
      if Command.Argument <> '' then
        Number := StrToIntDef(Command.Argument, 0);
      if HasNumber then
      begin
        if (Number < 1) or (Number > Tabs.Count) then
          raise EEditorError.Create('E475: Invalid argument: ' + Command.Argument);
        GoToTab(Number - 1);
      end
      else
        ShowTab(1);
    end;
    'tabprevious', 'tabNext':
    begin
      if Command.Argument <> '' then
        Number := StrToIntDef(Command.Argument, 1);
      ShowTab(-IfThen(HasNumber, Number, 1));
    end;
    'tabfirst', 'tabrewind':
      GoToTab(0);
    'tablast':
      GoToTab(Tabs.Count - 1);
    'tabclose':
    begin
      if Command.Argument <> '' then
        Number := StrToIntDef(Command.Argument, 0);
      if HasNumber then
        Current := Number - 1;
      if (Current < 0) or (Current >= Tabs.Count) then
        raise EEditorError.Create('E475: Invalid argument: ' + Command.Argument);
      CloseTab(Current, Command.HasBang);
    end;
    'tabonly':
      for var I := Tabs.Count - 1 downto 0 do
        if Tabs[I] <> FSession.TabPage then
          CloseTab(I, Command.HasBang);
    'tabmove':
    begin
      var Target := Tabs.Count - 1;
      if Command.Argument.StartsWith('+') then
        Target := Current + StrToIntDef(Command.Argument.Substring(1), 1)
      else if Command.Argument.StartsWith('-') then
        Target := Current - StrToIntDef(Command.Argument.Substring(1), 1)
      else if HasNumber then
      begin
        Target := StrToIntDef(Command.Argument, Command.Last);
        if Target > Current then
          Dec(Target);
      end;
      Tabs.Move(Current, EnsureRange(Target, 0, Tabs.Count - 1));
    end;
    'tabs':
    begin
      var Lines: TArray<string> := nil;
      for var I := 0 to Tabs.Count - 1 do
      begin
        Lines := Lines + ['Tab page ' + IntToStr(I + 1)];
        for var Window in Tabs[I].Windows do
          Lines := Lines +
              [
                IfThen(Window = FSession.Window, '>', ' ') + ' ' +
                    IfThen(Window.Document.IsModified, '+', ' ') + ' ' +
                    FFiles.DisplayName(Window.Document)
              ];
      end;
      FSession.List(Lines);
    end;
  else
    Result := False;
  end;
end;

{ Lists }

procedure TExCommands.ListRegisters(const Names: string);
begin
  var Lines: TArray<string> := ['Type Name Content'];
  for var Name in '"0123456789abcdefghijklmnopqrstuvwxyz-*+.:%#/' do
  begin
    if (Names.Trim <> '') and not Names.Contains(Name) then
      Continue;
    var Text := FSession.Registers.Read(Name);
    if Text.IsEmpty then
      Continue;
    var Kind := 'c';
    if Text.Kind = TRegisterKind.Lines then
      Kind := 'l'
    else if Text.Kind = TRegisterKind.Block then
      Kind := 'b';
    var Content := string.Join('^J', Text.Lines);
    if Text.Kind = TRegisterKind.Lines then
      Content := Content + '^J';
    Lines := Lines +
        [
          Copy(
            '  ' + Kind + '  "' + Name + '   ' + ShowKeys(Content),
            1,
            Max(20, FSession.ScreenWidth - 1)
          )
        ];
  end;
  FSession.Listing.Lines.AddRange(Lines);
end;

procedure TExCommands.ListMarks(const Names: string);
begin
  var Document := FSession.Document;
  var Lines: TArray<string> := ['mark line  col file/text'];
  var Add: TProc<Char, TPos, string> := procedure(Name: Char; Pos: TPos; Text: string)
  begin
    if Pos.IsSet and ((Names.Trim = '') or Names.Contains(Name)) then
      Lines := Lines + [Format(' %s %6d %4d %s', [Name, Pos.Line, Pos.Col, Text])];
  end;
  Add('''', FSession.Window.PreviousJump, Document.LineAt(FSession.Window.PreviousJump.Line));
  for var Name := 'a' to 'z' do
    Add(Name, Document.Marks[Name], Document.LineAt(Document.Marks[Name].Line).Trim);
  for var Pair in FSession.GlobalMarks do
    if Pair.Value.Document = Document then
      Add(Pair.Key, Pair.Value.Pos, Document.LineAt(Pair.Value.Pos.Line).Trim)
    else
      Add(Pair.Key, Pair.Value.Pos, FFiles.DisplayName(Pair.Value.Document));
  Add('"', Document.LastExit, Document.LineAt(Document.LastExit.Line).Trim);
  Add('[', Document.ChangeStart, Document.LineAt(Document.ChangeStart.Line).Trim);
  Add(']', Document.ChangeEnd, Document.LineAt(Document.ChangeEnd.Line).Trim);
  Add('^', Document.LastInsert, Document.LineAt(Document.LastInsert.Line).Trim);
  Add('.', Document.LastChange, Document.LineAt(Document.LastChange.Line).Trim);
  Add('<', Document.VisualStart, Document.LineAt(Document.VisualStart.Line).Trim);
  Add('>', Document.VisualEnd, Document.LineAt(Document.VisualEnd.Line).Trim);
  FSession.Listing.Lines.AddRange(Lines);
end;

procedure TExCommands.ListBuffers(All: Boolean);
begin
  var Lines: TArray<string> := nil;
  for var Document in FSession.Documents do
    if Document.IsListed or All then
    begin
      var Flags: string := ' ';
      if not Document.IsListed then
        Flags := 'u';
      if Document = FSession.Document then
        Flags := Flags + '%'
      else if Document = FSession.Window.Alternate then
        Flags := Flags + '#'
      else
        Flags := Flags + ' ';
      if not Document.IsLoaded then
        Flags := Flags + ' '
      else if FSession.IsShown(Document) then
        Flags := Flags + 'a'
      else
        Flags := Flags + 'h';
      Flags := Flags + IfThen(Document.Options.Flag(TOption.Readonly), '=', ' ') +
          IfThen(Document.IsModified, '+', ' ');
      var Line := Document.Cursor.Line;
      if Document = FSession.Document then
        Line := FSession.Window.Cursor.Line;
      if not Document.IsLoaded then
        Line := 0;
      Lines := Lines +
          [
            Format(
              '%3d%s %-30s line %d',
              [Document.Number, Flags, '"' + FFiles.DisplayName(Document) + '"', Line]
            )
          ];
    end;
  FSession.List(Lines);
end;

procedure TExCommands.ListJumps;
begin
  var Window := FSession.Window;
  var Lines: TArray<string> := [' jump line  col file/text'];
  for var I := 0 to Window.Jumps.Count - 1 do
  begin
    var Jump := Window.Jumps[I];
    var Text := Jump.Document.LineAt(Jump.Pos.Line).Trim;
    if Jump.Document <> FSession.Document then
      Text := FFiles.DisplayName(Jump.Document);
    Lines := Lines +
        [
          Format(
            '%s%4d %5d %4d %s',
            [
              IfThen(I = Window.JumpIndex, '>', ' '),
              Abs(I - Window.JumpIndex),
              Jump.Pos.Line,
              Jump.Pos.Col,
              Text
            ]
          )
        ];
  end;
  if Window.JumpIndex >= Window.Jumps.Count then
    Lines := Lines + ['>'];
  FSession.Listing.Lines.AddRange(Lines);
end;

procedure TExCommands.ListChanges;
begin
  var Document := FSession.Document;
  var Index := Min(FSession.Window.ChangeIndex, Document.Changes.Count);
  var Lines: TArray<string> := ['change line  col text'];
  for var I := 0 to Document.Changes.Count - 1 do
    Lines := Lines +
        [
          Format(
            '%s%5d %5d %4d %s',
            [
              IfThen(I = Index, '>', ' '),
              Abs(I - Index),
              Document.Changes[I].Line,
              Document.Changes[I].Col,
              Document.LineAt(Document.Changes[I].Line).Trim
            ]
          )
        ];
  if Index >= Document.Changes.Count then
    Lines := Lines + ['>'];
  FSession.Listing.Lines.AddRange(Lines);
end;

procedure TExCommands.ShowInWindow(const Lines: TArray<string>);
begin
  FSession.Listing.Lines.AddRange(Lines);
end;

{ Options }

function TExCommands.OptionText(Option: TOption): string;
begin
  var Info := OptionInfo(Option);
  var Source := FSession.Options;
  if Info.Scope = TOptionScope.OfBuffer then
    Source := FSession.Document.Options
  else if Info.Scope = TOptionScope.OfWindow then
    Source := FSession.Window.Options;
  if Info.Kind = TOptionKind.Flag then
    Result := IfThen(Source.Flag(Option), '  ', 'no') + Info.Name
  else
    Result := '  ' + Info.Name + '=' + Source.Text(Option);
end;

procedure TExCommands.ApplyOption(Option: TOption; const Value: string; IsLocal, IsGlobal: Boolean);
begin
  var Problem := CheckOptionValue(Option, Value);
  if Problem <> '' then
    raise EEditorError.Create(Problem + ': ' + OptionInfo(Option).Name + '=' + Value);
  var Scope := OptionInfo(Option).Scope;
  if not IsGlobal then
    if Scope = TOptionScope.OfBuffer then
      FSession.Document.Options.Assign(TOptionLayer.SetHere, Option, Value)
    else if Scope = TOptionScope.OfWindow then
      FSession.Window.Options.Assign(TOptionLayer.SetHere, Option, Value);
  // What only fits one file is not for the ones to come
  var IsOfFile := Option in
      [
        TOption.Fileformat,
        TOption.Fileencoding,
        TOption.Bomb,
        TOption.Endofline,
        TOption.Readonly,
        TOption.Filetype
      ];
  if (not IsLocal or (Scope = TOptionScope.Everywhere)) and not IsOfFile then
  begin
    FSession.Options.Assign(TOptionLayer.SetEverywhere, Option, Value);
    if Scope = TOptionScope.Everywhere then
      for var Document in FSession.Documents do
        Document.Options.Assign(TOptionLayer.SetEverywhere, Option, Value);
    for var Window in FSession.AllWindows do
      if Scope = TOptionScope.Everywhere then
        Window.Options.Assign(TOptionLayer.SetEverywhere, Option, Value);
  end;
  case Option of
    TOption.Filetype:
      if Assigned(OnFileType) then
        OnFileType(FSession.Document);
    TOption.Fileformat, TOption.Fileencoding, TOption.Bomb, TOption.Endofline:
      FSession.Document.MarkUnsaved;
    TOption.Ambiwidth:
      FSession.Widths.AmbiguousDouble := Value = 'double';
    TOption.Clipboard:
      FSession.Registers.UseOption(Value);
    TOption.Hlsearch:
      FSession.ShowsMatches := True;
    TOption.Timeoutlen, TOption.Timeout:
      if FSession.Options.Flag(TOption.Timeout) then
        FSession.Input.MapTimeout := FSession.Options.Number(TOption.Timeoutlen)
      else
        FSession.Input.MapTimeout := -1;
    TOption.Background:
      if Assigned(OnColorScheme) then
        OnColorScheme(Value);
    TOption.Laststatus, TOption.Showtabline, TOption.Cmdheight:
      FSession.Arrange;
  end;
end;

procedure TExCommands.SetOne(const Item: string; IsLocal, IsGlobal: Boolean);
begin
  var Stop := 0;
  while (Stop < Length(Item)) and (Item[Stop + 1] in ['a'..'z', 'A'..'Z']) do
    Inc(Stop);
  var Name := Item.Substring(0, Stop);
  var Rest := Item.Substring(Stop);
  var Option := TOption.Autoindent;
  var IsOff := False;
  var IsTurned := False;
  if not TryFindOption(Name, Option) then
  begin
    if Name.StartsWith('no') and TryFindOption(Name.Substring(2), Option) then
      IsOff := True
    else if Name.StartsWith('inv') and TryFindOption(Name.Substring(3), Option) then
      IsTurned := True
    else
      raise EEditorError.Create('E518: Unknown option: ' + Item);
  end;
  var Info := OptionInfo(Option);
  var Source := FSession.Options;
  if Info.Scope = TOptionScope.OfBuffer then
    Source := FSession.Document.Options
  else if Info.Scope = TOptionScope.OfWindow then
    Source := FSession.Window.Options;
  if Rest = '?' then
  begin
    FSession.List([OptionText(Option)]);
    Exit;
  end;
  if (Rest = '&') or Rest.StartsWith('&vi') then
  begin
    ApplyOption(Option, Info.Default, IsLocal, IsGlobal);
    Exit;
  end;
  if Info.Kind = TOptionKind.Flag then
  begin
    if Rest = '!' then
      IsTurned := True
    else if Rest <> '' then
      raise EEditorError.Create('E474: Invalid argument: ' + Item);
    if IsTurned then
      IsOff := Source.Flag(Option);
    ApplyOption(Option, IntToStr(Ord(not IsOff)), IsLocal, IsGlobal);
    Exit;
  end;
  if IsOff or IsTurned then
    raise EEditorError.Create('E474: Invalid argument: ' + Item);
  if Rest = '' then
  begin
    FSession.List([OptionText(Option)]);
    Exit;
  end;
  var Operation := '=';
  if Rest[1] in ['+', '-', '^'] then
  begin
    Operation := Rest[1];
    Rest := Rest.Substring(1);
  end;
  if (Rest = '') or not (Rest[1] in ['=', ':']) then
    raise EEditorError.Create('E474: Invalid argument: ' + Item);
  var Value := Rest.Substring(1).Replace('\ ', ' ').Replace('\|', '|').Replace('\\', '\');
  var Old := Source.Text(Option);
  if Info.Kind = TOptionKind.Number then
  begin
    var Number := 0;
    if not TryStrToInt(Value, Number) then
      raise EEditorError.Create('E521: Number required after =: ' + Item);
    case Operation of
      '+': Number := Source.Number(Option) + Number;
      '-': Number := Source.Number(Option) - Number;
      '^': Number := Source.Number(Option) * Number;
    end;
    Value := IntToStr(Number);
  end
  else if Operation <> '=' then
  begin
    // Lists with commas, and lists of letters
    var HasCommas := not (Option in [TOption.Formatoptions, TOption.Mouse]);
    if Operation = '-' then
    begin
      if HasCommas then
        Value := (',' + Old + ',').Replace(',' + Value + ',', ',').Trim([','])
      else
        Value := Old.Replace(Value, '');
    end
    else if (Old <> '') and HasCommas then
      Value := IfThen(Operation = '+', Old + ',' + Value, Value + ',' + Old)
    else
      Value := IfThen(Operation = '+', Old + Value, Value + Old);
  end;
  ApplyOption(Option, Value, IsLocal, IsGlobal);
end;

procedure TExCommands.RunSet(const Text: string; IsLocal, IsGlobal: Boolean);
begin
  if (Text = '') or (Text = 'all') then
  begin
    var Lines: TArray<string> := ['--- Options ---'];
    for var Option := Low(TOption) to High(TOption) do
    begin
      var Shown := OptionText(Option);
      var Info := OptionInfo(Option);
      var Standard := '  ' + Info.Name + '=' + Info.Default;
      if Info.Kind = TOptionKind.Flag then
        Standard := IfThen(Info.Default = '1', '  ', 'no') + Info.Name;
      if (Text = 'all') or (Shown <> Standard) then
        Lines := Lines + [Shown];
    end;
    FSession.Listing.Lines.AddRange(Lines);
    Exit;
  end;
  // Blanks separate the items, except those behind a backslash
  var Item := '';
  var I := 1;
  while I <= Length(Text) + 1 do
  begin
    if (I > Length(Text)) or (Text[I] in [' ', Tab]) then
    begin
      if Item <> '' then
        SetOne(Item, IsLocal, IsGlobal);
      Item := '';
    end
    else
    begin
      Item := Item + Text[I];
      if (Text[I] = '\') and (I < Length(Text)) then
      begin
        Inc(I);
        Item := Item + Text[I];
      end;
    end;
    Inc(I);
  end;
end;

function TExCommands.RunOtherCommand(const Command: TExCommand): Boolean;
begin
  Result := True;
  var Argument := Command.Argument;
  case Command.Name of
    'set': RunSet(Argument, False, False);
    'setlocal': RunSet(Argument, True, False);
    'setglobal': RunSet(Argument, False, True);
    'nohlsearch': FSession.ShowsMatches := False;
    'registers', 'display': ListRegisters(Argument);
    'marks': ListMarks(Argument);
    'jumps': ListJumps;
    'changes': ListChanges;
    'pwd': FSession.Say(FSession.Host.CurrentFolder);
    'cd', 'chdir':
    begin
      var Target := FileArgument(Argument);
      if Target = '' then
        Target := FSession.Host.HomeFolder
      else if Target = '-' then
      begin
        if FSession.PreviousFolder = '' then
          raise EEditorError.Create('E186: No previous directory');
        Target := FSession.PreviousFolder;
      end;
      var Old := FSession.Host.CurrentFolder;
      try
        FSession.Host.ChangeFolder(FSession.Host.FullPath(Target));
      except
        on E: EHostError do
          raise EEditorError.Create('E344: Can''t find directory "' + Target + '"');
      end;
      FSession.PreviousFolder := Old;
      FSession.Registers.FileName := FFiles.ShortPath(FSession.Document.Path);
    end;
    'colorscheme':
    begin
      if Argument = '' then
        FSession.Say(FSession.ColorScheme)
      else if not Assigned(OnColorScheme) or not OnColorScheme(Argument) then
        raise EEditorError.Create('E185: Cannot find color scheme ''' + Argument + '''');
    end;
    'setfiletype':
      ApplyOption(TOption.Filetype, Argument, True, False);
    'syntax':
    begin
      if not (IsOneOf(Argument, ['on', 'off', 'enable', ''])) then
        raise EEditorError.Create('E410: Invalid :syntax subcommand: ' + Argument);
      if Argument <> '' then
      begin
        FSession.Options.Assign(
          TOptionLayer.SetEverywhere,
          TOption.Syntax,
          IfThen(Argument = 'off', 'off', 'on')
        );
        for var Document in FSession.Documents do
          Document.Options.Assign(
            TOptionLayer.SetEverywhere,
            TOption.Syntax,
            IfThen(Argument = 'off', 'off', 'on')
          );
      end;
    end;
    'filetype', 'redraw': ;
    'history':
    begin
      var Kind := Ord(Argument.StartsWith('/') or Argument.StartsWith('s'));
      var Lines: TArray<string> := [
        IfThen(Kind = 1, '      #  search history', '      #  cmd history')
      ];
      for var I := 0 to FSession.Histories[Kind].Count - 1 do
        Lines := Lines + [Format('%7d  %s', [I + 1, FSession.Histories[Kind][I]])];
      ShowInWindow(Lines);
    end;
    'version':
      FSession.Say(VersionText);
    'help':
      FSession.Say('There is no help yet. The commands are those of Vim: https://vimhelp.org');
    'silent':
    begin
      var Old := FSession.Message_;
      var Kind := FSession.MessageKind;
      var Shown := FSession.Listing.Lines.Count;
      try
        Execute(Argument);
      except
        on E: EEditorError do
          if not Command.HasBang then
            raise;
      end;
      FSession.Listing.Lines.DeleteRange(Shown, FSession.Listing.Lines.Count - Shown);
      FSession.Message_ := Old;
      FSession.MessageKind := Kind;
    end;
    'goto':
    begin
      // Bytes from the start, from 1
      var Rest := Max(0, StrToIntDef(Argument, Command.Last) - 1);
      var Line := 1;
      while Line < FSession.Document.LineCount do
      begin
        var Size := TEncoding.UTF8.GetByteCount(FSession.Document.LineAt(Line)) + 1;
        if Rest < Size then
          Break;
        Dec(Rest, Size);
        Inc(Line);
      end;
      FSession.MoveTo(TPos.At(Line, Rest));
    end;
    'startinsert':
      FSession.Input.Push(IfThen(Command.HasBang, 'A', 'i'), False);
    'stopinsert': ;
    'yankhistory':
      if Assigned(OnYankHistory) then
        OnYankHistory(Argument);
  else
    Result := False;
  end;
end;

end.
