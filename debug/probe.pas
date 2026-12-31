program Probe;
uses
  Puy.CommandLine,
  Puy.Console,
  Puy.OS,
  Puy.Process,
  Puy.Tasks,
  System.SysUtils;
procedure ReadSome;
begin
  for var I := 1 to 10 do
  begin
    var B: TBytes := nil;
    SetLength(B, 100);
    WriteLn('waiting');
    var N := TConsole.Input.Read(B, 100);
    Write('got ', N, ':');
    for var J := 0 to N - 1 do Write(' ', B[J]);
    WriteLn;
    if (N <= 0) or (B[0] = Ord('q')) then Exit;
  end;
end;
begin
  var A := TCommandLine.Arguments;
  case A[0] of
    'raw', 'cooked':
    begin
      WriteLn(
        'child tty=',
        TConsole.IsTerminal(TStandardStream.Input),
        ' size=',
        TConsole.Size.Columns
      );
      if A[0] = 'raw' then TConsole.WithRawMode(
        procedure
        begin
          ReadSome
        end,
        [TRawModeOption.CtrlCAsByte]
      )
      else ReadSome;
    end;
    'conin': WriteLn(
      'ended ',
      TCommand.Create(GetExecutablePath).Args([A[1]]).Stdin(TStdio.FromFile('CONIN$')).Status.Code
    );
    'cmd': WriteLn(
      'ended ',
      TCommand.Create('cmd')
          .Args(['/d', '/c', GetExecutablePath + ' ' + A[1] + ' < CONIN$'])
          .Status
          .Code
    );
    'con': WriteLn(
      'ended ',
      TCommand.Create('cmd')
          .Args(['/d', '/c', GetExecutablePath + ' ' + A[1] + ' < CON'])
          .Status
          .Code
    );
    'inherit': WriteLn('ended ', TCommand.Create(GetExecutablePath).Args([A[1]]).Status.Code);
    'ps': WriteLn(
      'ended ',
      TCommand.Create('powershell')
          .Args([
            '-NoProfile',
            '-Command',
            'Start-Process -NoNewWindow -Wait ' + GetExecutablePath + ' ' + A[1]
          ])
          .Status
          .Code
    );
  end;
end.
