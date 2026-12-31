unit Puyvim.Core.Text.Buffer;

// The lines of a buffer with undo and marks. Every change goes through ReplaceLines.

interface

uses
  Puyvim.Core.Text.Positions,
  System.Generics.Collections,
  System.SysUtils;

type
  TLineChange = record
    // The first line, how many lines there were and what they became
    Line: Integer;
    Before: TArray<string>;
    After: TArray<string>;
  end;

  TNamedMarks = array['a'..'z'] of TPos;

  TUndoStep = class(TRefObject)
  private
    FChanges: TArray<TLineChange>;
    FCount: Integer;
    FMarks: TNamedMarks;
    FVisualStart: TPos;
    FVisualEnd: TPos;
  public
    // Where the cursor was when the step began
    Cursor: TPos;
    procedure Add(const Change: TLineChange);
    property Count: Integer read FCount;
  end;

  // Lines from First on: OldCount of them were replaced with NewCount
  TLinesReplaced = reference to procedure(First, OldCount, NewCount: Integer);

  TUndoResult = record
    Done: Boolean;
    Cursor: TPos;
    // Whether the cursor goes to the first character that is not blank
    ToFirstNonBlank: Boolean;
    LinesAdded: Integer;
    ChangeCount: Integer;
  end;

  TBuffer = class(TLineSource)
  private
    FLines: TList<string>;
    FUndo: TList<TUndoStep>;
    // How many steps of FUndo are done; the ones after it can be redone
    FDone: Integer;
    FIsStepOpen: Boolean;
    FSavedAt: Integer;
    FListeners: TDictionary<Integer, TLinesReplaced>;
    FLastListener: Integer;
    FRecording: Boolean;
    FVersion: Integer;
    FLineUndoLine: Integer;
    FLineUndoText: string;
    FLineUndoCol: Integer;
    procedure Replace(First, Count: Integer; const Lines: array of string);
    procedure MoveMark(var Mark: TPos; First, OldCount, NewCount: Integer; Keep: Boolean);
    function Apply(const Step: TUndoStep; Forward: Boolean): TUndoResult;
    function GetIsModified: Boolean;
  public
    Marks: TNamedMarks;
    // '[ and '], '< and '>, '^, '. and '"
    ChangeStart: TPos;
    ChangeEnd: TPos;
    VisualStart: TPos;
    VisualEnd: TPos;
    LastInsert: TPos;
    LastChange: TPos;
    LastExit: TPos;
    Changes: TList<TPos>;
    // Asked at the first change of a step for the cursor that undo comes back to
    OnStep: TFunc<TPos>;
    constructor Create;
    destructor Destroy; override;
    function LineCount: Integer; override;
    function LineAt(Line: Integer): string; override;
    function LengthOf(Line: Integer): Integer;
    function IsEmpty: Boolean;
    // Replaces everything without a way back
    procedure Load(const Lines: TArray<string>);
    procedure SetLine(Line: Integer; const Text: string);
    procedure InsertLines(After: Integer; const Lines: array of string);
    procedure DeleteLines(First, Count: Integer);
    procedure ReplaceLines(First, Count: Integer; const Lines: array of string);
    function Slice(First, Last: Integer): TArray<string>;
    // The result is for Unlisten
    function Listen(const Listener: TLinesReplaced): Integer;
    procedure Unlisten(Id: Integer);
    // What comes next is a step of its own
    procedure CloseStep;
    function Undo: TUndoResult;
    function Redo: TUndoResult;
    // `U`: the last changed line as it was. The change is one that can be undone. False when there is none
    function UndoLine(out Pos: TPos): Boolean;
    procedure MarkSaved;
    procedure MarkUnsaved;
    procedure AddChangeMark(const Pos: TPos);
    procedure SetChanged(const First, Last: TPos);
    property IsModified: Boolean read GetIsModified;
    // Goes up with every change
    property Version: Integer read FVersion;
    property UndoCount: Integer read FDone;
  end;

implementation

uses
  System.Math;

procedure TUndoStep.Add(const Change: TLineChange);
begin
  // Typing changes the same line again and again
  if FCount > 0 then
  begin
    var Last := FChanges[FCount - 1];
    if (Last.Line = Change.Line) and (Length(Last.After) = Length(Change.Before)) and
        (Length(Change.Before) = 1) and
        (Length(Change.After) = 1) then
    begin
      FChanges[FCount - 1].After := Change.After;
      Exit;
    end;
  end;
  if FCount >= Length(FChanges) then
    SetLength(FChanges, Max(4, FCount * 2));
  FChanges[FCount] := Change;
  Inc(FCount);
end;

constructor TBuffer.Create;
begin
  inherited Create;
  FLines := TList<string>.Create;
  FLines.Add('');
  FUndo := TList<TUndoStep>.Create;
  FListeners := TDictionary<Integer, TLinesReplaced>.Create;
  Changes := TList<TPos>.Create;
  FRecording := True;
end;

destructor TBuffer.Destroy;
begin
  FLines.Free;
  FUndo.Free;
  FListeners.Free;
  Changes.Free;
  inherited;
end;

function TBuffer.LineCount: Integer;
begin
  Result := FLines.Count;
end;

function TBuffer.LineAt(Line: Integer): string;
begin
  if (Line < 1) or (Line > FLines.Count) then
    Exit('');
  Result := FLines[Line - 1];
end;

function TBuffer.LengthOf(Line: Integer): Integer;
begin
  Result := Length(LineAt(Line));
end;

function TBuffer.IsEmpty: Boolean;
begin
  Result := (FLines.Count = 1) and (FLines[0] = '');
end;

procedure TBuffer.Load(const Lines: TArray<string>);
begin
  var OldCount := FLines.Count;
  FLines.Clear;
  FLines.AddRange(Lines);
  if FLines.Count = 0 then
    FLines.Add('');
  FUndo.Clear;
  FDone := 0;
  FSavedAt := 0;
  FIsStepOpen := False;
  FLineUndoLine := 0;
  Inc(FVersion);
  for var Listener in FListeners.Values do
    Listener(1, OldCount, FLines.Count);
end;

function TBuffer.Slice(First, Last: Integer): TArray<string>;
begin
  Result := nil;
  if Last >= First then
    Result := FLines[First - 1..Last - 1];
end;

function TBuffer.Listen(const Listener: TLinesReplaced): Integer;
begin
  Inc(FLastListener);
  Result := FLastListener;
  FListeners.Add(Result, Listener);
end;

procedure TBuffer.Unlisten(Id: Integer);
begin
  FListeners.Remove(Id);
end;

procedure TBuffer.MoveMark(var Mark: TPos; First, OldCount, NewCount: Integer; Keep: Boolean);
begin
  if Mark.Line < First then
    Exit;
  if Mark.Line >= First + OldCount then
    Inc(Mark.Line, NewCount - OldCount)
  else if Mark.Line >= First + NewCount then
  begin
    if Keep then
      // Where the lines were, or in the line they were joined to
      Mark := TPos.At(EnsureRange(First + NewCount - Ord(NewCount > 0), 1, FLines.Count), Mark.Col)
    else
      Mark := Default(TPos);
  end;
end;

procedure TBuffer.Replace(First, Count: Integer; const Lines: array of string);
begin
  var Common := Min(Count, Length(Lines));
  for var I := 0 to Common - 1 do
    FLines[First - 1 + I] := Lines[I];
  if Count > Common then
    FLines.DeleteRange(First - 1 + Common, Count - Common)
  else if Length(Lines) > Common then
    FLines.InsertRange(First - 1 + Common, Copy(Lines, Common, Length(Lines) - Common));
  if FLines.Count = 0 then
    FLines.Add('');
  if Count <> Length(Lines) then
  begin
    for var Name := 'a' to 'z' do
      MoveMark(Marks[Name], First, Count, Length(Lines), False);
    MoveMark(ChangeStart, First, Count, Length(Lines), True);
    MoveMark(ChangeEnd, First, Count, Length(Lines), True);
    MoveMark(VisualStart, First, Count, Length(Lines), True);
    var OldEnd := VisualEnd;
    MoveMark(VisualEnd, First, Count, Length(Lines), True);
    if (OldEnd.Line >= First + Length(Lines)) and (OldEnd.Line < First + Count) then
      VisualEnd.Col := MaxInt;
    MoveMark(LastInsert, First, Count, Length(Lines), False);
    MoveMark(LastChange, First, Count, Length(Lines), False);
    MoveMark(LastExit, First, Count, Length(Lines), True);
    for var I := 0 to Changes.Count - 1 do
    begin
      var Mark := Changes[I];
      MoveMark(Mark, First, Count, Length(Lines), True);
      Changes[I] := Mark;
    end;
  end;
  Inc(FVersion);
  for var Listener in FListeners.Values do
    Listener(First, Count, Length(Lines));
end;

procedure TBuffer.ReplaceLines(First, Count: Integer; const Lines: array of string);
begin
  if (Count = 0) and (Length(Lines) = 0) then
    Exit;
  if FRecording then
  begin
    if not FIsStepOpen then
    begin
      if FSavedAt > FDone then
        FSavedAt := -1;
      FUndo.DeleteRange(FDone, FUndo.Count - FDone);
      var Step := TUndoStep.Create;
      if Assigned(OnStep) then
        Step.Cursor := OnStep();
      Step.FMarks := Marks;
      Step.FVisualStart := VisualStart;
      Step.FVisualEnd := VisualEnd;
      FUndo.Add(Step);
      Inc(FDone);
      FIsStepOpen := True;
    end;
    var Change := Default(TLineChange);
    Change.Line := First;
    Change.Before := Slice(First, First + Count - 1);
    SetLength(Change.After, Length(Lines));
    for var I := 0 to High(Lines) do
      Change.After[I] := Lines[I];
    FUndo.Last.Add(Change);
    // The line that `U` brings back
    if (Count = 1) and (Length(Lines) = 1) then
    begin
      if FLineUndoLine <> First then
      begin
        FLineUndoLine := First;
        FLineUndoText := FLines[First - 1];
        FLineUndoCol := 0;
        if Assigned(OnStep) then
          FLineUndoCol := OnStep().Col;
      end;
    end
    else if FLineUndoLine >= First + Count then
      Inc(FLineUndoLine, Length(Lines) - Count)
    else if FLineUndoLine >= First then
      FLineUndoLine := 0;
  end;
  Replace(First, Count, Lines);
end;

procedure TBuffer.SetLine(Line: Integer; const Text: string);
begin
  ReplaceLines(Line, 1, [Text]);
end;

procedure TBuffer.InsertLines(After: Integer; const Lines: array of string);
begin
  ReplaceLines(After + 1, 0, Lines);
end;

procedure TBuffer.DeleteLines(First, Count: Integer);
begin
  // An empty buffer still has a line
  if Count >= FLines.Count then
  begin
    if FLines.Count > 1 then
      ReplaceLines(2, FLines.Count - 1, []);
    for var Name := 'a' to 'z' do
      Marks[Name] := Default(TPos);
    SetLine(1, '');
  end
  else
    ReplaceLines(First, Count, []);
end;

procedure TBuffer.CloseStep;
begin
  FIsStepOpen := False;
end;

function TBuffer.Apply(const Step: TUndoStep; Forward: Boolean): TUndoResult;
begin
  Result := Default(TUndoResult);
  Result.Done := True;
  Result.ToFirstNonBlank := True;
  Result.ChangeCount := Step.Count;
  var Kept := Marks;
  var Top := MaxInt;
  var Bottom := 0;
  FRecording := False;
  try
    for var Turn := 0 to Step.Count - 1 do
    begin
      var Change := Step.FChanges[Turn];
      if not Forward then
        Change := Step.FChanges[Step.Count - 1 - Turn];
      var Old := Change.Before;
      var New := Change.After;
      if not Forward then
      begin
        Old := Change.After;
        New := Change.Before;
      end;
      var OldCount := Length(Old);
      // The line that stands for an empty buffer is not one that was there
      Replace(Change.Line, OldCount, New);
      Inc(Result.LinesAdded, Length(New) - OldCount);
      Bottom := Max(Bottom, Change.Line + Length(New) - 1);
      if Change.Line - 1 >= Top then
        Continue;
      // The cursor goes back to where it was when that is in or next to what has changed
      if (Step.Cursor.Line >= Change.Line - 1) and
          (Step.Cursor.Line <= Change.Line + Length(New)) then
      begin
        Top := Step.Cursor.Line - 1;
        Continue;
      end;
      // Else to the first line that is really different
      var Same := 0;
      while (Same < Length(New)) and (Same < OldCount) and (New[Same] = Old[Same]) do
        Inc(Same);
      if Same < Length(New) then
        Top := Change.Line - 1 + Same
      else if (Top = MaxInt) and (Turn = Step.Count - 1) then
        Top := Change.Line - 1;
    end;
  finally
    FRecording := True;
  end;
  for var Name := 'a' to 'z' do
  begin
    if Step.FMarks[Name].IsSet then
      Marks[Name] := Step.FMarks[Name];
    Step.FMarks[Name] := Kept[Name];
  end;
  if Step.FVisualStart.IsSet then
  begin
    var Start := VisualStart;
    var Stop := VisualEnd;
    VisualStart := Step.FVisualStart;
    VisualEnd := Step.FVisualEnd;
    Step.FVisualStart := Start;
    Step.FVisualEnd := Stop;
  end;
  FIsStepOpen := False;
  FLineUndoLine := 0;
  if Top = MaxInt then
    Top := 0;
  Result.Cursor := TPos.At(EnsureRange(Top + 1, 1, FLines.Count), 0);
  if Step.Cursor.Line = Result.Cursor.Line then
  begin
    Result.Cursor.Col := Step.Cursor.Col;
    Result.ToFirstNonBlank := False;
  end;
  LastChange := TPos.At(Result.Cursor.Line, 0);
  ChangeStart := TPos.At(Result.Cursor.Line, 0);
  ChangeEnd := TPos.At(EnsureRange(Bottom, 1, FLines.Count), 0);
end;

function TBuffer.Undo: TUndoResult;
begin
  Result := Default(TUndoResult);
  if FDone = 0 then
    Exit;
  Dec(FDone);
  Result := Apply(FUndo[FDone], False);
end;

function TBuffer.Redo: TUndoResult;
begin
  Result := Default(TUndoResult);
  if FDone >= FUndo.Count then
    Exit;
  Inc(FDone);
  Result := Apply(FUndo[FDone - 1], True);
end;

function TBuffer.UndoLine(out Pos: TPos): Boolean;
begin
  var Line := FLineUndoLine;
  Pos := TPos.At(Line, FLineUndoCol);
  Result := (Line > 0) and (Line <= FLines.Count);
  if not Result then
    Exit;
  var Text := FLineUndoText;
  FLineUndoText := FLines[Line - 1];
  SetLine(Line, Text);
end;

function TBuffer.GetIsModified: Boolean;
begin
  Result := FSavedAt <> FDone;
end;

procedure TBuffer.MarkSaved;
begin
  FSavedAt := FDone;
  FIsStepOpen := False;
end;

procedure TBuffer.MarkUnsaved;
begin
  FSavedAt := -1;
end;

procedure TBuffer.AddChangeMark(const Pos: TPos);
begin
  LastChange := Pos;
  if Changes.Count > 0 then
  begin
    // Changes close to each other in one line count as one
    var Last := Changes.Last;
    if (Last.Line = Pos.Line) and (Abs(Last.Col - Pos.Col) < 79) then
    begin
      Changes[Changes.Count - 1] := Pos;
      Exit;
    end;
  end;
  Changes.Add(Pos);
  if Changes.Count > 100 then
    Changes.Delete(0);
end;

procedure TBuffer.SetChanged(const First, Last: TPos);
begin
  ChangeStart := First;
  ChangeEnd := Last;
end;

end.
