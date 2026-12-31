unit Puyvim.Tui.App;

// The command line.

interface

function RunPuyvim(const Args: TArray<string>): Integer;

implementation

uses
  Puy.CommandLine,
  Puy.Console,
  Puy.OS,
  Puy.Process,
  Puy.Runtime,
  Puyvim.Core.Config.Options,
  Puyvim.Core.Engine.Editor,
  Puyvim.Core.Engine.Host,
  Puyvim.Host.Clipboard,
  Puyvim.Host.SystemHost,
  Puyvim.Tui.Terminal,
  System.IOUtils,
  System.SysUtils;

type
  EUsage = class(Exception);

  TArguments = record
    Opening: TOpening;
    ConfigPath: string;
    IsClean: Boolean;
    ShowsHelp: Boolean;
    ShowsVersion: Boolean;
    ReadsInput: Boolean;
    InputFile: string;
  end;

const
  // Not for users: the text of the standard input, from the first start of the program
  InputFileOption = '--input-file=';
  InputFileName = 'puyvim-input-';
  // On Windows, the arguments of the first start. PowerShell would change quotes in them
  ArgumentsVariable = 'PUYVIM_ARGUMENTS';
  // Raw mode needs a console that is open for writing, too, and TStdio.FromFile opens it only for reading
  ConsoleOpener = '''
    $k = Add-Type -PassThru -Namespace Puyvim -Name Kernel -MemberDefinition @'
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr CreateFile(string name, uint access, uint share, IntPtr security, uint how, uint flags, IntPtr template);
    [DllImport("kernel32.dll")]
    public static extern bool SetHandleInformation(IntPtr handle, uint mask, uint flags);
    [DllImport("kernel32.dll")]
    public static extern bool SetStdHandle(int which, IntPtr handle);
    '@
    $h = $k::CreateFile('CONIN$', 3221225472, 3, [IntPtr]::Zero, 3, 0, [IntPtr]::Zero)
    [void] $k::SetHandleInformation($h, 1, 1)
    [void] $k::SetStdHandle(-10, $h)
    & $env:PUYVIM_PROGRAM $env:PUYVIM_INPUT
    exit $LASTEXITCODE
    ''';

  Usage = '''
    usage: puyvim [OPTION...] [FILE...]

      +NUMBER          start at this line; + alone at the last one
      +/PATTERN        start at the first match
      +COMMAND         run an Ex command after the first file is read
      -                read the text from the standard input
      -R               read-only
      -o, -O, -p       each file in a window, side by side, or in a tab page
      --config FILE    use these settings
      --clean          no settings and no yank history
      --version        show the version
      --help           show this

    The settings are in ~/.config/puyvim/config.toml, on Windows in %APPDATA%\puyvim\config.toml.
    ''';

function Parse(const Args: TArray<string>): TArguments;
begin
  Result := Default(TArguments);
  var I := 0;
  var OnlyFiles := False;
  while I < Length(Args) do
  begin
    var Arg := Args[I];
    if OnlyFiles or (Arg = '') or not (Arg[1] in ['-', '+']) then
      Result.Opening.Paths := Result.Opening.Paths + [Arg]
    else if Arg[1] = '+' then
    begin
      Result.Opening.HasCommand := True;
      Result.Opening.Command := Arg.Substring(1);
    end
    else
      case Arg of
        '-': Result.ReadsInput := True;
        '--': OnlyFiles := True;
        '-R': Result.Opening.ReadOnly := True;
        '-o': Result.Opening.Layout := TFirstLayout.Rows;
        '-O': Result.Opening.Layout := TFirstLayout.Columns;
        '-p': Result.Opening.Layout := TFirstLayout.TabPages;
        '--clean': Result.IsClean := True;
        '--version', '-v': Result.ShowsVersion := True;
        '--help', '-h': Result.ShowsHelp := True;
        '--config':
        begin
          Inc(I);
          if I >= Length(Args) then
            raise EUsage.Create('--config needs a file');
          Result.ConfigPath := Args[I];
        end;
      else
        if Arg.StartsWith(InputFileOption) then
          Result.InputFile := Arg.Substring(Length(InputFileOption))
        else if Arg.StartsWith('--config=') then
          Result.ConfigPath := Arg.Substring(9)
        else
          raise EUsage.Create('unknown option ' + Arg);
      end;
    Inc(I);
  end;
  if Result.IsClean and (Result.ConfigPath <> '') then
    raise EUsage.Create('--clean and --config do not go together');
end;

function ReadInput: TBytes;
begin
  Result := nil;
  var Buffer: TBytes := nil;
  SetLength(Buffer, 65536);
  while True do
  begin
    var Count := TConsole.Input.Read(Buffer, Length(Buffer));
    if Count <= 0 then
      Break;
    Result := Result + Copy(Buffer, 0, Count);
  end;
end;

// The keys come from the standard input, which cannot be changed while the program runs. So it starts once more, with the terminal
// there and the text in a file
function StartWithTerminal: Integer;
begin
  Result := 0;
  var Guid: TGUID;
  CreateGUID(Guid);
  var Path := TPath.Combine(TPath.GetTempPath, InputFileName + GUIDToString(Guid).Substring(1, 36));
  var Text := ReadInput;
  if IsWindows then
    // The temporary folder of the user is closed for others already
    TFile.WriteAllBytes(Path, Text)
  else
  begin
    var Stream := TFile.CreateNew(
      Path,
      [TFilePermission.fpOwnerRead, TFilePermission.fpOwnerWrite]
    );
    Stream.WriteBuffer(Text, Length(Text));
    Stream.Close;
  end;
  try
    if IsWindows then
      Result := Integer(
        TCommand.Create('powershell')
            .Args(['-NoProfile', '-NonInteractive', '-Command', ConsoleOpener])
            .Env('PUYVIM_PROGRAM', GetExecutablePath)
            .Env('PUYVIM_INPUT', InputFileOption + Path)
            .Env(ArgumentsVariable, string.Join(#10, TCommandLine.Arguments))
            .Stdin(TStdio.Null)
            .Status
            .Code
      )
    else
      TCommand.Create(GetExecutablePath)
          .Args([InputFileOption + Path])
          .Args(TCommandLine.Arguments)
          .Stdin(TStdio.FromFile('/dev/tty'))
          .Exec;
  except
    on E: Exception do
    begin
      TFile.Delete(Path);
      WriteLn(ErrOutput, 'puyvim: there is no terminal to read the keys from: ', E.Message);
      Result := 1;
    end;
  end;
end;

function RunPuyvim(const Args: TArray<string>): Integer;
begin
  var What := Default(TArguments);
  try
    What := Parse(Args);
    if (What.InputFile <> '') and IsWindows then
    begin
      var InputFile := What.InputFile;
      What := Parse(GetEnvironmentVariable(ArgumentsVariable).Split([#10]));
      What.InputFile := InputFile;
    end;
  except
    on E: EUsage do
    begin
      WriteLn(ErrOutput, 'puyvim: ', E.Message);
      WriteLn(ErrOutput, 'Try `puyvim --help`');
      Exit(2);
    end;
  end;
  var Version := 'puyvim ' + TRuntime.BuildInfo.PackageVersion;
  if What.ShowsVersion then
  begin
    WriteLn(Version);
    Exit(0);
  end;
  if What.ShowsHelp then
  begin
    Write(Usage);
    Exit(0);
  end;
  if What.InputFile <> '' then
  begin
    What.Opening.HasInput := True;
    What.Opening.Input := TFile.ReadAllBytes(What.InputFile);
    if TPath.GetFileName(What.InputFile).StartsWith(InputFileName) then
      TFile.Delete(What.InputFile);
  end;
  var ReadsText := What.ReadsInput and (What.InputFile = '');
  if not TConsole.IsTerminal(TStandardStream.Output) or
      (not ReadsText and not TConsole.IsTerminal(TStandardStream.Input)) then
  begin
    WriteLn(ErrOutput, 'puyvim: this is not a terminal');
    Exit(1);
  end;
  if ReadsText then
    Exit(StartWithTerminal);
  var Host := TSystemHost.Create;
  var Terminal := TTerminal.Create(Host);
  var Editor := TEditor.Create(Host, Terminal);
  try
    Terminal.Editor := Editor;
    Editor.Commands.VersionText := Version;
    Editor.Session.Registers.Clipboard := TSystemClipboard.Create;
    if What.IsClean then
    begin
      Editor.Settings.HasYankHistory := False;
      Editor.UseDefaults;
    end
    else
      Editor.LoadSettings(What.ConfigPath);
    var Size := TConsole.Size;
    if (Size.Columns > 0) and (Size.Rows > 0) then
    begin
      Editor.Session.ScreenWidth := Size.Columns;
      Editor.Session.ScreenHeight := Size.Rows;
      Editor.Session.Arrange;
    end;
    try
      Terminal.Run(
        procedure
        begin
          Editor.Open(What.Opening);
        end
      );
    except
      on E: Exception do
      begin
        WriteLn(ErrOutput, 'puyvim: ', E.ClassName, ': ', E.Message);
        WriteLn(
          ErrOutput,
          'The texts that were not saved are in the swap files. Open the files again to get them back.'
        );
        Exit(1);
      end;
    end;
    Editor.Finish;
    Result := Editor.Session.ExitCode;
  finally
    Terminal.Editor := nil;
    Editor.Free;
  end;
end;

end.
