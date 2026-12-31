unit Puyvim.Core.Tools.BufferList;

// The list of the buffers, to switch to one of them or to delete it.

interface

uses
  Puyvim.Core.Engine.ExCommands,
  Puyvim.Core.Engine.Files,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Documents;

type
  TBufferList = class(TRefObject, IOverlay)
  private
    FSession: TSession;
    FFiles: TFiles;
    FCommands: TExCommands;
    // The keys that have opened it close it, too
    FKeys: string;
    FTyped: string;
    FSelected: Integer;
    FNumber: string;
    FForces: Boolean;
    FShowsDeleted: Boolean;
    FNote: string;
    function Shown: TArray<TDocument>;
    procedure SelectCurrent;
  public
    constructor Create(
      const Session: TSession;
      const Files: TFiles;
      const Commands: TExCommands;
      const Keys: string
    );
    function HandleKey(Key: Char): Boolean;
    function Lines: TArray<string>;
    function Selected: Integer;
    function Title: string;
  end;

implementation

uses
  Puyvim.Core.Config.Keys,
  Puyvim.Core.Config.Options,
  System.Math,
  System.SysUtils;

constructor TBufferList.Create(
  const Session: TSession;
  const Files: TFiles;
  const Commands: TExCommands;
  const Keys: string
);
begin
  inherited Create;
  FSession := Session;
  FFiles := Files;
  FCommands := Commands;
  FKeys := Keys;
  SelectCurrent;
end;

function TBufferList.Shown: TArray<TDocument>;
begin
  Result := nil;
  for var Document in FSession.Documents do
    if Document.IsListed <> FShowsDeleted then
      Result := Result + [Document];
end;

procedure TBufferList.SelectCurrent;
begin
  FSelected := 0;
  var All := Shown;
  for var I := 0 to High(All) do
    if All[I] = FSession.Document then
      FSelected := I;
end;

function TBufferList.Title: string;
begin
  if FNote <> '' then
    Exit(FNote);
  if FForces then
    Exit('! then d: delete or w: wipe out without saving');
  Result := 'Buffers';
  if FShowsDeleted then
    Result := 'Deleted buffers';
  Result := Result +
      '   Enter: switch   u: switch and stay   s: split   d: delete   w: wipe out   l: ' +
      IfThen(FShowsDeleted, 'listed', 'deleted') + '   Esc: close';
end;

function TBufferList.Lines: TArray<string>;
begin
  Result := nil;
  for var Document in Shown do
  begin
    var Name := FFiles.DisplayName(Document);
    var Folder := '';
    if Document.Path <> '' then
    begin
      var Slash := Max(Name.LastIndexOf('/'), Name.LastIndexOf('\'));
      Folder := Name.Substring(0, Slash + 1);
      Name := Name.Substring(Slash + 1);
    end;
    var Flags := IfThen(Document.IsModified, '+', ' ');
    if Document = FSession.Document then
      Flags := Flags + '*'
    else if FSession.IsShown(Document) then
      Flags := Flags + '='
    else
      Flags := Flags + ' ';
    Result := Result + [Format('%4d %s %-24s %s', [Document.Number, Flags, Name, Folder])];
  end;
end;

function TBufferList.Selected: Integer;
begin
  Result := FSelected;
end;

function TBufferList.HandleKey(Key: Char): Boolean;
begin
  Result := True;
  FNote := '';
  // The key of the list, which can be more than one character, closes it
  FTyped := FTyped + Key;
  if FKeys.StartsWith(FTyped) then
  begin
    if FTyped = FKeys then
      Exit(False);
    Exit;
  end;
  FTyped := '';
  var All := Shown;
  if Key in ['0'..'9'] then
  begin
    FNumber := FNumber + Key;
    for var I := 0 to High(All) do
      if All[I].Number = StrToIntDef(FNumber, 0) then
        FSelected := I;
    Exit;
  end;
  var Number := FNumber;
  FNumber := '';
  var Forces := FForces;
  FForces := False;
  if (Number <> '') and (Key in [Enter, 'u', 's', 'd', 'w']) then
  begin
    var IsThere := False;
    for var Document in All do
      IsThere := IsThere or (Document.Number = StrToIntDef(Number, 0));
    if not IsThere then
    begin
      FNote := 'There is no buffer ' + Number;
      Exit;
    end;
  end;
  case Key of
    'j', KeyDown, #14: FSelected := Min(FSelected + 1, Max(0, High(All)));
    'k', KeyUp, #16: FSelected := Max(FSelected - 1, 0);
    'g', KeyHome: FSelected := 0;
    'G', KeyEnd: FSelected := Max(0, High(All));
    '!': FForces := not Forces;
    'l':
    begin
      FShowsDeleted := not FShowsDeleted;
      SelectCurrent;
    end;
    Escape, 'q', #3:
      Result := False;
    Enter, 'u', 's', 'd', 'w':
    begin
      if FSelected > High(All) then
        Exit;
      var Document := All[FSelected];
      try
        case Key of
          'd', 'w':
          begin
            FFiles.Close(Document, Forces, Key = 'w');
            FSelected := EnsureRange(FSelected, 0, Max(0, High(Shown)));
          end;
          's':
          begin
            FCommands.Execute('sbuffer ' + IntToStr(Document.Number));
            Result := False;
          end;
        else
          begin
            // Changes stay in the buffer: the list shows that it has some
            var Old := FSession.Options.Text(TOption.Hidden);
            FSession.Options.Assign(TOptionLayer.SetEverywhere, TOption.Hidden, '1');
            try
              FFiles.Show(Document, False);
            finally
              FSession.Options.Assign(TOptionLayer.SetEverywhere, TOption.Hidden, Old);
            end;
            if FShowsDeleted then
            begin
              FShowsDeleted := False;
              SelectCurrent;
            end;
            Result := Key = 'u';
          end;
        end;
      except
        on E: EEditorError do
          FNote := E.Message;
      end;
      // What the commands have said is not lost behind the list
      if (FSession.MessageKind = TMessageKind.Error) and (FNote = '') then
        FNote := FSession.Message_;
    end;
  end;
end;

end.
