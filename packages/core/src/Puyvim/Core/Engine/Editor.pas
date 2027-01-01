unit Puyvim.Core.Engine.Editor;

// The editor as a whole: what a program with a screen, or a test without one, works with.

interface

uses
  Puyvim.Core.Config.Colors,
  Puyvim.Core.Config.Settings,
  Puyvim.Core.Engine.ExCommands,
  Puyvim.Core.Engine.Files,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Engine.Motions,
  Puyvim.Core.Engine.NormalMode,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Screen.View,
  Puyvim.Core.Syntax.Highlighter,
  Puyvim.Core.Syntax.Languages,
  Puyvim.Core.Syntax.Roles,
  Puyvim.Core.Text.Documents,
  Puyvim.Core.Tools.YankHistory,
  System.Generics.Collections;

type
  // How the files of the command line are shown
  TFirstLayout = (OneWindow, Rows, Columns, TabPages);

  TOpening = record
    Paths: TArray<string>;
    // Text from the standard input, for `-`
    HasInput: Boolean;
    Input: TArray<Byte>;
    // `+12`, `+/pattern` or `+command`, without the plus
    Command: string;
    HasCommand: Boolean;
    ReadOnly: Boolean;
    Layout: TFirstLayout;
  end;

  TEditor = class
  private
    FSession: TSession;
    FFiles: TFiles;
    FMotions: TMotions;
    FCommands: TExCommands;
    FNormal: TNormalMode;
    FView: TView;
    FSettings: TSettings;
    FLanguages: TLanguages;
    FHighlighters: TDictionary<TDocument, THighlighter>;
    FHistory: TYankHistory;
    FColors: TColorScheme;
    // Texts of the schemes in the folder of the settings
    FSchemes: TDictionary<string, string>;
    FBackgroundIsLight: Boolean;
    FBufferListKeys: string;
    FPositions: TDictionary<string, string>;
    FLastCheck: Int64;
    procedure ApplySettings;
    procedure ReadUserFiles;
    procedure MapKeys;
    procedure Opened(const Document: TDocument);
    procedure ApplyLanguage(const Document: TDocument);
    function RolesOf(const Document: TDocument; Line: Integer): TArray<TRole>;
    function HighlighterOf(const Document: TDocument): THighlighter;
    function UseScheme(const Name: string): Boolean;
    procedure OpenTool(Name: Char);
    procedure ReadPositions;
    procedure SavePositions;
    procedure StepListing;
    procedure UseMouse;
    procedure StepOnce;
    function PositionsPath: string;
  public
    // Without a frontend, the keys come only from Feed
    constructor Create(const Host: IHost; const Frontend: IFrontend);
    destructor Destroy; override;
    // Path is '' for the usual place, where the file does not have to be
    procedure LoadSettings(const Path: string);
    // The tools without settings, as with `--clean`
    procedure UseDefaults;
    // The terminal has told its color
    procedure SetBackground(IsLight: Boolean);
    procedure Open(const What: TOpening);
    // One command, with all the keys it needs
    procedure Step;
    // Runs the keys as if they were typed. An insertion that they leave open ends
    procedure Feed(const Keys: string);
    // To be called now and then while no key comes. True when the screen has changed
    function Idle: Boolean;
    // Before the program ends: removes the swap files and writes what is to be kept
    procedure Finish;
    // The swap files stay, with everything that is not saved
    procedure Rescue;
    property Session: TSession read FSession;
    property Files: TFiles read FFiles;
    property Commands: TExCommands read FCommands;
    property Normal: TNormalMode read FNormal;
    property View: TView read FView;
    property Settings: TSettings read FSettings;
    property Colors: TColorScheme read FColors;
    property History: TYankHistory read FHistory;
  end;

implementation

uses
  Puyvim.Core.Chars.Encodings,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Input,
  Puyvim.Core.Screen.Viewport,
  Puyvim.Core.Screen.Windows,
  Puyvim.Core.Text.Files,
  Puyvim.Core.Text.Positions,
  Puyvim.Core.Tools.BufferList,
  System.Math,
  System.SysUtils;

const
  // How many files the positions are kept for
  MaxPositions = 500;
  CheckInterval = 2000;

constructor TEditor.Create(const Host: IHost; const Frontend: IFrontend);
begin
  inherited Create;
  FSession := TSession.Create(Host, Frontend);
  FFiles := TFiles.Create(FSession);
  FMotions := TMotions.Create(FSession);
  FCommands := TExCommands.Create(FSession, FFiles, FMotions);
  FNormal := TNormalMode.Create(FSession, FFiles, FCommands, FMotions);
  FView := TView.Create(FSession, FFiles);
  FSettings := TSettings.Create;
  FHighlighters := TDictionary<TDocument, THighlighter>.Create;
  FSchemes := TDictionary<string, string>.Create;
  FSession.OnRunKeys := procedure(const Keys: string; MayBeMapped: Boolean)
  begin
    FNormal.RunKeys(Keys, MayBeMapped);
  end;
  FSession.OnOneCommand := procedure
  begin
    FNormal.RunOne;
  end;
  FSession.OnGoToDocument := procedure(const Document: TDocument)
  begin
    FFiles.Show(Document, False);
  end;
  FSession.OnDocumentOpened := procedure(const Document: TDocument)
  begin
    Opened(Document);
  end;
  FSession.OnDocumentClosed := procedure(const Document: TDocument)
  begin
    var Highlighter: THighlighter := nil;
    if FHighlighters.TryGetValue(Document, Highlighter) then
    begin
      FHighlighters.Remove(Document);
      Highlighter.Free;
    end;
  end;
  FCommands.OnUndo := procedure(Redo: Boolean; Count: Integer)
  begin
    FNormal.Undo(Redo, Count);
  end;
  FCommands.OnFileType := procedure(const Document: TDocument)
  begin
    ApplyLanguage(Document);
  end;
  FCommands.OnColorScheme := function(const Name: string): Boolean
  begin
    Result := UseScheme(Name);
  end;
  FCommands.OnYankHistory := procedure(const Argument: string)
  begin
    if FHistory = nil then
      raise EEditorError.Create('The yank history is turned off');
    if Argument = 'clear' then
      FHistory.Clear
    else if Argument = '' then
      FSession.Overlay := TYankList.Create(FSession, FHistory)
    else
      raise EEditorError.Create('E474: Invalid argument: ' + Argument);
  end;
  FNormal.OnTool := procedure(Name: Char)
  begin
    OpenTool(Name);
  end;
  FSession.Interrupter := Frontend;
  FSession.OnMouse := procedure
  begin
    UseMouse;
  end;
  FView.OnRoles := function(const Document: TDocument; Line: Integer): TArray<TRole>
  begin
    Result := RolesOf(Document, Line);
  end;
  FColors := TColorScheme.Standard(False);
  FSession.ColorScheme := FColors.Name;
end;

destructor TEditor.Destroy;
begin
  for var Pair in FHighlighters do
    Pair.Value.Free;
  FHighlighters.Free;
  FHistory.Free;
  FView.Free;
  FNormal.Free;
  FCommands.Free;
  FMotions.Free;
  FFiles.Free;
  FSettings.Free;
  FLanguages.Free;
  FSchemes.Free;
  FPositions.Free;
  FSession.Free;
  inherited;
end;

{ Settings }

procedure TEditor.LoadSettings(const Path: string);
begin
  var Host := FSession.Host;
  var Where := Host.ConfigFolder + '/config.toml';
  if Path <> '' then
    Where := Host.FullPath(Path);
  var Bytes: TArray<Byte> := nil;
  try
    if Host.TryReadFile(Where, Bytes) then
      FSettings.Read(TEncoding.UTF8.GetString(Bytes), FFiles.ShortPath(Where))
    else if Path <> '' then
      FSettings.Problems.Add(Path + ': there is no such file');
  except
    on E: EHostError do
      FSettings.Problems.Add(FFiles.ShortPath(Where) + ': ' + E.Message);
  end;
  ReadUserFiles;
  UseDefaults;
end;

procedure TEditor.ReadUserFiles;
begin
  var Host := FSession.Host;
  for var Kind in ['syntax', 'colors'] do
  begin
    var Folder := Host.ConfigFolder + '/' + Kind;
    if not Host.FolderExists(Folder) then
      Continue;
    for var Name in Host.ListFolder(Folder) do
    begin
      var Bytes: TArray<Byte> := nil;
      if not Name.EndsWith('.toml') then
        Continue;
      try
        if not Host.TryReadFile(Folder + '/' + Name, Bytes) then
          Continue;
        var Text := TEncoding.UTF8.GetString(Bytes);
        if Kind = 'colors' then
          FSchemes.AddOrSetValue(Name.Substring(0, Length(Name) - 5), Text)
        else
        begin
          if FLanguages = nil then
            FLanguages := TLanguages.Create;
          FLanguages.Add(Text, Name);
        end;
      except
        on E: EHostError do
          FSettings.Problems.Add(Name + ': ' + E.Message);
        on E: ELanguageError do
          FSettings.Problems.Add(E.Message);
      end;
    end;
  end;
end;

procedure TEditor.UseDefaults;
begin
  if FLanguages = nil then
    FLanguages := TLanguages.Create;
  ApplySettings;
  MapKeys;
  UseScheme(FSettings.ColorScheme);
  FNormal.Line.SchemeNames := ['puyvim-dark', 'puyvim-light'] + FSchemes.Keys.ToArray;
  FNormal.Line.LanguageNames := FLanguages.Names;
  if FSettings.HasYankHistory then
  begin
    var Path := FSession.Host.StateFolder + '/yank-history';
    if FSettings.YankHistoryFile <> '' then
      Path := FSession.Host.FullPath(FSettings.YankHistoryFile);
    FHistory := TYankHistory.Create(FSession, FNormal, Path, FSettings.YankHistoryCount);
    FHistory.Load;
    if FSettings.OlderKey <> '' then
      FSession.OlderKey := ParseKeys(FSettings.OlderKey)[1];
    if FSettings.NewerKey <> '' then
      FSession.NewerKey := ParseKeys(FSettings.NewerKey)[1];
  end;
  if FSettings.Problems.Count = 1 then
    FSession.Complain(FSettings.Problems[0])
  else if FSettings.Problems.Count > 1 then
    FSession.List(
      ['The settings have mistakes. The other items are used.'] + FSettings.Problems.ToArray
    );
end;

procedure TEditor.ApplySettings;
begin
  // Whether a file ends with a line break is an option for Vim, but an item of its own here
  if FSettings.FinalNewline = TFinalNewline.Preserve then
    FSettings.Values.Assign(TOption.Fixendofline, '0');
  FFiles.NeverEndsFiles := FSettings.FinalNewline = TFinalNewline.Never;
  FSession.Options.AssignAll(TOptionLayer.Settings, FSettings.Values);
  for var Document in FSession.Documents do
    Document.Options.CopyFrom(FSession.Options);
  for var Window in FSession.AllWindows do
    Window.Options.CopyFrom(FSession.Options);
  FSession.Widths.AmbiguousDouble := FSession.Options.Text(TOption.Ambiwidth) = 'double';
  FSession.Registers.UseOption(FSession.Options.Text(TOption.Clipboard));
  FSession.Input.MapTimeout := FSession.Options.Number(TOption.Timeoutlen);
  for var Pair in FSettings.Languages do
  begin
    if Pair.Value.Extensions <> nil then
      FLanguages.AddExtensions(Pair.Key, Pair.Value.Extensions);
    var Language := FLanguages.Find(Pair.Key);
    if Language <> nil then
      Language.Dialect := Pair.Value.Dialect;
  end;
  var Pascal := FLanguages.Find('pascal');
  if (Pascal <> nil) and (Pascal.Dialect = '') then
    Pascal.Dialect := 'puy';
  FSession.Arrange;
end;

procedure TEditor.MapKeys;
begin
  var Input := FSession.Input;
  if FSettings.HasBufferList then
  begin
    FBufferListKeys := ParseKeys(FSettings.BufferListKey);
    if FBufferListKeys <> '' then
      Input.Map(TMapMode.Normal, FBufferListKeys, KeyTool + 'b');
  end;
  for var One in FSettings.Mapped do
    case One.Mode of
      'normal': Input.Map(TMapMode.Normal, One.Keys, One.Actions);
      'visual': Input.Map(TMapMode.Visual, One.Keys, One.Actions);
      'operator': Input.Map(TMapMode.Operator_, One.Keys, One.Actions);
      'insert': Input.Map(TMapMode.Insert, One.Keys, One.Actions);
      'command': Input.Map(TMapMode.CommandLine, One.Keys, One.Actions);
    end;
end;

procedure TEditor.SetBackground(IsLight: Boolean);
begin
  FBackgroundIsLight := IsLight;
  if FSettings.ColorScheme = 'auto' then
    UseScheme('auto');
end;

function TEditor.UseScheme(const Name: string): Boolean;
begin
  Result := True;
  var Text := '';
  case Name of
    'auto': FColors := TColorScheme.Standard(FBackgroundIsLight);
    'puyvim-dark', 'dark': FColors := TColorScheme.Standard(False);
    'puyvim-light', 'light': FColors := TColorScheme.Standard(True);
  else
    if not FSchemes.TryGetValue(Name, Text) then
    begin
      if Name = FSettings.ColorScheme then
        FSettings.Problems.Add('There is no color scheme `' + Name + '`');
      Exit(False);
    end;
    try
      FColors := TColorScheme.Create(Text, Name + '.toml');
      FColors.Name := Name;
    except
      on E: EColorError do
      begin
        FSettings.Problems.Add(E.Message);
        raise EEditorError.Create(E.Message);
      end;
    end;
  end;
  FSession.ColorScheme := FColors.Name;
  var Background := 'dark';
  if FColors.IsLight then
    Background := 'light';
  FSession.Options.Assign(TOptionLayer.SetEverywhere, TOption.Background, Background);
end;

{ Languages }

procedure TEditor.ApplyLanguage(const Document: TDocument);
begin
  if FLanguages = nil then
    Exit;
  var Name := Document.Options.Text(TOption.Filetype);
  var Standard := Default(TOptionValues);
  var Language := FLanguages.Find(Name);
  if Language <> nil then
    for var Pair in Language.Options do
    begin
      var Option := TOption.Autoindent;
      if TryOptionOfSetting(Pair.Key, Option) then
        Standard.Assign(Option, Pair.Value);
    end;
  Document.Options.AssignAll(TOptionLayer.StandardLanguage, Standard);
  var Own := Default(TOptionValues);
  var Settings_: TLanguageSettings := nil;
  if FSettings.Languages.TryGetValue(Name, Settings_) then
    Own := Settings_.Options;
  Document.Options.AssignAll(TOptionLayer.SettingsLanguage, Own);
  FSession.OnDocumentClosed(Document);
end;

procedure TEditor.Opened(const Document: TDocument);
begin
  if FLanguages <> nil then
  begin
    Document.Options.Assign(
      TOptionLayer.SetHere,
      TOption.Filetype,
      FLanguages.Detect(Document.Path, Document.LineAt(1))
    );
    ApplyLanguage(Document);
  end;
  // Back to where the file was left
  if not Document.IsNew and (Document.Cursor.Line <= 1) and
      (Document.Options.Text(TOption.Filetype) <> 'gitcommit') and (FLanguages <> nil) then
  begin
    ReadPositions;
    var Text := '';
    if FPositions.TryGetValue(Document.Path, Text) then
    begin
      var Parts := Text.Split([',']);
      var Line := StrToIntDef(Parts[0], 1);
      if (Length(Parts) = 2) and (Line <= Document.LineCount) then
      begin
        Document.Cursor := TPos.At(
          Max(1, Line),
          Min(StrToIntDef(Parts[1], 0), Document.LengthOf(Line))
        );
        Document.LastExit := Document.Cursor;
      end;
    end;
  end;
end;

function TEditor.HighlighterOf(const Document: TDocument): THighlighter;
begin
  if FHighlighters.TryGetValue(Document, Result) then
    Exit;
  Result := nil;
  if FLanguages <> nil then
    try
      var Syntax := FLanguages.SyntaxOf(Document.Options.Text(TOption.Filetype));
      if Syntax <> nil then
      begin
        Result := THighlighter.Create(Document, Syntax);
        Result.MaxColumn := Document.Options.Number(TOption.Synmaxcol);
        if Result.MaxColumn = 0 then
          Result.MaxColumn := MaxInt;
        var Settings_: TLanguageSettings := nil;
        if FSettings.Languages.TryGetValue(Document.Options.Text(TOption.Filetype), Settings_) then
          Result.ShowsOperators := Settings_.HighlightsOperators;
      end;
    except
      on E: ELanguageError do
        FSession.Complain(E.Message);
    end;
  FHighlighters.Add(Document, Result);
end;

function TEditor.RolesOf(const Document: TDocument; Line: Integer): TArray<TRole>;
begin
  Result := nil;
  if Document.Options.Text(TOption.Syntax) = 'off' then
    Exit;
  var Highlighter := HighlighterOf(Document);
  if Highlighter = nil then
    Exit;
  Result := Highlighter.RolesOf(Line);
  var Settings_: TLanguageSettings := nil;
  if FSettings.Languages.TryGetValue(Document.Options.Text(TOption.Filetype), Settings_) and
      Settings_.HighlightsTabs then
  begin
    var Text := Document.LineAt(Line);
    if Text.IndexOf(Tab) >= 0 then
    begin
      Result := Copy(Result);
      for var I := 0 to High(Result) do
        if Text[I + 1] = Tab then
          Result[I] := TRole.Mistake;
    end;
  end;
end;

{ Tools }

procedure TEditor.OpenTool(Name: Char);
begin
  if Name = 'b' then
    FSession.Overlay := TBufferList.Create(FSession, FFiles, FCommands, FBufferListKeys);
end;

function TEditor.PositionsPath: string;
begin
  Result := FSession.Host.StateFolder + '/positions';
end;

procedure ParsePositions(const Text: string; const Into: TDictionary<string, string>);
begin
  for var Line in Text.Split([#10]) do
  begin
    var Tab_ := Line.IndexOf(Tab);
    if Tab_ > 0 then
      Into.AddOrSetValue(Line.Substring(Tab_ + 1).TrimRight([#13]), Line.Substring(0, Tab_));
  end;
end;

procedure TEditor.ReadPositions;
begin
  if FPositions <> nil then
    Exit;
  FPositions := TDictionary<string, string>.Create;
  var Bytes: TArray<Byte> := nil;
  try
    if FSession.Host.TryReadFile(PositionsPath, Bytes) then
      ParsePositions(TEncoding.UTF8.GetString(Bytes), FPositions);
  except
    on EHostError do
      FPositions.Clear;
  end;
end;

procedure TEditor.SavePositions;
begin
  if FLanguages = nil then
    Exit;
  var New := TDictionary<string, string>.Create;
  try
    for var Window in FSession.AllWindows do
      Window.Document.Cursor := Window.Cursor;
    for var Document in FSession.Documents do
      if Document.IsLoaded and (Document.Path <> '') and not Document.IsNew then
        New.AddOrSetValue(
          Document.Path,
          IntToStr(Document.Cursor.Line) + ',' + IntToStr(Document.Cursor.Col)
        );
    if New.Count = 0 then
      Exit;
    try
      FSession.Host.ChangePrivateFile(
        PositionsPath,
        function(const Old: string): string
        begin
          var All := TDictionary<string, string>.Create;
          try
            // The newest ones come last
            ParsePositions(Old, All);
            for var Pair in New do
            begin
              All.Remove(Pair.Key);
              All.Add(Pair.Key, Pair.Value);
            end;
            var Lines: TArray<string> := nil;
            for var Pair in All do
              Lines := Lines + [Pair.Value + Tab + Pair.Key];
            Lines := Copy(Lines, Max(0, Length(Lines) - MaxPositions), MaxPositions);
            Result := string.Join(#10, Lines) + #10;
          finally
            All.Free;
          end;
        end
      );
    except
      on EHostError do
      begin
        // Not worth to keep the user from leaving
      end;
    end;
  finally
    New.Free;
  end;
end;

{ Running }

procedure TEditor.Open(const What: TOpening);
begin
  var Notes := FSession.Message_;
  var Kind := FSession.MessageKind;
  if What.HasInput then
  begin
    var Content := ReadLines(
      What.Input,
      [TTextEncoding.Utf8, TTextEncoding.Latin1],
      [TLineEnding.Unix, TLineEnding.Dos]
    );
    var Document := FSession.Document;
    Document.Load(Content.Lines);
    Document.MarkUnsaved;
    if FLanguages <> nil then
    begin
      Document.Options.Assign(
        TOptionLayer.SetHere,
        TOption.Filetype,
        FLanguages.Detect('', Document.LineAt(1))
      );
      ApplyLanguage(Document);
    end;
    FSession.Say(Format('stdin %dL, %dB', [Document.LineCount, Length(What.Input)]));
  end;
  FCommands.SetArguments(What.Paths);
  // The first file takes the buffer that is there already, so that it has the number 1
  if (What.Paths <> nil) and not What.HasInput and (FSession.Documents.Count = 1) then
  begin
    FSession.Document.Path := FSession.Host.FullPath(What.Paths[0]);
    FSession.Document.IsLoaded := False;
  end;
  try
    for var I := 0 to High(What.Paths) do
    begin
      var Document := FFiles.DocumentOf(What.Paths[I]);
      if (I = 0) and not What.HasInput then
      begin
        FFiles.Show(Document, True);
        FSession.Window.Cursor := Document.Cursor;
        FSession.Window.Jumps.Clear;
        FSession.Window.JumpIndex := 0;
      end
      else
        case What.Layout of
          TFirstLayout.Rows, TFirstLayout.Columns:
          begin
            FFiles.Load(Document);
            FSession.TabPage.SplitWindow(
              FSession.NewWindow(Document),
              What.Layout = TFirstLayout.Columns,
              True,
              0
            );
            FSession.Arrange;
          end;
          TFirstLayout.TabPages:
          begin
            FFiles.Load(Document);
            FSession.Tabs.Add(TTabPage.Create(FSession.NewWindow(Document)));
          end;
        end;
      if What.ReadOnly then
        Document.Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '1');
    end;
    if (What.Layout in [TFirstLayout.Rows, TFirstLayout.Columns]) and (Length(What.Paths) > 1) then
    begin
      FSession.TabPage.Current := FSession.TabPage.Windows[0];
      FSession.TabPage.MakeEqual;
    end;
    FSession.Arrange;
    FSession.Registers.FileName := FFiles.ShortPath(FSession.Document.Path);
    FSession.FixCursor;
    if What.HasCommand then
      if What.Command = '' then
        FSession.MoveToLine(FSession.Document.LineCount)
      else
        FCommands.Execute(What.Command);
  except
    on E: EEditorError do
      FSession.Complain(E.Message);
  end;
  FSession.RememberWant;
  // Mistakes in the settings are more important than the size of the file
  if (Kind = TMessageKind.Error) and (Notes <> '') then
    FSession.Complain(Notes);
end;

procedure TEditor.StepListing;
begin
  var Lines := FSession.Listing.Lines;
  var Key := FSession.Input.Next(TMapMode.None);
  var Rows := FSession.ScreenHeight - 1;
  if Lines.Count > Rows then
  begin
    case Key of
      ' ', 'f', #6, KeyPageDown: Lines.DeleteRange(0, Min(Rows, Lines.Count - Rows));
      'd', #4: Lines.DeleteRange(0, Min(Rows div 2, Lines.Count - Rows));
      Enter, 'j', KeyDown: Lines.Delete(0);
      'G': Lines.DeleteRange(0, Lines.Count - Rows);
      'q', Escape, #3: Lines.Clear;
    end;
    Exit;
  end;
  Lines.Clear;
  FSession.Say('');
  // Another key is a command already
  if not (Key in [Enter, ' ', Escape, #3, #10, 'q']) then
    FSession.Input.Push(Key, True);
end;

// Clicks go to a place, dragging selects, and the wheel scrolls the window under the mouse
procedure TEditor.UseMouse;
begin
  var X := 0;
  var Y := 0;
  var Action := #0;
  if (FSession.Input.Frontend = nil) or not FSession.Input.Frontend.TakeMouse(X, Y, Action) then
    Exit;
  var Hit: TWindow := nil;
  for var Window in FSession.TabPage.Windows do
    if (X >= Window.X) and (X < Window.X + Window.Width) and (Y >= Window.Y) and
        (Y < Window.Y + Window.Height) then
      Hit := Window;
  if Hit = nil then
    Exit;
  if Action in ['u', 'd'] then
  begin
    var Lines := 3;
    if Action = 'u' then
      Lines := -3;
    Hit.Top := EnsureRange(Hit.Top + Lines, 1, Hit.Document.LineCount);
    KeepCursorInside(Hit, FSession.Widths);
    Exit;
  end;
  // Nothing is selected in insert mode
  if (Action = 'r') or ((Action = 'm') and (FSession.Mode in [TMode.Insert, TMode.Replace])) then
    Exit;
  if Action = 'p' then
  begin
    FSession.EndVisual;
    FSession.TabPage.Current := Hit;
  end
  else if Hit <> FSession.Window then
    Exit;
  var Line := Hit.Top;
  var Row := Hit.Y - Hit.Skip;
  while (Line < Hit.Document.LineCount) and (Row + RowsOf(Hit, FSession.Widths, Line) <= Y) do
  begin
    Inc(Row, RowsOf(Hit, FSession.Widths, Line));
    Inc(Line);
  end;
  var Cell := Max(0, X - Hit.X - NumberWidth(Hit)) + Hit.Left + Max(0, Y - Row) * TextWidth(Hit);
  if (Action = 'm') and not FSession.Visual.IsActive then
  begin
    FSession.Visual := Default(TVisualState);
    FSession.Visual.IsActive := True;
    FSession.Visual.Start := FSession.Window.Cursor;
    FSession.Mode := TMode.Visual;
  end;
  FSession.MoveTo(TPos.At(Line, FSession.ColAt(Line, Cell)));
end;

procedure TEditor.Step;
begin
  try
    StepOnce;
  except
    // A mistake of puyvim must not take the text of the user with it
    on E: EInterrupted do
      raise;
    on E: ECanceledError do
      raise;
    on E: Exception do
    begin
      FSession.Input.Flush;
      FSession.Visual := Default(TVisualState);
      FSession.Mode := TMode.Normal;
      FSession.Overlay := nil;
      FSession.Window.Cursor.Line := EnsureRange(
        FSession.Window.Cursor.Line,
        1,
        FSession.Document.LineCount
      );
      FSession.FixCursor;
      FSession.Complain('This is a mistake in puyvim: ' + E.ClassName + ': ' + E.Message);
      if FSession.Input.Frontend = nil then
        raise;
    end;
  end;
end;

procedure TEditor.StepOnce;
begin
  if (FSession.Listing.Lines.Count > 0) and (FSession.Input.Frontend <> nil) then
    StepListing
  else if FSession.Overlay <> nil then
  begin
    if not FSession.Overlay.HandleKey(FSession.Input.Next(TMapMode.None)) then
      FSession.Overlay := nil;
  end
  else
    FNormal.RunOne;
end;

procedure TEditor.Feed(const Keys: string);
begin
  FSession.Input.HasEnded := False;
  FSession.Input.Feed(Keys);
  while not FSession.Input.IsEmpty and not FSession.HasQuit do
    Step;
  FSession.Registers.Flush;
end;

function TEditor.Idle: Boolean;
begin
  Result := False;
  FFiles.SaveSwaps;
  if FHistory <> nil then
    FHistory.Save;
  var Highlighter: THighlighter := nil;
  if FHighlighters.TryGetValue(FSession.Document, Highlighter) and (Highlighter <> nil) then
    Highlighter.Advance(500);
  var Now_ := FSession.Host.Ticks;
  if (Now_ - FLastCheck > CheckInterval) and (FSession.Mode = TMode.Normal) and
      not FSession.Visual.IsActive then
  begin
    FLastCheck := Now_;
    var Message_ := FSession.Message_;
    FFiles.CheckChanges;
    Result := FSession.Message_ <> Message_;
  end;
end;

procedure TEditor.Finish;
begin
  FSession.Registers.Flush;
  SavePositions;
  if FHistory <> nil then
    FHistory.Save;
  FSession.HasQuit := True;
  for var Document in FSession.Documents do
    FFiles.DropSwap(Document);
end;

procedure TEditor.Rescue;
begin
  for var Document in FSession.Documents do
    if Document.IsLoaded and Document.IsModified then
      try
        FFiles.SaveSwap(Document);
      except
        on EHostError do
          Continue;
      end;
end;

end.
