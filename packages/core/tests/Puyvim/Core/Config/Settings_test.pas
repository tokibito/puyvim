unit Puyvim.Core.Config.Settings_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Config.Colors,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Config.Settings,
  Puyvim.Core.Support,
  Puyvim.Core.Syntax.Roles,
  System.IOUtils,
  System.SysUtils;

// The example of the requirements
function Example: string;
begin
  var Path := 'docs/REQUIREMENTS.md';
  if not TFile.Exists(Path) then
    Path := '../../docs/REQUIREMENTS.md';
  Result := TFile.ReadAllText(Path);
  Result := Result.Substring(Result.IndexOf('```toml') + 8);
  Result := Result.Substring(0, Result.IndexOf('```'));
end;

[Test]
procedure TakesTheExampleOfTheRequirements;
begin
  var Bench := TBench.Create(Example);
  try
    Assert(string.Join(#10, Bench.Editor.Settings.Problems.ToArray) = '');
    Bench.Host.PutFile('/work/a.pp', 'begin'#10'end.'#10);
    Bench.Host.PutFile('/work/b.py', 'x = 1'#10);
    Bench.Host.PutFile('/work/c.txt', 'text'#10);
    Bench.Open(['a.pp', 'b.py', 'c.txt']);
    var Options := Bench.Editor.Session.Document.Options;
    Assert(Options.Text(TOption.Filetype) = 'pascal');
    Assert(
      (Options.TabWidth = 2) and (Options.IndentWidth = 2) and Options.Flag(TOption.Expandtab)
    );
    Bench.Feed(':b b.py<CR>');
    // The settings for all files are weaker than the standard ones for the language, but stronger than the rest
    Assert(Bench.Editor.Session.Document.Options.IndentWidth = 2);
    Bench.Feed(':tabe c.txt<CR>');
    Assert(Bench.Editor.Session.Tabs.IndexOf(Bench.Editor.Session.TabPage) = 1);
    Bench.Feed('<Tab>');
    Assert(Bench.Editor.Session.Tabs.IndexOf(Bench.Editor.Session.TabPage) = 0);
    Bench.Feed('<S-Tab>');
    Assert(Bench.Editor.Session.Tabs.IndexOf(Bench.Editor.Session.TabPage) = 1);
    Bench.Feed(';;');
    Assert(Bench.Editor.Session.Overlay <> nil);
    Assert(Bench.Editor.Session.Widths.TextWidth('…') = 2);
  finally
    Bench.Free;
  end;
end;

[Test]
procedure TellsMistakesWithTheirLines;
begin
  var Settings := TSettings.Create;
  try
    Settings.Read(
      string.Join(
        #10,
        [
          '[editor]',
          'tab_width = "x"',
          'indent_width = 3',
          'nothing = 1',
          '[display]',
          'ambiguous_width = "wide"',
          'cursor_line = = 1',
          'wrap = false',
          '[else]',
          'a = 1',
          '[keymap.normal]',
          '"<Foo>" = "x"',
          '"a" = "b"',
          '[file]',
          'final_newline = "x"'
        ]
      ),
      'c.toml'
    );
    var All := string.Join(#10, Settings.Problems.ToArray);
    Assert(All.Contains('c.toml:2: editor.tab_width: has to be a number'));
    Assert(All.Contains('c.toml:4: editor.nothing: unknown item'));
    Assert(All.Contains('c.toml:6: display.ambiguous_width'));
    Assert(All.Contains('c.toml:7: '));
    Assert(All.Contains('c.toml:9: else: unknown section'));
    Assert(All.Contains('c.toml:12: keymap.normal.<Foo>: there is no key <Foo>'));
    Assert(All.Contains('c.toml:15: file.final_newline'));
    Assert(Settings.Problems.Count = 7);
    // The rest holds
    var Value := '';
    Assert(Settings.Values.TryGet(TOption.Shiftwidth, Value) and (Value = '3'));
    Assert(Settings.Values.TryGet(TOption.Wrap, Value) and (Value = '0'));
    Assert(Settings.Mapped.Count = 1);
  finally
    Settings.Free;
  end;
end;

[Test]
procedure KeepsTheOrderOfTheLayers;
begin
  var Bench := TBench.Create(
    '[editor]'#10'indent_width = 3'#10'[filetype.python]'#10'indent_width = 5'
  );
  try
    Bench.Host.PutFile('/work/a.py', 'x'#10);
    Bench.Host.PutFile('/work/a.go', 'x'#10);
    Bench.Host.PutFile('/work/Makefile', 'x'#10);
    Bench.Open(['a.py']);
    Assert(Bench.Editor.Session.Document.Options.IndentWidth = 5);
    Bench.Feed(':set sw=7<CR>:e a.go<CR>');
    Assert(Bench.Editor.Session.Document.Options.IndentWidth = 7);
    Bench.Feed(':setl sw=9<CR>:e Makefile<CR>');
    Assert(Bench.Editor.Session.Document.Options.IndentWidth = 7);
    Assert(not Bench.Editor.Session.Document.Options.Flag(TOption.Expandtab));
  finally
    Bench.Free;
  end;
end;

[Test]
procedure TheStandardColorsCanBeRead;
begin
  for var IsLight in [False, True] do
  begin
    var Scheme := TColorScheme.Standard(IsLight);
    Assert(Scheme.IsLight = IsLight);
    var Plain := Scheme.StyleOf(TRole.Plain);
    var Bar := Scheme.StyleOfMark(TMark.CursorLine).Background;
    for var Role := Low(TRole) to High(TRole) do
    begin
      var Style := Scheme.StyleOf(Role);
      Assert(Contrast(Style.Foreground, Style.Background) >= 4.5);
      if Style.Background = Plain.Background then
        Assert(Contrast(Style.Foreground, Bar) >= 4.5);
    end;
    var Found := Scheme.StyleOfMark(TMark.Found);
    Assert((Contrast(Found.Foreground, Found.Background) >= 4.5) and Found.Underline);
    var Selected := Scheme.StyleOfMark(TMark.Selected);
    Assert(Contrast(Plain.Foreground, Selected.Background) >= 4.5);
  end;
end;

[Test]
procedure FindsTheNearestColors;
begin
  Assert(ToPalette256($000000) = 16);
  Assert(ToPalette256($FFFFFF) = 231);
  Assert(ToPalette256($5F87AF) = 67);
  Assert(ToPalette16($FF0000) = 9);
end;

[Test]
procedure UsesOwnSchemes;
begin
  var Bench := TBench.Create;
  Bench.Host.PutFile(
    '/config/colors/own.toml',
    '[palette]'#10'a = "#112233"'#10'[roles]'#10'plain = { fg = "a", bg = "#FFFFFF" }'
  );
  Bench.Host.PutFile('/config/colors/bad.toml', '[roles]'#10'plain = "nothing"');
  var Second := TBench.CreateOn(Bench.Host, '');
  try
    Second.Feed(':colorscheme own<CR>');
    Assert(Second.Editor.Colors.StyleOf(TRole.Comment).Foreground = $112233);
    Second.Feed(':colorscheme bad<CR>');
    Assert(Second.Message_.Contains('`nothing`'));
    Second.Feed(':colorscheme no<CR>');
    Assert(Second.Message_.StartsWith('E185:'));
  finally
    Second.Free;
    Bench.Free;
  end;
end;

end.
