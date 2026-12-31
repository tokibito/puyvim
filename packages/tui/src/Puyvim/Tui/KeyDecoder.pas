unit Puyvim.Tui.KeyDecoder;

// From the bytes of the terminal to keys. A sequence can come in pieces, so the decoder keeps what it cannot tell yet.

interface

uses
  System.Generics.Collections,
  System.SysUtils;

type
  TMouseReport = record
    // `p` pressed, `m` moved with the button held, `r` released, `u` and `d` the wheel
    Action: Char;
    X: Integer;
    Y: Integer;
  end;

  TKeyDecoder = class
  private
    FBytes: TBytes;
    FInPaste: Boolean;
    FPaste: TBytes;
    procedure DecodeEscape(var At: Integer; IsFinal: Boolean; out IsPartial: Boolean);
    procedure DecodeSequence(const Parameters: string; Final: Char);
    procedure TakePasted;
    procedure Decode(IsFinal: Boolean);
  public
    Keys: TQueue<Char>;
    Pastes: TQueue<string>;
    Mouse: TQueue<TMouseReport>;
    // The background color that the terminal has told; -1 before that
    Background: Integer;
    HasFocusEvent: Boolean;
    constructor Create;
    destructor Destroy; override;
    procedure Add(const Bytes: TBytes);
    // Nothing more has come for a while: an Esc is the key Esc
    procedure Finish;
    function IsWaiting: Boolean;
  end;

implementation

uses
  Puyvim.Core.Config.Keys;

constructor TKeyDecoder.Create;
begin
  inherited Create;
  Keys := TQueue<Char>.Create;
  Pastes := TQueue<string>.Create;
  Mouse := TQueue<TMouseReport>.Create;
  Background := -1;
end;

destructor TKeyDecoder.Destroy;
begin
  Keys.Free;
  Pastes.Free;
  Mouse.Free;
  inherited;
end;

function TKeyDecoder.IsWaiting: Boolean;
begin
  Result := (Length(FBytes) > 0) and not FInPaste;
end;

function KeyOf(Number, Modifier: Integer; Letter: Char): Char;
begin
  Result := #0;
  // 5 is Ctrl, 2 is Shift
  case Letter of
    'A':
      if Modifier = 2 then
        Result := KeyShiftUp
      else
        Result := KeyUp;
    'B':
      if Modifier = 2 then
        Result := KeyShiftDown
      else
        Result := KeyDown;
    'C':
      if Modifier = 5 then
        Result := KeyControlRight
      else if Modifier = 2 then
        Result := KeyShiftRight
      else
        Result := KeyRight;
    'D':
      if Modifier = 5 then
        Result := KeyControlLeft
      else if Modifier = 2 then
        Result := KeyShiftLeft
      else
        Result := KeyLeft;
    'H': Result := KeyHome;
    'F': Result := KeyEnd;
    'Z': Result := KeyShiftTab;
    'P'..'S': Result := Char(Ord(KeyF1) + Ord(Letter) - Ord('P'));
    'M': Result := Enter;
    '~':
      case Number of
        1, 7: Result := KeyHome;
        2: Result := KeyInsert;
        3: Result := KeyDelete;
        4, 8: Result := KeyEnd;
        5: Result := KeyPageUp;
        6: Result := KeyPageDown;
        11..15: Result := Char(Ord(KeyF1) + Number - 11);
        17..21: Result := Char(Ord(KeyF1) + Number - 12);
        23, 24: Result := Char(Ord(KeyF1) + Number - 13);
      end;
  end;
end;

procedure TKeyDecoder.DecodeSequence(const Parameters: string; Final: Char);
begin
  if Parameters.StartsWith('<') and (Final in ['M', 'm']) then
  begin
    var Parts := Parameters.Substring(1).Split([';']);
    if Length(Parts) <> 3 then
      Exit;
    var Button := StrToIntDef(Parts[0], 0);
    var Report := Default(TMouseReport);
    Report.X := StrToIntDef(Parts[1], 1) - 1;
    Report.Y := StrToIntDef(Parts[2], 1) - 1;
    case Button and not 28 of
      0:
        if Final = 'M' then
          Report.Action := 'p'
        else
          Report.Action := 'r';
      32: Report.Action := 'm';
      64: Report.Action := 'u';
      65: Report.Action := 'd';
    else
      Exit;
    end;
    Mouse.Enqueue(Report);
    Keys.Enqueue(KeyMouse);
    Exit;
  end;
  if (Parameters = '200') and (Final = '~') then
  begin
    FInPaste := True;
    FPaste := nil;
    Exit;
  end;
  if (Parameters = '') and (Final = 'I') then
  begin
    HasFocusEvent := True;
    Exit;
  end;
  var Parts := Parameters.Split([';']);
  var Number := StrToIntDef(Parts[0], 1);
  var Modifier := 1;
  if Length(Parts) > 1 then
    Modifier := StrToIntDef(Parts[1], 1);
  // Terminals that tell all keys with their code
  if Final = 'u' then
  begin
    if (Modifier = 5) and (Number >= 64) and (Number < 128) then
      Keys.Enqueue(Control(Char(Number)))
    else if Number < $10000 then
      Keys.Enqueue(Char(Number));
    Exit;
  end;
  var Key := KeyOf(Number, Modifier, Final);
  if Key <> #0 then
    Keys.Enqueue(Key);
end;

procedure TKeyDecoder.DecodeEscape(var At: Integer; IsFinal: Boolean; out IsPartial: Boolean);
begin
  IsPartial := False;
  var Count := Length(FBytes);
  if At + 1 >= Count then
  begin
    if IsFinal then
    begin
      Keys.Enqueue(Escape);
      Inc(At);
    end
    else
      IsPartial := True;
    Exit;
  end;
  case Char(FBytes[At + 1]) of
    '[':
    begin
      var I := At + 2;
      while (I < Count) and (FBytes[I] >= $20) and (FBytes[I] < $40) do
        Inc(I);
      if I < Count then
      begin
        var Parameters := '';
        for var J := At + 2 to I - 1 do
          Parameters := Parameters + Char(FBytes[J]);
        DecodeSequence(Parameters, Char(FBytes[I]));
        At := I + 1;
        Exit;
      end;
    end;
    'O':
      if At + 2 < Count then
      begin
        var Key := KeyOf(1, 1, Char(FBytes[At + 2]));
        if Key <> #0 then
        begin
          Keys.Enqueue(Key);
          Inc(At, 3);
        end
        else
        begin
          Keys.Enqueue(Escape);
          Inc(At);
        end;
        Exit;
      end;
    ']', 'P':
    begin
      // An answer of the terminal, which ends with BEL or ESC \
      var I := At + 2;
      while (I < Count) and (FBytes[I] <> 7) and
          not ((FBytes[I] = 27) and (I + 1 < Count) and (FBytes[I + 1] = Ord('\'))) do
        Inc(I);
      if I < Count then
      begin
        var Text := '';
        for var J := At + 2 to I - 1 do
          Text := Text + Char(FBytes[J]);
        if Text.StartsWith('11;rgb:') then
        begin
          var Parts := Text.Substring(7).Split(['/']);
          if Length(Parts) = 3 then
          begin
            var Color := 0;
            for var Part in Parts do
              Color := Color * 256 + StrToIntDef('$' + Part.Substring(0, 2), 0);
            Background := Color;
          end;
        end;
        At := I + 1;
        if FBytes[I] = 27 then
          Inc(At);
        Exit;
      end;
      // `Esc ]` typed by hand has no end
      if Count - At > 200 then
        IsFinal := True;
    end;
  else
    begin
      Keys.Enqueue(Escape);
      Inc(At);
      Exit;
    end;
  end;
  if IsFinal then
  begin
    Keys.Enqueue(Escape);
    Inc(At);
  end
  else
    IsPartial := True;
end;

// Looks for the end of the pasted text
procedure TKeyDecoder.TakePasted;
const
  Last: array[0..5] of Byte = (27, 91, 50, 48, 49, 126);
begin
  FPaste := FPaste + FBytes;
  FBytes := nil;
  // Only the new part and the few bytes before it can have the end
  for var I := 0 to Length(FPaste) - 6 do
  begin
    if FPaste[I] <> 27 then
      Continue;
    var IsHere := True;
    for var J := 0 to 5 do
      IsHere := IsHere and (FPaste[I + J] = Last[J]);
    if IsHere then
    begin
      var Text := TEncoding.UTF8.GetString(Copy(FPaste, 0, I))
          .Replace(#13#10, #10)
          .Replace(#13, #10);
      FBytes := Copy(FPaste, I + 6, Length(FPaste));
      FPaste := nil;
      FInPaste := False;
      Pastes.Enqueue(Text);
      Keys.Enqueue(KeyPaste);
      Exit;
    end;
  end;
end;

procedure TKeyDecoder.Add(const Bytes: TBytes);
begin
  FBytes := FBytes + Bytes;
  Decode(False);
end;

procedure TKeyDecoder.Finish;
begin
  Decode(True);
end;

procedure TKeyDecoder.Decode(IsFinal: Boolean);
begin
  var At := 0;
  while At < Length(FBytes) do
  begin
    if FInPaste then
    begin
      FBytes := Copy(FBytes, At, Length(FBytes));
      TakePasted;
      if FInPaste then
        Exit;
      At := 0;
      Continue;
    end;
    var Lead := FBytes[At];
    if Lead = 27 then
    begin
      var IsPartial := False;
      DecodeEscape(At, IsFinal, IsPartial);
      if IsPartial then
        Break;
      Continue;
    end;
    if Lead < $80 then
    begin
      if Lead = 127 then
        Keys.Enqueue(KeyBackspace)
      else
        Keys.Enqueue(Char(Lead));
      Inc(At);
      Continue;
    end;
    var Size := 1;
    if Lead >= $F0 then
      Size := 4
    else if Lead >= $E0 then
      Size := 3
    else if Lead >= $C0 then
      Size := 2;
    if At + Size > Length(FBytes) then
    begin
      if not IsFinal then
        Break;
      Size := Length(FBytes) - At;
    end;
    for var C in TEncoding.UTF8.GetString(Copy(FBytes, At, Size)) do
      Keys.Enqueue(C);
    Inc(At, Size);
  end;
  FBytes := Copy(FBytes, At, Length(FBytes));
end;

end.
