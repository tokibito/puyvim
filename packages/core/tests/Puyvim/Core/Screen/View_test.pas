unit Puyvim.Core.Screen.View_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Config.Colors,
  Puyvim.Core.Screen.View,
  Puyvim.Core.Support,
  Puyvim.Core.Syntax.Roles,
  System.SysUtils;

function NewBench(Width, Height: Integer; const Text: string): TBench;
begin
  Result := TBench.Create;
  Result.Editor.Session.ScreenWidth := Width;
  Result.Editor.Session.ScreenHeight := Height;
  Result.Host.PutFile('/work/a.pas', Text);
  Result.Open(['a.pas']);
end;

[Test]
procedure ShowsLinesAndTheRuler;
begin
  var Bench := NewBench(60, 5, 'var X;'#10#9'日本'#10);
  try
    Bench.Feed('jl');
    Assert(Bench.Row(0) = 'var X;');
    Assert(Bench.Row(1) = '        日本');
    Assert(Bench.Row(2) = '~');
    var Frame := Bench.Editor.View.Compose;
    Assert((Frame.CursorX = 8) and (Frame.CursorY = 1));
    Assert(Frame.Cells[0].Role = TRole.Keyword);
    Assert(Bench.LastRow.EndsWith('2,2-9          All'));
    Bench.Feed(':set nu list<CR>');
    Assert(Bench.Row(1) = '  2 ^I      日本$');
  finally
    Bench.Free;
  end;
end;

[Test]
procedure GivesTwoCellsToEmojiStyle;
begin
  var Face := #$2639#$FE0F;
  var Bench := NewBench(60, 5, Face + 'x'#10);
  try
    Bench.Feed('l');
    var Frame := Bench.Editor.View.Compose;
    Assert(Frame.Cells[0].Text = Face);
    Assert(Frame.Cells[1].Text = '');
    Assert(Frame.Cells[2].Text = 'x');
    Assert(Frame.CursorX = 2);
    Frame.Put(5, 1, Face + 'x', TRole.Plain, Bench.Editor.Session.Widths, 60);
    Assert(Frame.Cells[60 + 5].Text = Face);
    Assert(Frame.Cells[60 + 7].Text = 'x');
  finally
    Bench.Free;
  end;
end;

[Test]
procedure WrapsAndScrollsLongLines;
begin
  var Bench := NewBench(20, 6, StringOfChar('a', 19) + '漢bc'#10'next'#10);
  try
    // Half a wide character does not fit at the edge
    Assert(Bench.Row(0) = StringOfChar('a', 19));
    Assert(Bench.Row(2) = 'next');
    Bench.Feed('$');
    Assert(Bench.Editor.View.Compose.CursorY = 1);
    Bench.Feed(':set nowrap<CR>$');
    Assert(not Bench.Row(0).StartsWith('aaaaaaaaaaaaaaaaaaa'));
    Assert(Bench.Row(1) = '');
  finally
    Bench.Free;
  end;
end;

[Test]
procedure SplitsTheScreen;
begin
  var Bench := NewBench(80, 24, 'one'#10);
  try
    Bench.Feed(':vs<CR>:sp<CR>');
    Assert(Length(Bench.Editor.Session.TabPage.Windows) = 3);
    Assert(Bench.Row(0).Contains('|one'));
    Assert(Bench.Row(22).Contains('a.pas'));
    Bench.Feed('<C-w>l');
    Assert(Bench.Editor.Session.Window.X > 0);
    Bench.Feed('<C-w>h<C-w>j<C-w>c');
    Assert(Length(Bench.Editor.Session.TabPage.Windows) = 2);
    Bench.Feed('<C-w>o:tabnew<CR>');
    Assert(Bench.Row(0) = ' a.pas  [No Name]');
    Bench.Feed('gt:q<CR>');
    Assert(Bench.Editor.Session.Tabs.Count = 1);
  finally
    Bench.Free;
  end;
end;

[Test]
procedure MarksWhatIsSelectedAndFound;
begin
  var Bench := NewBench(40, 6, 'foo bar foo'#10'x (y) z'#10);
  try
    Bench.Feed(':set hls cul<CR>/foo<CR>');
    var Frame := Bench.Editor.View.Compose;
    Assert(
      (TMark.Found in Frame.Cells[0].Marks) and (TMark.Found in Frame.Cells[8].Marks) and
          not (TMark.Found in Frame.Cells[4].Marks)
    );
    Assert(
      (TMark.CursorLine in Frame.Cells[30].Marks) and
          not (TMark.CursorLine in Frame.Cells[40].Marks)
    );
    Bench.Feed(':noh<CR>0vl');
    Frame := Bench.Editor.View.Compose;
    Assert(
      (TMark.Selected in Frame.Cells[1].Marks) and not (TMark.Selected in Frame.Cells[2].Marks)
    );
    Assert(not (TMark.Found in Frame.Cells[0].Marks));
    Assert(Bench.LastRow.StartsWith('-- VISUAL --'));
    Bench.Feed('<Esc>jf(');
    Frame := Bench.Editor.View.Compose;
    Assert(
      (TMark.PairBracket in Frame.Cells[42].Marks) and (TMark.PairBracket in Frame.Cells[44].Marks)
    );
  finally
    Bench.Free;
  end;
end;

[Test]
procedure ShowsTheCursorInALineThatIsTooLong;
begin
  var Bench := NewBench(20, 6, StringOfChar('a', 5000) + 'z'#10);
  try
    Bench.Feed('$');
    var Frame := Bench.Editor.View.Compose;
    Assert(Frame.Cells[Frame.CursorY * 20 + Frame.CursorX].Text = 'z');
  finally
    Bench.Free;
  end;
end;

end.
