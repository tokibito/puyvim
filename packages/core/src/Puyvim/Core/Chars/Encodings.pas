unit Puyvim.Core.Chars.Encodings;

// The encodings of files. The standard library of Puy has none of the Japanese ones.

interface

uses
  System.SysUtils;

type
  ETextEncoding = class(Exception);

  TTextEncoding = (Utf8, Utf16LE, Utf16BE, Latin1, Cp932, EucJp);

  // A character that the encoding does not have
  EUnencodable = class(ETextEncoding)
  private
    FIndex: Integer;
  public
    constructor Create(AIndex: Integer);
    // Its code unit in the string, from 0
    property Index: Integer read FIndex;
  end;

// Takes the names of Vim and their aliases, such as `sjis`
function TryEncodingOfName(const Name: string; out Encoding: TTextEncoding): Boolean;
function EncodingName(Encoding: TTextEncoding): string;
// False when the bytes are not valid in this encoding
function TryDecode(const Bytes: TBytes; Encoding: TTextEncoding; out Text: string): Boolean;
// Puts `?` in the place of what is not valid
function DecodeAnyway(const Bytes: TBytes; Encoding: TTextEncoding): string;
// Raises EUnencodable
function Encode(const Text: string; Encoding: TTextEncoding): TBytes;

implementation

uses
  Puy.Resources,
  System.Generics.Collections;

type
  // The characters of two bytes. Rows of the lead byte, columns of the trail byte
  TDoubleByteTable = class(TRefObject)
  private
    FFirstLead: Integer;
    FFirstTrail: Integer;
    FRows: TArray<string>;
    FBack: TDictionary<Char, Integer>;
  public
    constructor Create(const Name: string; FirstLead, FirstTrail: Integer);
    destructor Destroy; override;
    // #0 when there is none
    function Decode(Lead, Trail: Integer): Char;
    // The two bytes, or 0
    function Encode(C: Char): Integer;
  end;

var
  Tables: array[0..2] of TDoubleByteTable;

constructor TDoubleByteTable.Create(const Name: string; FirstLead, FirstTrail: Integer);
begin
  inherited Create;
  FFirstLead := FirstLead;
  FFirstTrail := FirstTrail;
  FRows := TResources.ReadAllText('resources/encodings/' + Name + '.txt').Split([#10]);
end;

destructor TDoubleByteTable.Destroy;
begin
  FBack.Free;
  inherited;
end;

function TDoubleByteTable.Decode(Lead, Trail: Integer): Char;
begin
  Result := #0;
  var Row := Lead - FFirstLead;
  var Column := Trail - FFirstTrail + 1;
  if (Row < 0) or (Row >= Length(FRows)) or (Column < 1) or (Column > Length(FRows[Row])) then
    Exit;
  Result := FRows[Row][Column];
  if Result = '?' then
    Result := #0;
end;

function TDoubleByteTable.Encode(C: Char): Integer;
begin
  if FBack = nil then
  begin
    FBack := TDictionary<Char, Integer>.Create;
    for var Row := 0 to High(FRows) do
      for var Column := 1 to Length(FRows[Row]) do
        if FRows[Row][Column] <> '?' then
        begin
          var Bytes := (FFirstLead + Row) * 256 + FFirstTrail + Column - 1;
          // Characters that are there more than once: Windows writes the first one of NEC row 13 and the IBM ones of the end
          if not FBack.ContainsKey(FRows[Row][Column]) or
              ((Bytes >= $FA40) and (FBack[FRows[Row][Column]] >= $ED00)) then
            FBack.AddOrSetValue(FRows[Row][Column], Bytes);
        end;
  end;
  if not FBack.TryGetValue(C, Result) then
    Result := 0;
end;

function Table(Index: Integer): TDoubleByteTable;
begin
  if Tables[Index] = nil then
    case Index of
      0: Tables[0] := TDoubleByteTable.Create('cp932', $81, $40);
      1: Tables[1] := TDoubleByteTable.Create('euc-jp', $A1, $A1);
      2: Tables[2] := TDoubleByteTable.Create('euc-jp-3', $A1, $A1);
    end;
  Result := Tables[Index];
end;

{ EUnencodable }

constructor EUnencodable.Create(AIndex: Integer);
begin
  inherited Create('the encoding of the file does not have this character');
  FIndex := AIndex;
end;

function TryEncodingOfName(const Name: string; out Encoding: TTextEncoding): Boolean;
begin
  Result := True;
  Encoding := TTextEncoding.Utf8;
  case Name.ToLower.Replace('_', '-') of
    'utf-8', 'utf8', 'ucs-bom': ;
    'utf-16le', 'ucs-2le', 'utf16le':
      Encoding := TTextEncoding.Utf16LE;
    'utf-16', 'utf-16be', 'ucs-2', 'ucs-2be', 'ucs2be', 'utf16', 'utf16be':
      Encoding := TTextEncoding.Utf16BE;
    'latin1', 'iso-8859-1', 'ansi', 'default':
      Encoding := TTextEncoding.Latin1;
    'cp932', 'sjis', 'shift-jis', 'japan', 'ms932', 'windows-31j':
      Encoding := TTextEncoding.Cp932;
    'euc-jp', 'eucjp', 'ujis':
      Encoding := TTextEncoding.EucJp;
  else
    Result := False;
  end;
end;

function EncodingName(Encoding: TTextEncoding): string;
begin
  case Encoding of
    TTextEncoding.Utf8: Result := 'utf-8';
    TTextEncoding.Utf16LE: Result := 'utf-16le';
    TTextEncoding.Utf16BE: Result := 'utf-16';
    TTextEncoding.Latin1: Result := 'latin1';
    TTextEncoding.Cp932: Result := 'cp932';
  else
    Result := 'euc-jp';
  end;
end;

function DecodeDoubleByte(
  const Bytes: TBytes;
  Encoding: TTextEncoding;
  Anyway: Boolean;
  out Text: string
): Boolean;
begin
  Text := '';
  Result := False;
  var Builder := TStringBuilder.Create(Length(Bytes));
  try
    var I := 0;
    while I < Length(Bytes) do
    begin
      var Lead: Integer := Bytes[I];
      var Next := 0;
      if I + 1 < Length(Bytes) then
        Next := Bytes[I + 1];
      var Used := 1;
      var C := #0;
      if Lead < $80 then
        C := Char(Lead)
      else if Encoding = TTextEncoding.Cp932 then
      begin
        if (Lead >= $A1) and (Lead <= $DF) then
          C := Char($FF61 + Lead - $A1)
        else
        begin
          C := Table(0).Decode(Lead, Next);
          Used := 2;
        end;
      end
      else if Lead = $8E then
      begin
        if (Next >= $A1) and (Next <= $DF) then
          C := Char($FF61 + Next - $A1);
        Used := 2;
      end
      else if Lead = $8F then
      begin
        if I + 2 < Length(Bytes) then
          C := Table(2).Decode(Next, Bytes[I + 2]);
        Used := 3;
      end
      else
      begin
        C := Table(1).Decode(Lead, Next);
        Used := 2;
      end;
      if (C = #0) and (Lead <> 0) then
      begin
        if not Anyway then
          Exit;
        C := '?';
        Used := 1;
      end;
      Builder.Append(C);
      Inc(I, Used);
    end;
    Text := Builder.ToString;
    Result := True;
  finally
    Builder.Free;
  end;
end;

function TryDecode(const Bytes: TBytes; Encoding: TTextEncoding; out Text: string): Boolean;
begin
  Text := '';
  case Encoding of
    TTextEncoding.Utf8:
      try
        Text := TEncoding.UTF8Strict.GetString(Bytes);
        Result := True;
      except
        on Exception do
          Result := False;
      end;
    TTextEncoding.Utf16LE, TTextEncoding.Utf16BE:
    begin
      Result := Length(Bytes) mod 2 = 0;
      if Result then
        Text := DecodeAnyway(Bytes, Encoding);
    end;
    TTextEncoding.Latin1:
    begin
      Text := TEncoding.Latin1.GetString(Bytes);
      Result := True;
    end;
  else
    Result := DecodeDoubleByte(Bytes, Encoding, False, Text);
  end;
end;

function DecodeAnyway(const Bytes: TBytes; Encoding: TTextEncoding): string;
begin
  case Encoding of
    TTextEncoding.Utf8: Result := TEncoding.UTF8.GetString(Bytes);
    TTextEncoding.Utf16LE: Result := TEncoding.Unicode.GetString(Bytes);
    TTextEncoding.Utf16BE: Result := TEncoding.BigEndianUnicode.GetString(Bytes);
    TTextEncoding.Latin1: Result := TEncoding.Latin1.GetString(Bytes);
  else
    DecodeDoubleByte(Bytes, Encoding, True, Result);
  end;
end;

function Encode(const Text: string; Encoding: TTextEncoding): TBytes;
begin
  case Encoding of
    TTextEncoding.Utf8:
      Exit(TEncoding.UTF8.GetBytes(Text));
    TTextEncoding.Utf16LE:
      Exit(TEncoding.Unicode.GetBytes(Text));
    TTextEncoding.Utf16BE:
      Exit(TEncoding.BigEndianUnicode.GetBytes(Text));
  end;
  Result := nil;
  SetLength(Result, Length(Text) * 3);
  var Count := 0;
  for var I := 1 to Length(Text) do
  begin
    var Code := Ord(Text[I]);
    var Bytes := 0;
    if Code < $80 then
      Bytes := Code
    else if Encoding = TTextEncoding.Latin1 then
    begin
      if Code < $100 then
        Bytes := Code;
    end
    else if (Code >= $FF61) and (Code <= $FF9F) then
      Bytes := Code - $FF61 + IfThen(Encoding = TTextEncoding.Cp932, $A1, $8EA1)
    else if Encoding = TTextEncoding.Cp932 then
      Bytes := Table(0).Encode(Text[I])
    else
    begin
      Bytes := Table(1).Encode(Text[I]);
      if Bytes = 0 then
      begin
        Bytes := Table(2).Encode(Text[I]);
        if Bytes <> 0 then
          Bytes := $8F0000 + Bytes;
      end;
    end;
    if (Bytes = 0) and (Code <> 0) then
      raise EUnencodable.Create(I - 1);
    if Bytes >= $10000 then
    begin
      Result[Count] := Bytes shr 16;
      Inc(Count);
    end;
    if Bytes >= $100 then
    begin
      Result[Count] := (Bytes shr 8) and $FF;
      Inc(Count);
    end;
    Result[Count] := Bytes and $FF;
    Inc(Count);
  end;
  SetLength(Result, Count);
end;

end.
