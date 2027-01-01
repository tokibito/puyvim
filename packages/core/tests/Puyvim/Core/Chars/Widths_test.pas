unit Puyvim.Core.Chars.Widths_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Chars.Widths;

[Test]
procedure MeasuresText;
begin
  var Widths := TCharWidths.Create;
  Assert(Widths.TextWidth('aあ') = 3);
  Assert(Widths.TextWidth('e'#$0301'x') = 2);
  Assert(Widths.TextWidth('😀') = 2);
  Assert(Widths.TextWidth(#9'x') = 9);
  Assert(Widths.TextWidth('…') = 1);
  Widths.AmbiguousDouble := True;
  Assert(Widths.TextWidth('…') = 2);
  Assert(Widths.CellOf('a'#9'b', 2, 4) = 4);
  Assert(Widths.ColOfCell('a'#9'b', 3, 4) = 1);
  Assert(Widths.ColOfCell('あい', 3, 4) = 1);
end;

[Test]
procedure WidensCharactersInEmojiStyle;
begin
  var Widths := TCharWidths.Create;
  var Face := #$2639#$FE0F;
  Assert(Widths.TextWidth(#$2639) = 1);
  Assert(Widths.TextWidth(Face + 'x') = 3);
  Assert(Widths.CellOf(Face + 'x', 2, 8) = 2);
  Assert(Widths.ColOfCell(Face + 'x', 1, 8) = 0);
  Assert(Widths.ColOfCell(Face + 'x', 2, 8) = 2);
  // A keycap, one outside of the BMP, one that is wide anyway, and a letter that has no picture
  Assert(Widths.TextWidth('1'#$FE0F#$20E3) = 2);
  Assert(Widths.TextWidth('🌡'#$FE0F) = 2);
  Assert(Widths.TextWidth('⌚'#$FE0F) = 2);
  Assert(Widths.TextWidth('a'#$FE0F) = 1);
end;

[Test]
procedure StepsOverWholeCharacters;
begin
  var S := 'a😀e'#$0301'z';
  Assert(NextCol(S, 0) = 1);
  Assert(NextCol(S, 1) = 3);
  Assert(NextCol(S, 3) = 5);
  Assert(PrevCol(S, 5) = 3);
  Assert(PrevCol(S, 3) = 1);
  Assert(LastCol(S) = 5);
  Assert(LastCol('') = 0);
end;

[Test]
procedure KeepsSkinTonesAndFlagsTogether;
begin
  var Widths := TCharWidths.Create;
  // A hand with a skin tone, two flags, and a hand that is narrow without its skin tone
  var S := 'a👍🏽🇯🇵🇺🇸☝🏽z';
  var Starts: TArray<Integer> := [0, 1, 5, 9, 13, 16];
  for var I := 0 to 4 do
  begin
    Assert(NextCol(S, Starts[I]) = Starts[I + 1]);
    Assert(PrevCol(S, Starts[I + 1]) = Starts[I]);
    for var Col := Starts[I] to Starts[I + 1] - 1 do
      Assert(CharStart(S, Col) = Starts[I]);
  end;
  Assert(Widths.TextWidth(S) = 10);
  // A skin tone without a person, half a flag, and what is combined with a pair
  Assert(NextCol('a🏽', 0) = 1);
  Assert(CharStart('a🏽', 2) = 1);
  Assert(NextCol('🇯🇵🇺', 4) = 6);
  Assert(CharStart('🇯🇵🇺', 5) = 4);
  Assert(CharStart('🏽', 1) = 0);
  Assert(NextCol('👍🏽'#$200D'x', 0) = 5);
  Assert(CharStart('👍🏽'#$200D'x', 4) = 0);
end;

[Test]
procedure TellsScriptsApart;
begin
  Assert(CharClass(Ord('あ')) <> CharClass(Ord('ア')));
  Assert(CharClass(Ord('漢')) <> CharClass(Ord('あ')));
  Assert(CharClass(Ord('。')) = ClassPunctuation);
  Assert(CharClass($3000) = ClassBlank);
  Assert(CharClass(Ord('é')) = ClassWord);
end;

end.
