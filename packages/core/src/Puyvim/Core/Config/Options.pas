unit Puyvim.Core.Config.Options;

// The options under the names of Vim. Their values come in layers: what `:set` says is stronger than the settings for the language,
// these are stronger than the settings for all files, and so on.

interface

type
  TOption = (
    Autoindent,
    Autoread,
    Backup,
    Bomb,
    Confirm,
    Cursorline,
    Endofline,
    Expandtab,
    Fixendofline,
    Gdefault,
    Hidden,
    Hlsearch,
    Ignorecase,
    Incsearch,
    Joinspaces,
    List,
    Number,
    Readonly,
    Relativenumber,
    Ruler,
    Shiftround,
    Showcmd,
    Showmode,
    Smartcase,
    Smartindent,
    Smarttab,
    Splitbelow,
    Splitright,
    Startofline,
    Swapfile,
    Tildeop,
    Timeout,
    Undofile,
    Wrap,
    Wrapscan,
    Cmdheight,
    History,
    Laststatus,
    Numberwidth,
    Report,
    Scroll,
    Scrolloff,
    Shiftwidth,
    Showtabline,
    Sidescroll,
    Sidescrolloff,
    Softtabstop,
    Synmaxcol,
    Tabstop,
    Textwidth,
    Timeoutlen,
    Ttimeoutlen,
    Updatetime,
    Ambiwidth,
    Background,
    Backspace,
    Clipboard,
    Comments,
    Directory,
    Fileencoding,
    Fileencodings,
    Fileformat,
    Fileformats,
    Filetype,
    Formatoptions,
    Listchars,
    Matchpairs,
    Mouse,
    Nrformats,
    Shell,
    Syntax,
    Virtualedit,
    Whichwrap
  );

  TOptionKind = (Flag, Number, Text);
  // Whose value it is
  TOptionScope = (Everywhere, OfBuffer, OfWindow);

  TOptionInfo = record
    Name: string;
    Short: string;
    Kind: TOptionKind;
    Scope: TOptionScope;
    Default: string;
  end;

  // From the weakest to the strongest
  TOptionLayer = (Standard, StandardLanguage, Settings, SettingsLanguage, SetEverywhere, SetHere);

  // The values of one layer. All of them are kept as text; numbers and flags are read when the layers are put together
  TOptionValues = record
  private
    FHas: array[TOption] of Boolean;
    FValues: array[TOption] of string;
  public
    procedure Assign(Option: TOption; const Value: string);
    procedure Remove(Option: TOption);
    function TryGet(Option: TOption; out Value: string): Boolean;
  end;

  // The layers of a buffer or of a window, and what they give together
  TOptions = class(TRefObject)
  private
    FLayers: array[TOptionLayer] of TOptionValues;
    FTexts: array[TOption] of string;
    FNumbers: array[TOption] of Integer;
    procedure Combine(Option: TOption);
  public
    constructor Create;
    procedure Assign(Layer: TOptionLayer; Option: TOption; const Value: string);
    procedure AssignAll(Layer: TOptionLayer; const Values: TOptionValues);
    function Layer(Which: TOptionLayer): TOptionValues;
    // Takes over all layers but SetHere of the options that are not local to a buffer
    procedure CopyFrom(const Other: TOptions);
    function Flag(Option: TOption): Boolean;
    function Number(Option: TOption): Integer;
    function Text(Option: TOption): string;
    function HasItem(Option: TOption; const Item: string): Boolean;
    // Never 0
    function TabWidth: Integer;
    // 'shiftwidth', or 'tabstop' when that is 0
    function IndentWidth: Integer;
    // 'softtabstop', or 'shiftwidth' when it is negative
    function SoftTabWidth: Integer;
  end;

function OptionInfo(Option: TOption): TOptionInfo;
// By the full or the short name
function TryFindOption(const Name: string; out Option: TOption): Boolean;
// '' when the value is right, else what is wrong with it
function CheckOptionValue(Option: TOption; const Value: string): string;

implementation

uses
  System.Generics.Collections,
  System.SysUtils;

const
  Names: array[TOption] of string = (
    'autoindent',
    'autoread',
    'backup',
    'bomb',
    'confirm',
    'cursorline',
    'endofline',
    'expandtab',
    'fixendofline',
    'gdefault',
    'hidden',
    'hlsearch',
    'ignorecase',
    'incsearch',
    'joinspaces',
    'list',
    'number',
    'readonly',
    'relativenumber',
    'ruler',
    'shiftround',
    'showcmd',
    'showmode',
    'smartcase',
    'smartindent',
    'smarttab',
    'splitbelow',
    'splitright',
    'startofline',
    'swapfile',
    'tildeop',
    'timeout',
    'undofile',
    'wrap',
    'wrapscan',
    'cmdheight',
    'history',
    'laststatus',
    'numberwidth',
    'report',
    'scroll',
    'scrolloff',
    'shiftwidth',
    'showtabline',
    'sidescroll',
    'sidescrolloff',
    'softtabstop',
    'synmaxcol',
    'tabstop',
    'textwidth',
    'timeoutlen',
    'ttimeoutlen',
    'updatetime',
    'ambiwidth',
    'background',
    'backspace',
    'clipboard',
    'comments',
    'directory',
    'fileencoding',
    'fileencodings',
    'fileformat',
    'fileformats',
    'filetype',
    'formatoptions',
    'listchars',
    'matchpairs',
    'mouse',
    'nrformats',
    'shell',
    'syntax',
    'virtualedit',
    'whichwrap'
  );
  ShortNames: array[TOption] of string = (
    'ai',
    'ar',
    'bk',
    '',
    'cf',
    'cul',
    'eol',
    'et',
    'fixeol',
    'gd',
    'hid',
    'hls',
    'ic',
    'is',
    'js',
    '',
    'nu',
    'ro',
    'rnu',
    'ru',
    'sr',
    'sc',
    'smd',
    'scs',
    'si',
    'sta',
    'sb',
    'spr',
    'sol',
    'swf',
    'top',
    'to',
    'udf',
    '',
    'ws',
    'ch',
    'hi',
    'ls',
    'nuw',
    '',
    'scr',
    'so',
    'sw',
    'stal',
    'ss',
    'siso',
    'sts',
    'smc',
    'ts',
    'tw',
    'tm',
    'ttm',
    'ut',
    'ambw',
    'bg',
    'bs',
    'cb',
    'com',
    'dir',
    'fenc',
    'fencs',
    'ff',
    'ffs',
    'ft',
    'fo',
    'lcs',
    'mps',
    '',
    'nf',
    'sh',
    'syn',
    've',
    'ww'
  );
  Defaults: array[TOption] of string = (
    '0',
    '1',
    '0',
    '0',
    '0',
    '0',
    '1',
    '0',
    '1',
    '0',
    '0',
    '0',
    '0',
    '1',
    '1',
    '0',
    '0',
    '0',
    '0',
    '1',
    '0',
    '1',
    '1',
    '0',
    '0',
    '0',
    '0',
    '0',
    '1',
    '1',
    '0',
    '1',
    '0',
    '1',
    '1',
    '1',
    '200',
    '1',
    '4',
    '2',
    '0',
    '5',
    '8',
    '1',
    '0',
    '0',
    '0',
    '3000',
    '8',
    '0',
    '1000',
    '100',
    '4000',
    'single',
    'dark',
    'indent,eol,start',
    '',
    's1:/*,mb:*,ex:*/,://,b:#,:%,:XCOMM,n:>,fb:-',
    '',
    '',
    'ucs-bom,utf-8,latin1',
    'unix',
    'unix,dos',
    '',
    'tcq',
    'eol:$',
    '(:),{:},[:]',
    '',
    'bin,hex',
    '',
    'on',
    '',
    'b,s'
  );
  // f, n and t for the kind; e, b and w for the scope
  Kinds: array[TOption] of string = (
    'fb',
    'fb',
    'fe',
    'fb',
    'fe',
    'fw',
    'fb',
    'fb',
    'fb',
    'fe',
    'fe',
    'fe',
    'fe',
    'fe',
    'fe',
    'fw',
    'fw',
    'fb',
    'fw',
    'fe',
    'fe',
    'fe',
    'fe',
    'fe',
    'fb',
    'fe',
    'fe',
    'fe',
    'fe',
    'fb',
    'fe',
    'fe',
    'fb',
    'fw',
    'fe',
    'ne',
    'ne',
    'ne',
    'nw',
    'ne',
    'nw',
    'nw',
    'nb',
    'ne',
    'ne',
    'nw',
    'nb',
    'nb',
    'nb',
    'nb',
    'ne',
    'ne',
    'ne',
    'te',
    'te',
    'te',
    'te',
    'tb',
    'te',
    'tb',
    'te',
    'tb',
    'te',
    'tb',
    'tb',
    'te',
    'tb',
    'te',
    'tb',
    'te',
    'tb',
    'te',
    'te'
  );

var
  ByName: TDictionary<string, TOption>;

function OptionInfo(Option: TOption): TOptionInfo;
begin
  Result := Default(TOptionInfo);
  Result.Name := Names[Option];
  Result.Short := ShortNames[Option];
  Result.Default := Defaults[Option];
  case Kinds[Option][1] of
    'n': Result.Kind := TOptionKind.Number;
    't': Result.Kind := TOptionKind.Text;
  end;
  case Kinds[Option][2] of
    'b': Result.Scope := TOptionScope.OfBuffer;
    'w': Result.Scope := TOptionScope.OfWindow;
  end;
end;

function TryFindOption(const Name: string; out Option: TOption): Boolean;
begin
  if ByName = nil then
  begin
    ByName := TDictionary<string, TOption>.Create;
    for var Each := Low(TOption) to High(TOption) do
    begin
      ByName.Add(Names[Each], Each);
      if ShortNames[Each] <> '' then
        ByName.Add(ShortNames[Each], Each);
    end;
  end;
  Option := Low(TOption);
  Result := ByName.TryGetValue(Name, Option);
end;

function CheckOptionValue(Option: TOption; const Value: string): string;
begin
  Result := '';
  var Allowed := '';
  case Option of
    TOption.Ambiwidth: Allowed := 'single double';
    TOption.Background: Allowed := 'dark light';
    TOption.Fileformat: Allowed := 'unix dos mac';
  end;
  if (Allowed <> '') and not (' ' + Allowed + ' ').Contains(' ' + Value + ' ') then
    Exit('E474: Invalid argument');
  // The others of Vim are about the selection of a GUI
  if (Option = TOption.Clipboard) and (Value <> '') then
    for var Item in Value.Split([',']) do
      if (Item <> '') and (Item <> 'unnamed') and (Item <> 'unnamedplus') then
        Exit('E474: Invalid argument');
  var Number := 0;
  if (OptionInfo(Option).Kind = TOptionKind.Number) then
  begin
    if not TryStrToInt(Value, Number) then
      Exit('E521: Number required');
    if (Number < 0) and (Option <> TOption.Softtabstop) then
      Exit('E487: Argument must be positive');
    if (Number = 0) and (Option in [TOption.Tabstop, TOption.Cmdheight, TOption.Numberwidth]) then
      Exit('E487: Argument must be positive');
  end;
end;

procedure TOptionValues.Assign(Option: TOption; const Value: string);
begin
  FHas[Option] := True;
  FValues[Option] := Value;
end;

procedure TOptionValues.Remove(Option: TOption);
begin
  FHas[Option] := False;
end;

function TOptionValues.TryGet(Option: TOption; out Value: string): Boolean;
begin
  Value := FValues[Option];
  Result := FHas[Option];
end;

constructor TOptions.Create;
begin
  inherited Create;
  for var Option := Low(TOption) to High(TOption) do
    Assign(TOptionLayer.Standard, Option, Defaults[Option]);
end;

procedure TOptions.Combine(Option: TOption);
begin
  var Value := '';
  for var Layer := High(TOptionLayer) downto Low(TOptionLayer) do
    if FLayers[Layer].TryGet(Option, Value) then
      Break;
  FTexts[Option] := Value;
  FNumbers[Option] := StrToIntDef(Value, 0);
end;

procedure TOptions.Assign(Layer: TOptionLayer; Option: TOption; const Value: string);
begin
  FLayers[Layer].Assign(Option, Value);
  Combine(Option);
end;

procedure TOptions.AssignAll(Layer: TOptionLayer; const Values: TOptionValues);
begin
  FLayers[Layer] := Values;
  for var Option := Low(TOption) to High(TOption) do
    Combine(Option);
end;

function TOptions.Layer(Which: TOptionLayer): TOptionValues;
begin
  Result := FLayers[Which];
end;

procedure TOptions.CopyFrom(const Other: TOptions);
begin
  for var Layer := Low(TOptionLayer) to TOptionLayer.SetEverywhere do
    FLayers[Layer] := Other.FLayers[Layer];
  for var Option := Low(TOption) to High(TOption) do
    Combine(Option);
end;

function TOptions.Flag(Option: TOption): Boolean;
begin
  Result := FNumbers[Option] <> 0;
end;

function TOptions.Number(Option: TOption): Integer;
begin
  Result := FNumbers[Option];
end;

function TOptions.Text(Option: TOption): string;
begin
  Result := FTexts[Option];
end;

function TOptions.HasItem(Option: TOption; const Item: string): Boolean;
begin
  Result := (',' + FTexts[Option] + ',').Contains(',' + Item + ',');
end;

function TOptions.TabWidth: Integer;
begin
  Result := FNumbers[TOption.Tabstop];
  if Result < 1 then
    Result := 8;
end;

function TOptions.IndentWidth: Integer;
begin
  Result := FNumbers[TOption.Shiftwidth];
  if Result = 0 then
    Result := TabWidth;
end;

function TOptions.SoftTabWidth: Integer;
begin
  Result := FNumbers[TOption.Softtabstop];
  if Result < 0 then
    Result := IndentWidth;
end;

initialization

finalization
  ByName.Free;
end.
