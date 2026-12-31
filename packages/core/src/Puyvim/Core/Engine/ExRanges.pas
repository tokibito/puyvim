unit Puyvim.Core.Engine.ExRanges;

// The range at the start of a command line, and the name of the command.

interface

uses
  Puyvim.Core.Engine.Motions,
  Puyvim.Core.Engine.Session;

type
  TExCommand = record
    // As it is in the table, without the letters left out; '' for a range alone
    Name: string;
    HasBang: Boolean;
    Argument: string;
    // How many lines were given: 0, 1 or 2
    RangeCount: Integer;
    First: Integer;
    Last: Integer;
  end;

// Rest has what follows `|`
function ParseCommand(
  const Session: TSession;
  const Motions: TMotions;
  const Text: string;
  out Rest: string
): TExCommand;
// The names that start with this, for the completion
function CommandNames(const Start: string): TArray<string>;

implementation

// Some calls give more than is needed here
{$WARN unused-variable OFF}

uses
  Puyvim.Core.Regex.Pattern,
  Puyvim.Core.Text.Positions,
  System.Math,
  System.SysUtils;

const
  // The brackets have the letters that can be left out. The order decides for the ones that would fit two names
  Table =
      'a[ppend] ar[gs] bN[ext] b[uffer] bd[elete] bf[irst] bl[ast] bm[odified] bn[ext] bp[revious] br[ewind] buffers bun[load] ' +
      'bw[ipeout] c[hange] cd changes chd[ir] clo[se] co[py] colo[rscheme] d[elete] delm[arks] di[splay] e[dit] ene[w] ex exi[t] f[ile] ' +
      'files filet[ype] fir[st] g[lobal] go[to] h[elp] hid[e] his[tory] i[nsert] j[oin] ju[mps] k l[ist] la[st] ls m[ove] ma[rk] marks ' +
      'N[ext] n[ext] new noh[lsearch] norm[al] nu[mber] on[ly] p[rint] P[rint] prev[ious] pu[t] pw[d] q[uit] qa[ll] quita[ll] r[ead] ' +
      'rec[over] red[o] redr[aw] reg[isters] ret[ab] rew[ind] s[ubstitute] sN[ext] sav[eas] sb[uffer] se[t] setf[iletype] setg[lobal] setl[ocal] sil[ent] ' +
      'sor[t] sp[lit] sta[rtinsert] stopi[nsert] sv[iew] sy[ntax] t tabN[ext] tabc[lose] tabe[dit] tabfir[st] tabl[ast] tabm[ove] tabn[ext] tabnew tabo[nly] ' +
      'tabp[revious] tabr[ewind] tabs u[ndo] undol[ist] up[date] v[global] ve[rsion] vie[w] vne[w] vs[plit] w[rite] wa[ll] wq wqa[ll] x[it] ' +
      'xa[ll] y[ank] yankhistory';
  // These take a `|` as a part of their argument
  TakesBar = ' global vglobal normal ! read! write! ';

var
  Names: TArray<string>;
  Shortest: TArray<Integer>;

procedure BuildTable;
begin
  for var Entry in Table.Split([' ']) do
  begin
    var Open := Entry.IndexOf('[');
    Names := Names + [Entry.Replace('[', '').Replace(']', '')];
    if Open < 0 then
      Open := Length(Entry);
    Shortest := Shortest + [Open];
  end;
end;

function CommandNames(const Start: string): TArray<string>;
begin
  if Names = nil then
    BuildTable;
  Result := nil;
  for var Name in Names do
    if Name.StartsWith(Start) then
      Result := Result + [Name];
end;

function FullName(const Text: string): string;
begin
  if Names = nil then
    BuildTable;
  Result := '';
  // A full name wins
  for var Name in Names do
    if Name = Text then
      Exit(Name);
  for var I := 0 to High(Names) do
    if (Length(Text) >= Shortest[I]) and Names[I].StartsWith(Text) then
      Exit(Names[I]);
end;

type
  TRangeParser = record
    Session: TSession;
    Motions: TMotions;
    Text: string;
    At: Integer;
    procedure SkipBlanks;
    function Peek: Char;
    function TryAddress(Base: Integer; out Line: Integer): Boolean;
  end;

procedure TRangeParser.SkipBlanks;
begin
  while (At < Length(Text)) and (Text[At + 1] in [' ', #9]) do
    Inc(At);
end;

function TRangeParser.Peek: Char;
begin
  Result := #0;
  if At < Length(Text) then
    Result := Text[At + 1];
end;

function TRangeParser.TryAddress(Base: Integer; out Line: Integer): Boolean;
begin
  SkipBlanks;
  Line := Base;
  var Found := True;
  var C := Peek;
  case C of
    '.':
      Inc(At);
    '$':
    begin
      Line := Session.Document.LineCount;
      Inc(At);
    end;
    '0'..'9':
    begin
      Line := 0;
      while Peek in ['0'..'9'] do
      begin
        Line := Min(Line, 100000000) * 10 + Ord(Peek) - 48;
        Inc(At);
      end;
    end;
    '''':
    begin
      Inc(At);
      Line := Motions.MarkPos(Peek).Line;
      Inc(At);
    end;
    '/', '?':
    begin
      Inc(At);
      var Pattern := '';
      var Rest := '';
      SplitPattern(Text.Substring(At), C, Pattern, Rest);
      At := Min(Length(Text), At + Length(Pattern) + 1);
      if Pattern = '' then
        Pattern := Session.Search.Text
      else
      begin
        Session.Search.Text := Pattern;
        Session.Registers.LastSearch := Pattern;
      end;
      if Pattern = '' then
        raise EEditorError.Create('E35: No previous regular expression');
      var Match := Default(TMatch);
      var Wrapped := False;
      // The line of the base does not count
      var From := TPos.At(Base, 0);
      if C = '/' then
        From.Col := MaxInt;
      if not Session.FindMatch(Session.Compile(Pattern), From, C = '/', False, Match, Wrapped) then
        raise EEditorError.Create('E486: Pattern not found: ' + Pattern);
      Line := Match.Whole.First.Line;
    end;
    '+', '-': ;
  else
    Found := False;
  end;
  if not Found then
    Exit(False);
  SkipBlanks;
  while Peek in ['+', '-', '0'..'9'] do
  begin
    var Sign := 1;
    if Peek in ['+', '-'] then
    begin
      if Peek = '-' then
        Sign := -1;
      Inc(At);
    end;
    var Number := 1;
    if Peek in ['0'..'9'] then
    begin
      Number := 0;
      while Peek in ['0'..'9'] do
      begin
        Number := Min(Number, 100000000) * 10 + Ord(Peek) - 48;
        Inc(At);
      end;
    end;
    Inc(Line, Sign * Number);
    SkipBlanks;
  end;
  Result := True;
end;

// Where the command ends: at a `|` without a backslash or Ctrl-V before it
function FindBar(const Text: string): Integer;
begin
  var I := 0;
  while I < Length(Text) do
  begin
    if Text[I + 1] in ['\', #22] then
      Inc(I)
    else if Text[I + 1] = '|' then
      Exit(I);
    Inc(I);
  end;
  Result := -1;
end;

function ParseCommand(
  const Session: TSession;
  const Motions: TMotions;
  const Text: string;
  out Rest: string
): TExCommand;
begin
  Rest := '';
  Result := Default(TExCommand);
  var Parser := Default(TRangeParser);
  Parser.Session := Session;
  Parser.Motions := Motions;
  Parser.Text := Text;
  while Parser.Peek in [' ', #9, ':'] do
    Inc(Parser.At);
  var Current := Session.Window.Cursor.Line;
  Result.First := Current;
  Result.Last := Current;
  if Parser.Peek = '%' then
  begin
    Inc(Parser.At);
    Result.First := 1;
    Result.Last := Session.Document.LineCount;
    Result.RangeCount := 2;
  end
  else if (Parser.Peek = '*') then
  begin
    Inc(Parser.At);
    Result.First := Motions.MarkPos('<').Line;
    Result.Last := Motions.MarkPos('>').Line;
    Result.RangeCount := 2;
  end
  else
    while True do
    begin
      var Line := 0;
      var HasAddress := Parser.TryAddress(Current, Line);
      Parser.SkipBlanks;
      if not HasAddress and not (Parser.Peek in [',', ';']) then
        Break;
      Result.First := Result.Last;
      Result.Last := Line;
      if Result.RangeCount = 0 then
        Result.First := Line;
      Inc(Result.RangeCount, Ord(Result.RangeCount < 2));
      if not (Parser.Peek in [',', ';']) then
        Break;
      if Parser.Peek = ';' then
        Current := Line;
      Inc(Parser.At);
      // `1,` stands for `1,.`
      Parser.SkipBlanks;
      if not (Parser.Peek in ['0'..'9', '.', '$', '''', '/', '?', '+', '-']) then
      begin
        Result.First := Result.Last;
        Result.Last := Current;
        Result.RangeCount := 2;
        Break;
      end;
    end;
  if Result.First > Result.Last then
  begin
    if Session.Ask('Backwards range given, OK to swap (y/n)?', 'yn') <> 'y' then
      raise ECommandAborted.Create;
    var Other := Result.First;
    Result.First := Result.Last;
    Result.Last := Other;
  end;
  Parser.SkipBlanks;
  while Parser.Peek = ':' do
    Inc(Parser.At);
  var Tail := Text.Substring(Parser.At);
  if (Tail = '') or (Tail[1] = '"') then
    Exit;
  if Tail[1] = '|' then
  begin
    Rest := Tail.Substring(1);
    Exit;
  end;
  // The name: letters, or one of the signs
  var Stop := 0;
  while (Stop < Length(Tail)) and (Tail[Stop + 1] in ['a'..'z', 'A'..'Z']) do
    Inc(Stop);
  if Stop = 0 then
  begin
    case Tail[1] of
      '&':
        Stop := IfThen(Tail.StartsWith('&&'), 2, 1);
      '!', '<', '>', '=', '#', '@', '~':
        Stop := 1;
    else
      raise EEditorError.Create('E492: Not an editor command: ' + Text.Trim);
    end;
    Result.Name := Tail.Substring(0, Stop);
  end
  else
  begin
    var Name := Tail.Substring(0, Stop);
    Result.Name := FullName(Name);
    // `:s` takes its flags without a blank, `:k` and `:d` the letter behind it
    if (Result.Name = '') and (Name[1] = 's') and
        (Name.Substring(1).Trim(['g', 'c', 'i', 'I', 'n', 'e', 'r', 'p']) = '') then
    begin
      Result.Name := 'substitute';
      Stop := 1;
    end
    else if (Result.Name = '') and (Name[1] = 'k') and (Length(Name) = 2) then
    begin
      Result.Name := 'k';
      Stop := 1;
    end;
    if Result.Name = '' then
      raise EEditorError.Create('E492: Not an editor command: ' + Text.Trim);
  end;
  Tail := Tail.Substring(Stop);
  if Result.Name.IsEmpty = False then
    if Tail.StartsWith('!') and (Result.Name <> '!') then
    begin
      Result.HasBang := True;
      Tail := Tail.Substring(1);
    end;
  if Result.Name <> 'normal' then
    Tail := Tail.TrimLeft([' ', #9])
  else if Tail.StartsWith(' ') then
    Tail := Tail.Substring(1);
  var Key := ' ' + Result.Name +
      IfThen(
        ((Result.Name = 'read') or (Result.Name = 'write')) and Tail.StartsWith('!'),
        '!',
        ''
      ) + ' ';
  if not TakesBar.Contains(Key) then
  begin
    var Bar := FindBar(Tail);
    if Bar >= 0 then
    begin
      Rest := Tail.Substring(Bar + 1);
      Tail := Tail.Substring(0, Bar);
    end;
    Tail := Tail.Replace('\|', '|').Replace(#22'|', '|');
  end;
  Result.Argument := Tail;
end;

end.
