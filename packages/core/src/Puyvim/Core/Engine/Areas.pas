unit Puyvim.Core.Engine.Areas;

// The text that an operator works on: characters, lines or a block.

interface

uses
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Positions,
  Puyvim.Core.Text.Registers;

type
  TArea = record
    Kind: TRegisterKind;
    First: TPos;
    // Behind the last character. For lines only Line counts, which is the last one
    Stop: TPos;
    // The line break behind the last character belongs to it
    HasBreak: Boolean;
    // The cells of a block, both included
    FirstCell: Integer;
    LastCell: Integer;
    ToEnd: Boolean;
    // The motion had its last character in it. Matters only when there is none
    WasInclusive: Boolean;
    function LineCount: Integer;
  end;

  // What a block has of one line. Tabs and wide characters that are in it only in part become blanks
  TBlockPiece = record
    Before: string;
    Middle: string;
    After: string;
    // The line ends before the block starts
    IsShort: Boolean;
  end;

function AreaOfLines(First, Last: Integer): TArea;
function AreaOfChars(const First, Stop: TPos): TArea;
function AreaOfVisual(const Session: TSession): TArea;
function BlockPiece(const Session: TSession; Line: Integer; const Area: TArea): TBlockPiece;
function TextOf(const Session: TSession; const Area: TArea): TRegisterText;
// Leaves the cursor where the text was
procedure RemoveArea(const Session: TSession; const Area: TArea);
// Replaces each piece of the text with what Change makes of it
type
  TTextChange = reference to function(const Text: string): string;

procedure ChangeArea(const Session: TSession; const Area: TArea; const Change: TTextChange);

implementation

uses
  Puyvim.Core.Chars.Widths,
  System.Math,
  System.SysUtils;

function TArea.LineCount: Integer;
begin
  Result := Stop.Line - First.Line + 1;
end;

function AreaOfLines(First, Last: Integer): TArea;
begin
  Result := Default(TArea);
  Result.Kind := TRegisterKind.Lines;
  Result.First := TPos.At(First, 0);
  Result.Stop := TPos.At(Last, 0);
end;

function AreaOfChars(const First, Stop: TPos): TArea;
begin
  Result := Default(TArea);
  Result.First := First;
  Result.Stop := Stop;
end;

function AreaOfVisual(const Session: TSession): TArea;
begin
  Result := Default(TArea);
  Session.VisualRange(Result.First, Result.Stop);
  case Session.Visual.Kind of
    TVisualKind.Lines:
    begin
      var Line := Session.Window.Cursor.Line;
      Result := AreaOfLines(Result.First.Line, Result.Stop.Line);
      // Upwards, the cursor keeps its column
      if Line < Session.Visual.Start.Line then
        Result.First.Col := Session.Window.Cursor.Col;
    end;
    TVisualKind.Block:
    begin
      Result.Kind := TRegisterKind.Block;
      Session.BlockCells(Result.FirstCell, Result.LastCell);
      Result.ToEnd := Session.Visual.ToEnd;
    end;
  else
    begin
      var Text := Session.Document.LineAt(Result.Stop.Line);
      if Result.Stop.Col >= Length(Text) then
      begin
        Result.Stop.Col := Length(Text);
        Result.HasBreak := True;
      end
      else
        Result.Stop.Col := NextCol(Text, Result.Stop.Col);
    end;
  end;
end;

function BlockPiece(const Session: TSession; Line: Integer; const Area: TArea): TBlockPiece;
begin
  Result := Default(TBlockPiece);
  var Text := Session.Document.LineAt(Line);
  var TabWidth := Session.Document.Options.TabWidth;
  var Col := 0;
  var Cell := 0;
  // The character that covers the first cell
  var Width := 0;
  while Col < Length(Text) do
  begin
    Width := Session.Widths.CharWidth(Text, Col, Cell, TabWidth);
    if Cell + Width > Area.FirstCell then
      Break;
    Inc(Cell, Width);
    Inc(Col, CharLength(Text, Col));
  end;
  if Col >= Length(Text) then
  begin
    Result.Before := Text;
    Result.IsShort := True;
    // In a register, it is as wide as the block
    if (Cell < Area.FirstCell) and not Area.ToEnd then
      Result.Middle := StringOfChar(' ', Area.LastCell - Area.FirstCell + 1);
    Exit;
  end;
  Result.Before := Copy(Text, 1, Col);
  if Area.ToEnd then
  begin
    Result.Before := Result.Before + StringOfChar(' ', Area.FirstCell - Cell);
    if Cell < Area.FirstCell then
      Result.Middle := StringOfChar(' ', Cell + Width - Area.FirstCell) +
          Text.Substring(Col + CharLength(Text, Col))
    else
      Result.Middle := Text.Substring(Col);
    Exit;
  end;
  if Cell < Area.FirstCell then
  begin
    Result.Before := Result.Before + StringOfChar(' ', Area.FirstCell - Cell);
    Result.Middle := StringOfChar(' ', Min(Cell + Width, Area.LastCell + 1) - Area.FirstCell);
    Inc(Cell, Width);
    Inc(Col, CharLength(Text, Col));
    if Cell > Area.LastCell + 1 then
    begin
      Result.After := StringOfChar(' ', Cell - Area.LastCell - 1) + Text.Substring(Col);
      Exit;
    end;
  end;
  while (Col < Length(Text)) and (Cell <= Area.LastCell) do
  begin
    Width := Session.Widths.CharWidth(Text, Col, Cell, TabWidth);
    if Cell + Width > Area.LastCell + 1 then
    begin
      Result.Middle := Result.Middle + StringOfChar(' ', Area.LastCell + 1 - Cell);
      Result.After := StringOfChar(' ', Cell + Width - Area.LastCell - 1) +
          Text.Substring(Col + CharLength(Text, Col));
      Exit;
    end;
    Result.Middle := Result.Middle + Copy(Text, Col + 1, CharLength(Text, Col));
    Inc(Cell, Width);
    Inc(Col, CharLength(Text, Col));
  end;
  Result.After := Text.Substring(Col);
end;

function TextOf(const Session: TSession; const Area: TArea): TRegisterText;
begin
  Result := Default(TRegisterText);
  Result.Kind := Area.Kind;
  var Document := Session.Document;
  Result.Lines := Document.Slice(Area.First.Line, Area.Stop.Line);
  case Area.Kind of
    TRegisterKind.Chars:
    begin
      var Last := High(Result.Lines);
      Result.Lines[Last] := Copy(Result.Lines[Last], 1, Area.Stop.Col);
      Result.Lines[0] := Result.Lines[0].Substring(Area.First.Col);
      if Area.HasBreak then
        Result.Lines := Result.Lines + [''];
    end;
    TRegisterKind.Block:
    begin
      Result.Width := Area.LastCell - Area.FirstCell + 1;
      if Area.ToEnd then
        Result.Width := 0;
      for var I := 0 to High(Result.Lines) do
      begin
        Result.Lines[I] := BlockPiece(Session, Area.First.Line + I, Area).Middle;
        if Area.ToEnd then
          Result.Width := Max(Result.Width, Session.Widths.TextWidth(Result.Lines[I]));
      end;
    end;
  end;
end;

procedure RemoveArea(const Session: TSession; const Area: TArea);
begin
  var Document := Session.Document;
  case Area.Kind of
    TRegisterKind.Lines:
    begin
      Document.DeleteLines(Area.First.Line, Area.LineCount);
      Session.Window.Cursor := TPos.At(Min(Area.First.Line, Document.LineCount), 0);
    end;
    TRegisterKind.Block:
    begin
      for var Line := Area.First.Line to Area.Stop.Line do
      begin
        var Piece := BlockPiece(Session, Line, Area);
        if not Piece.IsShort then
          Document.SetLine(Line, Piece.Before + Piece.After);
      end;
      Session.Window.Cursor := TPos.At(
        Area.First.Line,
        Session.ColAt(Area.First.Line, Area.FirstCell)
      );
    end;
  else
    begin
      var Text := Copy(Document.LineAt(Area.First.Line), 1, Area.First.Col);
      var LastLine := Area.Stop.Line;
      if Area.HasBreak and (LastLine < Document.LineCount) then
      begin
        Inc(LastLine);
        Text := Text + Document.LineAt(LastLine);
      end
      else
        Text := Text + Document.LineAt(LastLine).Substring(Area.Stop.Col);
      Document.ReplaceLines(Area.First.Line, LastLine - Area.First.Line + 1, [Text]);
      Session.Window.Cursor := Area.First;
    end;
  end;
end;

procedure ChangeArea(const Session: TSession; const Area: TArea; const Change: TTextChange);
begin
  var Document := Session.Document;
  for var Line := Area.First.Line to Area.Stop.Line do
  begin
    var Text := Document.LineAt(Line);
    var New := '';
    case Area.Kind of
      TRegisterKind.Lines:
        New := Change(Text);
      TRegisterKind.Block:
      begin
        // The characters stay as they are, so tabs are not split here
        var First := Session.ColAt(Line, Area.FirstCell);
        var Stop := Length(Text);
        if not Area.ToEnd then
        begin
          Stop := Session.ColAt(Line, Area.LastCell);
          Stop := Stop + CharLength(Text, Stop);
        end;
        New := Copy(Text, 1, First) + Change(Copy(Text, First + 1, Stop - First)) +
            Text.Substring(Stop);
      end;
    else
      begin
        var First := 0;
        var Stop := Length(Text);
        if Line = Area.First.Line then
          First := Area.First.Col;
        if Line = Area.Stop.Line then
          Stop := Area.Stop.Col;
        New := Copy(Text, 1, First) + Change(Copy(Text, First + 1, Stop - First)) +
            Text.Substring(Stop);
      end;
    end;
    if New <> Text then
      Document.SetLine(Line, New);
  end;
end;

end.
