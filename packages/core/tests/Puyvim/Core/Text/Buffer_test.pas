unit Puyvim.Core.Text.Buffer_test;

interface

implementation

uses
  Puy.Testing,
  Puyvim.Core.Text.Buffer,
  Puyvim.Core.Text.Positions;

function AllOf(const Buffer: TBuffer): string;
begin
  Result := string.Join('|', Buffer.Slice(1, Buffer.LineCount));
end;

[Test]
procedure UndoesAndRedoes;
begin
  var Buffer := TBuffer.Create;
  try
    Buffer.Load(['a', 'b', 'c']);
    Assert(not Buffer.IsModified);
    Buffer.OnStep := function: TPos
    begin
      Result := TPos.At(2, 0)
    end;
    Buffer.SetLine(2, 'B');
    Buffer.InsertLines(2, ['x', 'y']);
    Buffer.CloseStep;
    Buffer.DeleteLines(1, 1);
    Assert(AllOf(Buffer) = 'B|x|y|c');
    Assert(Buffer.Undo.Done);
    Assert(AllOf(Buffer) = 'a|B|x|y|c');
    var Back := Buffer.Undo;
    Assert(AllOf(Buffer) = 'a|b|c');
    Assert(Back.Cursor.Line = 2);
    Assert(not Buffer.IsModified);
    Assert(not Buffer.Undo.Done);
    Assert(Buffer.Redo.Done and Buffer.Redo.Done and not Buffer.Redo.Done);
    Assert(AllOf(Buffer) = 'B|x|y|c');
  finally
    Buffer.Free;
  end;
end;

[Test]
procedure MovesMarks;
begin
  var Buffer := TBuffer.Create;
  try
    Buffer.Load(['a', 'b', 'c', 'd']);
    Buffer.Marks['a'] := TPos.At(3, 0);
    Buffer.Marks['b'] := TPos.At(2, 0);
    Buffer.InsertLines(0, ['new']);
    Assert(Buffer.Marks['a'].Line = 4);
    Buffer.CloseStep;
    Buffer.DeleteLines(3, 1);
    Assert(Buffer.Marks['a'].Line = 3);
    Assert(not Buffer.Marks['b'].IsSet);
    Buffer.Undo;
    Assert(Buffer.Marks['b'].Line = 3);
  finally
    Buffer.Free;
  end;
end;

[Test]
procedure AlwaysHasALine;
begin
  var Buffer := TBuffer.Create;
  try
    Buffer.Load(['a', 'b']);
    Buffer.DeleteLines(1, 2);
    Assert(Buffer.IsEmpty);
    Buffer.Undo;
    Assert(AllOf(Buffer) = 'a|b');
  finally
    Buffer.Free;
  end;
end;

end.
