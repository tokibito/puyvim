unit Puyvim.Tui.Painter;

// From the cells of a frame to the text for the terminal. Only what has changed since the last frame is written.

interface

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Colors,
  Puyvim.Core.Screen.View,
  Puyvim.Core.Syntax.Roles;

type
  TColorDepth = (Sixteen, Palette, Full);

  TPainter = class(TRefObject)
  private
    FLast: TFrame;
    FHasLast: Boolean;
    FScheme: TColorScheme;
    FStyle: string;
    function StyleText(const Cell: TCell): string;
    function ColorText(Color: Integer; IsBackground: Boolean): string;
  public
    Depth: TColorDepth;
    // The next frame is written as a whole
    procedure Forget;
    function Paint(const Frame: TFrame; const Scheme: TColorScheme): string;
  end;

// From the variables of the environment
function FindColorDepth(const ColorTerm, Term: string; IsWindows: Boolean): TColorDepth;

implementation

uses
  System.SysUtils;

function FindColorDepth(const ColorTerm, Term: string; IsWindows: Boolean): TColorDepth;
begin
  if IsWindows or (ColorTerm = 'truecolor') or (ColorTerm = '24bit') or
      Term.EndsWith('-direct') then
    Result := TColorDepth.Full
  else if Term.Contains('256color') or Term.Contains('kitty') or Term.Contains('alacritty') or
      Term.Contains('ghostty') then
    Result := TColorDepth.Palette
  else
    Result := TColorDepth.Sixteen;
end;

procedure TPainter.Forget;
begin
  FHasLast := False;
end;

function TPainter.ColorText(Color: Integer; IsBackground: Boolean): string;
begin
  var Base := 38;
  if IsBackground then
    Base := 48;
  case Depth of
    TColorDepth.Full:
      Result := Format(
        ';%d;2;%d;%d;%d',
        [Base, Color shr 16, (Color shr 8) and $FF, Color and $FF]
      );
    TColorDepth.Palette:
      Result := Format(';%d;5;%d', [Base, ToPalette256(Color)]);
  else
    begin
      var Index := ToPalette16(Color);
      if Index < 8 then
        Result := ';' + IntToStr(Base - 8 + Index)
      else
        Result := ';' + IntToStr(Base + 52 + Index - 8);
    end;
  end;
end;

function TPainter.StyleText(const Cell: TCell): string;
begin
  var Plain := FScheme.StyleOf(TRole.Plain);
  var Style := FScheme.StyleOf(Cell.Role);
  for var Mark := Low(TMark) to High(TMark) do
    if Mark in Cell.Marks then
      Style := Style.Under(FScheme.StyleOfMark(Mark));
  Result := #27'[0';
  if Style.Bold then
    Result := Result + ';1';
  if Style.Italic then
    Result := Result + ';3';
  if Style.Underline then
    Result := Result + ';4';
  if Style.Reverse then
    Result := Result + ';7';
  if Depth = TColorDepth.Sixteen then
  begin
    // The own colors of the terminal are better than the nearest ones of so few
    if (Style.Background >= 0) and (Style.Background <> Plain.Background) and
        (Cell.Marks - [TMark.CursorLine] <> []) then
      Result := Result + ';7'
    else if Style.Foreground <> Plain.Foreground then
      Result := Result + ColorText(Style.Foreground, False);
  end
  else
  begin
    if Style.Foreground >= 0 then
      Result := Result + ColorText(Style.Foreground, False);
    if Style.Background >= 0 then
      Result := Result + ColorText(Style.Background, True);
  end;
  Result := Result + 'm';
end;

function IsSame(const A, B: TCell): Boolean;
begin
  Result := (A.Role = B.Role) and (A.Marks = B.Marks) and (A.Text = B.Text);
end;

function TPainter.Paint(const Frame: TFrame; const Scheme: TColorScheme): string;
begin
  if (Scheme <> FScheme) or not FHasLast or (FLast.Width <> Frame.Width) or
      (FLast.Height <> Frame.Height) then
    FHasLast := False;
  FScheme := Scheme;
  var Text := TStringBuilder.Create;
  try
    // The terminal shows all of it at once, if it knows how to
    Text.Append(#27'[?2026h'#27'[?25l');
    FStyle := '';
    if not FHasLast then
      Text.Append(#27'[0m'#27'[2J');
    for var Y := 0 to Frame.Height - 1 do
    begin
      // Where the terminal has its cursor; -1 when that is not sure
      var At := -1;
      // Cells before this one are written even if they are as before
      var Spoiled := 0;
      for var X := 0 to Frame.Width - 1 do
      begin
        var Index := Y * Frame.Width + X;
        if Frame.Cells[Index].Text = '' then
          Continue;
        if FHasLast and (X >= Spoiled) and IsSame(FLast.Cells[Index], Frame.Cells[Index]) and
            ((X + 1 >= Frame.Width) or (Frame.Cells[Index + 1].Text <> '') or
            (FLast.Cells[Index + 1].Text = '')) then
          Continue;
        if At <> X then
          Text.Append(Format(#27'[%d;%dH', [Y + 1, X + 1]));
        var Style := StyleText(Frame.Cells[Index]);
        if Style <> FStyle then
        begin
          Text.Append(Style);
          FStyle := Style;
        end;
        if IsWideEmoji(Frame.Cells[Index].Text, 0) and (X + 1 < Frame.Width) and
            (Frame.Cells[Index + 1].Text = '') then
        begin
          // Some terminals draw it in one cell, and would leave in the other what was there before. Some draw it in up to four,
          // which must not go on in the next row
          Text.Append(Format('  '#27'[%d;%dH', [Y + 1, X + 1]));
          var IsAtEdge := X + 4 > Frame.Width;
          if IsAtEdge then
            Text.Append(#27'[?7l');
          Text.Append(Frame.Cells[Index].Text);
          if IsAtEdge then
            Text.Append(#27'[?7h');
          Spoiled := X + 4;
        end
        else
          Text.Append(Frame.Cells[Index].Text);
        // The terminal can be of another opinion about how wide a character is
        if (Length(Frame.Cells[Index].Text) = 1) and (Ord(Frame.Cells[Index].Text[1]) < 127) then
          At := X + 1
        else
          At := -1;
      end;
    end;
    if Frame.HasCursor then
    begin
      Text.Append(Format(#27'[%d;%dH', [Frame.CursorY + 1, Frame.CursorX + 1]));
      case Frame.CursorShape of
        TCursorShape.Bar: Text.Append(#27'[6 q');
        TCursorShape.Underline: Text.Append(#27'[4 q');
      else
        Text.Append(#27'[2 q');
      end;
      Text.Append(#27'[?25h');
    end;
    Text.Append(#27'[?2026l');
    Result := Text.ToString;
  finally
    Text.Free;
  end;
  FLast := Frame;
  // The view works on its own cells again
  FLast.Cells := Copy(Frame.Cells);
  FHasLast := True;
end;

end.
