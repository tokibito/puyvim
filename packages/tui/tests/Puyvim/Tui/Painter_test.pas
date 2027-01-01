unit Puyvim.Tui.Painter_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Colors,
  Puyvim.Core.Screen.View,
  Puyvim.Core.Syntax.Roles,
  Puyvim.Tui.Painter;

[Test]
procedure ClearsBothCellsOfEmojiStyle;
begin
  var Face := #$2639#$FE0F;
  var Frame := Default(TFrame);
  Frame.Reset(6, 1);
  Frame.Put(0, 0, 'a' + Face + 'x', TRole.Plain, TCharWidths.Create, 6);
  var Painter := TPainter.Create;
  var Text := Painter.Paint(Frame, TColorScheme.Standard(False));
  Assert(Text.Contains('a  '#27'[1;2H' + Face + #27'[1;4Hx'));
end;

[Test]
procedure RepairsWhatAWiderEmojiCovers;
begin
  var Widths := TCharWidths.Create;
  var Scheme := TColorScheme.Standard(False);
  var Painter := TPainter.Create;
  var Frame := Default(TFrame);
  Frame.Reset(8, 1);
  Frame.Put(0, 0, 'abcdef', TRole.Plain, Widths, 8);
  Painter.Paint(Frame, Scheme);
  Frame.Put(0, 0, '👍🏽', TRole.Plain, Widths, 8);
  var Text := Painter.Paint(Frame, Scheme);
  Assert(Text.Contains('👍🏽'#27'[1;3Hcd'));
  Assert(not Text.Contains('cde'));
  Assert(not Text.Contains(#27'[?7l'));
  Frame.Put(6, 0, '🇯🇵', TRole.Plain, Widths, 8);
  Assert(Painter.Paint(Frame, Scheme).Contains(#27'[?7l🇯🇵'#27'[?7h'));
end;

end.
