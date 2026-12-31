unit Puyvim.Core.Text.Files;

// Between the bytes of a file and the lines of a buffer.

interface

uses
  Puyvim.Core.Chars.Encodings,
  System.SysUtils;

type
  TLineEnding = (Unix, Dos, Mac);

  // What has to be kept to write a file as it was
  TFileForm = record
    Encoding: TTextEncoding;
    HasMark: Boolean;
    LineEnding: TLineEnding;
    // Whether the last line has an end
    EndsWithNewline: Boolean;
  end;

  TFileText = record
    Lines: TArray<string>;
    Form: TFileForm;
    // Some bytes were not valid in any of the encodings
    IsDamaged: Boolean;
  end;

  // A character that the encoding of the file does not have
  ECannotEncode = class(Exception)
  public
    Line: Integer;
    Col: Integer;
  end;

function DefaultForm: TFileForm;
// Encodings are tried in this order
function ReadLines(
  const Bytes: TBytes;
  const Encodings: array of TTextEncoding;
  const Endings: array of TLineEnding
): TFileText;
function WriteLines(const Lines: TArray<string>; const Form: TFileForm): TBytes;
function LineEndingName(Ending: TLineEnding): string;
function TryLineEndingOfName(const Name: string; out Ending: TLineEnding): Boolean;
// `Text` at each #10; faster than string.Split
function SplitLines(const Text: string): TArray<string>;

implementation

uses
  Puy.Bytes;

function DefaultForm: TFileForm;
begin
  Result := Default(TFileForm);
  Result.EndsWithNewline := True;
end;

function LineEndingName(Ending: TLineEnding): string;
begin
  case Ending of
    TLineEnding.Dos: Result := 'dos';
    TLineEnding.Mac: Result := 'mac';
  else
    Result := 'unix';
  end;
end;

function TryLineEndingOfName(const Name: string; out Ending: TLineEnding): Boolean;
begin
  Ending := TLineEnding.Unix;
  for var Each := Low(TLineEnding) to High(TLineEnding) do
    if LineEndingName(Each) = Name then
    begin
      Ending := Each;
      Exit(True);
    end;
  Result := False;
end;

function SplitLines(const Text: string): TArray<string>;
begin
  Result := nil;
  SetLength(Result, 64);
  var Count := 0;
  var Start := 0;
  while True do
  begin
    if Count >= Length(Result) then
      SetLength(Result, Count * 2);
    var Stop := Text.IndexOf(#10, Start);
    if Stop < 0 then
    begin
      Result[Count] := Text.Substring(Start);
      Break;
    end;
    Result[Count] := Text.Substring(Start, Stop - Start);
    Inc(Count);
    Start := Stop + 1;
  end;
  SetLength(Result, Count + 1);
end;

function StartsWithBytes(const Bytes: TBytes; const Head: TBytes): Boolean;
begin
  Result := (Length(Bytes) >= Length(Head)) and BytesEqual(Bytes, 0, Head, 0, Length(Head));
end;

function FindLineEnding(const Text: string; const Allowed: array of TLineEnding): TLineEnding;
begin
  var Has: array[TLineEnding] of Boolean := [False, False, False];
  for var Each in Allowed do
    Has[Each] := True;
  Result := TLineEnding.Unix;
  var Newline := Text.IndexOf(#10);
  if Newline < 0 then
  begin
    if Has[TLineEnding.Mac] and (Text.IndexOf(#13) >= 0) then
      Result := TLineEnding.Mac;
    Exit;
  end;
  if not Has[TLineEnding.Dos] or (Text.IndexOf(#13) < 0) then
    Exit;
  // One line without a carriage return makes it a file of Unix, so that nothing is lost
  while Newline >= 0 do
  begin
    if (Newline = 0) or (Text[Newline] <> #13) then
      Exit;
    Newline := Text.IndexOf(#10, Newline + 1);
  end;
  Result := TLineEnding.Dos;
end;

function ReadLines(
  const Bytes: TBytes;
  const Encodings: array of TTextEncoding;
  const Endings: array of TLineEnding
): TFileText;
begin
  Result := Default(TFileText);
  Result.Form := DefaultForm;
  var Text := '';
  if StartsWithBytes(Bytes, [$EF, $BB, $BF]) and
      TryDecode(Copy(Bytes, 3, Length(Bytes)), TTextEncoding.Utf8, Text) then
    Result.Form.HasMark := True
  else if StartsWithBytes(Bytes, [$FF, $FE]) and
      TryDecode(Copy(Bytes, 2, Length(Bytes)), TTextEncoding.Utf16LE, Text) then
  begin
    Result.Form.HasMark := True;
    Result.Form.Encoding := TTextEncoding.Utf16LE;
  end
  else if StartsWithBytes(Bytes, [$FE, $FF]) and
      TryDecode(Copy(Bytes, 2, Length(Bytes)), TTextEncoding.Utf16BE, Text) then
  begin
    Result.Form.HasMark := True;
    Result.Form.Encoding := TTextEncoding.Utf16BE;
  end
  else
  begin
    var Found := False;
    for var Encoding in Encodings do
      if TryDecode(Bytes, Encoding, Text) then
      begin
        Result.Form.Encoding := Encoding;
        Found := True;
        Break;
      end;
    if not Found then
    begin
      if Length(Encodings) > 0 then
        Result.Form.Encoding := Encodings[0];
      Text := DecodeAnyway(Bytes, Result.Form.Encoding);
      Result.IsDamaged := True;
    end;
  end;
  if Text = '' then
  begin
    Result.Lines := [''];
    if Length(Endings) > 0 then
      Result.Form.LineEnding := Endings[0];
    Exit;
  end;
  Result.Form.LineEnding := FindLineEnding(Text, Endings);
  if Result.Form.LineEnding = TLineEnding.Dos then
    Text := Text.Replace(#13#10, #10)
  else if Result.Form.LineEnding = TLineEnding.Mac then
    Text := Text.Replace(#13, #10);
  Result.Lines := SplitLines(Text);
  Result.Form.EndsWithNewline := Text.EndsWith(#10);
  if Result.Form.EndsWithNewline then
    SetLength(Result.Lines, Length(Result.Lines) - 1);
end;

function WriteLines(const Lines: TArray<string>; const Form: TFileForm): TBytes;
begin
  var Break_: string := #10;
  if Form.LineEnding = TLineEnding.Dos then
    Break_ := #13#10
  else if Form.LineEnding = TLineEnding.Mac then
    Break_ := #13;
  var Text := string.Join(Break_, Lines);
  if Form.EndsWithNewline then
    Text := Text + Break_;
  try
    Result := Encode(Text, Form.Encoding);
  except
    on E: EUnencodable do
    begin
      var Problem := ECannotEncode.Create(E.Message);
      var Index := E.Index;
      for var I := 0 to High(Lines) do
      begin
        if Index <= Length(Lines[I]) then
        begin
          Problem.Line := I + 1;
          Problem.Col := Index;
          Break;
        end;
        Dec(Index, Length(Lines[I]) + Length(Break_));
      end;
      raise Problem;
    end;
  end;
  if Form.HasMark then
    case Form.Encoding of
      TTextEncoding.Utf8: Result := [Byte($EF), Byte($BB), Byte($BF)] + Result;
      TTextEncoding.Utf16LE: Result := [Byte($FF), Byte($FE)] + Result;
      TTextEncoding.Utf16BE: Result := [Byte($FE), Byte($FF)] + Result;
    end;
end;

end.
