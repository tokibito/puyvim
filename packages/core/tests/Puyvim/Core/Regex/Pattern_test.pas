unit Puyvim.Core.Regex.Pattern_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Regex.Syntax,
  Puyvim.Core.Text.Positions,
  System.SysUtils;

// `LINE:COL-LINE:COL` of the first match and the texts of the groups
function Find(const Pattern, Text: string): string;
begin
  Result := 'none';
  var Source := TTextLines.Create(Text.Split([#10]));
  try
    var Compiled := TPattern.Create(Pattern, False);
    for var Line := 1 to Source.LineCount do
    begin
      var Match := Default(TMatch);
      if Compiled.FindInLine(Source, Line, 0, Match) then
      begin
        Result := Format(
          '%d:%d-%d:%d',
          [
            Match.Whole.First.Line,
            Match.Whole.First.Col,
            Match.Whole.Last.Line,
            Match.Whole.Last.Col
          ]
        );
        for var I := 1 to 9 do
          if Match.Groups[I].IsSet then
            Result := Result + ' ' +
                Copy(
                  Source.LineAt(Match.Groups[I].First.Line),
                  Match.Groups[I].First.Col + 1,
                  Match.Groups[I].Last.Col - Match.Groups[I].First.Col
                );
        Exit;
      end;
    end;
  finally
    Source.Free;
  end;
end;

[Test]
[TestCase('foo', 'a foo', '1:2-1:5')]
[TestCase('fo*', 'a fooo', '1:2-1:6')]
[TestCase('fo\{-}', 'a fooo', '1:2-1:3')]
[TestCase('fo\{-1,}$', 'fooo', '1:0-1:4')]
[TestCase('o\{2}', 'fooo', '1:1-1:3')]
[TestCase('\v(a|b)+c', 'xabac', '1:1-1:5 a')]
[TestCase('\(foo\|bar\)\+', 'xbarfoo', '1:1-1:7 foo')]
[TestCase('\<bar\>', 'foobar bar', '1:7-1:10')]
[TestCase('foo\zsbar', 'bar foobar', '1:7-1:10')]
[TestCase('foo\zebar', 'foobar', '1:0-1:3')]
[TestCase('\cFOO', 'xfoo', '1:1-1:4')]
[TestCase('[a-c]\+', 'xyzabcd', '1:3-1:6')]
[TestCase('[^a-c]\+', 'abxyz', '1:2-1:5')]
[TestCase('[]x]\+', 'a]x]', '1:1-1:4')]
[TestCase('[[:digit:]]\+', 'ab12', '1:2-1:4')]
[TestCase('a[b', 'xa[b', '1:1-1:4')]
[TestCase('\V.*', 'a.*', '1:1-1:3')]
[TestCase('a\.b', 'aXb a.b', '1:4-1:7')]
[TestCase('^*a', '*a', '1:0-1:2')]
[TestCase('\(.\)\1', 'abccd', '1:2-1:4 c')]
[TestCase('foo\(bar\)\@=', 'foox foobar', '1:5-1:8 bar')]
[TestCase('foo\(bar\)\@!', 'foobar foox', '1:7-1:10')]
[TestCase('\(foo\)\@<=bar', 'bar foobar', '1:7-1:10 foo')]
[TestCase('\(foo\)\@<!bar', 'foobar bar', '1:7-1:10')]
[TestCase('\v(a*)@>b', 'aab', '1:0-1:3 aa')]
[TestCase('.*bar\&foo.*', 'foobar', '1:0-1:6')]
[TestCase('fu\%[nction]', 'func', '1:0-1:4')]
[TestCase('\%d97b', 'xab', '1:1-1:3')]
[TestCase('.', '😀x', '1:0-1:2')]
[TestCase('a$b', 'a$b', '1:0-1:3')]
[TestCase('\v<\w+>$', 'foo bar', '1:4-1:7')]
[TestCase('\v(\w+)\s+(\w+)', 'foo  bar', '1:0-1:8 foo bar')]
[TestCase('\(a*\)*b', 'aaac', 'none')]
[TestCase('x*', 'aaa', '1:0-1:0')]
procedure FindsLikeVim(const Pattern, Text, Expected: string);
begin
  Assert(Find(Pattern, Text) = Expected);
end;

[Test]
procedure CrossesLines;
begin
  Assert(Find('a\nb', 'xa'#10'bc') = '1:1-2:1');
  Assert(Find('a\_s*b', 'xa '#10'  b') = '1:1-2:3');
  Assert(Find('a\_.*c', 'xa'#10'b'#10'c') = '1:1-3:1');
  Assert(Find('\%$', 'a'#10'bc') = '2:2-2:2');
  Assert(Find('^$', 'a'#10#10'c') = '2:0-2:0');
end;

[Test]
procedure RefusesWhatIsWrong;
begin
  for var Text in ['\(a', 'a\)', '\+', 'a\{x', '\1', '[b-a]'] do
  begin
    var Message := '';
    try
      TPattern.Create(Text, False);
    except
      on E: EPatternError do
        Message := E.Message;
    end;
    Assert(Message.StartsWith('E'));
  end;
end;

end.
