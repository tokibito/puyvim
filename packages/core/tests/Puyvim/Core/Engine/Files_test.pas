unit Puyvim.Core.Engine.Files_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Support,
  System.SysUtils;

[Test]
procedure ReadsAndWrites;
begin
  var Bench := TBench.Create;
  try
    Bench.Host.PutFile('/work/a.txt', 'one'#10'two'#10);
    Bench.Open(['a.txt']);
    Assert(Bench.Message_ = '"a.txt" 2L, 8B');
    Bench.Feed('x:w<CR>');
    Assert(Bench.Host.FileText('/work/a.txt') = 'ne'#10'two'#10);
    Assert(Bench.Message_ = '"a.txt" 2L, 7B written');
    Bench.Feed(':w b.txt<CR>');
    Assert(Bench.Host.FileText('/work/b.txt') = 'ne'#10'two'#10);
    Bench.Feed(':w b.txt<CR>');
    Assert(Bench.Message_.StartsWith('E13:'));
    Bench.Feed(':1w! b.txt<CR>');
    Assert(Bench.Host.FileText('/work/b.txt') = 'ne'#10);
    Bench.Feed(':2w >> b.txt<CR>');
    Assert(Bench.Host.FileText('/work/b.txt') = 'ne'#10'two'#10);
  finally
    Bench.Free;
  end;
end;

[Test]
procedure DoesNotLoseChanges;
begin
  var Bench := TBench.Create;
  try
    Bench.Host.PutFile('/work/a.txt', 'one'#10);
    Bench.Host.PutFile('/work/b.txt', 'two'#10);
    Bench.Open(['a.txt']);
    Bench.Feed('x:e b.txt<CR>');
    Assert(Bench.Message_.StartsWith('E37:') and (Bench.Text = 'ne'));
    Bench.Feed(':q<CR>');
    Assert(Bench.Message_.StartsWith('E37:') and not Bench.Editor.Session.HasQuit);
    // Another program has changed the file: asked, and no answer means no
    Bench.Host.PutFile('/work/a.txt', 'changed'#10);
    Bench.Feed(':w<CR>');
    Assert(Bench.Host.FileText('/work/a.txt') = 'changed'#10);
    Bench.Feed(':w<CR>y');
    Assert(Bench.Host.FileText('/work/a.txt') = 'ne'#10);
    Bench.Feed(':q<CR>');
    Assert(Bench.Editor.Session.HasQuit);
  finally
    Bench.Free;
  end;
end;

[Test]
procedure StopsWhenACharacterDoesNotFit;
begin
  var Bench := TBench.Create;
  try
    Bench.Host.PutFile('/work/a.txt', 'one'#10'two'#10);
    Bench.Open(['a.txt']);
    Bench.Feed('Gox😀<Esc>:set fenc=cp932<CR>gg:w<CR>');
    Assert(Bench.Message_.StartsWith('E513:'));
    Assert(Bench.Cursor = '3,1');
    Assert(Bench.Host.FileText('/work/a.txt') = 'one'#10'two'#10);
    Bench.Feed('x:w<CR>');
    Assert(Bench.Message_.Contains('written'));
  finally
    Bench.Free;
  end;
end;

[Test]
procedure KeepsLineEndingsAndTheLastOne;
begin
  var Bench := TBench.Create('[file]'#10'final_newline = "preserve"');
  try
    Bench.Host.PutFile('/work/a.txt', 'one'#13#10'two');
    Bench.Open(['a.txt']);
    Assert(Bench.Message_ = '"a.txt" [noeol][dos] 2L, 8B');
    Bench.Feed('x:w<CR>');
    Assert(Bench.Host.FileText('/work/a.txt') = 'ne'#13#10'two');
    Bench.Feed(':set ff=unix fixeol<CR>:w<CR>');
    Assert(Bench.Host.FileText('/work/a.txt') = 'ne'#10'two'#10);
  finally
    Bench.Free;
  end;
  Bench := TBench.Create('[file]'#10'final_newline = "never"');
  try
    Bench.Host.PutFile('/work/a.txt', 'one'#10);
    Bench.Open(['a.txt']);
    Bench.Feed('x:w<CR>');
    Assert(Bench.Host.FileText('/work/a.txt') = 'ne');
  finally
    Bench.Free;
  end;
end;

[Test]
procedure ReadsAgainWithAnotherEncoding;
begin
  var Bench := TBench.Create('[file]'#10'detect_encodings = ["utf-8", "euc-jp", "cp932"]');
  try
    // Kana of one byte look like EUC-JP
    Bench.Host.WriteFile('/work/a.txt', [$B1, $B2, $B3, $B4, 10], '');
    Bench.Open(['a.txt']);
    Assert(Bench.Text <> 'ｱｲｳｴ');
    Bench.Feed(':e ++enc=cp932<CR>');
    Assert(Bench.Text = 'ｱｲｳｴ');
  finally
    Bench.Free;
  end;
end;

[Test]
procedure RecoversFromTheSwapFile;
begin
  var First := TBench.Create;
  First.Host.PutFile('/work/a.txt', 'one'#10);
  First.Open(['a.txt']);
  First.Feed('ihello <Esc>');
  First.Editor.Idle;
  // The process ends without anything else
  var Second := TBench.CreateOn(First.Host, '');
  try
    Second.Editor.Session.Input.Feed('r');
    Second.Open(['a.txt']);
    Assert(Second.Text = 'hello one');
    Assert(Second.Editor.Session.Document.IsModified);
    Second.Feed('u');
    Assert(Second.Text = 'one');
    Second.Feed('<C-r>:w<CR>');
    Second.Editor.Finish;
    for var Name in Second.Host.FileNames do
      Assert(not Name.Contains('puyswp'));
  finally
    Second.Free;
    First.Free;
  end;
end;

[Test]
procedure SeesAnotherPuyvim;
begin
  var Bench := TBench.Create;
  try
    Bench.Host.PutFile('/work/a.txt', 'one'#10);
    Bench.Host.PutFile(
      '/state/swap/%work%a.txt.puyswp',
      'puyvim-swap-1'#9'77'#9'open'#9'x'#9'/work/a.txt'#10
    );
    Bench.Host.RunningProcesses := [77];
    Bench.Editor.Session.Input.Feed('o');
    Bench.Open(['a.txt']);
    Bench.Feed('x:w<CR>');
    Assert(Bench.Message_.StartsWith('E45:'));
    Bench.Editor.Finish;
    Assert(Bench.Host.HasFile('/state/swap/%work%a.txt.puyswp'));
  finally
    Bench.Free;
  end;
end;

[Test]
procedure ComesBackToTheLastPosition;
begin
  var First := TBench.Create;
  First.Host.PutFile('/work/a.txt', 'one'#10'two'#10'three'#10);
  First.Open(['a.txt']);
  First.Feed('Gll');
  First.Editor.Finish;
  var Second := TBench.CreateOn(First.Host, '');
  try
    Second.Open(['a.txt']);
    Assert(Second.Cursor = '3,2');
  finally
    Second.Free;
    First.Free;
  end;
end;

[Test]
procedure ReadsWhatOthersHaveWritten;
begin
  var Bench := TBench.Create;
  try
    Bench.Host.PutFile('/work/a.txt', 'one'#10);
    Bench.Open(['a.txt']);
    Bench.Host.PutFile('/work/a.txt', 'two'#10);
    Bench.Editor.Files.CheckChanges;
    Assert(Bench.Text = 'two');
    Bench.Feed('x');
    Bench.Host.PutFile('/work/a.txt', 'three'#10);
    Bench.Editor.Files.CheckChanges;
    Assert((Bench.Text = 'wo') and Bench.Message_.StartsWith('W12:'));
  finally
    Bench.Free;
  end;
end;

[Test]
procedure RunsCommands;
begin
  var Bench := TBench.Create;
  try
    Bench.Host.PutFile('/work/a.txt', 'one'#10'two'#10);
    Bench.Open(['a.txt']);
    Bench.Feed(':2!tr<CR>');
    Assert(Bench.Text = 'one|TWO');
    Bench.Feed('gg!!x<CR>');
    Assert(Bench.Text = 'ONE|TWO');
    Bench.Host.OnFilter := function(const Command, Input: string): string
    begin
      Result := Command + '-' + Input + #10
    end;
    Bench.Feed(':r !echo %<CR>');
    Assert(Bench.Text = 'ONE|echo a.txt-|TWO');
  finally
    Bench.Free;
  end;
end;

end.
