unit Puyvim.Core.Engine.Input;

// The keys that wait to be read: from the user, from mappings, from macros, and those that `.` puts in.

interface

uses
  Puyvim.Core.Engine.Host,
  System.Generics.Collections,
  System.SysUtils;

type
  TMapMode = (None, Normal, Visual, Operator_, Insert, CommandLine);

  // The keys that wait, put aside while others run
  TSavedInput = record
    Stuffed: string;
    Queue: string;
    Flags: string;
    Frontend: IFrontend;
    HasEnded: Boolean;
  end;

  TInput = class
  private
    FMaps: array[TMapMode] of TDictionary<string, string>;
    // The longest key sequence of each mode
    FLongest: array[TMapMode] of Integer;
    // Keys of the editor itself, never mapped
    FStuffed: string;
    FStuffedAt: Integer;
    FQueue: string;
    // For each key of the queue: `t` typed, `m` may be mapped, `n` may not
    FFlags: string;
    FAt: Integer;
    FHasEnded: Boolean;
    FWasTyped: Boolean;
    FRecorded: string;
    FIsRecording: Boolean;
    function Fetch(TimeoutMs: Integer): Boolean;
    function ApplyMap(Mode: TMapMode): Boolean;
    procedure Compact;
  public
    Frontend: IFrontend;
    // To be done when the user makes a pause. HasWork tells whether there is something
    HasWork: TFunc<Boolean>;
    OnPause: TProc;
    // How long to wait for the rest of a mapping; -1 for ever
    MapTimeout: Integer;
    // A pasted text that waits behind KeyPaste
    Pasted: TQueue<string>;
    constructor Create;
    destructor Destroy; override;
    procedure Map(Mode: TMapMode; const Keys, Actions: string);
    function Next(Mode: TMapMode): Char;
    // A key that comes within the time, without taking it
    function WaitFor(TimeoutMs: Integer): Boolean;
    // Before everything else that waits
    procedure Stuff(const Keys: string);
    procedure Push(const Keys: string; MayBeMapped: Boolean);
    // As if the user had typed them, after what waits
    procedure Feed(const Keys: string);
    procedure Flush;
    // Drops what macros and mappings have left, as after an error
    procedure FlushUntyped;
    // Between the two, only the given keys are there, and Esc when they are used up
    function PutAside(const Keys: string; MayBeMapped: Boolean): TSavedInput;
    procedure TakeBack(const Saved: TSavedInput);
    function IsEmpty: Boolean;
    function HasStuffed: Boolean;
    // Whether a key was typed since the last call
    function TakeWasTyped: Boolean;
    procedure StartRecording;
    // Without the last Drop keys
    function StopRecording(Drop: Integer): string;
    // The keys ended while more were wanted; Esc took their place
    property HasEnded: Boolean read FHasEnded write FHasEnded;
    property IsRecording: Boolean read FIsRecording;
  end;

implementation

uses
  Puyvim.Core.Config.Keys,
  System.Math;

const
  // Shorter than between two keys of most people, longer than between those of a held key
  PauseTime = 50;

constructor TInput.Create;
begin
  inherited Create;
  for var Mode := Low(TMapMode) to High(TMapMode) do
    FMaps[Mode] := TDictionary<string, string>.Create;
  Pasted := TQueue<string>.Create;
  MapTimeout := 1000;
end;

destructor TInput.Destroy;
begin
  for var Mode := Low(TMapMode) to High(TMapMode) do
    FMaps[Mode].Free;
  Pasted.Free;
  inherited;
end;

procedure TInput.Map(Mode: TMapMode; const Keys, Actions: string);
begin
  FMaps[Mode].AddOrSetValue(Keys, Actions);
  FLongest[Mode] := Max(FLongest[Mode], Length(Keys));
end;

procedure TInput.Compact;
begin
  if (FAt > 1000) or (FAt >= Length(FQueue)) then
  begin
    FQueue := FQueue.Substring(FAt);
    FFlags := FFlags.Substring(FAt);
    FAt := 0;
  end;
end;

function TInput.Fetch(TimeoutMs: Integer): Boolean;
begin
  var Key := #0;
  Result := False;
  if Frontend = nil then
    Exit;
  var Rest := TimeoutMs;
  if Assigned(HasWork) and ((Rest < 0) or (Rest > PauseTime)) and HasWork() then
  begin
    Result := Frontend.ReadKey(PauseTime, Key);
    if not Result then
      OnPause();
    if Rest > 0 then
      Dec(Rest, PauseTime);
  end;
  if not Result then
    Result := Frontend.ReadKey(Rest, Key);
  if Result then
  begin
    if Key = KeyPaste then
      Pasted.Enqueue(Frontend.TakePaste);
    FQueue := FQueue + Key;
    FFlags := FFlags + 't';
  end;
end;

function TInput.ApplyMap(Mode: TMapMode): Boolean;
begin
  Result := False;
  if (Mode = TMapMode.None) or (FLongest[Mode] = 0) then
    Exit;
  while True do
  begin
    // The longest mapping that is there, unless a longer one is still possible
    var Found := 0;
    var MayGrow := False;
    var Available := 0;
    while (FAt + Available < Length(FFlags)) and (Available < FLongest[Mode]) and
        (FFlags[FAt + Available + 1] <> 'n') do
      Inc(Available);
    if Available = 0 then
      Exit;
    for var Keys in FMaps[Mode].Keys do
      if Length(Keys) <= Available then
      begin
        if (Length(Keys) > Found) and (Copy(FQueue, FAt + 1, Length(Keys)) = Keys) then
          Found := Length(Keys);
      end
      else if (FAt + Available = Length(FQueue)) and
          (Copy(Keys, 1, Available) = Copy(FQueue, FAt + 1, Available)) then
        MayGrow := True;
    if MayGrow and Fetch(MapTimeout) then
      Continue;
    if Found = 0 then
      Exit;
    var Keys := Copy(FQueue, FAt + 1, Found);
    if Copy(FFlags, FAt + 1, Found).Contains('t') then
    begin
      FWasTyped := True;
      if FIsRecording then
        FRecorded := FRecorded + Keys;
    end;
    Inc(FAt, Found);
    Push(FMaps[Mode][Keys], False);
    Exit(True);
  end;
end;

function TInput.Next(Mode: TMapMode): Char;
begin
  Result := Escape;
  if HasStuffed then
  begin
    Inc(FStuffedAt);
    Exit(FStuffed[FStuffedAt]);
  end;
  while True do
  begin
    if FAt >= Length(FQueue) then
    begin
      Compact;
      if not Fetch(-1) then
      begin
        FHasEnded := True;
        Exit(Escape);
      end;
    end;
    if ApplyMap(Mode) then
      Continue;
    Inc(FAt);
    Result := FQueue[FAt];
    if FFlags[FAt] = 't' then
    begin
      FWasTyped := True;
      if FIsRecording then
        FRecorded := FRecorded + Result;
    end;
    Compact;
    Exit;
  end;
end;

function TInput.WaitFor(TimeoutMs: Integer): Boolean;
begin
  Result := not IsEmpty or Fetch(TimeoutMs);
end;

procedure TInput.Stuff(const Keys: string);
begin
  FStuffed := Keys + FStuffed.Substring(FStuffedAt);
  FStuffedAt := 0;
end;

procedure TInput.Push(const Keys: string; MayBeMapped: Boolean);
begin
  var Flag := 'n';
  if MayBeMapped then
    Flag := 'm';
  FQueue := Keys + FQueue.Substring(FAt);
  FFlags := StringOfChar(Flag, Length(Keys)) + FFlags.Substring(FAt);
  FAt := 0;
end;

procedure TInput.Feed(const Keys: string);
begin
  FQueue := FQueue + Keys;
  FFlags := FFlags + StringOfChar('t', Length(Keys));
end;

procedure TInput.Flush;
begin
  FStuffed := '';
  FStuffedAt := 0;
  FQueue := '';
  FFlags := '';
  FAt := 0;
end;

procedure TInput.FlushUntyped;
begin
  FStuffed := '';
  FStuffedAt := 0;
  var First := FAt;
  while (First < Length(FFlags)) and (FFlags[First + 1] <> 't') do
    Inc(First);
  FQueue := FQueue.Substring(First);
  FFlags := FFlags.Substring(First);
  FAt := 0;
end;

function TInput.PutAside(const Keys: string; MayBeMapped: Boolean): TSavedInput;
begin
  Result := Default(TSavedInput);
  Result.Stuffed := FStuffed.Substring(FStuffedAt);
  Result.Queue := FQueue.Substring(FAt);
  Result.Flags := FFlags.Substring(FAt);
  Result.Frontend := Frontend;
  Result.HasEnded := FHasEnded;
  Flush;
  Frontend := nil;
  FHasEnded := False;
  Push(Keys, MayBeMapped);
end;

procedure TInput.TakeBack(const Saved: TSavedInput);
begin
  FStuffed := Saved.Stuffed;
  FStuffedAt := 0;
  FQueue := Saved.Queue;
  FFlags := Saved.Flags;
  FAt := 0;
  Frontend := Saved.Frontend;
  FHasEnded := Saved.HasEnded;
end;

function TInput.HasStuffed: Boolean;
begin
  Result := FStuffedAt < Length(FStuffed);
end;

function TInput.IsEmpty: Boolean;
begin
  Result := not HasStuffed and (FAt >= Length(FQueue));
end;

function TInput.TakeWasTyped: Boolean;
begin
  Result := FWasTyped;
  FWasTyped := False;
end;

procedure TInput.StartRecording;
begin
  FIsRecording := True;
  FRecorded := '';
end;

function TInput.StopRecording(Drop: Integer): string;
begin
  FIsRecording := False;
  Result := Copy(FRecorded, 1, Length(FRecorded) - Drop);
end;

end.
