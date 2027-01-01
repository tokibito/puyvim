unit Puyvim.Core.Text.Registers;

interface

uses
  System.Generics.Collections;

type
  TRegisterKind = (Chars, Lines, Block);

  TRegisterText = record
    Kind: TRegisterKind;
    Lines: TArray<string>;
    // The width of a block in cells
    Width: Integer;
    class function OfChars(const Text: string): TRegisterText; static;
    class function OfLines(const ALines: TArray<string>): TRegisterText; static;
    function IsEmpty: Boolean;
    // With a line end after each line when they are whole lines
    function AsText: string;
    // The other way round
    class function OfText(const Text: string): TRegisterText; static;
  end;

  // The clipboard of the system. Kind of what was put there by this program is kept
  IClipboard = interface
    function TryRead(Primary: Boolean; out Text: TRegisterText): Boolean;
    procedure Write(Primary: Boolean; const Text: TRegisterText);
  end;

  // What was yanked, deleted or changed
  TRegisterFilled = reference to procedure(const Text: TRegisterText);

  TRegisters = class(TRefObject)
  private
    FNamed: array['a'..'z'] of TRegisterText;
    FNumbered: array[0..9] of TRegisterText;
    FSmallDelete: TRegisterText;
    // The register that the unnamed one stands for
    FLast: Char;
    // What the clipboard is still to get; `"*` under True
    FPending: array[Boolean] of TRegisterText;
    FHasPending: array[Boolean] of Boolean;
    FLastPending: Boolean;
    FUsesPlus: Boolean;
    FUsesStar: Boolean;
    procedure ShareUnnamed(const Text: TRegisterText; IsYank: Boolean);
    procedure Store(Name: Char; const Text: TRegisterText; Append: Boolean);
    function Slot(Name: Char): TRegisterText;
  public
    Clipboard: IClipboard;
    OnFilled: TRegisterFilled;
    // The registers that can only be read; the engine keeps them
    LastInserted: string;
    LastCommand: string;
    LastSearch: string;
    FileName: string;
    OtherFileName: string;
    constructor Create;
    class function IsValid(Name: Char; ForWriting: Boolean): Boolean; static;
    // The value of 'clipboard'
    procedure UseOption(const Value: string);
    // The clipboard gets what was written to it. Not done at once, as it may need a program for each text, and `:g` may delete
    // thousands of times
    procedure Flush;
    function HasPending: Boolean;
    // #0 is no register at all, for which 'clipboard' counts, and `"` the unnamed one by its name
    function Read(Name: Char): TRegisterText;
    procedure Yank(Name: Char; const Text: TRegisterText);
    // Large: whether it goes to "1 even though it is less than a line
    procedure Delete(Name: Char; const Text: TRegisterText; Large: Boolean);
    // Without the unnamed register, as for a recorded macro
    procedure Write(Name: Char; const Text: TRegisterText);
    property Last: Char read FLast;
  end;

implementation

uses
  System.Character,
  System.SysUtils;

class function TRegisterText.OfChars(const Text: string): TRegisterText;
begin
  Result := Default(TRegisterText);
  Result.Lines := Text.Split([#10]);
  if Text = '' then
    Result.Lines := [''];
end;

class function TRegisterText.OfLines(const ALines: TArray<string>): TRegisterText;
begin
  Result := Default(TRegisterText);
  Result.Kind := TRegisterKind.Lines;
  Result.Lines := ALines;
end;

class function TRegisterText.OfText(const Text: string): TRegisterText;
begin
  if Text = '' then
    Result := Default(TRegisterText)
  else if Text.EndsWith(#10) then
    Result := OfLines(Text.Substring(0, Length(Text) - 1).Split([#10]))
  else
    Result := OfChars(Text);
end;

function TRegisterText.IsEmpty: Boolean;
begin
  Result := Lines = nil;
end;

function TRegisterText.AsText: string;
begin
  Result := string.Join(#10, Lines);
  if Kind = TRegisterKind.Lines then
    Result := Result + #10;
end;

constructor TRegisters.Create;
begin
  inherited Create;
  FLast := '0';
end;

class function TRegisters.IsValid(Name: Char; ForWriting: Boolean): Boolean;
begin
  Result := Name in ['a'..'z', 'A'..'Z', '0'..'9', '"', '-', '_', '+', '*'];
  if not ForWriting then
    Result := Result or (Name in ['/', ':', '.', '%', '#']);
end;

function TRegisters.Slot(Name: Char): TRegisterText;
begin
  case Name of
    'a'..'z': Result := FNamed[Name];
    '0'..'9': Result := FNumbered[Ord(Name) - 48];
    '-': Result := FSmallDelete;
    '+', '*':
    begin
      var Primary := Name = '*';
      if FHasPending[Primary] then
        Exit(FPending[Primary]);
      // Both may be the same one
      Flush;
      if (Clipboard = nil) or not Clipboard.TryRead(Primary, Result) then
        Result := Default(TRegisterText);
    end;
  else
    Result := Default(TRegisterText);
  end;
end;

procedure TRegisters.UseOption(const Value: string);
begin
  var Items := ',' + Value + ',';
  FUsesPlus := Items.Contains(',unnamedplus,');
  FUsesStar := Items.Contains(',unnamed,');
end;

function TRegisters.HasPending: Boolean;
begin
  Result := FHasPending[False] or FHasPending[True];
end;

procedure TRegisters.Flush;
begin
  // The newest comes last, as both may be the same one
  for var Primary in [not FLastPending, FLastPending] do
    if FHasPending[Primary] then
    begin
      FHasPending[Primary] := False;
      if Clipboard <> nil then
        Clipboard.Write(Primary, FPending[Primary]);
      FPending[Primary] := Default(TRegisterText);
    end;
end;

// With both items, Vim gives only yanked texts to `"*`
procedure TRegisters.ShareUnnamed(const Text: TRegisterText; IsYank: Boolean);
begin
  if FUsesStar and (IsYank or not FUsesPlus) then
    Store('*', Text, False);
  if FUsesPlus then
    Store('+', Text, False);
end;

function TRegisters.Read(Name: Char): TRegisterText;
begin
  Result := Default(TRegisterText);
  var Text := '';
  case Name of
    #0:
    begin
      if FUsesPlus then
        Result := Slot('+')
      else if FUsesStar then
        Result := Slot('*');
      // Also where there is no clipboard
      if Result.IsEmpty then
        Result := Slot(FLast);
      Exit;
    end;
    '"': Exit(Slot(FLast));
    'A'..'Z': Exit(Slot(Name.ToLower));
    '.': Text := LastInserted;
    ':': Text := LastCommand;
    '/': Text := LastSearch;
    '%': Text := FileName;
    '#': Text := OtherFileName;
  else
    Exit(Slot(Name));
  end;
  if Text <> '' then
    Result := TRegisterText.OfChars(Text);
end;

procedure TRegisters.Store(Name: Char; const Text: TRegisterText; Append: Boolean);
begin
  var New := Text;
  if Append then
  begin
    var Old := Slot(Name);
    if not Old.IsEmpty then
    begin
      if (Old.Kind = TRegisterKind.Chars) and (Text.Kind = TRegisterKind.Chars) then
      begin
        New := Old;
        New.Lines := Copy(Old.Lines);
        New.Lines[High(New.Lines)] := New.Lines[High(New.Lines)] + Text.Lines[0];
        New.Lines := New.Lines + Copy(Text.Lines, 1, Length(Text.Lines) - 1);
      end
      else
      begin
        New := Old;
        New.Lines := Old.Lines + Text.Lines;
        if Text.Kind = TRegisterKind.Lines then
          New.Kind := TRegisterKind.Lines;
      end;
    end;
  end;
  case Name of
    'a'..'z': FNamed[Name] := New;
    '0'..'9': FNumbered[Ord(Name) - 48] := New;
    '-': FSmallDelete := New;
    '+', '*':
      if Clipboard <> nil then
      begin
        FLastPending := Name = '*';
        FPending[FLastPending] := New;
        FHasPending[FLastPending] := True;
      end;
  end;
end;

procedure TRegisters.Write(Name: Char; const Text: TRegisterText);
begin
  if Name = '"' then
    Name := '0';
  Store(Name.ToLower, Text, Name.IsUpper);
end;

procedure TRegisters.Yank(Name: Char; const Text: TRegisterText);
begin
  if Name = '_' then
    Exit;
  if Name = #0 then
    ShareUnnamed(Text, True);
  if (Name = #0) or (Name = '"') then
    Name := '0';
  Store(Name.ToLower, Text, Name.IsUpper);
  FLast := Name.ToLower;
  if Assigned(OnFilled) then
    OnFilled(Text);
end;

procedure TRegisters.Delete(Name: Char; const Text: TRegisterText; Large: Boolean);
begin
  if Name = '_' then
    Exit;
  if Name = #0 then
    ShareUnnamed(Text, False)
  else if Name <> '"' then
  begin
    Store(Name.ToLower, Text, Name.IsUpper);
    FLast := Name.ToLower;
  end;
  var IsSmall := (Text.Kind <> TRegisterKind.Lines) and (Length(Text.Lines) <= 1);
  if Large or not IsSmall then
  begin
    for var I := 9 downto 2 do
      FNumbered[I] := FNumbered[I - 1];
    FNumbered[1] := Text;
    if (Name = #0) or (Name = '"') then
      FLast := '1';
  end;
  if IsSmall and ((Name = #0) or (Name = '"')) then
  begin
    FSmallDelete := Text;
    FLast := '-';
  end;
  if Assigned(OnFilled) then
    OnFilled(Text);
end;

end.
