unit Puyvim.Core.Config.Settings;

// config.toml. Every item stands for itself: what is wrong in one of them is told with its line, and the others hold.

interface

uses
  Puyvim.Core.Config.Options,
  System.Generics.Collections;

type
  TMapped = record
    // `normal`, `visual`, `operator`, `insert` or `command`
    Mode: string;
    Keys: string;
    Actions: string;
  end;

  TLanguageSettings = class(TRefObject)
    Options: TOptionValues;
    Extensions: TArray<string>;
    Dialect: string;
    HighlightsOperators: Boolean;
    HighlightsTabs: Boolean;
  end;

  TFinalNewline = (Always, Preserve, Never);

  TSettings = class
  private
    FText: string;
    FSource: string;
    procedure Complain(const Section, Key, Reason: string);
    function LineOf(const Section, Key: string): Integer;
    procedure ReadRoot(const Root: TObject);
    procedure ReadOptions(
      const Table: TObject;
      const Section: string;
      var Values: TOptionValues;
      const Language: TLanguageSettings
    );
    procedure ReadKeymap(const Table: TObject);
    procedure ReadBufferList(const Table: TObject);
    procedure ReadYankHistory(const Table: TObject);
  public
    // One for each mistake, with the file and the line
    Problems: TList<string>;
    Values: TOptionValues;
    Languages: TDictionary<string, TLanguageSettings>;
    Mapped: TList<TMapped>;
    // `auto` or the name of a scheme
    ColorScheme: string;
    FinalNewline: TFinalNewline;
    HasBufferList: Boolean;
    BufferListKey: string;
    HasYankHistory: Boolean;
    YankHistoryFile: string;
    YankHistoryCount: Integer;
    OlderKey: string;
    NewerKey: string;
    constructor Create;
    destructor Destroy; override;
    procedure Read(const Text, Source: string);
  end;

// The name of an option in the settings, such as `tab_width`
function TryOptionOfSetting(const Name: string; out Option: TOption): Boolean;

implementation

// Some calls give more than is needed here
{$WARN unused-variable OFF}

uses
  Puy.Toml,
  Puyvim.Core.Chars.Encodings,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Text.Files,
  System.SysUtils;

type
  TNamePair = array[0..1] of string;

const
  // The section, the name there and the option
  Table: array[0..58] of string = (
    'editor.tab_width=tabstop',
    'editor.indent_width=shiftwidth',
    'editor.soft_tab_width=softtabstop',
    'editor.expand_tab=expandtab',
    'editor.auto_indent=autoindent',
    'editor.smart_indent=smartindent',
    'editor.backspace=backspace',
    'editor.text_width=textwidth',
    'editor.shift_round=shiftround',
    'editor.smart_tab=smarttab',
    'editor.join_spaces=joinspaces',
    'editor.start_of_line=startofline',
    'editor.tilde_operator=tildeop',
    'editor.number_formats=nrformats',
    'editor.format_options=formatoptions',
    'editor.which_wrap=whichwrap',
    'editor.match_pairs=matchpairs',
    'editor.history=history',
    'editor.confirm=confirm',
    'editor.clipboard=clipboard',
    'display.syntax=syntax',
    'display.background=background',
    'display.cursor_line=cursorline',
    'display.ambiguous_width=ambiwidth',
    'display.line_numbers=number',
    'display.relative_line_numbers=relativenumber',
    'display.number_width=numberwidth',
    'display.wrap=wrap',
    'display.show_invisibles=list',
    'display.scroll_margin=scrolloff',
    'display.side_scroll_margin=sidescrolloff',
    'display.side_scroll=sidescroll',
    'display.ruler=ruler',
    'display.show_command=showcmd',
    'display.show_mode=showmode',
    'display.status_line=laststatus',
    'display.tab_line=showtabline',
    'display.command_height=cmdheight',
    'display.max_syntax_column=synmaxcol',
    'display.report=report',
    'display.split_below=splitbelow',
    'display.split_right=splitright',
    'search.ignore_case=ignorecase',
    'search.smart_case=smartcase',
    'search.incremental=incsearch',
    'search.highlight=hlsearch',
    'search.wrap=wrapscan',
    'search.replace_all=gdefault',
    'file.encoding=fileencoding',
    'file.detect_encodings=fileencodings',
    'file.line_endings=fileformats',
    'file.backup=backup',
    'file.persistent_undo=undofile',
    'file.swap=swapfile',
    'file.swap_dir=directory',
    'file.auto_reload=autoread',
    'file.hidden=hidden',
    'input.mouse=mouse',
    'input.key_timeout=timeoutlen'
  );

function FindSetting(const Section, Name: string; out Option: TOption): Boolean;
begin
  Option := TOption.Autoindent;
  for var Entry in Table do
  begin
    var Equal := Entry.IndexOf('=');
    var Dot := Entry.IndexOf('.');
    if ((Section = '') or (Entry.Substring(0, Dot) = Section)) and
        (Entry.Substring(Dot + 1, Equal - Dot - 1) = Name) then
      Exit(TryFindOption(Entry.Substring(Equal + 1), Option));
  end;
  Result := False;
end;

function TryOptionOfSetting(const Name: string; out Option: TOption): Boolean;
begin
  Result := FindSetting('', Name, Option);
end;

constructor TSettings.Create;
begin
  inherited Create;
  Problems := TList<string>.Create;
  Languages := TDictionary<string, TLanguageSettings>.Create;
  Mapped := TList<TMapped>.Create;
  ColorScheme := 'auto';
  HasBufferList := True;
  BufferListKey := '<F4>';
  HasYankHistory := True;
  YankHistoryCount := 100;
  OlderKey := '<C-p>';
  NewerKey := '<C-n>';
end;

destructor TSettings.Destroy;
begin
  Problems.Free;
  Languages.Free;
  Mapped.Free;
  inherited;
end;

// The values that Puy.Toml gives do not know their lines
function TSettings.LineOf(const Section, Key: string): Integer;
begin
  Result := 0;
  var Current := '';
  var Lines := FText.Split([#10]);
  for var I := 0 to High(Lines) do
  begin
    var Line := Lines[I].Trim;
    if Line.StartsWith('[') then
    begin
      var Close := Line.IndexOf(']');
      if Close > 0 then
        Current := Line.Substring(1, Close - 1).Trim;
      if (Current = Section) and (Key = '') then
        Exit(I + 1);
      Continue;
    end;
    var Equal := Line.IndexOf('=');
    if Equal < 0 then
      Continue;
    // A key in quotes can have the sign itself
    if Line.StartsWith('"') then
      Equal := Line.IndexOf('=', Line.IndexOf('"', 1) + 1);
    var Name := Line.Substring(0, Equal).Trim.Trim(['"', '''']);
    if (Current = Section) and (Name = Key) then
      Exit(I + 1);
    if (Current = '') and (Name = Section + '.' + Key) then
      Exit(I + 1);
  end;
end;

procedure TSettings.Complain(const Section, Key, Reason: string);
begin
  var Line := LineOf(Section, Key);
  var Name := Section;
  if (Key <> '') and (Section <> '') then
    Name := Section + '.' + Key
  else if Section = '' then
    Name := Key;
  if Line > 0 then
    Problems.Add(Format('%s:%d: %s: %s', [FSource, Line, Name, Reason]))
  else
    Problems.Add(Format('%s: %s: %s', [FSource, Name, Reason]));
end;

procedure TSettings.Read(const Text, Source: string);
begin
  FText := Text.Replace(#13#10, #10);
  FSource := Source;
  var Rest := FText;
  // A line that is not TOML is left out, and the rest is tried again
  for var Attempt := 1 to 50 do
    try
      ReadRoot(TToml.Parse(Rest));
      Exit;
    except
      on E: ETomlParseError do
      begin
        Problems.Add(Format('%s:%d: %s', [Source, E.Line, E.Message]));
        var Lines := Rest.Split([#10]);
        if (E.Line < 1) or (E.Line > Length(Lines)) or (Lines[E.Line - 1] = '') then
          Exit;
        Lines[E.Line - 1] := '';
        Rest := string.Join(#10, Lines);
      end;
    end;
end;

procedure TSettings.ReadRoot(const Root: TObject);
begin
  for var Pair in Root as TTomlTable do
  begin
    if Pair.Value.Kind <> TTomlKind.tkTable then
    begin
      Complain('', Pair.Key, 'items need a section, such as [editor]');
      Continue;
    end;
    var Values_ := Pair.Value.AsTable;
    case Pair.Key of
      'editor', 'display', 'search', 'file', 'input':
        ReadOptions(Values_, Pair.Key, Values, nil);
      'shell':
        for var Item in Values_ do
          if (Item.Key = 'command') and (Item.Value.Kind = TTomlKind.tkString) then
            Values.Assign(TOption.Shell, Item.Value.AsString)
          else
            Complain('shell', Item.Key, 'there is only `command`, a text');
      'keymap':
        ReadKeymap(Values_);
      'buffer_list':
        ReadBufferList(Values_);
      'yank_history':
        ReadYankHistory(Values_);
      'filetype':
        for var Item in Values_ do
        begin
          if Item.Value.Kind <> TTomlKind.tkTable then
          begin
            Complain('filetype', Item.Key, 'a language needs a section, such as [filetype.python]');
            Continue;
          end;
          var Language := TLanguageSettings.Create;
          ReadOptions(Item.Value, 'filetype.' + Item.Key, Language.Options, Language);
          Languages.AddOrSetValue(Item.Key, Language);
        end;
    else
      Complain(Pair.Key, '', 'unknown section');
    end;
  end;
end;

// The text of a value as `:set` would take it; '' with a reason when it does not fit
function TextOf(Option: TOption; const Value: TTomlValue; out Reason: string): string;
begin
  Reason := '';
  Result := '';
  var Info := OptionInfo(Option);
  case Info.Kind of
    TOptionKind.Flag:
      if Value.Kind = TTomlKind.tkBoolean then
        Result := IntToStr(Ord(Value.AsBoolean))
      else
        Reason := 'has to be true or false';
    TOptionKind.Number:
      if Value.Kind = TTomlKind.tkInteger then
        Result := IntToStr(Value.AsInt64)
      else
        Reason := 'has to be a number';
  else
    if Value.Kind = TTomlKind.tkString then
      Result := Value.AsString
    else if (Value.Kind = TTomlKind.tkBoolean) and (Option = TOption.Syntax) then
    begin
      Result := 'off';
      if Value.AsBoolean then
        Result := 'on';
    end
    else if (Value.Kind = TTomlKind.tkBoolean) and (Option = TOption.Mouse) then
    begin
      if Value.AsBoolean then
        Result := 'a';
    end
    else if Value.Kind = TTomlKind.tkArray then
    begin
      for var Each in Value.AsArray do
        if Each.Kind <> TTomlKind.tkString then
          Reason := 'has to be a list of texts'
        else if Result = '' then
          Result := Each.AsString
        else
          Result := Result + ',' + Each.AsString;
    end
    else
      Reason := 'has to be a text';
  end;
  if Reason = '' then
  begin
    Reason := CheckOptionValue(Option, Result);
    if Reason.Contains(': ') then
      Reason := Reason.Substring(Reason.IndexOf(': ') + 2);
  end;
  if (Reason = '') and (Option in [TOption.Fileencoding, TOption.Fileencodings]) then
    for var Name in Result.Split([',']) do
    begin
      var Encoding := TTextEncoding.Utf8;
      if (Name <> '') and not TryEncodingOfName(Name, Encoding) then
        Reason := 'there is no encoding `' + Name + '`';
    end;
  if (Reason = '') and (Option = TOption.Fileformats) then
    for var Name in Result.Split([',']) do
    begin
      var Ending := TLineEnding.Unix;
      if not TryLineEndingOfName(Name, Ending) then
        Reason := 'has to be a list of "unix", "dos" and "mac"';
    end;
end;

procedure TSettings.ReadOptions(
  const Table: TObject;
  const Section: string;
  var Values: TOptionValues;
  const Language: TLanguageSettings
);
begin
  for var Item in Table as TTomlTable do
  begin
    var Name := Item.Key;
    var Value := Item.Value;
    if Language <> nil then
    begin
      var IsKnown := True;
      case Name of
        'extensions':
          if Value.Kind = TTomlKind.tkArray then
            for var Each in Value.AsArray do
              Language.Extensions := Language.Extensions + [Each.ToString.Trim(['"'])]
          else
            Complain(Section, Name, 'has to be a list such as ["pp"]');
        'dialect':
          if (Value.Kind = TTomlKind.tkString) and
              ((Value.AsString = 'puy') or (Value.AsString = 'delphi') or
              (Value.AsString = 'fpc')) then
            Language.Dialect := Value.AsString
          else
            Complain(Section, Name, 'has to be "puy", "delphi" or "fpc"');
        'highlight_operators', 'highlight_tabs':
          if Value.Kind <> TTomlKind.tkBoolean then
            Complain(Section, Name, 'has to be true or false')
          else if Name = 'highlight_tabs' then
            Language.HighlightsTabs := Value.AsBoolean
          else
            Language.HighlightsOperators := Value.AsBoolean;
      else
        IsKnown := False;
      end;
      if IsKnown then
        Continue;
    end
    else if (Section = 'display') and (Name = 'colorscheme') then
    begin
      if Value.Kind = TTomlKind.tkString then
        ColorScheme := Value.AsString
      else
        Complain(Section, Name, 'has to be a text');
      Continue;
    end
    else if (Section = 'file') and (Name = 'final_newline') then
    begin
      var Text := Value.ToString.Trim(['"']);
      if Text = 'always' then
        FinalNewline := TFinalNewline.Always
      else if Text = 'preserve' then
        FinalNewline := TFinalNewline.Preserve
      else if Text = 'never' then
        FinalNewline := TFinalNewline.Never
      else
        Complain(Section, Name, 'has to be "always", "preserve" or "never"');
      Continue;
    end;
    var Option := TOption.Autoindent;
    var Where := Section;
    if Language <> nil then
      Where := '';
    if not FindSetting(Where, Name, Option) or
        ((Language <> nil) and (OptionInfo(Option).Scope <> TOptionScope.OfBuffer)) then
    begin
      Complain(Section, Name, 'unknown item');
      Continue;
    end;
    var Reason := '';
    var Text := TextOf(Option, Value, Reason);
    if Reason <> '' then
      Complain(Section, Name, Reason)
    else if (Option = TOption.Undofile) and (Text = '1') then
      Complain(Section, Name, 'undo across sessions is not available yet')
    else
      Values.Assign(Option, Text);
  end;
end;

procedure TSettings.ReadKeymap(const Table: TObject);
begin
  for var Mode in Table as TTomlTable do
  begin
    var Section := 'keymap.' + Mode.Key;
    if not ((Mode.Key = 'normal') or (Mode.Key = 'visual') or (Mode.Key = 'operator') or
        (Mode.Key = 'insert') or (Mode.Key = 'command')) then
    begin
      Complain(Section, '', 'there are only normal, visual, operator, insert and command');
      Continue;
    end;
    if Mode.Value.Kind <> TTomlKind.tkTable then
    begin
      Complain('keymap', Mode.Key, 'needs a section, such as [keymap.normal]');
      Continue;
    end;
    for var Item in Mode.Value.AsTable do
    begin
      var One := Default(TMapped);
      One.Mode := Mode.Key;
      var Unknown := '';
      if Item.Value.Kind <> TTomlKind.tkString then
        Complain(Section, Item.Key, 'has to be a text')
      else if Item.Key = '' then
        Complain(Section, Item.Key, 'the keys are missing')
      else if not TryParseKeys(Item.Key, One.Keys, Unknown) or
          not TryParseKeys(Item.Value.AsString, One.Actions, Unknown) then
        Complain(Section, Item.Key, 'there is no key ' + Unknown)
      else
        Mapped.Add(One);
    end;
  end;
end;

procedure TSettings.ReadBufferList(const Table: TObject);
begin
  for var Item in Table as TTomlTable do
    case Item.Key of
      'enabled':
        if Item.Value.Kind = TTomlKind.tkBoolean then
          HasBufferList := Item.Value.AsBoolean
        else
          Complain('buffer_list', Item.Key, 'has to be true or false');
      'key':
        if Item.Value.Kind = TTomlKind.tkString then
          BufferListKey := Item.Value.AsString
        else
          Complain('buffer_list', Item.Key, 'has to be a text');
    else
      Complain('buffer_list', Item.Key, 'unknown item');
    end;
end;

procedure TSettings.ReadYankHistory(const Table: TObject);
begin
  for var Item in Table as TTomlTable do
  begin
    var Wanted := TTomlKind.tkString;
    if Item.Key = 'enabled' then
      Wanted := TTomlKind.tkBoolean
    else if Item.Key = 'max_entries' then
      Wanted := TTomlKind.tkInteger;
    if Item.Value.Kind <> Wanted then
    begin
      Complain('yank_history', Item.Key, 'has the wrong kind of value');
      Continue;
    end;
    case Item.Key of
      'enabled': HasYankHistory := Item.Value.AsBoolean;
      'file': YankHistoryFile := Item.Value.AsString;
      'max_entries':
        if (Item.Value.AsInt64 < 1) or (Item.Value.AsInt64 > 10000) then
          Complain('yank_history', Item.Key, 'has to be from 1 to 10000')
        else
          YankHistoryCount := Integer(Item.Value.AsInt64);
      'older_key': OlderKey := Item.Value.AsString;
      'newer_key': NewerKey := Item.Value.AsString;
    else
      Complain('yank_history', Item.Key, 'unknown item');
    end;
  end;
end;

end.
