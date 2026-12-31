program Main;

// Makes up keys, runs them here and in the real Vim and shows the first differences:
//   puy run tools/fuzz.pas VIM [CASES] [SEED]
// Marks are not compared. The same seed gives the same keys.

uses
  Puy.CommandLine,
  Puyvim.Compat.Cases,
  System.SysUtils;

const
  Texts: array[0..5] of string = (
    'foo bar(baz) qux|  second line, here|||fourth one. Two!  three|x|"quoted text" and (nested (b) [c])',
    'function f(a, b) {|'#9'if (a) {|'#9#9'return b;|'#9'}|}||tail',
    '日本語 テキスト。 abc|ひらがなカタカナ漢字|  half ｱｲｳ',
    'one|two|three|four|five|six|seven|eight',
    'a 1 b 22 c -3|007 0x1f 0b11|9|last 99 words',
    'One sentence. Two  sentences! "Three?" (four.)|next para goes on|here.||    indented para|      more|'
  );
  Motions =
      'h j k l w b e ge W B E 0 ^ $ gg G f<char> F<char> t<char> T<char> ; , ( ) { } % + - _ <num>j <num>k <num>l <num>w <num>b ' +
      '<num>G <num>| g_ iw aw iW aW ip ap is as i( a( i" a" i{ a{ i[ a[ `a ''a n N * #';
  Moves =
      'h j k l w b e ge W B E 0 ^ $ gg G f<char> F<char> t<char> ; , ( ) { } % + - <num>j <num>w <num>G n N * # j j w w';
  Operators = 'd d d c y y gu gU g~ > <lt>';
  Simple =
      'x X D J gJ ~ p P gp gP dd yy <num>dd <num>yy r<char> <num>x <num>J u <C-r> . . . <num>. ma U yiw Y <C-a> <C-x> & && ' +
      'xp ddp >> <lt><lt> guu gUU g~~ "ayy "ap "Ayw "_dd qaxjq@a @a';
  Inserts = 'i a I A o O s S C cw cc <num>i <num>a R <num>s <num>o gi cb c$ cj ck ciw caw ci(';
  Typed =
      'x foo a<BS>b a<CR>b <CR> <BS> <BS><BS> <C-w> <C-u> <C-r>" 日本 <Tab> <Left>x <C-o>x <C-e> <C-y> ab<space>cd <Del>';
  Visuals = 'v V <C-v>';
  VisualEnds =
      'd x y c<text><Esc> ~ u U J gJ > <lt> r<char> p P o<motion>d O<motion>d I<text><Esc> A<text><Esc> <Esc>gvd D Y s<text><Esc> $d $y $A<text><Esc>';
  Commands =
      ':s/<char>/X/ :s/<char>/<lt>&>/g :%s/<char>/yy/g :<num>d :.,.+1d :<num>,$j :m0 :t. :m$ :g/<char>/d :g/<char>/norm<space>Ax :v/<char>/d :<num>,<num>y ' +
      ':pu :>> :%norm<space>wdw :sort :%s/\w\+/[&]/ :k<space>a :%s/o\n/-/ :<num>,<num>s/$/;/ :noh';

var
  State: UInt64;

function Next(Limit: Integer): Integer;
begin
  State := (State * 6364136223846793005 + 1442695040888963407) and $7FFFFFFFFFFFFFFF;
  Result := Integer((State shr 33) mod UInt64(Limit));
end;

function Pick(const Words: string): string;
begin
  var All := Words.Split([' ']);
  Result := All[Next(Length(All))];
end;

function Fill(const Text: string): string;
begin
  Result := Text;
  while Result.Contains('<num>') do
  begin
    var At := Result.IndexOf('<num>');
    Result := Result.Substring(0, At) + IntToStr(2 + Next(4)) + Result.Substring(At + 5);
  end;
  while Result.Contains('<char>') do
  begin
    var At := Result.IndexOf('<char>');
    Result := Result.Substring(0, At) + Pick('a e o r t ( ) x 1 , 漢 .') + Result.Substring(At + 6);
  end;
  while Result.Contains('<text>') do
  begin
    var At := Result.IndexOf('<text>');
    Result := Result.Substring(0, At) + Pick(Typed) + Result.Substring(At + 6);
  end;
  while Result.Contains('<motion>') do
  begin
    var At := Result.IndexOf('<motion>');
    Result := Result.Substring(0, At) + Fill(Pick(Moves)) + Result.Substring(At + 8);
  end;
  Result := Result.Replace('<space>', ' ');
end;

function Command: string;
begin
  case Next(20) of
    0..4: Result := Fill(Pick(Moves));
    5..8: Result := Fill(Pick(Operators) + Pick(Motions));
    9..12: Result := Fill(Pick(Simple));
    13..15: Result := Fill(Pick(Inserts)) + Fill(Pick(Typed)) + Fill(Pick(Typed)) + '<Esc>';
    16..17: Result := Pick(Visuals) + Fill(Pick(Moves)) + Fill(Pick(Moves)) +
        Fill(Pick(VisualEnds));
  else
    Result := Fill(Pick(Commands)) + '<CR>';
  end;
end;

begin
  var Args := TCommandLine.Arguments;
  var Count := 2000;
  if Length(Args) > 1 then
    Count := Args[1].ToInteger;
  var Seed := 1;
  if Length(Args) > 2 then
    Seed := Args[2].ToInteger;
  State := UInt64(Seed);
  var Cases: TArray<TCase> := nil;
  SetLength(Cases, Count);
  for var I := 0 to Count - 1 do
  begin
    var One := Default(TCase);
    One.Text := Texts[Next(Length(Texts))].Split(['|']);
    One.Line := 1 + Next(Length(One.Text));
    One.Col := Next(8);
    One.Skip := ['mark'];
    // Something for `.` that is the same on both sides
    One.Keys := 'i<Esc>';
    for var J := 0 to Next(4) do
      One.Keys := One.Keys + Command;
    One.Name := IntToStr(I) + ' at ' + IntToStr(One.Line) + ',' + IntToStr(One.Col) + ' in ' +
        One.Text[0] + ': ' + One.Keys;
    Cases[I] := One;
  end;
  var Expected := RunInVim(Args[0], '.', Cases);
  var Differences := 0;
  var Stopped := 0;
  for var I := 0 to Count - 1 do
  begin
    var Actual := '';
    try
      Actual := WithoutSkipped(Cases[I], RunHere(Cases[I]));
    except
      on E: Exception do
        Actual := E.ClassName + ': ' + E.Message + #10;
    end;
    var Theirs := WithoutSkipped(Cases[I], Expected[I]);
    if (Actual = Theirs) or (Theirs = '') then
    begin
      if Theirs = '' then
      begin
        Inc(Stopped);
        WriteLn('Vim stops: ', Cases[I].Name);
      end;
      Continue;
    end;
    Inc(Differences);
    if Differences <= 60 then
    begin
      WriteLn('=== ', Cases[I].Name);
      for var Line in Theirs.Split([#10]) do
        if (Line <> '') and not (#10 + Actual).Contains(#10 + Line + #10) then
          WriteLn('  vim    ', Line);
      for var Line in Actual.Split([#10]) do
        if (Line <> '') and not (#10 + Theirs).Contains(#10 + Line + #10) then
          WriteLn('  puyvim ', Line);
    end;
  end;
  WriteLn(Differences, ' differences in ', Count, ' cases, ', Stopped, ' stopped Vim');
  ExitCode := Ord(Differences > 0);
end.
