program Main;

// Runs cases here and in the real Vim and shows where they differ:
//   puy run tools/compare.pas VIM [FILE...]
// With `--record` before VIM, writes what Vim does to expected/ instead.

uses
  Puy.CommandLine,
  Puyvim.Compat.Cases,
  System.IOUtils,
  System.SysUtils;

begin
  var Args := TCommandLine.Arguments;
  var Records := (Length(Args) > 0) and (Args[0] = '--record');
  if Records then
    Args := Copy(Args, 1, Length(Args));
  var Files := Copy(Args, 1, Length(Args));
  if Files = nil then
    Files := TDirectory.GetFiles('cases', '*.toml');
  var Differences := 0;
  for var Path in Files do
  begin
    var Cases := ReadCases(Path);
    var Expected := RunInVim(Args[0], '.', Cases);
    if Records then
    begin
      TFile.WriteAllText(
        TPath.Combine('expected', TPath.GetFileNameWithoutExtension(Path) + '.txt'),
        SaveResults(Cases, Expected)
      );
      Continue;
    end;
    for var I := 0 to High(Cases) do
    begin
      var Actual := '';
      try
        Actual := RunHere(Cases[I]);
      except
        on E: Exception do
          Actual := E.ClassName + ': ' + E.Message + #10;
      end;
      Actual := WithoutSkipped(Cases[I], Actual);
      Expected[I] := WithoutSkipped(Cases[I], Expected[I]);
      if Actual = Expected[I] then
        Continue;
      Inc(Differences);
      WriteLn('=== ', Cases[I].Name);
      var Theirs := Expected[I].Split([#10]);
      var Ours := Actual.Split([#10]);
      for var Line in Theirs do
        if (Line <> '') and not (#10 + Actual).Contains(#10 + Line + #10) then
          WriteLn('  vim    ', Line);
      for var Line in Ours do
        if (Line <> '') and not (#10 + Expected[I]).Contains(#10 + Line + #10) then
          WriteLn('  puyvim ', Line);
    end;
    WriteLn(Path, ': ', Length(Cases), ' cases');
  end;
  WriteLn(Differences, ' differences');
  ExitCode := Ord(Differences > 0);
end.
