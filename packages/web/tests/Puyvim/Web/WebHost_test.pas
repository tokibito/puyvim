unit Puyvim.Web.WebHost_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Engine.Editor,
  Puyvim.Core.Engine.Host,
  Puyvim.Web.WebHost;

[Test]
procedure HasTheSamples;
begin
  var Host := TWebHost.Create;
  Assert(Host.FileText('/home/demo/welcome.md').Contains('puyvim'));
  Assert(Host.HasFile('/home/demo/.config/puyvim/config.toml'));
  Assert(Host.ListFolder('/home/demo')[0] = '.config/');
end;

[Test]
procedure ResolvesPaths;
begin
  var Host := TWebHost.Create;
  Assert(Host.FullPath('a.txt') = '/home/demo/a.txt');
  Assert(Host.FullPath('../other/./b.txt') = '/home/other/b.txt');
  Assert(Host.FullPath('~/c.txt') = '/home/demo/c.txt');
  Assert(Host.FullPath('/../..') = '/');
end;

[Test]
procedure KeepsTheTextWithoutCommands;
begin
  var Host := TWebHost.Create;
  var Editor := TEditor.Create(Host, nil);
  try
    Editor.LoadSettings('');
    var Opening := Default(TOpening);
    Opening.Paths := ['hello.pas'];
    Editor.Open(Opening);
    var Before := Editor.Session.Document.LineCount;
    Editor.Feed(':%!sort'#13);
    Assert(Editor.Session.Document.LineCount = Before);
    Editor.Feed(':r !date'#13':w !cat'#13);
    Assert(Editor.Session.Document.LineCount = Before);
    Assert(not Editor.Session.HasQuit);
  finally
    Editor.Free;
  end;
end;

end.
