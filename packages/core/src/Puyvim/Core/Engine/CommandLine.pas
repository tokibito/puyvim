unit Puyvim.Core.Engine.CommandLine;

// Editing the line after `:`, `/`, `?` and `!`.

interface

uses
  Puyvim.Core.Engine.ExCommands,
  Puyvim.Core.Engine.Files,
  Puyvim.Core.Engine.Session;

type
  TCommandLineEditor = class
  private
    FSession: TSession;
    FFiles: TFiles;
    FCommands: TExCommands;
    // What Tab goes through; the last one is what was typed
    FChoices: TArray<string>;
    FChoice: Integer;
    FChoiceStart: Integer;
    procedure ShowPreview(Forward: Boolean);
    procedure Complete(Forward: Boolean);
    procedure InsertText(const Text: string);
    function PathChoices(const Start: string; FoldersOnly: Boolean): TArray<string>;
  public
    // The names of the color schemes and the languages, for Tab
    SchemeNames: TArray<string>;
    LanguageNames: TArray<string>;
    constructor Create(const Session: TSession; const Files: TFiles; const Commands: TExCommands);
    // False when the user has cancelled it. Text is what the line starts with, and the result
    function Read(Prompt: Char; var Text: string): Boolean;
  end;

implementation

// Some calls give more than is needed here
{$WARN unused-variable OFF}

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.ExRanges,
  Puyvim.Core.Engine.Input,
  Puyvim.Core.Engine.Motions,
  Puyvim.Core.Engine.Words,
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Text.Positions,
  Puyvim.Core.Text.Registers,
  System.Math,
  System.SysUtils;

constructor TCommandLineEditor.Create(
  const Session: TSession;
  const Files: TFiles;
  const Commands: TExCommands
);
begin
  inherited Create;
  FSession := Session;
  FFiles := Files;
  FCommands := Commands;
end;

procedure TCommandLineEditor.InsertText(const Text: string);
begin
  FSession.CommandText := Copy(FSession.CommandText, 1, FSession.CommandCol) + Text +
      FSession.CommandText.Substring(FSession.CommandCol);
  Inc(FSession.CommandCol, Length(Text));
end;

procedure TCommandLineEditor.ShowPreview(Forward: Boolean);
begin
  FSession.HasPreview := False;
  // Not while keys of a macro or a mapping wait: the screen is not drawn in between
  if not FSession.Options.Flag(TOption.Incsearch) or not FSession.Input.IsEmpty or
      (FSession.CommandText = '') then
    Exit;
  var Pattern := '';
  var Rest: string;
  SplitPattern(FSession.CommandText, FSession.CommandPrompt, Pattern, Rest);
  if Pattern = '' then
    Exit;
  try
    var Compiled := FSession.Compile(Pattern);
    Compiled.MaxSteps := 200000;
    var Wrapped: Boolean;
    FSession.HasPreview := FSession.FindMatch(
      Compiled,
      FSession.Window.Cursor,
      Forward,
      False,
      FSession.Preview,
      Wrapped
    );
  except
    // Half a pattern can be wrong
    on EEditorError do
      FSession.HasPreview := False;
  end;
end;

function TCommandLineEditor.PathChoices(const Start: string; FoldersOnly: Boolean): TArray<string>;
begin
  Result := nil;
  var Slash := Max(Start.LastIndexOf('/'), Start.LastIndexOf('\'));
  var Folder := Start.Substring(0, Slash + 1);
  var Name := Start.Substring(Slash + 1);
  var Where := Folder;
  if Where = '' then
    Where := '.';
  for var Each in FSession.Host.ListFolder(FSession.Host.FullPath(Where)) do
    if Each.StartsWith(Name) and (not Each.StartsWith('.') or Name.StartsWith('.')) and
        (not FoldersOnly or Each.EndsWith('/')) then
      Result := Result + [Folder + Each.Replace(' ', '\ ')];
end;

function WithStart(const Names: TArray<string>; const Start: string): TArray<string>;
begin
  Result := nil;
  for var Name in Names do
    if Name.StartsWith(Start) then
      Result := Result + [Name];
end;

procedure TCommandLineEditor.Complete(Forward: Boolean);
begin
  if FChoices = nil then
  begin
    var Head := Copy(FSession.CommandText, 1, FSession.CommandCol);
    // The name of the command, or its last argument
    var Letters := Length(Head);
    while (Letters > 0) and (Head[Letters] in ['a'..'z', 'A'..'Z']) do
      Dec(Letters);
    var Before := Head.Substring(0, Letters).Trim([
      ' ',
      ':',
      '%',
      '0',
      '1',
      '2',
      '3',
      '4',
      '5',
      '6',
      '7',
      '8',
      '9',
      ',',
      '.',
      '$',
      '''',
      '<',
      '>',
      '+',
      '-'
    ]);
    if (Before = '') and (Letters < Length(Head)) then
    begin
      FChoiceStart := Letters;
      FChoices := CommandNames(Head.Substring(Letters));
    end
    else
    begin
      var Blank := Head.LastIndexOf(' ');
      while (Blank > 0) and (Head[Blank] = '\') do
        Blank := Head.Substring(0, Blank).LastIndexOf(' ');
      if Blank < 0 then
        Exit;
      FChoiceStart := Blank + 1;
      var Start := Head.Substring(FChoiceStart);
      var Name := Head.Trim([' ', ':']);
      var Stop := 0;
      while (Stop < Length(Name)) and (Name[Stop + 1] in ['a'..'z', 'A'..'Z']) do
        Inc(Stop);
      Name := Name.Substring(0, Stop);
      if Name.StartsWith('se') and not Name.StartsWith('setf') then
      begin
        var Prefix := '';
        if Start.StartsWith('no') then
          Prefix := 'no';
        for var Option := Low(TOption) to High(TOption) do
          if (Prefix + OptionInfo(Option).Name).StartsWith(Start) then
            FChoices := FChoices + [Prefix + OptionInfo(Option).Name];
      end
      else if Name.StartsWith('setf') then
        FChoices := WithStart(LanguageNames, Start)
      else if Name.StartsWith('colo') then
        FChoices := WithStart(SchemeNames, Start)
      else if Name.StartsWith('b') then
      begin
        for var Document in FSession.Documents do
          if Document.IsListed and (Document.Path <> '') and
              FFiles.ShortPath(Document.Path).Contains(Start) then
            FChoices := FChoices + [FFiles.ShortPath(Document.Path)];
      end
      else
        FChoices := PathChoices(Start, Name.StartsWith('cd'));
    end;
    if FChoices = nil then
      Exit;
    FChoices := FChoices + [Head.Substring(FChoiceStart)];
    FChoice := High(FChoices);
  end;
  if Forward then
    FChoice := (FChoice + 1) mod Length(FChoices)
  else
    FChoice := (FChoice + High(FChoices)) mod Length(FChoices);
  var Tail := FSession.CommandText.Substring(FSession.CommandCol);
  var New := Copy(FSession.CommandText, 1, FChoiceStart) + FChoices[FChoice];
  FSession.CommandText := New + Tail;
  FSession.CommandCol := Length(New);
end;

function TCommandLineEditor.Read(Prompt: Char; var Text: string): Boolean;
begin
  var Session := FSession;
  var IsSearch := Prompt in ['/', '?'];
  var History := Session.Histories[Ord(IsSearch)];
  // Lines can be read while a line is read (Ctrl-O and others), so everything is put back
  var OldMode := Session.Mode;
  Session.Mode := TMode.CommandLine;
  Session.CommandPrompt := Prompt;
  Session.CommandText := Text;
  Session.CommandCol := Length(Text);
  Session.Say('');
  FChoices := nil;
  var HistoryAt := History.Count;
  var Typed := '';
  Result := False;
  try
    while True do
    begin
      if IsSearch then
        ShowPreview(Prompt = '/');
      var Key := Session.Input.Next(TMapMode.CommandLine);
      if not (Key in [Tab, KeyShiftTab, #14, #16]) then
        FChoices := nil;
      var Line := Session.CommandText;
      var Col := Session.CommandCol;
      case Key of
        Enter, #10:
        begin
          Result := True;
          Break;
        end;
        Escape, #3:
          Break;
        KeyBackspace, #8, #127:
        begin
          if Line = '' then
            Break;
          var Start := PrevCol(Line, Col);
          Session.CommandText := Copy(Line, 1, Start) + Line.Substring(Col);
          Session.CommandCol := Start;
        end;
        KeyDelete:
          Session.CommandText := Copy(Line, 1, Col) + Line.Substring(NextCol(Line, Col));
        #23:
        begin
          var Start := Col;
          while (Start > 0) and (Line[Start] = ' ') do
            Dec(Start);
          if Start > 0 then
          begin
            var Kind := CharClass(CodePointAt(Line, PrevCol(Line, Start)));
            while (Start > 0) and (CharClass(CodePointAt(Line, PrevCol(Line, Start))) = Kind) do
              Start := PrevCol(Line, Start);
          end;
          Session.CommandText := Copy(Line, 1, Start) + Line.Substring(Col);
          Session.CommandCol := Start;
        end;
        #21:
        begin
          Session.CommandText := Line.Substring(Col);
          Session.CommandCol := 0;
        end;
        #2, KeyHome:
          Session.CommandCol := 0;
        #5, KeyEnd:
          Session.CommandCol := Length(Line);
        KeyLeft:
          Session.CommandCol := PrevCol(Line, Col);
        KeyRight:
          Session.CommandCol := NextCol(Line, Col);
        KeyControlLeft, KeyShiftLeft:
        begin
          while (Col > 0) and (Line[Col] = ' ') do
            Dec(Col);
          while (Col > 0) and (Line[Col] <> ' ') do
            Dec(Col);
          Session.CommandCol := Col;
        end;
        KeyControlRight, KeyShiftRight:
        begin
          while (Col < Length(Line)) and (Line[Col + 1] <> ' ') do
            Inc(Col);
          while (Col < Length(Line)) and (Line[Col + 1] = ' ') do
            Inc(Col);
          Session.CommandCol := Col;
        end;
        KeyUp, KeyDown, #16, #14, KeyPageUp, KeyPageDown:
        begin
          if (Key in [#16, #14]) and (FChoices <> nil) then
          begin
            Complete(Key = #14);
            Continue;
          end;
          FChoices := nil;
          if HistoryAt = History.Count then
            Typed := Line;
          // The arrow keys keep to the lines that start like this one
          var Prefix := '';
          if Key in [KeyUp, KeyDown] then
            Prefix := Typed;
          var Step := 1;
          if Key in [KeyUp, #16, KeyPageUp] then
            Step := -1;
          var At := HistoryAt + Step;
          while (At >= 0) and (At < History.Count) and not History[At].StartsWith(Prefix) do
            Inc(At, Step);
          if (At < 0) or (At > History.Count) then
            Continue;
          HistoryAt := At;
          if At = History.Count then
            Session.CommandText := Typed
          else
            Session.CommandText := History[At];
          Session.CommandCol := Length(Session.CommandText);
        end;
        #18:
        begin
          var Name := Session.Input.Next(TMapMode.None);
          if Name in [#23, #1] then
          begin
            // The word under the cursor
            var Finder := TWordFinder.Create(Session.Document, Name = #1);
            var Pos := Session.Window.Cursor;
            if Finder.KindAt(Pos) <> ClassBlank then
            begin
              var First := Pos;
              while (First.Col > 0) and
                  (Finder.KindAt(TPos.At(First.Line, PrevCol(Session.Line, First.Col))) =
                  Finder.KindAt(Pos)) do
                First.Col := PrevCol(Session.Line, First.Col);
              var Last := Pos;
              Finder.NextEnd(Last, True);
              InsertText(
                Copy(Session.Line, First.Col + 1, NextCol(Session.Line, Last.Col) - First.Col)
              );
            end;
          end
          else if TRegisters.IsValid(Name, False) then
            InsertText(string.Join(#13, Session.Registers.Read(Name).Lines).TrimRight([#13]));
        end;
        #22, #17:
          InsertText(Session.Input.Next(TMapMode.None));
        Tab, KeyShiftTab:
          if IsSearch then
            InsertText(Tab)
          else
            Complete(Key = Tab);
        KeyPaste:
          if Session.Input.Pasted.Count > 0 then
            InsertText(
              Session.Input.Pasted.Dequeue.Replace(#13, '').TrimRight([#10]).Replace(#10, ' ')
            );
      else
        if not IsSpecialKey(Key) and (Key >= ' ') then
          InsertText(Key);
      end;
    end;
  finally
    Session.Mode := OldMode;
    Session.HasPreview := False;
    Session.CommandPrompt := #0;
  end;
  Text := Session.CommandText;
  if (Text <> '') and (Result or not Session.Input.HasEnded) then
  begin
    History.Remove(Text);
    History.Add(Text);
    if History.Count > Max(1, Session.Options.Number(TOption.History)) then
      History.Delete(0);
  end;
end;

end.
