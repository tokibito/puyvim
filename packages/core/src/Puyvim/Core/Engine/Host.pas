unit Puyvim.Core.Engine.Host;

// What the editor needs from the OS and from the program that draws it.

interface

uses
  System.SysUtils;

type
  // The message is for the user
  EHostError = class(Exception);

  // Gets the content of a file ('' when there is none) and gives the new one
  TContentChange = reference to function(const Old: string): string;

  IHost = interface
    // False when there is no such file. Raises EHostError when it cannot be read
    function TryReadFile(const Path: string; out Bytes: TBytes): Boolean;
    // Leaves the old file as it was when something goes wrong. Keeps permissions and links. BackupPath is '' for no backup
    procedure WriteFile(const Path: string; const Bytes: TBytes; const BackupPath: string);
    // Something that changes when the file changes; '' when there is none
    function StampOf(const Path: string): string;
    function IsWritable(const Path: string): Boolean;
    function FolderExists(const Path: string): Boolean;
    // From the working directory, with `~`
    function FullPath(const Path: string): string;
    function CurrentFolder: string;
    procedure ChangeFolder(const Path: string);
    function HomeFolder: string;
    // The names in a folder; those of folders end with a slash
    function ListFolder(const Path: string): TArray<string>;
    procedure DeleteFile(const Path: string);
    // Files for the user alone, such as swap files. The folder is made when it is missing
    procedure WritePrivateFile(const Path, Text: string);
    // Reads and writes a private file while no other puyvim does
    procedure ChangePrivateFile(const Path: string; const Change: TContentChange);
    // Where swap files, the positions in files and the like go
    function StateFolder: string;
    // Where config.toml is
    function ConfigFolder: string;
    // Gives the text to the command and gets what it writes, errors included
    function RunFilter(const Shell, Command, Input: string; out Output: string): Integer;
    function ProcessId: Integer;
    function IsProcessRunning(Id: Integer): Boolean;
    // Milliseconds since some moment
    function Ticks: Int64;
    // For the user, such as `2027-01-01 12:00`
    function TimeText: string;
    function Environment(const Name: string): string;
  end;

  IFrontend = interface
    // Waits until there is a key; with a timeout, not longer than that. False when none came, or never will
    function ReadKey(TimeoutMs: Integer; out Key: Char): Boolean;
    // The text that belongs to KeyPaste
    function TakePaste: string;
    // Gives the terminal to the command and waits for Enter afterwards
    procedure RunInteractive(const Shell, Command: string);
    procedure Bell;
    // Ctrl-Z: back to the shell until the user comes again
    procedure Suspend;
    // The user has pressed Ctrl-C while something runs. Lets the program look after its input, too
    function WasInterrupted: Boolean;
    // What belongs to KeyMouse
    function TakeMouse(out X, Y: Integer; out Action: Char): Boolean;
  end;

implementation

end.
