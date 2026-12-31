unit Puyvim.Core.Text.Files_test;

interface

implementation

uses
  Puy.Bytes,
  Puy.Testing,
  Puyvim.Core.Chars.Encodings,
  Puyvim.Core.Text.Files,
  System.SysUtils;

function AllEndings: TArray<TLineEnding>;
begin
  Result := [TLineEnding.Unix, TLineEnding.Dos, TLineEnding.Mac];
end;

function Bytes(const Text: string): TBytes;
begin
  Result := TEncoding.UTF8.GetBytes(Text);
end;

[Test]
[TestCase('a'#10'b'#10, 'unix', 2, True)]
[TestCase('a'#13#10'b'#13#10, 'dos', 2, True)]
[TestCase('a'#13#10'b'#10, 'unix', 2, True)]
[TestCase('a'#13'b', 'mac', 2, False)]
[TestCase('a'#10'b', 'unix', 2, False)]
[TestCase(#10, 'unix', 1, True)]
[TestCase('', 'unix', 1, True)]
procedure FindsTheLineEnding(const Text, Ending: string; Count: Integer; HasEnd: Boolean);
begin
  var Read := ReadLines(Bytes(Text), [TTextEncoding.Utf8], AllEndings);
  Assert(LineEndingName(Read.Form.LineEnding) = Ending);
  Assert(Length(Read.Lines) = Count);
  Assert(Read.Form.EndsWithNewline = HasEnd);
  if Text <> '' then
    Assert(BytesEqual(WriteLines(Read.Lines, Read.Form), Bytes(Text)));
end;

[Test]
procedure KeepsEncodingAndMark;
begin
  for var Encoding := Low(TTextEncoding) to High(TTextEncoding) do
    if Encoding <> TTextEncoding.Latin1 then
    begin
      var Form := DefaultForm;
      Form.Encoding := Encoding;
      Form.HasMark := Encoding in
          [TTextEncoding.Utf8, TTextEncoding.Utf16LE, TTextEncoding.Utf16BE];
      var Written := WriteLines(['日本語', 'です'], Form);
      var Read := ReadLines(
        Written,
        [TTextEncoding.Utf8, TTextEncoding.EucJp, TTextEncoding.Cp932],
        AllEndings
      );
      Assert(Read.Lines[1] = 'です');
      Assert(Read.Form.Encoding = Encoding);
      Assert(BytesEqual(WriteLines(Read.Lines, Read.Form), Written));
    end;
end;

[Test]
procedure TellsWhereACharacterDoesNotFit;
begin
  var Form := DefaultForm;
  Form.Encoding := TTextEncoding.Cp932;
  Form.LineEnding := TLineEnding.Dos;
  var Place := '';
  try
    WriteLines(['abc', 'x😀'], Form);
  except
    on E: ECannotEncode do
      Place := Format('%d,%d', [E.Line, E.Col]);
  end;
  Assert(Place = '2,1');
end;

end.
