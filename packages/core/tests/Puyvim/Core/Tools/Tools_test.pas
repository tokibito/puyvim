unit Puyvim.Core.Tools.Tools_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Support,
  System.SysUtils;

function NewBench(const Config: string = ''): TBench;
begin
  Result := TBench.Create(Config);
  Result.Host.PutFile('/work/a.txt', 'one'#10'two'#10'three'#10);
  Result.Host.PutFile('/work/b.txt', 'bbb'#10);
  Result.Host.PutFile('/work/sub/c.txt', 'ccc'#10);
  Result.Open(['a.txt', 'b.txt', 'sub/c.txt']);
end;

[Test]
procedure SwitchesWithTheBufferList;
begin
  var Bench := NewBench;
  try
    Bench.Feed('<F4>');
    var Lines := Bench.Editor.Session.Overlay.Lines;
    Assert((Length(Lines) = 3) and (Bench.Editor.Session.Overlay.Selected = 0));
    Assert(Lines[0].Contains('*') and Lines[2].Contains('c.txt') and Lines[2].Contains('sub/'));
    Bench.Feed('j<CR>');
    Assert((Bench.Text = 'bbb') and (Bench.Editor.Session.Overlay = nil));
    Bench.Feed('<F4>3<CR>');
    Assert(Bench.Text = 'ccc');
    Bench.Feed('<F4>1u');
    Assert((Bench.Text = 'one|two|three') and (Bench.Editor.Session.Overlay <> nil));
    Bench.Feed('<F4>');
    Assert(Bench.Editor.Session.Overlay = nil);
    Bench.Feed('<F4>2s');
    Assert(Length(Bench.Editor.Session.TabPage.Windows) = 2);
    Bench.Feed('<F4><Esc>');
    Assert(Bench.Editor.Session.Overlay = nil);
  finally
    Bench.Free;
  end;
end;

[Test]
procedure DeletesWithTheBufferList;
begin
  var Bench := NewBench;
  try
    Bench.Feed('x<F4>d');
    Assert(Bench.Editor.Session.Overlay.Title.StartsWith('E89:'));
    Bench.Feed('!d');
    Assert(Length(Bench.Editor.Session.Overlay.Lines) = 2);
    Assert(Bench.Editor.Session.Document.Path <> '/work/a.txt');
    Bench.Feed('l');
    Assert(Length(Bench.Editor.Session.Overlay.Lines) = 1);
    Bench.Feed('<CR>');
    Assert(Bench.Text = 'one|two|three');
    Bench.Feed('<F4>2w');
    Assert(Bench.Editor.Session.DocumentOfNumber(2) = nil);
  finally
    Bench.Free;
  end;
end;

[Test]
procedure TakesAnotherKey;
begin
  var Bench := NewBench('[buffer_list]'#10'key = ";;"');
  try
    Bench.Feed('fo;;');
    Assert(Bench.Editor.Session.Overlay <> nil);
    Bench.Feed(';;');
    Assert(Bench.Editor.Session.Overlay = nil);
    // Alone, it repeats the search for a character
    Bench.Feed('ione two onet<Esc>0fo;');
    Assert(Bench.Cursor = '1,8');
  finally
    Bench.Free;
  end;
  Bench := NewBench('[buffer_list]'#10'enabled = false');
  try
    Bench.Feed('<F4>');
    Assert(Bench.Editor.Session.Overlay = nil);
  finally
    Bench.Free;
  end;
end;

[Test]
procedure CyclesThroughTheYanks;
begin
  var Bench := NewBench;
  try
    Bench.Feed('yyjyyjyyp');
    Assert(Bench.Text = 'one|two|three|three');
    Bench.Feed('<C-p>');
    Assert(Bench.Text = 'one|two|three|two');
    Bench.Feed('<C-p>');
    Assert(Bench.Text = 'one|two|three|one');
    Bench.Feed('<C-n>');
    Assert(Bench.Text = 'one|two|three|two');
    // All of it is one step
    Bench.Feed('u');
    Assert(Bench.Text = 'one|two|three');
    // Not right after putting, they are motions
    Bench.Feed('Gpk<C-p>');
    Assert(Bench.Text = 'one|two|three|three');
    Assert(Bench.Cursor.StartsWith('2,'));
  finally
    Bench.Free;
  end;
end;

[Test]
procedure KeepsTheKindOfText;
begin
  var Bench := NewBench;
  try
    Bench.Feed('yiwj<C-v>jyggyyP<C-p>');
    Assert(Bench.Text = 'tone|ttwo|three');
    Bench.Feed('<C-p>');
    Assert(Bench.Text = 'oneone|two|three');
  finally
    Bench.Free;
  end;
end;

[Test]
procedure KeepsTheYanksInAFile;
begin
  var Bench := NewBench('[yank_history]'#10'max_entries = 2');
  try
    Bench.Feed('yyjyyjyy');
    Bench.Editor.Idle;
    var Text := Bench.Host.FileText('/state/yank-history');
    Assert(Text.Contains('three') and Text.Contains('two') and not Text.Contains('one'));
    // A second one has written in the meantime
    var Second := TBench.CreateOn(Bench.Host, '');
    try
      Second.Feed('ifour<Esc>yy');
      Second.Editor.Idle;
      Bench.Feed('ggyy');
      Bench.Editor.Idle;
      Assert(Bench.Host.FileText('/state/yank-history').Contains('four'));
      Assert(Bench.Editor.History.Entries.Count = 2);
      Bench.Feed(':yankhistory<CR>j<CR>');
      Assert(Bench.Text = 'one|four|two|three');
      Bench.Feed(':yankhistory clear<CR>');
      Assert(not Bench.Host.FileText('/state/yank-history').Contains('four'));
    finally
      Second.Free;
    end;
  finally
    Bench.Free;
  end;
  Bench := NewBench('[yank_history]'#10'enabled = false');
  try
    Bench.Feed('yyjyyp<C-p>');
    Bench.Editor.Finish;
    Assert(not Bench.Host.HasFile('/state/yank-history'));
    Assert(Bench.Text = 'one|two|two|three');
  finally
    Bench.Free;
  end;
end;

end.
