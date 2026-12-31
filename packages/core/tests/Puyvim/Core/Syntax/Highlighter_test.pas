unit Puyvim.Core.Syntax.Highlighter_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Syntax.Highlighter,
  Puyvim.Core.Syntax.Languages,
  Puyvim.Core.Syntax.Roles,
  Puyvim.Core.Text.Buffer,
  System.SysUtils;

// The first letters of the roles of each line; a dot for plain text
function Paint(const Language, Text: string): string;
begin
  Result := '';
  var Languages := TLanguages.Create;
  var Buffer := TBuffer.Create;
  Buffer.Load(Text.Split([#10]));
  var Highlighter := THighlighter.Create(Buffer, Languages.SyntaxOf(Language));
  try
    for var Line := 1 to Buffer.LineCount do
    begin
      if Line > 1 then
        Result := Result + #10;
      for var Role in Highlighter.RolesOf(Line) do
        if Role = TRole.Plain then
          Result := Result + '.'
        else
          Result := Result + Copy(RoleName(Role), 1, 1);
    end;
  finally
    Highlighter.Free;
    Buffer.Free;
    Languages.Free;
  end;
end;

[Test]
[TestCase('pascal', 'var X: Integer := $1F; // hi', 'kkk....ttttttt....nnn..ccccc')]
[TestCase('pascal', 'S := ''it''''s'' + #13;', '.....sssssss...sss.')]
[TestCase('pascal', '{ a'#10'b } end', 'ccc'#10'ccc.kkk')]
[TestCase('pascal', '{$R+} Foo(1)', 'ppppp.fff.n.')]
[TestCase('pascal', '{ x // y'#10'(* z } *) a', 'cccccccc'#10'cccccc.....')]
[TestCase('python', 'def f(x): return "a\"b" # c', 'kkk.f.....kkkkkk.ssssss.ccc')]
[TestCase('python', 's = """a'#10'b""" + 1', '....ssss'#10'ssss...n')]
[TestCase('python', '@a.b'#10'if x is None:', 'pppp'#10'kk...kk.cccc.')]
[TestCase('javascript', 'let a = `x${b + 1}y`;', 'kkk.....sspp....npss.')]
[TestCase('javascript', 'x = /a[/]b/g; y / 2 / 3', '....ssssssss......n...n')]
[TestCase('javascript', 'f({a: `${g({b: 1})}`}) // z', 'f.....sppf.....n..ps...cccc')]
[TestCase('typescript', 'const a: number = 1', 'kkkkk....tttttt...n')]
[TestCase('c', '#include <a.h>', 'pppppppp.sssss')]
[TestCase('c', 'int f(char *s) { return ''x''; }', 'ttt.f.tttt.......kkkkkk.sss...')]
[TestCase('rust', 'fn a<''b>() /* x /* y */ z */ -> u8', 'kk...pp....ccccccccccccccccc....tt')]
[TestCase('rust', 'let s = r#"a"b"#; vec![1]', 'kkk.....ssssssss..pppp.n.')]
[TestCase('go', 'func main() { x := "a" }', 'kkkk.ffff..........sss..')]
[TestCase('sh', 'if [ "$A" = 1 ]; then # x', 'kk...spps...n....kkkk.ccc')]
[TestCase('sh', 'echo a#b ''c''', 'ffff.....sss')]
[TestCase('sql', 'select a from t where b = ''c'' -- d', 'kkkkkk...kkkk...kkkkk.....sss.cccc')]
[TestCase('html', '<a href="x">b &amp; c</a>', 'tt.tttt.ssst..ccccc..tttt')]
[TestCase('html', '<script>if (a<b) {}</script><b>', 'tttttttt...........tttttttttttt')]
[TestCase('css', '.a { color: #fff; }', 'tt...ttttt..nnnn...')]
[
  TestCase(
    'markdown',
    '# Title'#10'- a `b` **c**'#10'```'#10'x'#10'```'#10'y',
    'ttttttt'#10'k...sss.eeeee'#10'sss'#10's'#10'sss'#10'.'
  )
]
[TestCase('json', '{"a": [1, "b", true]}', '.ttt...n..sss..cccc..')]
[TestCase('toml', '[a]'#10'b = "c" # d', 'ttt'#10't...sss.ccc')]
[TestCase('yaml', 'a: "b" # c'#10'- d: 1', 't..sss.ccc'#10'..t..n')]
[TestCase('ini', '[a]'#10'b=1 ; c', 'ttt'#10't.n.ccc')]
[TestCase('make', 'all: x'#10#9'@echo $(A)', 'ttt...'#10'.k.....pppp')]
[TestCase('dockerfile', 'FROM a AS b', 'kkkk...kk..')]
[TestCase('diff', '--- a'#10'+a'#10'-b', 'ttttt'#10'aa'#10'rr')]
[TestCase('gitcommit', 'Fix #12'#10'# c', '....nnn'#10'ccc')]
[TestCase('xml', '<a b="c"/><!-- d --><e>', 'tt.t.sssttccccccccccttt')]
procedure PaintsLanguages(const Language, Text, Expected: string);
begin
  Assert(Paint(Language, Text) = Expected);
end;

[Test]
procedure FindsTheLanguage;
begin
  var Languages := TLanguages.Create;
  try
    Assert(Languages.Detect('/a/b.pas', '') = 'pascal');
    Assert(Languages.Detect('/a/Makefile', '') = 'make');
    Assert(Languages.Detect('/a/Dockerfile.dev', '') = 'dockerfile');
    Assert(Languages.Detect('/a/run', '#!/usr/bin/env python3') = 'python');
    Assert(Languages.Detect('/a/run', '#!/bin/sh') = 'sh');
    Assert(Languages.Detect('/a/b.txt', '') = '');
    Languages.AddExtensions('pascal', ['pp', 'rops']);
    Assert(Languages.Detect('x.rops', '') = 'pascal');
    Languages.Add(
      'name = "own"'#10'extensions = ["own"]'#10'[words]'#10'keyword = "a b"',
      'own.toml'
    );
    Assert(Languages.Detect('x.own', '') = 'own');
    for var Name in Languages.Names do
      Assert(Languages.SyntaxOf(Name) <> nil);
  finally
    Languages.Free;
  end;
end;

[Test]
procedure LooksOnlyAtWhatHasChanged;
begin
  var Languages := TLanguages.Create;
  var Buffer := TBuffer.Create;
  var Lines: TArray<string> := nil;
  for var I := 1 to 1000 do
    Lines := Lines + ['x := ' + IntToStr(I) + ';'];
  Buffer.Load(Lines);
  var Highlighter := THighlighter.Create(Buffer, Languages.SyntaxOf('pascal'));
  try
    Highlighter.RolesOf(1000);
    Buffer.SetLine(10, 'y := 1;');
    Assert(Highlighter.LinesDone = 10);
    Highlighter.RolesOf(10);
    Assert(Highlighter.LinesDone > 1000);
    // A comment that stays open changes all lines after it
    Buffer.SetLine(10, '{ y');
    Assert(Highlighter.RolesOf(500)[0] = TRole.Comment);
    Buffer.InsertLines(20, ['}', 'new']);
    Assert(Highlighter.RolesOf(22)[0] = TRole.Plain);
    Assert(Highlighter.RolesOf(1002)[5] = TRole.Number);
    Assert(Highlighter.RolesOf(15)[0] = TRole.Comment);
    Buffer.DeleteLines(10, 1);
    Assert(Highlighter.RolesOf(15)[5] = TRole.Number);
    Assert(Highlighter.RolesOf(1001)[5] = TRole.Number);
  finally
    Highlighter.Free;
    Buffer.Free;
    Languages.Free;
  end;
end;

end.
