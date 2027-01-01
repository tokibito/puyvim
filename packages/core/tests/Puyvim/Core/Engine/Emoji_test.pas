unit Puyvim.Core.Engine.Emoji_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Support;

[Test]
[TestCase('hand', 'a👍🏽b', 'lx', 'ab')]
[TestCase('flag', 'a🇯🇵b', 'lx', 'ab')]
[TestCase('second flag', '🇯🇵🇺🇸b', 'lx', '🇯🇵b')]
[TestCase('step over', 'a👍🏽b', 'llx', 'a👍🏽')]
[TestCase('back', 'a🇯🇵b', '$hx', 'ab')]
[TestCase('find any tone', 'a👍🏽b', 'f👍x', 'ab')]
[TestCase('pattern', 'a👍🏽🇯🇵b', ':s/a../-/<CR>', '-b')]
[TestCase('typed', '', 'i👍🏽🇯🇵x<BS><BS><Esc>', '👍🏽')]
[TestCase('before a flag', '🇯🇵', 'i🇺<Esc>x', '🇵')]
[TestCase('replace', 'a🇯🇵b', 'lrx', 'axb')]
procedure TreatsEmojisAsOneCharacter(const Name, Text, Keys, Expected: string);
begin
  var Bench := TBench.Create;
  try
    Bench.Host.PutFile('/work/a.txt', Text + #10);
    Bench.Open(['a.txt']);
    Bench.Feed(Keys);
    Assert(Bench.Text = Expected);
  finally
    Bench.Free;
  end;
end;

end.
