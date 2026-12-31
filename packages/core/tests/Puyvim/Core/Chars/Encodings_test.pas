unit Puyvim.Core.Chars.Encodings_test;

interface

implementation

uses
  Puy.Bytes,
  Puy.Testing,
  Puyvim.Core.Chars.Encodings,
  System.SysUtils;

[Test]
procedure WritesWhatItHasRead;
begin
  for var Encoding := Low(TTextEncoding) to High(TTextEncoding) do
    if Encoding <> TTextEncoding.Latin1 then
    begin
      var Text := 'abc 日本語 ｱｲｳ 表示'#10;
      var Back := '';
      Assert(TryDecode(Encode(Text, Encoding), Encoding, Back));
      Assert(Back = Text);
    end;
end;

[Test]
procedure KnowsTheBytes;
begin
  Assert(BytesEqual(Encode('表①ｱ', TTextEncoding.Cp932), [$95, $5C, $87, $40, $B1]));
  Assert(BytesEqual(Encode('日ｱ', TTextEncoding.EucJp), [$C6, $FC, $8E, $B1]));
end;

[Test]
procedure TellsWhatDoesNotFit;
begin
  var Text: string;
  Assert(not TryDecode([$81], TTextEncoding.Cp932, Text));
  Assert(not TryDecode([$FF, $41], TTextEncoding.EucJp, Text));
  Assert(not TryDecode([$E3, $81], TTextEncoding.Utf8, Text));
  Assert(Text = '');
  Assert(DecodeAnyway([$41, $81], TTextEncoding.Cp932) = 'A?');
  var At := -1;
  try
    Encode('ab😀', TTextEncoding.Cp932);
  except
    on E: EUnencodable do
      At := E.Index;
  end;
  Assert(At = 2);
end;

end.
