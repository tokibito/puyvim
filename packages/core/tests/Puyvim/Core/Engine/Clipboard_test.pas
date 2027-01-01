unit Puyvim.Core.Engine.Clipboard_test;

// 'clipboard'. What is expected comes from Vim 9.1 with a clipboard; the Vim of packages/compat has none.

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Support,
  Puyvim.Core.Text.Registers;

type
  TFakeClipboard = class(TRefObject, IClipboard)
  public
    Texts: array[Boolean] of TRegisterText;
    Writes: Integer;
    function TryRead(Primary: Boolean; out Text: TRegisterText): Boolean;
    procedure Write(Primary: Boolean; const Text: TRegisterText);
  end;

function TFakeClipboard.TryRead(Primary: Boolean; out Text: TRegisterText): Boolean;
begin
  Text := Texts[Primary];
  Result := not Text.IsEmpty;
end;

procedure TFakeClipboard.Write(Primary: Boolean; const Text: TRegisterText);
begin
  Texts[Primary] := Text;
  Inc(Writes);
end;

// Plus, star, the registers 0, 1 and -, and the text, after the keys
function After(const Option, Keys: string): string;
begin
  var Bench := TBench.Create;
  try
    Bench.Host.PutFile('/work/a.txt', 'one two'#10'second'#10);
    Bench.Open(['a.txt']);
    var Clipboard := TFakeClipboard.Create;
    Clipboard.Texts[False] := TRegisterText.OfChars('PLUS');
    Clipboard.Texts[True] := TRegisterText.OfChars('STAR');
    var Registers := Bench.Editor.Session.Registers;
    Registers.Clipboard := Clipboard;
    Registers.Write('0', TRegisterText.OfChars('n0'));
    Registers.Write('1', TRegisterText.OfChars('n1'));
    Registers.Write('-', TRegisterText.OfChars('small'));
    Bench.Feed(':set clipboard=' + Option + '<CR>' + Keys);
    Result := Clipboard.Texts[False].AsText + ';' + Clipboard.Texts[True].AsText + ';';
    for var Name in '01-' do
      Result := Result + Registers.Read(Name).AsText + ';';
    Result := (Result + Bench.Text).Replace(#10, '$');
  finally
    Bench.Free;
  end;
end;

[Test]
procedure SharesWithPlus;
begin
  Assert(After('', 'yy') = 'PLUS;STAR;one two$;n1;small;one two|second');
  Assert(After('unnamedplus', 'yy') = 'one two$;STAR;one two$;n1;small;one two|second');
  Assert(After('unnamedplus', 'dd') = 'one two$;STAR;n0;one two$;small;second');
  Assert(After('unnamedplus', 'x') = 'o;STAR;n0;n1;o;ne two|second');
  Assert(After('unnamedplus', 'p') = 'PLUS;STAR;n0;n1;small;oPLUSne two|second');
  Assert(After('unnamedplus', ':put<CR>') = 'PLUS;STAR;n0;n1;small;one two|PLUS|second');
  Assert(After('unnamedplus', 'vp') = 'o;STAR;n0;n1;o;PLUSne two|second');
  Assert(After('unnamedplus', 'yyp') = 'one two$;STAR;one two$;n1;small;one two|one two|second');
end;

[Test]
procedure SharesWithStar;
begin
  Assert(After('unnamed', 'yy') = 'PLUS;one two$;one two$;n1;small;one two|second');
  Assert(After('unnamed', 'p') = 'PLUS;STAR;n0;n1;small;oSTARne two|second');
  Assert(After('unnamed,unnamedplus', 'yy') = 'one two$;one two$;one two$;n1;small;one two|second');
  Assert(After('unnamed,unnamedplus', 'dd') = 'one two$;STAR;n0;one two$;small;second');
end;

[Test]
procedure LeavesNamedRegistersAlone;
begin
  Assert(After('unnamedplus', '""yy') = 'PLUS;STAR;one two$;n1;small;one two|second');
  Assert(After('unnamedplus', '"ayy') = 'PLUS;STAR;n0;n1;small;one two|second');
  Assert(After('unnamedplus', '"_dd') = 'PLUS;STAR;n0;n1;small;second');
  Assert(After('unnamedplus', '""p').EndsWith(';on0ne two|second'));
end;

[Test]
procedure WritesOnceForManyCommands;
begin
  var Bench := TBench.Create('[editor]'#10'clipboard = "unnamedplus"'#10);
  try
    var Clipboard := TFakeClipboard.Create;
    Bench.Editor.Session.Registers.Clipboard := Clipboard;
    Bench.Feed('ia<CR>a<CR>a<CR>b<Esc>:g/a/d<CR>');
    Assert(Bench.Text = 'b');
    Assert(Clipboard.Writes = 1);
    // Without the clipboard, the texts are still there
    Clipboard.Texts[False] := Default(TRegisterText);
    Bench.Feed('p');
    Assert(Bench.Text = 'b|a');
  finally
    Bench.Free;
  end;
end;

[Test]
procedure RefusesOtherItems;
begin
  var Bench := TBench.Create;
  try
    Bench.Feed(':set clipboard=autoselect<CR>');
    Assert(Bench.Message_.Contains('E474'));
    Bench.Feed(':set clipboard^=unnamed,unnamedplus<CR>');
    Assert(not Bench.Message_.Contains('E474'));
  finally
    Bench.Free;
  end;
end;

end.
