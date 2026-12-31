unit Puyvim.Core.Text.Documents;

// A buffer with what belongs to it besides its lines: the file, its form and its options.

interface

uses
  Puyvim.Core.Config.Options,
  Puyvim.Core.Text.Buffer,
  Puyvim.Core.Text.Files,
  Puyvim.Core.Text.Positions;

type
  TDocument = class(TBuffer)
  private
    FNumber: Integer;
    FOptions: TOptions;
  public
    // The full path; '' for a buffer without a name
    Path: string;
    // Whether the lines were read. A buffer of the command line is only read when it is shown
    IsLoaded: Boolean;
    // `:bdelete` takes it from the list but keeps its marks and options
    IsListed: Boolean;
    Form: TFileForm;
    // What the file looked like when it was read or written, to find out whether another program has changed it
    Stamp: string;
    // The file is new
    IsNew: Boolean;
    // The swap file with the changes that are not saved
    SwapPath: string;
    SwapVersion: Integer;
    // The cursor of the last window that has shown it
    Cursor: TPos;
    // Goes up when another buffer is shown, to find the one used last
    LastUse: Integer;
    // Given by `:e ++enc=`; '' to find it out
    ForcedEncoding: string;
    ForcedEnding: string;
    constructor Create(Number: Integer; const Options: TOptions);
    property Number: Integer read FNumber;
    property Options: TOptions read FOptions;
  end;

implementation

constructor TDocument.Create(Number: Integer; const Options: TOptions);
begin
  inherited Create;
  FNumber := Number;
  FOptions := TOptions.Create;
  FOptions.CopyFrom(Options);
  IsListed := True;
  Form := DefaultForm;
  Cursor := TPos.At(1, 0);
end;

end.
