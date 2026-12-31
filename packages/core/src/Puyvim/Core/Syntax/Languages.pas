unit Puyvim.Core.Syntax.Languages;

// The languages: how to find the one of a file, and the rules for its colors. Both are in data files; see
// resources/syntax/README.md for their form.

interface

uses
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Syntax.Roles,
  Puyvim.Core.Text.Positions,
  System.Generics.Collections,
  System.SysUtils;

type
  // The message has the name of the file and the line
  ELanguageError = class(Exception);

  TSyntaxRule = class(TRefObject)
    Role: TRole;
    // What it matches, or how a region starts
    Start: TPattern;
    // Of a region
    Stop: TPattern;
    IsRegion: Boolean;
    // Ends at the end of its line, whatever comes
    IsOneLine: Boolean;
    // A region of the same kind can be inside
    IsNested: Boolean;
    // What has no meaning inside, such as `\"`
    Skip: TPattern;
    // The ends have a role of their own
    EndRole: TRole;
    HasEndRole: Boolean;
    // The rules that hold inside: those of these contexts
    Contains: TArray<string>;
    Name: string;
    // Where it holds: `main` or the names of regions
    Contexts: TArray<string>;
  end;

  // The rules that hold in one context, ordered by the first character
  TSyntaxContext = class(TRefObject)
    ByFirst: array[0..128] of TArray<TSyntaxRule>;
    HasWords: Boolean;
  end;

  TSyntax = class(TRefObject)
  private
    FRules: TArray<TSyntaxRule>;
    FWords: TDictionary<string, TRole>;
    FContexts: TDictionary<string, TSyntaxContext>;
    FWordExtra: string;
    procedure ReadRule(const Table: TObject; const Source: string);
    procedure ReadWords(const Text: string; Role: TRole);
    procedure ReadWordTable(const Table: TObject; const Source: string);
  public
    IgnoresCase: Boolean;
    // Rules for operators are only used with the option for it
    constructor Create(const Text, Source: string; const Dialect: string = '');
    destructor Destroy; override;
    // For the rules inside Rule; nil stands for the main context
    function ContextOf(const Rule: TSyntaxRule): TSyntaxContext;
    function TryWord(const Word_: string; out Role: TRole): Boolean;
    function IsWordPart(C: Char): Boolean;
    property Rules: TArray<TSyntaxRule> read FRules;
  end;

  TLanguage = class(TRefObject)
    Name: string;
    Extensions: TArray<string>;
    FileNames: TArray<string>;
    FirstLine: TPattern;
    // Options under the names of the settings, such as `indent_width`
    Options: TDictionary<string, string>;
    // The words of this one in [dialects] count, too
    Dialect: string;
    // Where the rules are: a resource, or the text itself
    Resource: string;
    Text: string;
    destructor Destroy; override;
  end;

  TLanguages = class
  private
    FLanguages: TList<TLanguage>;
    FSyntaxes: TDictionary<string, TSyntax>;
    FLine: TTextLines;
    procedure ReadHeader(const Table: TObject; const Language: TLanguage);
  public
    constructor Create;
    destructor Destroy; override;
    // A definition of the user. It takes the place of one with the same name
    procedure Add(const Text, Source: string);
    // More extensions for a language that is there
    procedure AddExtensions(const Name: string; const Extensions: TArray<string>);
    function Find(const Name: string): TLanguage;
    // '' when it is not known
    function Detect(const Path, FirstLine: string): string;
    // nil when there is none
    function SyntaxOf(const Name: string): TSyntax;
    function Names: TArray<string>;
  end;

implementation

// Some calls give more than is needed here
{$WARN unused-variable OFF}

uses
  Puy.Resources,
  Puy.Toml,
  Puyvim.Core.Regex.Syntax,
  System.Character,
  System.Math;

const
  Folder = 'resources/syntax/';

function Strings(const Table: TTomlTable; const Key: string): TArray<string>;
begin
  Result := nil;
  var Value: TTomlValue := nil;
  if not Table.TryGetValue(Key, Value) then
    Exit;
  if Value.Kind = TTomlKind.tkArray then
    for var Each in Value.AsArray do
      Result := Result + [Each.AsString]
  else
    Result := [Value.AsString];
end;

function TextIn(const Table: TTomlTable; const Key: string): string;
begin
  Result := '';
  var Value: TTomlValue := nil;
  if Table.TryGetValue(Key, Value) then
    Result := Value.AsString;
end;

function Flag(const Table: TTomlTable; const Key: string): Boolean;
begin
  var Value: TTomlValue := nil;
  Result := Table.TryGetValue(Key, Value) and Value.AsBoolean;
end;

{ TSyntax }

constructor TSyntax.Create(const Text, Source: string; const Dialect: string);
begin
  inherited Create;
  FWords := TDictionary<string, TRole>.Create;
  FContexts := TDictionary<string, TSyntaxContext>.Create;
  try
    var Root := TToml.Parse(Text);
    IgnoresCase := Flag(Root, 'ignore_case');
    FWordExtra := TextIn(Root, 'word_characters');
    var Value: TTomlValue := nil;
    if Root.TryGetValue('words', Value) then
      ReadWordTable(Value, Source);
    if (Dialect <> '') and Root.TryGetValue('dialects', Value) and
        Value.AsTable.TryGetValue(Dialect, Value) then
      ReadWordTable(Value, Source);
    if Root.TryGetValue('rule', Value) then
      for var Each in Value.AsArray do
        ReadRule(Each, Source);
  except
    on E: ETomlError do
      raise ELanguageError.Create(Source + ': ' + E.Message);
  end;
end;

destructor TSyntax.Destroy;
begin
  FWords.Free;
  FContexts.Free;
  inherited;
end;

procedure TSyntax.ReadWordTable(const Table: TObject; const Source: string);
begin
  var Values := Table as TTomlTable;
  for var Pair in Values do
  begin
    var Role := TRole.Plain;
    if not TryRoleOfName(Pair.Key, Role) then
      raise ELanguageError.Create(Source + ': there is no role `' + Pair.Key + '`');
    for var Line in Strings(Values, Pair.Key) do
      ReadWords(Line, Role);
  end;
end;

procedure TSyntax.ReadWords(const Text: string; Role: TRole);
begin
  for var Word_ in Text.Replace(#10, ' ').Split([' ']) do
    if Word_ <> '' then
      if IgnoresCase then
        FWords.AddOrSetValue(Word_.ToLower, Role)
      else
        FWords.AddOrSetValue(Word_, Role);
end;

procedure TSyntax.ReadRule(const Table: TObject; const Source: string);
begin
  var Rule := TSyntaxRule.Create;
  var Values := Table as TTomlTable;
  var Compile: TFunc<string, TPattern> := function(Key: string): TPattern
  begin
    Result := nil;
    var Pattern := TextIn(Values, Key);
    if Pattern = '' then
      Exit;
    try
      Result := TPattern.Create('\v' + Pattern, IgnoresCase);
      Result.MaxSteps := 20000;
    except
      on E: EPatternError do
        raise ELanguageError.Create(Source + ': `' + Pattern + '`: ' + E.Message);
    end;
  end;
  if not TryRoleOfName(TextIn(Values, 'role'), Rule.Role) then
    raise ELanguageError.Create(Source + ': there is no role `' + TextIn(Values, 'role') + '`');
  Rule.Name := TextIn(Values, 'name');
  Rule.Contexts := Strings(Values, 'in');
  if Rule.Contexts = nil then
    Rule.Contexts := ['main'];
  Rule.Contains := Strings(Values, 'contains');
  if Rule.Name <> '' then
    Rule.Contains := Rule.Contains + [Rule.Name];
  Rule.Start := Compile('match');
  if Rule.Start = nil then
  begin
    Rule.IsRegion := True;
    Rule.Start := Compile('start');
    Rule.Stop := Compile('end');
    Rule.Skip := Compile('skip');
    Rule.IsOneLine := Flag(Values, 'one_line');
    Rule.IsNested := Flag(Values, 'nested');
    Rule.HasEndRole := TryRoleOfName(TextIn(Values, 'end_role'), Rule.EndRole);
    if (Rule.Start = nil) or (Rule.Stop = nil) then
      raise ELanguageError.Create(Source + ': a rule needs `match`, or `start` and `end`');
  end;
  FRules := FRules + [Rule];
end;

function TSyntax.ContextOf(const Rule: TSyntaxRule): TSyntaxContext;
begin
  var Names: TArray<string> := ['main'];
  if Rule <> nil then
    Names := Rule.Contains;
  var Key := string.Join(',', Names);
  if FContexts.TryGetValue(Key, Result) then
    Exit;
  Result := TSyntaxContext.Create;
  for var Name in Names do
    if Name = 'main' then
      Result.HasWords := True;
  for var Each in FRules do
  begin
    var Holds := False;
    for var Name in Names do
      for var Context in Each.Contexts do
        Holds := Holds or (Name = Context);
    if not Holds then
      Continue;
    for var I := 0 to 128 do
      if Each.Start.CanStartWith(Char(I)) then
        Result.ByFirst[I] := Result.ByFirst[I] + [Each];
  end;
  FContexts.Add(Key, Result);
end;

function TSyntax.TryWord(const Word_: string; out Role: TRole): Boolean;
begin
  if IgnoresCase then
    Result := FWords.TryGetValue(Word_.ToLower, Role)
  else
    Result := FWords.TryGetValue(Word_, Role);
end;

function TSyntax.IsWordPart(C: Char): Boolean;
begin
  Result := (C in ['a'..'z', 'A'..'Z', '0'..'9', '_']) or
      ((FWordExtra <> '') and FWordExtra.Contains(C)) or ((C >= #$C0) and C.IsLetter);
end;

{ TLanguages }

destructor TLanguage.Destroy;
begin
  Options.Free;
  inherited;
end;

constructor TLanguages.Create;
begin
  inherited Create;
  FLanguages := TList<TLanguage>.Create;
  FSyntaxes := TDictionary<string, TSyntax>.Create;
  FLine := TTextLines.Create(['']);
  // How to find the languages is in a file of its own, so that the start does not have to read all the rules
  var Root := TToml.Parse(TResources.ReadAllText(Folder + 'languages.toml'));
  for var Pair in Root do
  begin
    var Language := TLanguage.Create;
    Language.Name := Pair.Key;
    Language.Resource := Folder + Pair.Key + '.toml';
    ReadHeader(Pair.Value, Language);
    FLanguages.Add(Language);
  end;
end;

destructor TLanguages.Destroy;
begin
  FLanguages.Free;
  FSyntaxes.Free;
  FLine.Free;
  inherited;
end;

procedure TLanguages.ReadHeader(const Table: TObject; const Language: TLanguage);
begin
  var Values := Table as TTomlTable;
  Language.Extensions := Strings(Values, 'extensions');
  Language.FileNames := Strings(Values, 'file_names');
  var Pattern := TextIn(Values, 'first_line');
  if Pattern <> '' then
    Language.FirstLine := TPattern.Create('\v' + Pattern, False);
  Language.Options := TDictionary<string, string>.Create;
  var Options: TTomlValue := nil;
  if Values.TryGetValue('options', Options) then
    for var Pair in Options.AsTable do
      case Pair.Value.Kind of
        TTomlKind.tkBoolean: Language.Options.Add(Pair.Key, IntToStr(Ord(Pair.Value.AsBoolean)));
        TTomlKind.tkInteger: Language.Options.Add(Pair.Key, IntToStr(Pair.Value.AsInt64));
      else
        Language.Options.Add(Pair.Key, Pair.Value.AsString);
      end;
end;

procedure TLanguages.Add(const Text, Source: string);
begin
  var Language := TLanguage.Create;
  try
    var Root := TToml.Parse(Text);
    Language.Name := TextIn(Root, 'name');
    if Language.Name = '' then
      raise ELanguageError.Create(Source + ': `name` is missing');
    ReadHeader(Root, Language);
  except
    on E: ETomlError do
      raise ELanguageError.Create(Source + ': ' + E.Message);
    on E: EPatternError do
      raise ELanguageError.Create(Source + ': ' + E.Message);
  end;
  Language.Text := Text;
  // Mistakes in the rules are found now, not when a file is opened
  FSyntaxes.AddOrSetValue(Language.Name, TSyntax.Create(Text, Source));
  FLanguages.Insert(0, Language);
end;

procedure TLanguages.AddExtensions(const Name: string; const Extensions: TArray<string>);
begin
  // The last one wins, so that the settings can give an extension to another language
  for var Language in FLanguages do
  begin
    var Left: TArray<string> := nil;
    for var Each in Language.Extensions do
    begin
      var IsTaken := False;
      for var New in Extensions do
        IsTaken := IsTaken or (New.TrimLeft(['.']).ToLower = Each);
      if not IsTaken then
        Left := Left + [Each];
    end;
    Language.Extensions := Left;
  end;
  var Language := Find(Name);
  if Language = nil then
  begin
    Language := TLanguage.Create;
    Language.Name := Name;
    Language.Options := TDictionary<string, string>.Create;
    FLanguages.Add(Language);
  end;
  for var New in Extensions do
    Language.Extensions := Language.Extensions + [New.TrimLeft(['.']).ToLower];
end;

function TLanguages.Find(const Name: string): TLanguage;
begin
  for var Language in FLanguages do
    if Language.Name = Name then
      Exit(Language);
  Result := nil;
end;

function TLanguages.Detect(const Path, FirstLine: string): string;
begin
  var Name := ExtractFileName(Path.Replace('\', '/'));
  for var Language in FLanguages do
    for var Each in Language.FileNames do
      if (Each = Name) or
          (Each.EndsWith('*') and Name.StartsWith(Each.Substring(0, Length(Each) - 1))) then
        Exit(Language.Name);
  var Extension := ExtractFileExt(Name).TrimLeft(['.']).ToLower;
  if Extension <> '' then
    for var Language in FLanguages do
      for var Each in Language.Extensions do
        if Each = Extension then
          Exit(Language.Name);
  FLine.SetSingle(FirstLine.Substring(0, Min(200, Length(FirstLine))));
  for var Language in FLanguages do
    if Language.FirstLine <> nil then
    begin
      var Match := Default(TMatch);
      if Language.FirstLine.FindInLine(FLine, 1, 0, Match) then
        Exit(Language.Name);
    end;
  Result := '';
end;

function TLanguages.SyntaxOf(const Name: string): TSyntax;
begin
  if FSyntaxes.TryGetValue(Name, Result) then
    Exit;
  Result := nil;
  var Language := Find(Name);
  if (Language <> nil) and (Language.Resource <> '') and TResources.Exists(Language.Resource) then
    Result := TSyntax.Create(
      TResources.ReadAllText(Language.Resource),
      Name + '.toml',
      Language.Dialect
    );
  FSyntaxes.Add(Name, Result);
end;

function TLanguages.Names: TArray<string>;
begin
  Result := nil;
  for var Language in FLanguages do
    Result := Result + [Language.Name];
end;

end.
