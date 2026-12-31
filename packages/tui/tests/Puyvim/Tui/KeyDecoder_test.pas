unit Puyvim.Tui.KeyDecoder_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Config.Keys,
  Puyvim.Tui.KeyDecoder,
  System.SysUtils;

function Decode(const Pieces: TArray<string>): string;
begin
  var Decoder := TKeyDecoder.Create;
  try
    for var Piece in Pieces do
      Decoder.Add(TEncoding.UTF8.GetBytes(Piece));
    Decoder.Finish;
    Result := '';
    for var Key in Decoder.Keys do
      Result := Result + ShowKeys(Key);
    while Decoder.Pastes.Count > 0 do
      Result := Result + '{' + Decoder.Pastes.Dequeue + '}';
    while Decoder.Mouse.Count > 0 do
    begin
      var Report := Decoder.Mouse.Dequeue;
      Result := Result + Format('(%s %d %d)', [Report.Action, Report.X, Report.Y]);
    end;
    if Decoder.Background >= 0 then
      Result := Result + IntToHex(Decoder.Background, 6);
  finally
    Decoder.Free;
  end;
end;

[Test]
procedure KnowsKeys;
begin
  Assert(Decode(['ab'#13#1]) = 'ab^M^A');
  Assert(
    Decode([#27'[A'#27'OB'#27'[1;5C'#27'[3~'#27'[15~'#27'[24~'#27'[Z'#127]) =
        '<Up><Down><C-Right><Del><F5><F12><S-Tab><BS>'
  );
  Assert(Decode([#27'OP'#27'OS']) = '<F1><F4>');
  Assert(Decode([#27]) = '^[');
  Assert(Decode([#27'x']) = '^[x');
  Assert(Decode([#27, '[A']) = '<Up>');
  Assert(Decode(['日本😀']) = '日本😀');
end;

[Test]
procedure PutsPiecesTogether;
begin
  var Decoder := TKeyDecoder.Create;
  try
    var Bytes := TEncoding.UTF8.GetBytes('日');
    Decoder.Add([Bytes[0]]);
    Assert(Decoder.Keys.Count = 0);
    Decoder.Add([Bytes[1], Bytes[2]]);
    Assert(Decoder.Keys.Dequeue = '日');
  finally
    Decoder.Free;
  end;
end;

[Test]
procedure KnowsPastesAndAnswers;
begin
  Assert(Decode([#27'[200~a'#13'b', 'c'#27'[20', '1~x']) = 'x{a'#10'bc}');
  Assert(Decode([#27']11;rgb:1b1b/1f1f/2727'#7'a']) = 'a1B1F27');
  Assert(Decode([#27']11;rgb:ffff/ffff/ffff'#27'\']) = 'FFFFFF');
  Assert(Decode([#27'[<0;3;4M'#27'[<65;1;1M']) = '(p 2 3)(d 0 0)');
end;

end.
