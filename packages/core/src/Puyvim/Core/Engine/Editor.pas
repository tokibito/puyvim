unit Puyvim.Core.Engine.Editor;

// The editor as a whole: what a program with a screen, or a test without one, works with.

interface

uses
  Puyvim.Core.Engine.ExCommands,
  Puyvim.Core.Engine.Files,
  Puyvim.Core.Engine.Host,
  Puyvim.Core.Engine.Motions,
  Puyvim.Core.Engine.NormalMode,
  Puyvim.Core.Engine.Session,
  Puyvim.Core.Text.Documents;

type
  TEditor = class
  private
    FSession: TSession;
    FFiles: TFiles;
    FMotions: TMotions;
    FCommands: TExCommands;
    FNormal: TNormalMode;
  public
    // Without a frontend, the keys come only from Feed
    constructor Create(const Host: IHost; const Frontend: IFrontend);
    destructor Destroy; override;
    // One command, with all the keys it needs
    procedure Step;
    // Runs the keys as if they were typed. An insertion that they leave open ends
    procedure Feed(const Keys: string);
    property Session: TSession read FSession;
    property Files: TFiles read FFiles;
    property Commands: TExCommands read FCommands;
    property Normal: TNormalMode read FNormal;
  end;

implementation

constructor TEditor.Create(const Host: IHost; const Frontend: IFrontend);
begin
  inherited Create;
  FSession := TSession.Create(Host, Frontend);
  FFiles := TFiles.Create(FSession);
  FMotions := TMotions.Create(FSession);
  FCommands := TExCommands.Create(FSession, FFiles, FMotions);
  FNormal := TNormalMode.Create(FSession, FFiles, FCommands, FMotions);
  FSession.OnRunKeys := procedure(const Keys: string; MayBeMapped: Boolean)
  begin
    FNormal.RunKeys(Keys, MayBeMapped);
  end;
  FSession.OnOneCommand := procedure
  begin
    FNormal.RunOne;
  end;
  FSession.OnGoToDocument := procedure(const Document: TDocument)
  begin
    FFiles.Show(Document, False);
  end;
  FCommands.OnUndo := procedure(Redo: Boolean; Count: Integer)
  begin
    FNormal.Undo(Redo, Count);
  end;
end;

destructor TEditor.Destroy;
begin
  FNormal.Free;
  FCommands.Free;
  FMotions.Free;
  FFiles.Free;
  FSession.Free;
  inherited;
end;

procedure TEditor.Step;
begin
  FNormal.RunOne;
end;

procedure TEditor.Feed(const Keys: string);
begin
  FSession.Input.HasEnded := False;
  FSession.Input.Feed(Keys);
  while not FSession.Input.IsEmpty and not FSession.HasQuit do
    Step;
end;

end.
