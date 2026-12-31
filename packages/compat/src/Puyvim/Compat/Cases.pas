unit Puyvim.Compat.Cases;

// The cases, and what comes out of them here and in the real Vim.

interface

type
  TCase = record
    // `file/group: keys`
    Name: string;
    Text: TArray<string>;
    // Where the cursor starts: the line from 1, the character from 0
    Line: Integer;
    Col: Integer;
    // Ex commands to run before, such as `set sw=4`
    Setup: TArray<string>;
    // In the notation of Vim
    Keys: string;
    // Parts of the result that are not compared: how their lines start
    Skip: TArray<string>;
  end;

// Reads a file of cases/
function ReadCases(const Path: string): TArray<TCase>;
// One line of text for each part of the result: the lines, the cursor, the mode, the registers and the marks
function RunHere(const What: TCase): string;
// The same from Vim. Vim is the command, with blanks between its arguments. Folder is that of the package. A case that ends or
// stops Vim gives ''
function RunInVim(const Vim, Folder: string; const Cases: TArray<TCase>): TArray<string>;
// The result of RunHere and RunInVim in the form of a file, and back
function SaveResults(const Cases: TArray<TCase>; const Results: TArray<string>): string;
function LoadResults(const Text: string): TArray<string>;

// Without the parts that are not compared
function WithoutSkipped(const What: TCase; const Text: string): string;

implementation

uses
  Puy.Process,
  Puy.Tasks,
  Puy.Toml,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Engine.Editor,
  Puyvim.Core.Engine.MemoryHost,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Screen.Viewport,
  Puyvim.Core.Text.Positions,
  Puyvim.Core.Text.Registers,
  System.IOUtils,
  System.JSON,
  System.Math,
  System.SysUtils;

const
  RegisterNames = '"abcdefghijklmnopqrstuvwxyz0123456789-';
  MarkNames = '[]<>.^abc';

function Strings(const Value: TTomlArray): TArray<string>;
begin
  Result := nil;
  for var Each in Value do
    Result := Result + [Each.AsString];
end;

function ReadCases(const Path: string): TArray<TCase>;
begin
  Result := nil;
  var Root := TToml.Parse(TFile.ReadAllText(Path));
  for var Each in Root['group'].AsArray do
  begin
    var Group := Each.AsTable;
    var One := Default(TCase);
    if Group.ContainsKey('lines') then
      // So many lines with their numbers
      for var I := 1 to Integer(Group['lines'].AsInt64) do
        One.Text := One.Text + ['  line ' + IntToStr(I)]
    else
      One.Text := Strings(Group['text'].AsArray);
    One.Line := 1;
    if Group.ContainsKey('at') then
    begin
      One.Line := Integer(Group['at'].AsArray[0].AsInt64);
      One.Col := Integer(Group['at'].AsArray[1].AsInt64);
    end;
    if Group.ContainsKey('setup') then
      One.Setup := Strings(Group['setup'].AsArray);
    if Group.ContainsKey('skip') then
      One.Skip := Strings(Group['skip'].AsArray);
    for var Keys in Strings(Group['keys'].AsArray) do
    begin
      One.Keys := Keys;
      One.Name := Format(
        '%s/%s: %s',
        [TPath.GetFileNameWithoutExtension(Path), Group['name'].AsString, Keys]
      );
      Result := Result + [One];
    end;
  end;
end;

function WithoutSkipped(const What: TCase; const Text: string): string;
begin
  if What.Skip = nil then
    Exit(Text);
  Result := '';
  for var Line in Text.Split([#10]) do
  begin
    var IsSkipped := Line = '';
    for var Start in What.Skip do
      IsSkipped := IsSkipped or Line.StartsWith(Start);
    if not IsSkipped then
      Result := Result + Line + #10;
  end;
end;

function Place(const Pos: TPos): string;
begin
  Result := Format('%d,%d', [Pos.Line, Pos.Col]);
end;

// Vim takes the keys of a test in larger pieces than those that are typed, so the column of '. depends on that
function MarkLine(Name: Char; const Pos: string): string;
begin
  Result := Pos;
  if Name = '.' then
    Result := Pos.Substring(0, Pos.IndexOf(','));
  Result := 'mark ' + Name + ' ' + Result + #10;
end;

function RunHere(const What: TCase): string;
begin
  Result := '';
  var Editor := TEditor.Create(TMemoryHost.Create, nil);
  try
    var Session := Editor.Session;
    var Document := Session.Document;
    Document.Load(What.Text);
    for var Command in What.Setup do
      Editor.Commands.Execute(Command);
    Session.Listing.Lines.Clear;
    Session.Window.Cursor := TPos.At(What.Line, 0);
    Session.FixCursor;
    ShowCursor(Session.Window, Session.Widths);
    if What.Col > 0 then
      Editor.Feed(IntToStr(What.Col) + 'l');
    Editor.Feed(ParseKeys(What.Keys));
    var Mode: string := 'n';
    if Session.Visual.IsActive then
      case Session.Visual.Kind of
        TVisualKind.Lines: Mode := 'V';
        TVisualKind.Block: Mode := '^V';
      else
        Mode := 'v';
      end;
    var Cursor := Session.Window.Cursor;
    var Top := Session.Window.Top;
    if Session.Visual.IsActive then
      Editor.Feed(Escape);
    Document := Session.Document;
    for var Line := 1 to Document.LineCount do
      Result := Result + '|' + ShowKeys(Document.LineAt(Line)) + #10;
    Result := Result + 'cursor ' + Place(Cursor) + ' mode ' + Mode + #10;
    if Top > 1 then
      Result := Result + 'top ' + IntToStr(Top) + #10;
    for var Name in RegisterNames do
    begin
      var Text := Session.Registers.Read(Name);
      if Text.IsEmpty then
        Continue;
      var Kind := 'v';
      if Text.Kind = TRegisterKind.Lines then
        Kind := 'V'
      else if Text.Kind = TRegisterKind.Block then
        Kind := 'b';
      Result := Result + 'register ' + Name + ' ' + Kind + ' ' +
          ShowKeys(string.Join('/', Text.Lines)) + #10;
    end;
    if Session.Registers.LastSearch <> '' then
      Result := Result + 'search ' + Session.Registers.LastSearch + #10;
    var IsLines := Session.LastVisual.Kind = TVisualKind.Lines;
    for var Name in MarkNames do
    begin
      var Pos := Default(TPos);
      case Name of
        '[': Pos := Document.ChangeStart;
        ']': Pos := Document.ChangeEnd;
        '<': Pos := Document.VisualStart;
        '>': Pos := Document.VisualEnd;
        '.': Pos := Document.LastChange;
        '^': Pos := Document.LastInsert;
      else
        Pos := Document.Marks[Name];
      end;
      if not Pos.IsSet then
        Continue;
      if (Name in ['<', '>']) and IsLines then
        Pos.Col := 0;
      Pos.Col := Min(Pos.Col, Document.LengthOf(Pos.Line));
      Result := Result + MarkLine(Name, Place(Pos));
    end;
  finally
    Editor.Free;
  end;
end;

function PlaceOf(const Value: TJSONValue): string;
begin
  var Pair := Value as TJSONArray;
  Result := Pair.Items[0].Value + ',' + Pair.Items[1].Value;
end;

function Joined(const Value: TJSONValue; const Separator: string): string;
begin
  var Parts: TArray<string> := nil;
  for var Each in Value as TJSONArray do
    Parts := Parts + [Each.Value];
  Result := string.Join(Separator, Parts);
end;

// From the JSON of vim/run.vim to the form of RunHere
function Describe(const Line: string): string;
begin
  Result := '';
  var Root := TJSONObject.ParseJSONValue(Line) as TJSONObject;
  for var Each in Root.GetValue('lines') as TJSONArray do
    // Vim gives a NUL as a line break
    Result := Result + '|' + ShowKeys(Each.Value.Replace(#10, #0)) + #10;
  Result := Result + 'cursor ' + PlaceOf(Root.GetValue('cursor')) + ' mode ' +
      ShowKeys(Root.GetValue('mode').Value) + #10;
  if Root.GetValue('top').Value <> '1' then
    Result := Result + 'top ' + Root.GetValue('top').Value + #10;
  var Registers := Root.GetValue('registers') as TJSONObject;
  for var Name in RegisterNames do
  begin
    var Value := Registers.GetValue(Name);
    if Value = nil then
      Continue;
    var Pair := Value as TJSONArray;
    Result := Result + 'register ' + Name + ' ' + Pair.Items[0].Value + ' ' +
        ShowKeys(Joined(Pair.Items[1], '/')) + #10;
  end;
  if Root.GetValue('search').Value <> '' then
    Result := Result + 'search ' + Root.GetValue('search').Value + #10;
  var Marks := Root.GetValue('marks') as TJSONObject;
  for var Name in MarkNames do
    if Marks.GetValue(Name) <> nil then
      Result := Result + MarkLine(Name, PlaceOf(Marks.GetValue(Name)));
end;

function CasesAsJson(const Cases: TArray<TCase>): string;
begin
  var List := TJSONArray.Create;
  for var Each in Cases do
  begin
    var Item := TJSONObject.Create;
    var Text := TJSONArray.Create;
    for var Line in Each.Text do
      Text.Add(Line);
    var Setup := TJSONArray.Create;
    for var Command in Each.Setup do
      Setup.Add(Command);
    Item.AddPair('text', Text);
    Item.AddPair('setup', Setup);
    Item.AddPair('line', TJSONNumber.Create(Each.Line));
    Item.AddPair('col', TJSONNumber.Create(Each.Col));
    Item.AddPair('keys', Each.Keys);
    List.Add(Item);
  end;
  Result := List.ToJSON;
end;

// What Vim has written until it ended or the time was over
function RunOnce(const Vim, Folder: string; const Cases: TArray<TCase>): TArray<string>;
begin
  Result := nil;
  var Id := TGUID.NewGuid.ToString.Trim(['{', '}']);
  var Input := TPath.Combine(TPath.GetTempPath, 'puyvim-cases-' + Id + '.json');
  var Output := TPath.Combine(TPath.GetTempPath, 'puyvim-results-' + Id + '.json');
  TFile.WriteAllText(Input, CasesAsJson(Cases));
  try
    var Words := Vim.Split([' ']);
    var Child := TCommand.Create(Words[0])
        .Args(Copy(Words, 1, Length(Words)))
        .Args([
          '-u',
          'DEFAULTS',
          '-N',
          '-i',
          'NONE',
          '-n',
          '--not-a-term',
          '-T',
          'dumb',
          '--cmd',
          Format(
            'let g:cases="%s" | let g:results="%s"',
            [Input.Replace('\', '/'), Output.Replace('\', '/')]
          ),
          '-S',
          TPath.Combine(Folder, 'vim', 'run.vim')
        ])
        .Stdin(TStdio.Null)
        .Stdout(TStdio.Null)
        .Stderr(TStdio.Null)
        .Spawn;
    // It hangs when it has written nothing new for a while
    var Written: Int64 := -1;
    while TTask.Select([Child.Exited, TTask.After(3000)]) = 1 do
    begin
      var Size: Int64 := 0;
      if TFile.Exists(Output) then
        Size := TFile.GetSize(Output);
      if Size = Written then
      begin
        Child.Kill;
        Break;
      end;
      Written := Size;
    end;
    Child.Wait;
    if TFile.Exists(Output) then
      for var Line in TFile.ReadAllLines(Output) do
        if Line.EndsWith('}') then
          Result := Result + [Describe(Line)];
  finally
    TFile.Delete(Input);
    if TFile.Exists(Output) then
      TFile.Delete(Output);
  end;
end;

function RunInVim(const Vim, Folder: string; const Cases: TArray<TCase>): TArray<string>;
begin
  Result := nil;
  while Length(Result) < Length(Cases) do
  begin
    var Some := RunOnce(Vim, Folder, Copy(Cases, Length(Result), Length(Cases)));
    Result := Result + Some;
    // Some keys end or stop Vim
    if Length(Result) < Length(Cases) then
      Result := Result + [''];
  end;
end;

function SaveResults(const Cases: TArray<TCase>; const Results: TArray<string>): string;
begin
  Result := '';
  for var I := 0 to High(Cases) do
    Result := Result + '=== ' + Cases[I].Name + #10 + Results[I];
end;

function LoadResults(const Text: string): TArray<string>;
begin
  Result := nil;
  for var Part in Text.Split(['=== ']) do
    if Part <> '' then
      Result := Result + [Part.Substring(Part.IndexOf(#10) + 1)];
end;

end.
