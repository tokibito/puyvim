unit Puyvim.Core.Engine.Files;

// Reading, writing and switching buffers, and the swap files.

interface

uses
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Screen.Windows,
  Puyvim.Core.Text.Documents,
  Puyvim.Core.Text.Files;

type
  TWriteOptions = record
    // `!`
    Force: Boolean;
    // `:w >>`
    Append: Boolean;
    // 0 for the whole buffer
    First: Integer;
    Last: Integer;
  end;

  TFiles = class
  private
    FSession: TSession;
    function SwapPathOf(const Document: TDocument): string;
    function CheckSwap(const Document: TDocument): Boolean;
    function EncodeDocument(const Document: TDocument; const Lines: TArray<string>): TArray<Byte>;
    procedure CheckOverwrite(
      const Document: TDocument;
      const Path: string;
      const Options: TWriteOptions
    );
  public
    // The setting `final_newline = "never"`
    NeverEndsFiles: Boolean;
    constructor Create(const Session: TSession);
    // Reads the file of the buffer, unless that was done already
    procedure Load(const Document: TDocument);
    procedure Reload(const Document: TDocument);
    // The buffer of the file, in the list
    function DocumentOf(const Path: string): TDocument;
    // In the current window. Raises EEditorError when changes would be lost, unless Force is set
    procedure Show(const Document: TDocument; Force: Boolean);
    // `:e`
    procedure Edit(const Path: string; Force: Boolean);
    procedure Write(const Document: TDocument; const Path: string; const Options: TWriteOptions);
    function WriteAll(Force: Boolean): Integer;
    // Deletes the buffer. Wipe: with all that is known about it
    procedure Close(const Document: TDocument; Force, Wipe: Boolean);
    // The lines of another file, as `:r` puts them in
    function ReadText(const Path: string): TArray<string>;
    { Swap files }
    procedure SaveSwap(const Document: TDocument);
    procedure SaveSwaps;
    procedure DropSwap(const Document: TDocument);
    // Looks for files that other programs have changed
    procedure CheckChanges;
    // The path as the user sees it: from the working directory, or with `~`
    function ShortPath(const Path: string): string;
    function DisplayName(const Document: TDocument): string;
  end;

function DisplayText(const Name: string): string;

implementation

uses
  Puyvim.Core.Chars.Encodings,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Text.Positions,
  System.Math,
  System.SysUtils;

const
  // Larger buffers are saved to the swap file only now and then
  LargeBuffer = 200000;

function DisplayText(const Name: string): string;
begin
  Result := Name;
  if Name = '' then
    Result := '[No Name]';
end;

constructor TFiles.Create(const Session: TSession);
begin
  inherited Create;
  FSession := Session;
end;

function TFiles.ShortPath(const Path: string): string;
begin
  Result := Path;
  var Folder := FSession.Host.CurrentFolder;
  var Home := FSession.Host.HomeFolder;
  for var Slash in ['/', '\'] do
  begin
    if (Folder <> '') and Path.StartsWith(Folder + Slash) then
      Exit(Path.Substring(Length(Folder) + 1));
    if (Home <> '') and Path.StartsWith(Home + Slash) then
      Result := '~' + Path.Substring(Length(Home));
  end;
end;

function TFiles.DisplayName(const Document: TDocument): string;
begin
  Result := DisplayText(ShortPath(Document.Path));
end;

function EncodingsOf(const Text: string): TArray<TTextEncoding>;
begin
  Result := nil;
  for var Name in Text.Split([',']) do
  begin
    var Encoding := TTextEncoding.Utf8;
    // A mark at the start always counts, so `ucs-bom` says nothing new
    if (Name.Trim <> 'ucs-bom') and TryEncodingOfName(Name.Trim, Encoding) then
      Result := Result + [Encoding];
  end;
end;

function EndingsOf(const Text: string): TArray<TLineEnding>;
begin
  Result := nil;
  for var Name in Text.Split([',']) do
  begin
    var Ending := TLineEnding.Unix;
    if TryLineEndingOfName(Name.Trim, Ending) then
      Result := Result + [Ending];
  end;
end;

procedure TFiles.Load(const Document: TDocument);
begin
  if Document.IsLoaded then
    Exit;
  Document.IsLoaded := True;
  var Name := DisplayName(Document);
  if Document.Path = '' then
    Exit;
  if FSession.Host.FolderExists(Document.Path) then
  begin
    FSession.Complain('"' + Name + '" is a directory');
    Exit;
  end;
  var Bytes: TArray<Byte> := nil;
  var IsThere := False;
  try
    IsThere := FSession.Host.TryReadFile(Document.Path, Bytes);
  except
    on E: EHostError do
    begin
      FSession.Complain('"' + Name + '" ' + E.Message);
      Document.Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '1');
      Exit;
    end;
  end;
  Document.Stamp := FSession.Host.StampOf(Document.Path);
  Document.IsNew := not IsThere;
  if not IsThere then
  begin
    var Endings := EndingsOf(FSession.Options.Text(TOption.Fileformats));
    if Endings <> nil then
      Document.Form.LineEnding := Endings[0];
    Document.Options.Assign(
      TOptionLayer.SetHere,
      TOption.Fileformat,
      LineEndingName(Document.Form.LineEnding)
    );
    if Assigned(FSession.OnDocumentOpened) then
      FSession.OnDocumentOpened(Document);
    if FSession.Host.FolderExists(ExtractFileDir(Document.Path)) then
      FSession.Say('"' + Name + '" [New]')
    else
      FSession.Say('"' + Name + '" [New DIRECTORY]');
    CheckSwap(Document);
    Exit;
  end;
  var Encodings := EncodingsOf(FSession.Options.Text(TOption.Fileencodings));
  var Forced := TTextEncoding.Utf8;
  if (Document.ForcedEncoding <> '') and TryEncodingOfName(Document.ForcedEncoding, Forced) then
    Encodings := [Forced];
  var Endings := EndingsOf(FSession.Options.Text(TOption.Fileformats));
  var ForcedEnd := TLineEnding.Unix;
  if (Document.ForcedEnding <> '') and TryLineEndingOfName(Document.ForcedEnding, ForcedEnd) then
    Endings := [ForcedEnd];
  var Content := ReadLines(Bytes, Encodings, Endings);
  Document.Form := Content.Form;
  Document.Load(Content.Lines);
  var Size := Length(Bytes);
  var Options := Document.Options;
  Options.Assign(TOptionLayer.SetHere, TOption.Fileencoding, EncodingName(Content.Form.Encoding));
  Options.Assign(TOptionLayer.SetHere, TOption.Fileformat, LineEndingName(Content.Form.LineEnding));
  Options.Assign(TOptionLayer.SetHere, TOption.Bomb, IntToStr(Ord(Content.Form.HasMark)));
  Options.Assign(
    TOptionLayer.SetHere,
    TOption.Endofline,
    IntToStr(Ord(Content.Form.EndsWithNewline))
  );
  if not FSession.Host.IsWritable(Document.Path) then
    Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '1');
  if Assigned(FSession.OnDocumentOpened) then
    FSession.OnDocumentOpened(Document);
  var Notes := '';
  if Options.Flag(TOption.Readonly) then
    Notes := Notes + '[readonly]';
  if not Content.Form.EndsWithNewline then
    Notes := Notes + '[noeol]';
  if Content.Form.LineEnding <> TLineEnding.Unix then
    Notes := Notes + '[' + LineEndingName(Content.Form.LineEnding) + ']';
  if Content.Form.Encoding <> TTextEncoding.Utf8 then
    Notes := Notes + '[' + EncodingName(Content.Form.Encoding) + ']';
  if Notes <> '' then
    Notes := ' ' + Notes;
  FSession.Say(
    Format('"%s"%s %dL, %dB', [Name, Notes, IfThen(Size = 0, 0, Document.LineCount), Size])
  );
  if Content.IsDamaged then
  begin
    Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '1');
    FSession.Complain(
      '"' + Name + '" [ILLEGAL BYTE] some bytes are not ' + EncodingName(Content.Form.Encoding) +
          '; read-only'
    );
  end;
  CheckSwap(Document);
end;

procedure TFiles.Reload(const Document: TDocument);
begin
  var Cursor := FSession.Window.Cursor;
  DropSwap(Document);
  Document.IsLoaded := False;
  Document.Load(nil);
  Load(Document);
  for var Window in FSession.AllWindows do
    if Window.Document = Document then
    begin
      Window.Cursor.Line := EnsureRange(Window.Cursor.Line, 1, Document.LineCount);
      Window.Cursor.Col := Min(Window.Cursor.Col, Document.LengthOf(Window.Cursor.Line));
    end;
  if FSession.Document = Document then
    FSession.MoveTo(Cursor);
end;

function TFiles.DocumentOf(const Path: string): TDocument;
begin
  var Full := FSession.Host.FullPath(Path);
  Result := FSession.FindDocument(Full);
  if Result = nil then
    Result := FSession.AddDocument(Full);
end;

procedure TFiles.Show(const Document: TDocument; Force: Boolean);
begin
  var Window := FSession.Window;
  var Old := Window.Document;
  if Old = Document then
  begin
    Load(Document);
    Exit;
  end;
  if Old.IsModified and not Force and not FSession.Options.Flag(TOption.Hidden) then
  begin
    var Others := 0;
    for var Each in FSession.AllWindows do
      if Each.Document = Old then
        Inc(Others);
    if Others < 2 then
      raise EEditorError.Create('E37: No write since last change (add ! to override)');
  end;
  Window.AddJump;
  Load(Document);
  Document.IsListed := True;
  Window.Show(Document);
  FSession.CountUse(Document);
  FSession.Registers.FileName := ShortPath(Document.Path);
  FSession.Registers.OtherFileName := ShortPath(Old.Path);
  if Force and Old.IsModified and not FSession.Options.Flag(TOption.Hidden) and
      not FSession.IsShown(Old) then
  begin
    // The changes are given up
    DropSwap(Old);
    Old.IsLoaded := False;
    Old.Load(nil);
  end;
  // A buffer that was never used does not stay
  if (Old.Path = '') and Old.IsEmpty and not Old.IsModified and not FSession.IsShown(Old) then
    Close(Old, True, True);
  FSession.FixCursor;
  FSession.RememberWant;
end;

procedure TFiles.Edit(const Path: string; Force: Boolean);
begin
  if Path = '' then
  begin
    var Document := FSession.Document;
    if Document.IsModified and not Force then
      raise EEditorError.Create('E37: No write since last change (add ! to override)');
    if Document.Path = '' then
    begin
      if Force then
        Document.Load(nil);
      Exit;
    end;
    Reload(Document);
    Exit;
  end;
  Show(DocumentOf(Path), Force);
end;

function TFiles.EncodeDocument(const Document: TDocument; const Lines: TArray<string>): TArray<
  Byte
>;
begin
  // `:set` can have changed what the file will look like
  var Form := Document.Form;
  var Options := Document.Options;
  TryLineEndingOfName(Options.Text(TOption.Fileformat), Form.LineEnding);
  if (Options.Text(TOption.Fileencoding) <> '') and
      not TryEncodingOfName(Options.Text(TOption.Fileencoding), Form.Encoding) then
    raise EEditorError.Create('E213: Cannot convert (add ! to write without conversion)');
  Form.HasMark := Options.Flag(TOption.Bomb);
  Form.EndsWithNewline := Options.Flag(TOption.Endofline) or Options.Flag(TOption.Fixendofline);
  if NeverEndsFiles then
    Form.EndsWithNewline := False;
  // An empty buffer makes an empty file
  if (Length(Lines) = 1) and (Lines[0] = '') and Document.IsEmpty and not Document.IsNew then
    Form.EndsWithNewline := Options.Flag(TOption.Endofline) and (Document.UndoCount = 0) and
        (Document.Stamp <> '');
  if (Length(Lines) = 1) and (Lines[0] = '') and Document.IsEmpty then
    Form.EndsWithNewline := False;
  try
    Result := WriteLines(Lines, Form);
  except
    on E: ECannotEncode do
    begin
      if FSession.Document = Document then
        FSession.MoveTo(TPos.At(E.Line, E.Col));
      raise EEditorError.Create(
        Format(
          'E513: Write error, conversion to %s failed in line %d, column %d',
          [EncodingName(Form.Encoding), E.Line, E.Col + 1]
        )
      );
    end;
  end;
  Document.Form := Form;
end;

procedure TFiles.CheckOverwrite(
  const Document: TDocument;
  const Path: string;
  const Options: TWriteOptions
);
begin
  if Options.Force then
    Exit;
  var Stamp := FSession.Host.StampOf(Path);
  if Path <> Document.Path then
  begin
    if (Stamp <> '') and not Options.Append then
      raise EEditorError.Create('E13: File exists (add ! to override)');
    Exit;
  end;
  if Document.Options.Flag(TOption.Readonly) then
    raise EEditorError.Create('E45: ''readonly'' option is set (add ! to override)');
  if (Options.First > 1) or ((Options.Last > 0) and (Options.Last < Document.LineCount)) then
    raise EEditorError.Create('E140: Use ! to write partial buffer');
  if Document.IsNew and (Stamp <> '') then
    raise EEditorError.Create('E13: File exists (add ! to override)');
  if (Stamp <> Document.Stamp) and (Stamp <> '') and (Document.Stamp <> '') then
    if FSession.Ask(
      'WARNING: The file has been changed since reading it!!! Do you really want to write to it (y/n)?',
      'yn'
    ) <> 'y' then
      raise EEditorError.Create('E949: File changed; not written');
end;

procedure TFiles.Write(const Document: TDocument; const Path: string; const Options: TWriteOptions);
begin
  var Target := Document.Path;
  if Path <> '' then
    Target := FSession.Host.FullPath(Path);
  if Target = '' then
    raise EEditorError.Create('E32: No file name');
  if FSession.Host.FolderExists(Target) then
    raise EEditorError.Create('E17: "' + ShortPath(Target) + '" is a directory');
  CheckOverwrite(Document, Target, Options);
  var First := Max(1, Options.First);
  var Last := Options.Last;
  if Last = 0 then
    Last := Document.LineCount;
  var IsWhole := (First = 1) and (Last = Document.LineCount);
  var Bytes := EncodeDocument(Document, Document.Slice(First, Last));
  var WasThere := FSession.Host.StampOf(Target) <> '';
  var Backup := '';
  if FSession.Options.Flag(TOption.Backup) and WasThere then
    Backup := Target + '~';
  try
    if Options.Append then
    begin
      var Old: TArray<Byte> := nil;
      FSession.Host.TryReadFile(Target, Old);
      Bytes := Old + Bytes;
    end;
    FSession.Host.WriteFile(Target, Bytes, Backup);
  except
    on E: EHostError do
      raise EEditorError.Create('E212: Can''t open file for writing: ' + E.Message);
  end;
  if (Document.Path = '') and (Path <> '') and IsWhole then
  begin
    Document.Path := Target;
    FSession.Registers.FileName := ShortPath(Target);
    if Assigned(FSession.OnDocumentOpened) then
      FSession.OnDocumentOpened(Document);
  end;
  if Target = Document.Path then
  begin
    Document.Stamp := FSession.Host.StampOf(Target);
    if IsWhole then
    begin
      Document.MarkSaved;
      DropSwap(Document);
      Document.IsNew := False;
      if Options.Force then
        Document.Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '0');
      Document.Options.Assign(
        TOptionLayer.SetHere,
        TOption.Endofline,
        IntToStr(Ord(Document.Form.EndsWithNewline))
      );
    end;
  end;
  var Note := '';
  if not WasThere then
    Note := ' [New]';
  if Document.Form.LineEnding <> TLineEnding.Unix then
    Note := Note + '[' + LineEndingName(Document.Form.LineEnding) + ']';
  FSession.Say(
    Format(
      '"%s"%s %dL, %dB written',
      [ShortPath(Target), Note, IfThen(Length(Bytes) = 0, 0, Last - First + 1), Length(Bytes)]
    )
  );
end;

function TFiles.WriteAll(Force: Boolean): Integer;
begin
  Result := 0;
  for var Document in FSession.Documents do
    if Document.IsModified and Document.IsLoaded then
    begin
      if Document.Path = '' then
        raise EEditorError.Create('E141: No file name for buffer ' + IntToStr(Document.Number));
      var Options := Default(TWriteOptions);
      Options.Force := Force;
      Write(Document, '', Options);
      Inc(Result);
    end;
end;

procedure TFiles.Close(const Document: TDocument; Force, Wipe: Boolean);
begin
  if Document.IsModified and not Force then
    raise EEditorError.Create(
      Format('E89: No write since last change for buffer %d (add ! to override)', [Document.Number])
    );
  // Its windows close; the last one shows another buffer
  for var Tab in FSession.Tabs.ToArray do
    for var Window in Tab.Windows do
      if Window.Document = Document then
      begin
        if Length(Tab.Windows) > 1 then
          Tab.Close(Window)
        else if FSession.Tabs.Count > 1 then
        begin
          var Index := FSession.Tabs.IndexOf(Tab);
          FSession.Tabs.Delete(Index);
          if FSession.TabPage = Tab then
            FSession.SetTab(FSession.Tabs[Min(Index, FSession.Tabs.Count - 1)]);
          Tab.Free;
        end
        else
        begin
          var Next: TDocument := nil;
          for var Other in FSession.Documents do
            if (Other <> Document) and Other.IsListed and
                ((Next = nil) or (Other.LastUse > Next.LastUse)) then
              Next := Other;
          if Next = nil then
          begin
            Next := FSession.AddDocument('');
            Next.IsLoaded := True;
          end;
          Load(Next);
          Window.Show(Next);
          FSession.CountUse(Next);
        end;
      end;
  DropSwap(Document);
  Document.IsListed := False;
  if Document.IsLoaded and not Wipe then
  begin
    Document.IsLoaded := False;
    Document.Load(nil);
  end;
  if Wipe then
  begin
    for var Window in FSession.AllWindows do
      Window.Forget(Document);
    for var Name in FSession.GlobalMarks.Keys.ToArray do
      if FSession.GlobalMarks[Name].Document = Document then
        FSession.GlobalMarks.Remove(Name);
    if Assigned(FSession.OnDocumentClosed) then
      FSession.OnDocumentClosed(Document);
    FSession.Documents.Remove(Document);
    Document.Free;
  end;
  FSession.Arrange;
  FSession.Registers.FileName := ShortPath(FSession.Document.Path);
end;

function TFiles.ReadText(const Path: string): TArray<string>;
begin
  var Bytes: TArray<Byte> := nil;
  var Full := FSession.Host.FullPath(Path);
  try
    if FSession.Host.FolderExists(Full) then
      raise EEditorError.Create('E17: "' + Path + '" is a directory');
    if not FSession.Host.TryReadFile(Full, Bytes) then
      raise EEditorError.Create('E484: Can''t open file ' + Path);
  except
    on E: EHostError do
      raise EEditorError.Create('E485: Can''t read file ' + Path + ': ' + E.Message);
  end;
  if Bytes = nil then
    Exit(nil);
  Result := ReadLines(
    Bytes,
    EncodingsOf(FSession.Options.Text(TOption.Fileencodings)),
    EndingsOf(FSession.Options.Text(TOption.Fileformats))
  ).Lines;
end;

{ Swap files: a line with the process and the path, then the text }

function TFiles.SwapPathOf(const Document: TDocument): string;
begin
  var Folder := FSession.Options.Text(TOption.Directory);
  if Folder = '' then
    Folder := FSession.Host.StateFolder + '/swap'
  else
    Folder := FSession.Host.FullPath(Folder);
  var Name := '';
  for var C in Document.Path do
    if C in ['/', '\', ':', '%'] then
      Name := Name + '%'
    else
      Name := Name + C;
  // File names have a limit
  if Length(Name) > 80 then
  begin
    var Sum: Int64 := 7;
    for var C in Name do
      Sum := (Sum * 31 + Ord(C)) mod 1000000007;
    Name := IntToStr(Sum) + Name.Substring(Length(Name) - 60);
  end;
  Result := Folder + '/' + Name + '.puyswp';
end;

function TFiles.CheckSwap(const Document: TDocument): Boolean;
begin
  Result := True;
  if not Document.Options.Flag(TOption.Swapfile) or (Document.Path = '') then
    Exit;
  var Path := SwapPathOf(Document);
  var Bytes: TArray<Byte> := nil;
  try
    if FSession.Host.TryReadFile(Path, Bytes) then
    begin
      var Text := TEncoding.UTF8.GetString(Bytes);
      var Break_ := Text.IndexOf(#10);
      var Header := Text.Substring(0, Max(0, Break_)).Split([#9]);
      if (Length(Header) >= 4) and (Header[0] = 'puyvim-swap-1') then
      begin
        var ProcessId := StrToIntDef(Header[1], 0);
        var HasText := Header[2] = 'text';
        var IsRunning := (ProcessId <> FSession.Host.ProcessId) and
            FSession.Host.IsProcessRunning(ProcessId);
        if IsRunning then
        begin
          var Answer := FSession.Ask(
            Format(
              'E325: "%s" is open in another puyvim (process %d). [O]pen read-only, (E)dit anyway: ',
              [DisplayName(Document), ProcessId]
            ),
            'eEoO'
          );
          if Answer.ToLower = 'o' then
            Document.Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '1');
          // The swap file belongs to the other one
          Exit(False);
        end;
        if HasText then
        begin
          var Lines := SplitLines(Text.Substring(Break_ + 1));
          if string.Join(#10, Lines) <> string.Join(#10, Document.Slice(1, Document.LineCount)) then
          begin
            var Answer := FSession.Ask(
              Format(
                'E325: Changes to "%s" of %s were not saved. (R)ecover, (D)elete them, [O]pen read-only: ',
                [DisplayName(Document), Header[3]]
              ),
              'rRdDoO'
            );
            case Answer of
              'r', 'R':
              begin
                Document.ReplaceLines(1, Document.LineCount, Lines);
                Document.CloseStep;
                FSession.Say('Recovered. Check the text and write it; "u" goes back to the file');
              end;
              'o', 'O':
              begin
                Document.Options.Assign(TOptionLayer.SetHere, TOption.Readonly, '1');
                Exit(False);
              end;
            end;
          end;
        end;
      end;
    end;
    Document.SwapPath := Path;
    Document.SwapVersion := -1;
    SaveSwap(Document);
  except
    // Editing goes on without one
    on E: EHostError do
      FSession.Warn('E303: Unable to open swap file, recovery impossible: ' + E.Message);
  end;
end;

procedure TFiles.SaveSwap(const Document: TDocument);
begin
  if (Document.SwapPath = '') or (Document.SwapVersion = Document.Version) then
    Exit;
  Document.SwapVersion := Document.Version;
  var Kind := 'open';
  var Text := '';
  if Document.IsModified then
  begin
    Kind := 'text';
    Text := string.Join(#10, Document.Slice(1, Document.LineCount));
  end;
  FSession.Host.WritePrivateFile(
    Document.SwapPath,
    string.Join(
      #9,
      [
        'puyvim-swap-1',
        IntToStr(FSession.Host.ProcessId),
        Kind,
        FSession.Host.TimeText,
        Document.Path
      ]
    ) + #10 + Text
  );
end;

procedure TFiles.SaveSwaps;
begin
  for var Document in FSession.Documents do
    if Document.IsLoaded and Document.IsModified then
    begin
      // Large ones only every tenth time
      if (Document.LineCount > LargeBuffer) and (Document.Version - Document.SwapVersion < 10) then
        Continue;
      try
        SaveSwap(Document);
      except
        on E: EHostError do
          FSession.Warn('E72: Close error on swap file: ' + E.Message);
      end;
    end;
end;

procedure TFiles.DropSwap(const Document: TDocument);
begin
  if Document.SwapPath = '' then
    Exit;
  try
    if FSession.Documents.Contains(Document) and Document.IsLoaded and not Document.IsModified and
        not FSession.HasQuit then
    begin
      // Still open: only the text goes
      Document.SwapVersion := -1;
      SaveSwap(Document);
      Exit;
    end;
    FSession.Host.DeleteFile(Document.SwapPath);
  except
    on EHostError do
    begin
      // A file that stays is found the next time
    end;
  end;
  Document.SwapPath := '';
end;

procedure TFiles.CheckChanges;
begin
  for var Document in FSession.Documents do
    if Document.IsLoaded and (Document.Path <> '') and (Document.Stamp <> '') then
    begin
      var Stamp := FSession.Host.StampOf(Document.Path);
      if Stamp = Document.Stamp then
        Continue;
      if Stamp = '' then
      begin
        FSession.Warn('E211: File "' + DisplayName(Document) + '" no longer available');
        Document.Stamp := '';
      end
      else if not Document.IsModified and Document.Options.Flag(TOption.Autoread) then
      begin
        Reload(Document);
        FSession.Say(
          '"' + DisplayName(Document) + '" was changed by another program and read again'
        );
      end
      else if Document.IsModified then
      begin
        // The stamp stays, so that `:w` asks
        if Document.SwapVersion <> -2 then
          FSession.Warn(
            'W12: Warning: File "' + DisplayName(Document) +
                '" has changed and the buffer was changed in puyvim as well'
          );
        Document.SwapVersion := -2;
      end;
    end;
end;

end.
