unit Puyvim.Core.Engine.Substitutes;

// `:s` and what repeats it.

interface

uses
  Puyvim.Core.Engine.Session;

type
  TSubstituteCounts = record
    Matches: Integer;
    Lines: Integer;
    LastLine: Integer;
    // The first line that has changed, and where the range ends now
    FirstLine: Integer;
    EndLine: Integer;
    // Stopped with `q`: the cursor stays at the match
    IsQuit: Boolean;
  end;

// Replaces in the lines First to Last. The counts go up. False when the user has stopped it
function Substitute(
  const Session: TSession;
  First, Last: Integer;
  const What: TSubstitution;
  var Counts: TSubstituteCounts
): Boolean;
// Reads `/pattern/replacement/flags`. The rest is a count
function ParseSubstitution(
  const Session: TSession;
  const Text: string;
  out Rest: string
): TSubstitution;

implementation

uses
  Puyvim.Core.Chars.Widths,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Motions,
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Regex.Syntax,
  Puyvim.Core.Text.Documents,
  Puyvim.Core.Text.Files,
  Puyvim.Core.Text.Positions,
  System.Math,
  System.SysUtils;

function TextOfSpan(const Document: TDocument; const Span: TSpan): string;
begin
  if not Span.IsSet then
    Exit('');
  if Span.First.Line = Span.Last.Line then
    Exit(
      Copy(Document.LineAt(Span.First.Line), Span.First.Col + 1, Span.Last.Col - Span.First.Col)
    );
  Result := Document.LineAt(Span.First.Line).Substring(Span.First.Col);
  for var Line := Span.First.Line + 1 to Span.Last.Line do
    if Line < Span.Last.Line then
      Result := Result + #13 + Document.LineAt(Line)
    else
      Result := Result + #13 + Copy(Document.LineAt(Line), 1, Span.Last.Col);
end;

type
  TCaseBuilder = record
    Text: string;
    // `u`, `l` for the next character; `U`, `L` up to `\E`
    Once: Char;
    Always: Char;
    procedure Add(const Part: string);
  end;

procedure TCaseBuilder.Add(const Part: string);
begin
  for var C in Part do
  begin
    var New: string := C;
    if Always = 'U' then
      New := New.ToUpper
    else if Always = 'L' then
      New := New.ToLower;
    if Once = 'u' then
      New := New.ToUpper
    else if Once = 'l' then
      New := New.ToLower;
    Once := #0;
    Text := Text + New;
  end;
end;

// The new text, with #10 for each line break
function Expand(const Document: TDocument; const Replacement: string; const Match: TMatch): string;
begin
  var Builder := Default(TCaseBuilder);
  var I := 1;
  while I <= Length(Replacement) do
  begin
    var C := Replacement[I];
    if C = '&' then
      Builder.Add(TextOfSpan(Document, Match.Whole))
    else if C = #13 then
      Builder.Add(#10)
    else if (C = '\') and (I < Length(Replacement)) then
    begin
      Inc(I);
      C := Replacement[I];
      case C of
        '0'..'9': Builder.Add(TextOfSpan(Document, Match.Groups[Ord(C) - 48]));
        'n': Builder.Add(#0);
        'r': Builder.Add(#10);
        't': Builder.Add(#9);
        'b': Builder.Add(#8);
        'u', 'l': Builder.Once := C;
        'U', 'L': Builder.Always := C;
        'e', 'E':
        begin
          Builder.Always := #0;
          Builder.Once := #0;
        end;
      else
        Builder.Add(C);
      end;
    end
    else
      Builder.Add(C);
    Inc(I);
  end;
  Result := Builder.Text.Replace(#13, #10);
end;

function ParseSubstitution(
  const Session: TSession;
  const Text: string;
  out Rest: string
): TSubstitution;
begin
  Result := Session.Substitution;
  Rest := Text;
  if (Text = '') or (Text[1] in ['a'..'z', 'A'..'Z', '0'..'9', ' ', #9, '"', '|', '&']) then
  begin
    // Again
    if not Result.IsSet then
      raise EEditorError.Create('E35: No previous regular expression');
    Result.Flags := '';
  end
  else
  begin
    var Delimiter := Text[1];
    if Delimiter = '\' then
      raise EEditorError.Create('E10: \ should be followed by /, ? or &');
    var Pattern := '';
    SplitPattern(Text.Substring(1), Delimiter, Pattern, Rest);
    if Pattern = '' then
      Pattern := Session.Search.Text
    else if Delimiter <> '/' then
      Pattern := Pattern.Replace('\' + Delimiter, Delimiter);
    if Pattern = '' then
      raise EEditorError.Create('E35: No previous regular expression');
    var Stop := 0;
    while (Stop < Length(Rest)) and (Rest[Stop + 1] <> Delimiter) do
      Inc(Stop, IfThen(Rest[Stop + 1] = '\', 2, 1));
    Stop := Min(Stop, Length(Rest));
    var New := Rest.Substring(0, Stop).Replace('\' + Delimiter, Delimiter);
    Rest := Rest.Substring(Min(Stop + 1, Length(Rest)));
    // `~` is the replacement before this one
    var Full := '';
    var I := 1;
    while I <= Length(New) do
    begin
      if (New[I] = '\') and (I < Length(New)) then
      begin
        if New[I + 1] = '~' then
          Full := Full + '~'
        else
          Full := Full + New[I] + New[I + 1];
        Inc(I);
      end
      else if New[I] = '~' then
        Full := Full + Session.LastReplacement
      else
        Full := Full + New[I];
      Inc(I);
    end;
    if Full.StartsWith('\=') then
      raise EEditorError.Create(
        'E319: Sorry, the command is not available in this version: \= in a replacement'
      );
    Result.Pattern := Pattern;
    Result.Replacement := Full;
    Result.Flags := '';
    Result.IsSet := True;
    Session.LastReplacement := Full;
  end;
  if Rest.StartsWith('&') then
  begin
    Result.Flags := Session.Substitution.Flags;
    Rest := Rest.Substring(1);
  end;
  while (Rest <> '') and (Rest[1] in ['c', 'g', 'e', 'i', 'I', 'n', 'p', 'r', '#', 'l']) do
  begin
    if Rest[1] = 'r' then
      Result.Pattern := Session.Search.Text
    else if (Rest[1] = 'g') and Result.Flags.Contains('g') then
      Result.Flags := Result.Flags.Replace('g', '')
    else
      Result.Flags := Result.Flags + Rest[1];
    Rest := Rest.Substring(1);
  end;
  Rest := Rest.Trim([' ', #9]);
  Session.Search.Text := Result.Pattern;
  Session.Search.Offset := '';
  Session.Registers.LastSearch := Result.Pattern;
end;

function Substitute(
  const Session: TSession;
  First, Last: Integer;
  const What: TSubstitution;
  var Counts: TSubstituteCounts
): Boolean;
begin
  Result := True;
  var Document := Session.Document;
  var PatternText := What.Pattern;
  if What.Flags.Contains('I') then
    PatternText := '\C' + PatternText
  else if What.Flags.Contains('i') then
    PatternText := '\c' + PatternText;
  var Pattern := Session.Compile(PatternText);
  var IsGlobal := What.Flags.Contains('g') <> Session.Options.Flag(TOption.Gdefault);
  var OnlyCounts := What.Flags.Contains('n');
  var Asks := What.Flags.Contains('c') and not OnlyCounts;
  var Line := First;
  while Line <= Last do
  begin
    Session.CheckStop;
    var Match := Default(TMatch);
    var Found := False;
    try
      Found := Pattern.FindInLine(Document, Line, 0, Match);
    except
      on E: EPatternError do
        raise EEditorError.Create(E.Message);
    end;
    if not Found then
    begin
      Inc(Line);
      Continue;
    end;
    // The text up to here is done; Text is the line that is looked at
    var Done := '';
    var AtLine := Line;
    var Col := 0;
    var Text := Document.LineAt(Line);
    var HasChanged := False;
    var Current := Line;
    while Found do
    begin
      var Start := Match.Whole.First;
      var Stop := Match.Whole.Last;
      var Takes := True;
      var Stops := False;
      if Asks then
      begin
        Session.Window.Cursor := TPos.At(
          Start.Line,
          Min(Start.Col, Max(0, Document.LengthOf(Start.Line) - 1))
        );
        Session.Preview := Match;
        Session.HasPreview := True;
        try
          case Session.Ask('replace with ' + What.Replacement + ' (y/n/a/q/l)?', 'ynalq') of
            'n': Takes := False;
            'a': Asks := False;
            'l': Stops := True;
            'q':
            begin
              Takes := False;
              Stops := True;
              Counts.IsQuit := True;
            end;
          end;
        finally
          Session.HasPreview := False;
        end;
      end;
      // \zs can be in a later line
      while AtLine < Start.Line do
      begin
        Done := Done + Text.Substring(Col) + #10;
        Inc(AtLine);
        Text := Document.LineAt(AtLine);
        Col := 0;
      end;
      Done := Done + Copy(Text, Col + 1, Start.Col - Col);
      var Before := Done;
      if Takes then
      begin
        Inc(Counts.Matches);
        HasChanged := True;
        if not OnlyCounts then
          Done := Done + Expand(Document, What.Replacement, Match);
      end
      else
        Done := Done + TextOfSpan(Document, Match.Whole).Replace(#13, #10);
      if Stop.Line > Document.LineCount then
      begin
        // The end of the last line has no line behind it
        AtLine := Document.LineCount;
        Text := Document.LineAt(AtLine);
        Col := Length(Text);
        Found := False;
      end
      else
      begin
        AtLine := Stop.Line;
        Text := Document.LineAt(AtLine);
        Col := Stop.Col;
      end;
      if Stops then
      begin
        if Counts.IsQuit then
          Session.Window.Cursor := TPos.At(
            Line + Length(Before) - Length(Before.Replace(#10, '')),
            Length(Before) - Before.LastIndexOf(#10) - 1
          );
        Result := False;
        Break;
      end;
      // A line that was joined to this one has a match of its own
      if Found and not IsGlobal and (AtLine > Current) and (AtLine <= Last) then
      begin
        Current := AtLine;
        Found := Pattern.FindInLine(Document, AtLine, Col, Match);
        Continue;
      end;
      if not IsGlobal or not Found then
        Break;
      // An empty match does not come right behind another one
      var From := Col;
      if Start.IsSame(Stop) then
      begin
        if Col >= Length(Text) then
          Break;
        From := NextCol(Text, Col);
        if From >= Length(Text) then
          Break;
      end;
      Found := Pattern.FindInLine(Document, AtLine, From, Match);
      if Found and Match.IsEmpty and Match.Whole.First.IsSame(Stop) and not Start.IsSame(Stop) then
      begin
        if Col >= Length(Text) then
          Break;
        Found := Pattern.FindInLine(Document, AtLine, NextCol(Text, Col), Match);
      end;
    end;
    Done := Done + Text.Substring(Col);
    if HasChanged then
    begin
      Inc(Counts.Lines);
      Counts.LastLine := AtLine;
      if Counts.FirstLine = 0 then
        Counts.FirstLine := Line;
    end;
    if HasChanged and not OnlyCounts then
    begin
      var New := SplitLines(Done);
      var Taken := AtLine - Line + 1;
      Document.ReplaceLines(Line, Taken, New);
      Inc(Last, Length(New) - Taken);
      Inc(Counts.EndLine, Length(New) - Taken);
      Counts.LastLine := Line + High(New);
      Line := Line + Length(New);
    end
    else
      Line := AtLine + 1;
    if not Result then
      Exit;
  end;
end;

end.
