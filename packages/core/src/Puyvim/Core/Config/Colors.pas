unit Puyvim.Core.Config.Colors;

// Color schemes. A display asks for the style of a role and lays the styles of the marks over it.

interface

uses
  Puyvim.Core.Syntax.Roles,
  System.SysUtils;

type
  EColorError = class(Exception);

  // What can lie over the role of a character
  TMark = (CursorLine, Selected, Found, FoundNow, PairBracket);

  TStyle = record
    // $RRGGBB; -1 when the style leaves it as it is
    Foreground: Integer;
    Background: Integer;
    Bold: Boolean;
    Italic: Boolean;
    Underline: Boolean;
    Reverse: Boolean;
    class function None: TStyle; static;
    // This one with Other over it
    function Under(const Other: TStyle): TStyle;
  end;

  TColorScheme = class(TRefObject)
  private
    FRoles: array[TRole] of TStyle;
    FMarks: array[TMark] of TStyle;
    procedure Read(const Text, Source: string);
  public
    Name: string;
    IsLight: Boolean;
    // Raises EColorError with the name of the file
    constructor Create(const Text, Source: string);
    class function Standard(Light: Boolean): TColorScheme; static;
    function StyleOf(Role: TRole): TStyle;
    function StyleOfMark(Mark: TMark): TStyle;
  end;

// The nearest one of the 256 colors of xterm, without the first 16, which users change
function ToPalette256(Color: Integer): Integer;
// The nearest one of the 16 colors
function ToPalette16(Color: Integer): Integer;
// As in WCAG, from 1 to 21
function Contrast(A, B: Integer): Double;

implementation

uses
  Puy.Resources,
  Puy.Toml,
  System.Math;

const
  MarkNames: array[TMark] of string = ('cursor_line', 'selected', 'found', 'found_now', 'bracket');
  Basic: array[0..15] of Integer = (
    $000000,
    $CD0000,
    $00CD00,
    $CDCD00,
    $0000EE,
    $CD00CD,
    $00CDCD,
    $E5E5E5,
    $7F7F7F,
    $FF0000,
    $00FF00,
    $FFFF00,
    $5C5CFF,
    $FF00FF,
    $00FFFF,
    $FFFFFF
  );

class function TStyle.None: TStyle;
begin
  Result := Default(TStyle);
  Result.Foreground := -1;
  Result.Background := -1;
end;

function TStyle.Under(const Other: TStyle): TStyle;
begin
  Result := Self;
  if Other.Foreground >= 0 then
    Result.Foreground := Other.Foreground;
  if Other.Background >= 0 then
    Result.Background := Other.Background;
  Result.Bold := Bold or Other.Bold;
  Result.Italic := Italic or Other.Italic;
  Result.Underline := Underline or Other.Underline;
  Result.Reverse := Reverse <> Other.Reverse;
end;

constructor TColorScheme.Create(const Text, Source: string);
begin
  inherited Create;
  for var Role := Low(TRole) to High(TRole) do
    FRoles[Role] := TStyle.None;
  for var Mark := Low(TMark) to High(TMark) do
    FMarks[Mark] := TStyle.None;
  try
    Read(Text, Source);
  except
    on E: ETomlError do
      raise EColorError.Create(Source + ': ' + E.Message);
  end;
end;

class function TColorScheme.Standard(Light: Boolean): TColorScheme;
begin
  var File_ := 'puyvim-dark.toml';
  if Light then
    File_ := 'puyvim-light.toml';
  Result := TColorScheme.Create(TResources.ReadAllText('resources/colors/' + File_), File_);
end;

procedure TColorScheme.Read(const Text, Source: string);
begin
  var Root := TToml.Parse(Text);
  var Palette: TTomlTable := nil;
  var Value: TTomlValue := nil;
  if Root.TryGetValue('palette', Value) then
    Palette := Value.AsTable;
  if Root.TryGetValue('name', Value) then
    Name := Value.AsString;
  IsLight := Root.TryGetValue('background', Value) and (Value.AsString = 'light');
  var ColorOf: TFunc<string, Integer> := function(Given: string): Integer
  begin
    var Hex := Given;
    var Entry: TTomlValue := nil;
    if (Palette <> nil) and Palette.TryGetValue(Given, Entry) then
      Hex := Entry.AsString;
    Result := 0;
    if (Length(Hex) <> 7) or (Hex[1] <> '#') or not TryStrToInt('$' + Hex.Substring(1), Result) then
      raise EColorError.Create(
        Source + ': `' + Given + '` is neither a color such as "#8FB4F0" nor a name of [palette]'
      );
  end;
  var StyleOfValue: TFunc<TTomlValue, TStyle> := function(Given: TTomlValue): TStyle
  begin
    Result := TStyle.None;
    if Given.Kind = TTomlKind.tkString then
    begin
      Result.Foreground := ColorOf(Given.AsString);
      Exit;
    end;
    for var Pair in Given.AsTable do
      case Pair.Key of
        'fg': Result.Foreground := ColorOf(Pair.Value.AsString);
        'bg': Result.Background := ColorOf(Pair.Value.AsString);
        'bold': Result.Bold := Pair.Value.AsBoolean;
        'italic': Result.Italic := Pair.Value.AsBoolean;
        'underline': Result.Underline := Pair.Value.AsBoolean;
        'reverse': Result.Reverse := Pair.Value.AsBoolean;
      else
        raise EColorError.Create(Source + ': a style has no `' + Pair.Key + '`');
      end;
  end;
  if Root.TryGetValue('roles', Value) then
    for var Pair in Value.AsTable do
    begin
      var Role := TRole.Plain;
      if not TryRoleOfName(Pair.Key, Role) then
        raise EColorError.Create(Source + ': there is no role `' + Pair.Key + '`');
      FRoles[Role] := StyleOfValue(Pair.Value);
    end;
  if Root.TryGetValue('marks', Value) then
    for var Pair in Value.AsTable do
    begin
      var Found := False;
      for var Mark := Low(TMark) to High(TMark) do
        if MarkNames[Mark] = Pair.Key then
        begin
          FMarks[Mark] := StyleOfValue(Pair.Value);
          Found := True;
        end;
      if not Found then
        raise EColorError.Create(Source + ': there is no mark `' + Pair.Key + '`');
    end;
end;

function TColorScheme.StyleOf(Role: TRole): TStyle;
begin
  Result := FRoles[TRole.Plain];
  if Role <> TRole.Plain then
    Result := Result.Under(FRoles[Role]);
end;

function TColorScheme.StyleOfMark(Mark: TMark): TStyle;
begin
  Result := FMarks[Mark];
end;

function Distance(A, B: Integer): Integer;
begin
  var Red := (A shr 16) - (B shr 16);
  var Green := ((A shr 8) and $FF) - ((B shr 8) and $FF);
  var Blue := (A and $FF) - (B and $FF);
  // The eye sees green best
  Result := 2 * Red * Red + 4 * Green * Green + 3 * Blue * Blue;
end;

function ToPalette256(Color: Integer): Integer;
const
  Steps: array[0..5] of Integer = (0, 95, 135, 175, 215, 255);
begin
  Result := 16;
  var Best := MaxInt;
  for var Index := 16 to 255 do
  begin
    var Value := 0;
    if Index < 232 then
      Value := Steps[(Index - 16) div 36] shl 16 + Steps[(Index - 16) div 6 mod 6] shl 8 +
          Steps[(Index - 16) mod 6]
    else
      Value := (8 + 10 * (Index - 232)) * $010101;
    if Distance(Color, Value) < Best then
    begin
      Best := Distance(Color, Value);
      Result := Index;
    end;
  end;
end;

function ToPalette16(Color: Integer): Integer;
begin
  Result := 0;
  var Best := MaxInt;
  for var I := 0 to 15 do
    if Distance(Color, Basic[I]) < Best then
    begin
      Best := Distance(Color, Basic[I]);
      Result := I;
    end;
end;

function Luminance(Color: Integer): Double;
begin
  var Parts: array[0..2] of Double := [
    (Color shr 16) / 255,
    ((Color shr 8) and $FF) / 255,
    (Color and $FF) / 255
  ];
  for var I := 0 to 2 do
    if Parts[I] <= 0.03928 then
      Parts[I] := Parts[I] / 12.92
    else
      Parts[I] := Power((Parts[I] + 0.055) / 1.055, 2.4);
  Result := 0.2126 * Parts[0] + 0.7152 * Parts[1] + 0.0722 * Parts[2];
end;

function Contrast(A, B: Integer): Double;
begin
  var Light := Luminance(A);
  var Dark := Luminance(B);
  if Light < Dark then
  begin
    var Other := Light;
    Light := Dark;
    Dark := Other;
  end;
  Result := (Light + 0.05) / (Dark + 0.05);
end;

end.
