unit Puyvim.Core.Engine.Mouse_test;

// The expected results are those of Vim 9.1 with `set mouse=nvi`.

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Engine.Editor,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Engine.MemoryHost,
  System.SysUtils;

type
  // Always the same place under the mouse
  TMouse = class(TRefObject, IFrontend)
  public
    X: Integer;
    Y: Integer;
    Action: Char;
    function ReadKey(TimeoutMs: Integer; out Key: Char): Boolean;
    function TakePaste: string;
    procedure RunInteractive(const Shell, Command: string);
    procedure Bell;
    procedure Suspend;
    function WasInterrupted: Boolean;
    function TakeMouse(out AX, AY: Integer; out AAction: Char): Boolean;
  end;

function TMouse.ReadKey(TimeoutMs: Integer; out Key: Char): Boolean;
begin
  Key := #0;
  Result := False;
end;

function TMouse.TakePaste: string;
begin
  Result := '';
end;

procedure TMouse.RunInteractive(const Shell, Command: string);
begin
end;

procedure TMouse.Bell;
begin
end;

procedure TMouse.Suspend;
begin
end;

function TMouse.WasInterrupted: Boolean;
begin
  Result := False;
end;

function TMouse.TakeMouse(out AX, AY: Integer; out AAction: Char): Boolean;
begin
  AX := X;
  AY := Y;
  AAction := Action;
  Result := True;
end;

[Test]
[TestCase('normal', '<Mouse>x', 2, 1, 'one|tw|  three')]
[TestCase('insert', 'i<Mouse>x<Esc>', 2, 1, 'one|twxo|  three')]
[TestCase('behind the line', 'i<Mouse>x<Esc>', 30, 1, 'one|twox|  three')]
[TestCase('replace', 'R<Mouse>x<Esc>', 1, 1, 'one|txo|  three')]
[TestCase('a step of its own', 'ia<Mouse>x<Esc>u', 1, 1, 'aone|two|  three')]
[TestCase('repeated', 'ia<Mouse>x<Esc>k.', 1, 1, 'axone|txwo|  three')]
[TestCase('an indent without text', ':set ai<CR>Go<Mouse>x<Esc>', 1, 0, 'oxne|two|  three|')]
[TestCase('another window', ':split<CR>i<Mouse>x<Esc>', 1, 12, 'one|txwo|  three')]
procedure ClicksMoveTheCursor(const Name, Keys: string; X, Y: Integer; const Expected: string);
begin
  var Mouse := TMouse.Create;
  var Frontend: IFrontend := Mouse;
  Mouse.X := X;
  Mouse.Y := Y;
  Mouse.Action := 'p';
  var Host := TMemoryHost.Create;
  Host.PutFile('/work/a.txt', 'one'#10'two'#10'  three'#10);
  var Editor := TEditor.Create(Host, Frontend);
  try
    Editor.LoadSettings('');
    var What := Default(TOpening);
    What.Paths := ['a.txt'];
    Editor.Open(What);
    Editor.Feed(ParseKeys(Keys.Replace('<Mouse>', KeyMouse)));
    var Document := Editor.Session.Document;
    Assert(string.Join('|', Document.Slice(1, Document.LineCount)) = Expected);
  finally
    Editor.Free;
  end;
end;

end.
