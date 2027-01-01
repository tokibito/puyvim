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

end.
