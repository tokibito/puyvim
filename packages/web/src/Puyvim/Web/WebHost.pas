unit Puyvim.Web.WebHost;

// A computer with a few files that lives as long as the page.

interface

uses
  Puyvim.Core.Engine.MemoryHost;

type
  TWebHost = class(TMemoryHost)
  public
    // With the samples in the home folder
    constructor Create;
    function FullPath(const Path: string): string; override;
    function HomeFolder: string; override;
    function ListFolder(const Path: string): TArray<string>; override;
    function StateFolder: string; override;
    function ConfigFolder: string; override;
    function RunFilter(const Shell, Command, Input: string; out Output: string): Integer; override;
    function Ticks: Int64; override;
    function TimeText: string; override;
    function Environment(const Name: string): string; override;
  end;

const
  NoCommands = 'There are no other programs in the browser';

implementation

uses
  Puy.Resources,
  Puyvim.Core.Engine.Session,
  System.Diagnostics,
  System.Generics.Collections,
  System.SysUtils;

const
  Samples = 'resources/samples';
  // With the mouse on, which a finger counts for
  Settings = '''
    # :w and then :q, and puyvim starts again with these settings

    [editor]
    tab_width = 2
    indent_width = 2
    expand_tab = true
    # y, d and p use the clipboard. "" keeps them apart from it
    clipboard = "unnamedplus"

    [display]
    line_numbers = false

    [input]
    mouse = true
    ''';

constructor TWebHost.Create;
begin
  inherited Create;
  for var Name in TResources.List(Samples) do
    PutFile(HomeFolder + '/' + Name.Substring(Length(Samples) + 1), TResources.ReadAllText(Name));
  PutFile(ConfigFolder + '/config.toml', Settings);
  ChangeFolder(HomeFolder);
end;

function TWebHost.FullPath(const Path: string): string;
begin
  var Parts := TList<string>.Create;
  try
    for var Part in inherited FullPath(Path).Split(['/']) do
      if Part = '..' then
      begin
        if Parts.Count > 0 then
          Parts.Delete(Parts.Count - 1);
      end
      else if (Part <> '') and (Part <> '.') then
        Parts.Add(Part);
    Result := '/' + string.Join('/', Parts.ToArray);
  finally
    Parts.Free;
  end;
end;

function TWebHost.HomeFolder: string;
begin
  Result := '/home/demo';
end;

function TWebHost.ListFolder(const Path: string): TArray<string>;
begin
  Result := inherited ListFolder(Path);
  TArray.Sort<string>(Result);
end;

function TWebHost.StateFolder: string;
begin
  Result := HomeFolder + '/.local/state/puyvim';
end;

function TWebHost.ConfigFolder: string;
begin
  Result := HomeFolder + '/.config/puyvim';
end;

// An exit code would not do: `:%!sort` replaces the text with what the command has written
function TWebHost.RunFilter(
  const Shell, Command, Input: string;
  out Output: string
): Integer;
begin
  Output := '';
  raise EEditorError.Create(NoCommands);
end;

function TWebHost.Ticks: Int64;
begin
  Result := TStopwatch.GetTimeStamp * 1000 div TStopwatch.Frequency;
end;

function TWebHost.TimeText: string;
begin
  Result := FormatDateTime('yyyy-mm-dd hh:nn', Now);
end;

function TWebHost.Environment(const Name: string): string;
begin
  Result := '';
end;

end.
