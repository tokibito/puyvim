unit Puyvim.Core.Screen.View;

// What is on the screen: cells with the text and the role of each. The colors and the way to draw are up to the program.

interface

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Colors,
  Puyvim.Core.Engine.Files,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Screen.Windows,
  Puyvim.Core.Syntax.Roles,
  Puyvim.Core.Text.Documents;

type
  TCellMarks = set of TMark;

  TCell = record
    // One character with those combined with it; '' for the second half of a wide one
    Text: string;
    Role: TRole;
    Marks: TCellMarks;
  end;

  TCursorShape = (Block, Bar, Underline);

  TFrame = record
    Width: Integer;
    Height: Integer;
    // Line after line
    Cells: TArray<TCell>;
    CursorX: Integer;
    CursorY: Integer;
    CursorShape: TCursorShape;
    HasCursor: Boolean;
    procedure Reset(AWidth, AHeight: Integer);
    procedure Put(
      X, Y: Integer;
      const Text: string;
      Role: TRole;
      const Widths: TCharWidths;
      Limit: Integer
    );
    procedure FillRow(X, Y, Count: Integer; Role: TRole);
    // For tests
    function RowText(Y: Integer): string;
  end;

  // The roles of the characters of a line, from the syntax. Empty when there is none
  TRoleSource = reference to function(const Document: TDocument; Line: Integer): TArray<TRole>;

  TView = class
  private
    FSession: TSession;
    FFiles: TFiles;
    FFrame: TFrame;
    procedure DrawWindow(const Window: TWindow; IsCurrent: Boolean);
    function DrawLine(const Window: TWindow; Line, Y, Rows: Integer; IsCurrent: Boolean): Integer;
    procedure DrawStatus(const Window: TWindow; IsCurrent: Boolean);
    procedure DrawTabs;
    procedure DrawBottom;
    procedure DrawListing;
    procedure DrawOverlay;
    procedure DrawCompletion;
    procedure MarkMatches(const Window: TWindow; Line: Integer; var Marks: TArray<TCellMarks>);
    procedure MarkSelection(
      const Window: TWindow;
      Line: Integer;
      var Marks: TArray<TCellMarks>;
      out PastEnd: Boolean
    );
    function PositionText(const Window: TWindow): string;
    function ModeText: string;
  public
    OnRoles: TRoleSource;
    constructor Create(const Session: TSession; const Files: TFiles);
    // The frame is overwritten by the next call
    function Compose: TFrame;
  end;

implementation

uses
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Words,
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Regex.Syntax,
  Puyvim.Core.Screen.Viewport,
  Puyvim.Core.Text.Positions,
  System.Math,
  System.SysUtils;

{ TFrame }

procedure TFrame.Reset(AWidth, AHeight: Integer);
begin
  Width := AWidth;
  Height := AHeight;
  SetLength(Cells, 0);
  SetLength(Cells, Width * Height);
  var Blank := Default(TCell);
  Blank.Text := ' ';
  for var I := 0 to High(Cells) do
    Cells[I] := Blank;
end;

procedure TFrame.Put(
  X, Y: Integer;
  const Text: string;
  Role: TRole;
  const Widths: TCharWidths;
  Limit: Integer
);
begin
  if (Y < 0) or (Y >= Height) then
    Exit;
  Limit := Min(Limit, Width);
  var Col := 0;
  while Col < Length(Text) do
  begin
    var Next := NextCol(Text, Col);
    var Piece := Copy(Text, Col + 1, Next - Col);
    if Piece < ' ' then
      Piece := ' ';
    var Count := Max(1, Widths.CodePointWidth(CodePointAt(Piece, 0)));
    if X + Count > Limit then
      Exit;
    Cells[Y * Width + X].Text := Piece;
    Cells[Y * Width + X].Role := Role;
    Cells[Y * Width + X].Marks := [];
    if Count = 2 then
    begin
      Cells[Y * Width + X + 1].Text := '';
      Cells[Y * Width + X + 1].Role := Role;
      Cells[Y * Width + X + 1].Marks := [];
    end;
    Inc(X, Count);
    Col := Next;
  end;
end;

procedure TFrame.FillRow(X, Y, Count: Integer; Role: TRole);
begin
  if (Y < 0) or (Y >= Height) then
    Exit;
  for var I := X to Min(Width, X + Count) - 1 do
  begin
    Cells[Y * Width + I].Text := ' ';
    Cells[Y * Width + I].Role := Role;
    Cells[Y * Width + I].Marks := [];
  end;
end;

function TFrame.RowText(Y: Integer): string;
begin
  Result := '';
  for var X := 0 to Width - 1 do
    Result := Result + Cells[Y * Width + X].Text;
  Result := Result.TrimRight([' ']);
end;

{ TView }

constructor TView.Create(const Session: TSession; const Files: TFiles);
begin
  inherited Create;
  FSession := Session;
  FFiles := Files;
end;

procedure TView.MarkMatches(const Window: TWindow; Line: Integer; var Marks: TArray<TCellMarks>);
begin
  var ShowsAll := FSession.Options.Flag(TOption.Hlsearch) and FSession.ShowsMatches and
      (FSession.Search.Text <> '');
  if ShowsAll and (Length(Marks) < 5000) then
    try
      var Pattern := FSession.Compile(FSession.Search.Text);
      Pattern.MaxSteps := 100000;
      var Match := Default(TMatch);
      var Col := 0;
      while Pattern.FindInLine(Window.Document, Line, Col, Match) do
      begin
        var Stop := Match.Whole.Last.Col;
        if Match.Whole.Last.Line > Line then
          Stop := Length(Marks);
        for var I := Match.Whole.First.Col to Min(Stop, Length(Marks)) - 1 do
          Include(Marks[I], TMark.Found);
        Col := Max(Stop, Col + 1);
        if Col >= Length(Marks) then
          Break;
      end;
    except
      // A pattern that takes too long is just not shown
      on EPatternError do
        Exit;
      on EEditorError do
        Exit;
    end;
  if FSession.HasPreview and (Window = FSession.Window) then
  begin
    var Whole := FSession.Preview.Whole;
    if (Line >= Whole.First.Line) and (Line <= Whole.Last.Line) then
    begin
      var First := 0;
      var Stop := Length(Marks);
      if Line = Whole.First.Line then
        First := Whole.First.Col;
      if Line = Whole.Last.Line then
        Stop := Min(Stop, Whole.Last.Col);
      for var I := First to Stop - 1 do
        Include(Marks[I], TMark.FoundNow);
    end;
  end;
end;

procedure TView.MarkSelection(
  const Window: TWindow;
  Line: Integer;
  var Marks: TArray<TCellMarks>;
  out PastEnd: Boolean
);
begin
  PastEnd := False;
  if not FSession.Visual.IsActive or (Window <> FSession.Window) then
    Exit;
  var First := Default(TPos);
  var Last := Default(TPos);
  FSession.VisualRange(First, Last);
  if (Line < First.Line) or (Line > Last.Line) then
    Exit;
  var From := 0;
  var Stop := Length(Marks);
  case FSession.Visual.Kind of
    TVisualKind.Lines:
      PastEnd := Length(Marks) = 0;
    TVisualKind.Block:
    begin
      var FirstCell := 0;
      var LastCell := 0;
      FSession.BlockCells(FirstCell, LastCell);
      var Text := Window.Document.LineAt(Line);
      From := FSession.ColAt(Line, FirstCell);
      if not FSession.Visual.ToEnd then
      begin
        var LastOne := FSession.ColAt(Line, LastCell);
        Stop := LastOne + CharLength(Text, LastOne);
      end;
    end;
  else
    begin
      if Line = First.Line then
        From := First.Col;
      if Line = Last.Line then
        Stop := NextCol(Window.Document.LineAt(Line), Last.Col);
      PastEnd := (Line < Last.Line) or (Last.Col >= Length(Marks));
    end;
  end;
  for var I := From to Min(Stop, Length(Marks)) - 1 do
    Include(Marks[I], TMark.Selected);
end;

// Draws one line of the buffer and gives the number of rows. Rows is how many there are at most
function TView.DrawLine(const Window: TWindow; Line, Y, Rows: Integer; IsCurrent: Boolean): Integer;
begin
  var Document := Window.Document;
  var Text := Document.LineAt(Line);
  var Gutter := NumberWidth(Window);
  var Columns := TextWidth(Window);
  var Wraps := Window.Options.Flag(TOption.Wrap);
  var IsCursorLine := Line = Window.Cursor.Line;
  var HasBar := IsCursorLine and Window.Options.Flag(TOption.Cursorline);
  Result := Min(Rows, RowsOf(Window, FSession.Widths, Line));
  if Gutter > 0 then
  begin
    var Shown := Line;
    if Window.Options.Flag(TOption.Relativenumber) and
        not (IsCursorLine and Window.Options.Flag(TOption.Number)) then
      Shown := Abs(Line - Window.Cursor.Line);
    var Role := TRole.LineNumber;
    if IsCursorLine then
      Role := TRole.CurrentLineNumber;
    FFrame.Put(
      Window.X,
      Y,
      IntToStr(Shown).PadLeft(Gutter - 1) + ' ',
      Role,
      FSession.Widths,
      Window.X + Window.Width
    );
  end;
  var Left := Window.X + Gutter;
  var Hidden := 0;
  if not Wraps then
    Hidden := Window.Left
  else if Line = Window.Top then
    Hidden := Window.Skip * Columns;
  // Only the part that can be seen is worked on: lines can be very long
  var Visible := Columns * Result;
  var Marks: TArray<TCellMarks> := nil;
  SetLength(Marks, Min(Length(Text), Hidden + Window.Width * (Window.Height + 1)));
  MarkMatches(Window, Line, Marks);
  var PastEnd := False;
  MarkSelection(Window, Line, Marks, PastEnd);
  var Roles: TArray<TRole> := nil;
  if Assigned(OnRoles) then
    Roles := OnRoles(Document, Line);
  var TabWidth := Document.Options.TabWidth;
  var ShowsAll := Window.Options.Flag(TOption.List);
  var Cell := 0;
  var Col := 0;
  if (Hidden > 0) and (Length(Text) > 2000) then
  begin
    Col := FSession.Widths.ColOfCell(Text, Hidden, TabWidth);
    Cell := FSession.Widths.CellOf(Text, Col, TabWidth);
  end;
  while (Col < Length(Text)) and (Cell - Hidden < Visible) do
  begin
    var Code := CodePointAt(Text, Col);
    var Count := FSession.Widths.CharWidth(Text, Col, Cell, TabWidth);
    var Next := Col + CharLength(Text, Col);
    var Role := TRole.Plain;
    if Col < Length(Roles) then
      Role := Roles[Col];
    // What each cell of the character shows
    var Pieces := '';
    if Code = 9 then
    begin
      if ShowsAll then
      begin
        Pieces := '^I'.PadRight(Count).Substring(0, Count);
        Role := TRole.NonText;
      end
      else
        Pieces := StringOfChar(' ', Count);
    end
    else if ControlText(Code) <> '' then
    begin
      Pieces := ControlText(Code);
      Role := TRole.NonText;
    end
    else if (Code >= 128) and (Code < 160) then
    begin
      Pieces := '<' + IntToHex(Code, 2) + '>';
      Role := TRole.NonText;
    end;
    for var I := 0 to Count - 1 do
    begin
      var At := Cell + I - Hidden;
      if (At < 0) or (At >= Visible) then
        Continue;
      var Index := (Y + At div Columns) * FFrame.Width + Left + At mod Columns;
      if Index >= Length(FFrame.Cells) then
        Break;
      if Pieces <> '' then
        FFrame.Cells[Index].Text := Pieces[I + 1]
      else if I = 0 then
        FFrame.Cells[Index].Text := Copy(Text, Col + 1, Next - Col)
      else
        FFrame.Cells[Index].Text := '';
      FFrame.Cells[Index].Role := Role;
      if Col < Length(Marks) then
        FFrame.Cells[Index].Marks := Marks[Col];
    end;
    // Half a wide character at the edges
    if (Count = 2) and (Pieces = '') then
    begin
      var At := Cell - Hidden;
      if At = -1 then
        FFrame.Cells[Y * FFrame.Width + Left].Text := ' '
      else if (At >= 0) and (At mod Columns = Columns - 1) then
        FFrame.Cells[(Y + At div Columns) * FFrame.Width + Left + Columns - 1].Text := ' ';
    end;
    Inc(Cell, Count);
    Col := Next;
  end;
  var EndAt := Cell - Hidden;
  if (EndAt >= 0) and (EndAt < Visible) then
  begin
    var Index := (Y + EndAt div Columns) * FFrame.Width + Left + EndAt mod Columns;
    if ShowsAll then
    begin
      FFrame.Cells[Index].Text := '$';
      FFrame.Cells[Index].Role := TRole.NonText;
    end;
    if PastEnd then
      Include(FFrame.Cells[Index].Marks, TMark.Selected);
  end;
  if HasBar then
    for var Row := Y to Y + Result - 1 do
      for var X := Window.X to Window.X + Window.Width - 1 do
        Include(FFrame.Cells[Row * FFrame.Width + X].Marks, TMark.CursorLine);
  if IsCurrent and IsCursorLine then
  begin
    Cell := FSession.Widths.CellOf(Text, Window.Cursor.Col, TabWidth);
    // On a tab, the cursor is at its end in normal mode
    if (Window.Cursor.Col < Length(Text)) and (Text[Window.Cursor.Col + 1] = Tab) and
        (FSession.Mode = TMode.Normal) and not ShowsAll then
      Inc(Cell, FSession.Widths.CharWidth(Text, Window.Cursor.Col, Cell, TabWidth) - 1);
    var At := Max(0, Cell - Hidden);
    if (Window.Cursor.Col >= Length(Text)) and (At > 0) and (At mod Columns = 0) and Wraps then
      // The place behind the last character of a full row
      Dec(At);
    FFrame.CursorX := Left + Min(At mod Columns, Columns - 1);
    FFrame.CursorY := Min(Y + At div Columns, Window.Y + Window.Height - 1);
    FFrame.HasCursor := True;
  end;
end;

procedure TView.DrawWindow(const Window: TWindow; IsCurrent: Boolean);
begin
  // A window that is not the current one still has to fit its buffer
  Window.Cursor.Line := EnsureRange(Window.Cursor.Line, 1, Window.Document.LineCount);
  ShowCursor(Window, FSession.Widths);
  var Row := 0;
  var Line := Window.Top;
  while (Row < Window.Height) and (Line <= Window.Document.LineCount) do
  begin
    var Wanted := RowsOf(Window, FSession.Widths, Line);
    if (Row + Wanted > Window.Height) and (Row > 0) then
    begin
      // The last line does not fit
      while Row < Window.Height do
      begin
        FFrame.Put(
          Window.X,
          Window.Y + Row,
          '@',
          TRole.NonText,
          FSession.Widths,
          Window.X + Window.Width
        );
        Inc(Row);
      end;
      Break;
    end;
    Inc(Row, DrawLine(Window, Line, Window.Y + Row, Window.Height - Row, IsCurrent));
    Inc(Line);
  end;
  while Row < Window.Height do
  begin
    FFrame.Put(
      Window.X,
      Window.Y + Row,
      '~',
      TRole.NonText,
      FSession.Widths,
      Window.X + Window.Width
    );
    Inc(Row);
  end;
  if IsCurrent and FFrame.HasCursor and (FSession.Mode in [TMode.Normal, TMode.Insert]) and
      not FSession.Visual.IsActive then
  begin
    // The partner of the bracket at the cursor, when it can be seen
    var Text := FSession.Line;
    var Col := Window.Cursor.Col;
    if (Col < Length(Text)) and (Text[Col + 1] in ['(', ')', '{', '}', '[', ']']) then
    begin
      var Found := Default(TPos);
      var Near := TNearLines.Create(Window.Document, Window.Top, Window.Top + Window.Height);
      var HasPartner := False;
      try
        HasPartner := FindPartner(
          Near,
          Window.Cursor,
          Window.Document.Options.Text(TOption.Matchpairs),
          Found
        );
      finally
        Near.Free;
      end;
      if HasPartner then
      begin
        var Y := Window.Y;
        Dec(Y, Window.Skip);
        for var I := Window.Top to Found.Line - 1 do
          Inc(Y, RowsOf(Window, FSession.Widths, I));
        var Cell := FSession.CellOf(Found) - Window.Left;
        var Columns := TextWidth(Window);
        if Window.Options.Flag(TOption.Wrap) then
        begin
          Inc(Y, Cell div Columns);
          Cell := Cell mod Columns;
        end;
        if (Found.Line >= Window.Top) and (Y >= Window.Y) and (Y < Window.Y + Window.Height) and
            (Cell >= 0) and
            (Cell < Columns) then
        begin
          Include(
            FFrame.Cells[Y * FFrame.Width + Window.X + NumberWidth(Window) + Cell].Marks,
            TMark.PairBracket
          );
          Include(
            FFrame.Cells[FFrame.CursorY * FFrame.Width + FFrame.CursorX].Marks,
            TMark.PairBracket
          );
        end;
      end;
    end;
  end;
end;

function TView.PositionText(const Window: TWindow): string;
begin
  var Document := Window.Document;
  var Text := Document.LineAt(Window.Cursor.Line);
  var Bytes := TEncoding.UTF8.GetByteCount(Copy(Text, 1, Window.Cursor.Col)) + 1;
  var Cell := FSession.Widths.CellOf(Text, Window.Cursor.Col, Document.Options.TabWidth) + 1;
  if Document.IsEmpty then
    Result := '0,0-1'
  else if Text = '' then
    Result := Format('%d,0-1', [Window.Cursor.Line])
  else if Bytes = Cell then
    Result := Format('%d,%d', [Window.Cursor.Line, Bytes])
  else
    Result := Format('%d,%d-%d', [Window.Cursor.Line, Bytes, Cell]);
  var Last := LastShown(Window, FSession.Widths);
  var Where := '';
  if (Window.Top = 1) and (Last >= Document.LineCount) then
    Where := 'All'
  else if Window.Top = 1 then
    Where := 'Top'
  else if Last >= Document.LineCount then
    Where := 'Bot'
  else
    Where := IntToStr(
      (Window.Top - 1) * 100 div Max(1, Document.LineCount - (Last - Window.Top + 1))
    ) + '%';
  Result := Result.PadRight(14) + ' ' + Where;
end;

procedure TView.DrawStatus(const Window: TWindow; IsCurrent: Boolean);
begin
  var Role := TRole.StatusLineOther;
  if IsCurrent then
    Role := TRole.StatusLine;
  var Y := Window.Y + Window.Height;
  FFrame.FillRow(Window.X, Y, Window.Width, Role);
  var Document := Window.Document;
  var Name := FFiles.DisplayName(Document);
  if Document.IsModified then
    Name := Name + ' [+]';
  if Document.Options.Flag(TOption.Readonly) then
    Name := Name + ' [RO]';
  var Position := '';
  if FSession.Options.Flag(TOption.Ruler) then
    Position := PositionText(Window);
  // In a narrow window, the end of the name is worth more than its start
  var Room := Window.Width - 1;
  if Window.Width > 40 then
    Dec(Room, 19);
  while (FSession.Widths.TextWidth(Name) > Room) and (Name <> '') do
    Name := Name.Substring(1);
  FFrame.Put(Window.X, Y, Name, Role, FSession.Widths, Window.X + Window.Width);
  if Window.Width > 40 then
    FFrame.Put(
      Window.X + Window.Width - 18,
      Y,
      Position,
      Role,
      FSession.Widths,
      Window.X + Window.Width
    );
end;

procedure TView.DrawTabs;
begin
  FFrame.FillRow(0, 0, FFrame.Width, TRole.TabLine);
  var X := 0;
  for var Tab in FSession.Tabs do
  begin
    var Role := TRole.TabLine;
    if Tab = FSession.TabPage then
      Role := TRole.TabLineCurrent;
    var Name := FFiles.DisplayName(Tab.Current.Document);
    // Only the first letters of the folders
    var Parts := Name.Split(['/']);
    for var I := 0 to High(Parts) - 1 do
      if Parts[I] <> '' then
        Parts[I] := Copy(Parts[I], 1, 1);
    Name := string.Join('/', Parts);
    var Count := Length(Tab.Windows);
    var HasChanges := False;
    for var Window in Tab.Windows do
      HasChanges := HasChanges or Window.Document.IsModified;
    var Flags := '';
    if Count > 1 then
      Flags := IntToStr(Count);
    if HasChanges then
      Flags := Flags + '+';
    if Flags <> '' then
      Flags := Flags + ' ';
    var Label_ := ' ' + Flags + Name + ' ';
    FFrame.Put(X, 0, Label_, Role, FSession.Widths, FFrame.Width);
    Inc(X, FSession.Widths.TextWidth(Label_));
  end;
end;

function TView.ModeText: string;
begin
  Result := '';
  if FSession.Visual.IsActive then
    case FSession.Visual.Kind of
      TVisualKind.Lines: Result := '-- VISUAL LINE --';
      TVisualKind.Block: Result := '-- VISUAL BLOCK --';
    else
      Result := '-- VISUAL --';
    end
  else if FSession.Mode = TMode.Insert then
    Result := '-- INSERT --'
  else if FSession.Mode = TMode.Replace then
    Result := '-- REPLACE --';
  if FSession.RecordingTo <> #0 then
    Result := Result + 'recording @' + FSession.RecordingTo;
end;

procedure TView.DrawBottom;
begin
  var Y := FFrame.Height - FSession.Options.Number(TOption.Cmdheight);
  if (FSession.CommandPrompt <> #0) or (FSession.Question <> '') then
  begin
    // Long lines go on in the rows above
    var Text := FSession.CommandPrompt + FSession.CommandText;
    if FSession.Question <> '' then
      Text := FSession.Question;
    var Shown := '';
    for var C in Text do
      if C < ' ' then
        Shown := Shown + ControlText(Ord(C))
      else
        Shown := Shown + C;
    var Head := FSession.CommandPrompt + Copy(FSession.CommandText, 1, FSession.CommandCol);
    if FSession.Question <> '' then
      Head := Text;
    var Total := FSession.Widths.TextWidth(Shown) + 1;
    var Rows := Min(FFrame.Height, (Total + FFrame.Width - 1) div FFrame.Width);
    Y := Min(Y, FFrame.Height - Rows);
    for var Row := Y to FFrame.Height - 1 do
      FFrame.FillRow(0, Row, FFrame.Width, TRole.Prompt);
    var Row := Y;
    var X := 0;
    var Col := 0;
    while (Col < Length(Shown)) and (Row < FFrame.Height) do
    begin
      var Next := NextCol(Shown, Col);
      var Count := Max(1, FSession.Widths.CodePointWidth(CodePointAt(Shown, Col)));
      if X + Count > FFrame.Width then
      begin
        Inc(Row);
        X := 0;
      end;
      FFrame.Put(
        X,
        Row,
        Copy(Shown, Col + 1, Next - Col),
        TRole.Prompt,
        FSession.Widths,
        FFrame.Width
      );
      Inc(X, Count);
      Col := Next;
    end;
    var Cursor := FSession.Widths.TextWidth(Head);
    FFrame.CursorX := Cursor mod FFrame.Width;
    FFrame.CursorY := Min(FFrame.Height - 1, Y + Cursor div FFrame.Width);
    FFrame.HasCursor := True;
    Exit;
  end;
  FFrame.FillRow(0, Y, FFrame.Width, TRole.Plain);
  var HasRuler := FSession.Options.Flag(TOption.Ruler) and not FSession.Window.HasStatus and
      (FFrame.Width > 40);
  var Limit := FFrame.Width;
  if HasRuler then
    Dec(Limit, 19);
  if FSession.Options.Flag(TOption.Showcmd) then
    Dec(Limit, 11);
  var Mode := '';
  if FSession.Options.Flag(TOption.Showmode) then
    Mode := ModeText;
  if FSession.Message_ <> '' then
  begin
    var Role := TRole.MessageInfo;
    if FSession.MessageKind = TMessageKind.Warning then
      Role := TRole.MessageWarning
    else if FSession.MessageKind = TMessageKind.Error then
      Role := TRole.MessageError;
    var Text := FSession.Message_;
    if FSession.Widths.TextWidth(Text) > FFrame.Width - 1 then
    begin
      // The middle can be left out
      var Keep := Max(3, FFrame.Width div 2 - 3);
      Text := Text.Substring(0, Keep) + '...' + Text.Substring(Max(Keep, Length(Text) - Keep));
    end;
    FFrame.Put(0, Y, Text, Role, FSession.Widths, FFrame.Width);
    if FSession.Widths.TextWidth(Text) > Limit then
      Exit;
  end
  else
    FFrame.Put(0, Y, Mode, TRole.ModeText, FSession.Widths, Limit);
  if FSession.Options.Flag(TOption.Showcmd) then
  begin
    var Pending := FSession.PendingKeys;
    if Length(Pending) > 10 then
      Pending := Pending.Substring(Length(Pending) - 10);
    FFrame.Put(Limit, FFrame.Height - 1, Pending, TRole.Plain, FSession.Widths, Limit + 11);
  end;
  if HasRuler then
    FFrame.Put(
      FFrame.Width - 18,
      FFrame.Height - 1,
      PositionText(FSession.Window),
      TRole.Plain,
      FSession.Widths,
      FFrame.Width
    );
end;

procedure TView.DrawListing;
begin
  // The first lines that are still to be read, at the bottom
  var Lines := FSession.Listing.Lines;
  var Rows := Min(Lines.Count, FFrame.Height - 1);
  var Y := FFrame.Height - 1 - Rows;
  for var I := 0 to Rows - 1 do
  begin
    FFrame.FillRow(0, Y + I, FFrame.Width, TRole.Plain);
    FFrame.Put(0, Y + I, Lines[I], TRole.Plain, FSession.Widths, FFrame.Width);
  end;
  FFrame.FillRow(0, FFrame.Height - 1, FFrame.Width, TRole.Plain);
  var Text := 'Press ENTER or type command to continue';
  if Rows < Lines.Count then
    Text := '-- More --';
  FFrame.Put(0, FFrame.Height - 1, Text, TRole.Prompt, FSession.Widths, FFrame.Width);
  FFrame.CursorX := Min(Length(Text), FFrame.Width - 1);
  FFrame.CursorY := FFrame.Height - 1;
  FFrame.HasCursor := True;
end;

procedure TView.DrawOverlay;
begin
  var Lines := FSession.Overlay.Lines;
  var Selected := FSession.Overlay.Selected;
  var Rows := Min(Max(1, Length(Lines)), Max(3, FFrame.Height div 2));
  var Top := FFrame.Height - 1 - Rows;
  FFrame.FillRow(0, Top - 1, FFrame.Width, TRole.StatusLine);
  FFrame.Put(0, Top - 1, FSession.Overlay.Title, TRole.StatusLine, FSession.Widths, FFrame.Width);
  var First := EnsureRange(Selected - Rows div 2, 0, Max(0, Length(Lines) - Rows));
  for var I := 0 to Rows - 1 do
  begin
    var Index := First + I;
    var Role := TRole.Menu;
    if Index = Selected then
      Role := TRole.MenuCurrent;
    FFrame.FillRow(0, Top + I, FFrame.Width, Role);
    if Index < Length(Lines) then
      FFrame.Put(0, Top + I, Lines[Index], Role, FSession.Widths, FFrame.Width);
  end;
  FFrame.CursorX := 0;
  FFrame.CursorY := Top + Max(0, Selected - First);
end;

procedure TView.DrawCompletion;
begin
  var Words := FSession.Completion.Words;
  var Count := Length(Words) - 1;
  if (Count < 2) or not FFrame.HasCursor then
    Exit;
  var Below := FFrame.Height - 2 - FFrame.CursorY;
  var Rows := Min(Count, 10);
  var Y := FFrame.CursorY + 1;
  if (Below < Rows) and (FFrame.CursorY > Below) then
  begin
    Rows := Min(Rows, FFrame.CursorY);
    Y := FFrame.CursorY - Rows;
  end
  else
    Rows := Min(Rows, Max(0, Below));
  var Width := 0;
  for var I := 0 to Count - 1 do
    Width := Max(Width, FSession.Widths.TextWidth(Words[I]) + 2);
  Width := Min(Width, FFrame.Width);
  var Typed := FSession.Widths.TextWidth(Words[Min(FSession.Completion.Index, Count)]);
  var X := EnsureRange(FFrame.CursorX - Typed - 1, 0, FFrame.Width - Width);
  var First := EnsureRange(FSession.Completion.Index - Rows div 2, 0, Max(0, Count - Rows));
  for var I := 0 to Rows - 1 do
  begin
    var Role := TRole.Menu;
    if First + I = FSession.Completion.Index then
      Role := TRole.MenuCurrent;
    FFrame.FillRow(X, Y + I, Width, Role);
    FFrame.Put(X, Y + I, ' ' + Words[First + I], Role, FSession.Widths, X + Width);
  end;
end;

function TView.Compose: TFrame;
begin
  FFrame.Reset(FSession.ScreenWidth, FSession.ScreenHeight);
  FFrame.HasCursor := False;
  FSession.Arrange;
  if FSession.TabPage.Current.Y > 0 then
    if (FSession.Options.Number(TOption.Showtabline) = 2) or (FSession.Tabs.Count > 1) then
      DrawTabs;
  for var Window in FSession.TabPage.Windows do
  begin
    var IsCurrent := Window = FSession.Window;
    DrawWindow(Window, IsCurrent);
    if Window.HasStatus then
      DrawStatus(Window, IsCurrent);
    if Window.X + Window.Width < FFrame.Width then
      for var Y := Window.Y to Window.Y + Window.Height - Ord(not Window.HasStatus) do
        FFrame.Put(Window.X + Window.Width, Y, '|', TRole.Separator, FSession.Widths, FFrame.Width);
  end;
  FFrame.CursorShape := TCursorShape.Block;
  if FSession.Mode = TMode.Insert then
    FFrame.CursorShape := TCursorShape.Bar
  else if (FSession.Mode = TMode.Replace) or
      (FSession.IsPending and (FSession.Mode = TMode.Normal)) then
    FFrame.CursorShape := TCursorShape.Underline;
  DrawBottom;
  if FSession.Completion.IsActive then
    DrawCompletion;
  if FSession.Overlay <> nil then
    DrawOverlay;
  if FSession.Listing.Lines.Count > 0 then
    DrawListing;
  Result := FFrame;
end;

end.
