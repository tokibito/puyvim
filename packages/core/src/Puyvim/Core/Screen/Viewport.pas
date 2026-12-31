unit Puyvim.Core.Screen.Viewport;

// Which lines of its buffer a window shows.

interface

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Screen.Windows;

// The columns for the line numbers
function NumberWidth(const Window: TWindow): Integer;
function TextWidth(const Window: TWindow): Integer;
// The rows of the screen that a line takes
function RowsOf(const Window: TWindow; const Widths: TCharWidths; Line: Integer): Integer;
// The last line that is there as a whole; not less than the first one
function LastShown(const Window: TWindow; const Widths: TCharWidths): Integer;
// The first line to show so that Line is the last one
function TopFor(const Window: TWindow; const Widths: TCharWidths; Line, Rows: Integer): Integer;
// Moves the window until it shows the cursor
procedure ShowCursor(const Window: TWindow; const Widths: TCharWidths);
// Moves the cursor into what the window shows
procedure KeepCursorInside(const Window: TWindow; const Widths: TCharWidths);

implementation

uses
  Puyvim.Core.Config.Options,
  System.Math,
  System.SysUtils;

function NumberWidth(const Window: TWindow): Integer;
begin
  if not Window.Options.Flag(TOption.Number) and
      not Window.Options.Flag(TOption.Relativenumber) then
    Exit(0);
  Result := Max(
    Window.Options.Number(TOption.Numberwidth),
    Length(IntToStr(Window.Document.LineCount)) + 1
  );
end;

function TextWidth(const Window: TWindow): Integer;
begin
  Result := Max(1, Window.Width - NumberWidth(Window));
end;

function RowsOf(const Window: TWindow; const Widths: TCharWidths; Line: Integer): Integer;
begin
  Result := 1;
  if not Window.Options.Flag(TOption.Wrap) then
    Exit;
  var Text := Window.Document.LineAt(Line);
  var Columns := TextWidth(Window);
  // Not even tabs and wide characters could fill the row
  if Length(Text) * 2 <= Columns then
  begin
    if Text.IndexOf(#9) < 0 then
      Exit;
  end;
  // More rows than the window has are all the same
  var Enough := Columns * (Window.Height + 1);
  if Length(Text) > Enough then
    Text := Text.Substring(0, Enough);
  Result := Max(
    1,
    (Widths.CellOf(Text, Length(Text), Window.Document.Options.TabWidth) + Columns - 1) div Columns
  );
end;

function LastShown(const Window: TWindow; const Widths: TCharWidths): Integer;
begin
  Result := Window.Top;
  var Rows := RowsOf(Window, Widths, Result);
  while Result < Window.Document.LineCount do
  begin
    Inc(Rows, RowsOf(Window, Widths, Result + 1));
    if Rows > Window.Height then
      Break;
    Inc(Result);
  end;
end;

function TopFor(const Window: TWindow; const Widths: TCharWidths; Line, Rows: Integer): Integer;
begin
  Result := Line;
  var Used := RowsOf(Window, Widths, Line);
  while Result > 1 do
  begin
    Inc(Used, RowsOf(Window, Widths, Result - 1));
    if Used > Rows then
      Break;
    Dec(Result);
  end;
end;

function Margin(const Window: TWindow): Integer;
begin
  Result := Min(Window.Options.Number(TOption.Scrolloff), (Window.Height - 1) div 2);
end;

// The line in the middle, but no empty rows below the last line
function MiddleTop(const Window: TWindow; const Widths: TCharWidths; Line: Integer): Integer;
begin
  Result := Min(
    TopFor(Window, Widths, Line, (Window.Height + 1) div 2),
    TopFor(Window, Widths, Window.Document.LineCount, Window.Height)
  );
end;

procedure ShowCursor(const Window: TWindow; const Widths: TCharWidths);
begin
  var Count := Window.Document.LineCount;
  Window.Top := EnsureRange(Window.Top, 1, Count);
  var Line := Window.Cursor.Line;
  var Keep := Margin(Window);
  if (Window.PinnedTop = Window.Top) and (Window.PinnedLine = Line) then
    Keep := 0;
  var Wanted := Max(1, Line - Keep);
  if Wanted < Window.Top then
  begin
    // Far away: the cursor goes to the middle
    if Window.Top - Wanted >= Window.Height div 2 - 1 then
      Window.Top := MiddleTop(Window, Widths, Line)
    else
      Window.Top := Wanted;
  end
  else
  begin
    var Last := Min(Count, Line + Keep);
    if (Last > Window.Top + Window.Height - 1) or (Last > LastShown(Window, Widths)) then
    begin
      if Last - (Window.Top + Window.Height - 1) >= Window.Height - 1 then
        Window.Top := MiddleTop(Window, Widths, Line)
      else
        Window.Top := Max(Window.Top, Min(Line, TopFor(Window, Widths, Last, Window.Height)));
      if LastShown(Window, Widths) < Last then
        Window.Top := Min(Line, TopFor(Window, Widths, Last, Window.Height));
    end;
  end;
  var Columns := TextWidth(Window);
  var Text := Window.Document.LineAt(Line);
  Window.Skip := 0;
  if Window.Options.Flag(TOption.Wrap) then
  begin
    Window.Left := 0;
    if RowsOf(Window, Widths, Line) > Window.Height then
    begin
      // The line alone fills the window: the row of the cursor has to be there
      Window.Top := Line;
      var Row := Widths.CellOf(Text, Window.Cursor.Col, Window.Document.Options.TabWidth) div
          Columns;
      if Row >= Window.Height then
        Window.Skip := Row - Window.Height div 2;
    end;
    Exit;
  end;
  var TabWidth := Window.Document.Options.TabWidth;
  var Cell := Widths.CellOf(Text, Window.Cursor.Col, TabWidth);
  var Final := Cell + Max(1, Widths.CharWidth(Text, Window.Cursor.Col, Cell, TabWidth)) - 1;
  if (Cell < Window.Left) or (Final >= Window.Left + Columns) then
  begin
    var Step := Window.Options.Number(TOption.Sidescroll);
    if (Step = 0) or (Cell < Window.Left - Columns) or (Final >= Window.Left + 2 * Columns) then
      Window.Left := Max(0, Cell - Columns div 2)
    else if Cell < Window.Left then
      Window.Left := Cell
    else
      Window.Left := Final - Columns + 1;
  end;
end;

procedure KeepCursorInside(const Window: TWindow; const Widths: TCharWidths);
begin
  var Keep := Margin(Window);
  var Count := Window.Document.LineCount;
  var First := Window.Top;
  if First > 1 then
    Inc(First, Keep);
  var Last := LastShown(Window, Widths);
  if Last < Count then
    Dec(Last, Keep);
  if Window.Cursor.Line < First then
    Window.Cursor.Line := Min(First, Count)
  else if Window.Cursor.Line > Last then
    Window.Cursor.Line := Max(Last, Window.Top);
end;

end.
