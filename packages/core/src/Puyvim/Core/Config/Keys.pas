unit Puyvim.Core.Config.Keys;

// A key is one character. The keys that are not characters have code points that Unicode keeps out of texts (U+FDD0 to
// U+FDEF), so that a sequence of keys, a macro and a register are all just strings.

interface

const
  KeyUp = #$FDD0;
  KeyDown = #$FDD1;
  KeyLeft = #$FDD2;
  KeyRight = #$FDD3;
  KeyHome = #$FDD4;
  KeyEnd = #$FDD5;
  KeyPageUp = #$FDD6;
  KeyPageDown = #$FDD7;
  KeyInsert = #$FDD8;
  KeyDelete = #$FDD9;
  KeyBackspace = #$FDDA;
  KeyShiftTab = #$FDDB;
  // F1 to F12
  KeyF1 = #$FDDC;
  KeyF12 = #$FDE7;
  KeyControlLeft = #$FDE8;
  KeyControlRight = #$FDE9;
  KeyShiftLeft = #$FDEA;
  KeyShiftRight = #$FDEB;
  KeyShiftUp = #$FDEC;
  KeyShiftDown = #$FDED;
  // Something waits that is not a key: a text that was pasted, or what the mouse did
  KeyPaste = #$FDEE;
  KeyMouse = #$FDEF;
  // Of the editor itself: the letter behind it says which of its tools is meant
  KeyTool = #$FFFE;
  Escape = #27;
  Enter = #13;
  Tab = #9;

type
  TMouseAction = (Press, Drag, Release, WheelUp, WheelDown);

  TMouseEvent = record
    Action: TMouseAction;
    // Cells from the left and the top of the screen, from 0
    X: Integer;
    Y: Integer;
  end;

// Reads the notation of Vim, such as `<C-w>v` or `:w<CR>`. What is not known stays as it is
function ParseKeys(const Notation: string): string;
// The same for a text that may have mistakes. Unknown has the first name that is none
function TryParseKeys(const Notation: string; out Keys, Unknown: string): Boolean;
// How `:reg` and 'showcmd' write them
function ShowKeys(const Keys: string): string;
function IsSpecialKey(C: Char): Boolean;
function Control(C: Char): Char;

implementation

uses
  System.Character,
  System.SysUtils;

function IsSpecialKey(C: Char): Boolean;
begin
  Result := (C >= KeyUp) and (C <= KeyMouse);
end;

function Control(C: Char): Char;
begin
  Result := Char(Ord(C.ToUpper) and $1F);
end;

function KeyOfName(const Name: string): string;
begin
  Result := '';
  case Name of
    'up': Result := KeyUp;
    'down': Result := KeyDown;
    'left': Result := KeyLeft;
    'right': Result := KeyRight;
    'home': Result := KeyHome;
    'end': Result := KeyEnd;
    'pageup': Result := KeyPageUp;
    'pagedown': Result := KeyPageDown;
    'insert', 'ins': Result := KeyInsert;
    'del', 'delete': Result := KeyDelete;
    'bs', 'backspace': Result := KeyBackspace;
    'cr', 'return', 'enter': Result := Enter;
    'nl', 'newline': Result := #10;
    'tab': Result := Tab;
    's-tab': Result := KeyShiftTab;
    'esc': Result := Escape;
    'space': Result := ' ';
    'lt': Result := '<';
    'bslash': Result := '\';
    'bar': Result := '|';
    'nul': Result := #0;
    'leader': Result := '\';
    'nop': Result := '';
    'c-left': Result := KeyControlLeft;
    'c-right': Result := KeyControlRight;
    's-left': Result := KeyShiftLeft;
    's-right': Result := KeyShiftRight;
    's-up': Result := KeyShiftUp;
    's-down': Result := KeyShiftDown;
    'c-space': Result := #0;
  else
    begin
      var Number := 0;
      if Name.StartsWith('f') and TryStrToInt(Name.Substring(1), Number) and (Number >= 1) and
          (Number <= 12) then
        Result := Char(Ord(KeyF1) + Number - 1)
      else if (Length(Name) = 3) and Name.StartsWith('c-') and
          (Name[3] in ['a'..'z', '@', '[', '\', ']', '^', '_']) then
        Result := Control(Name[3])
      else if (Length(Name) = 3) and (Name.StartsWith('m-') or Name.StartsWith('a-')) then
        Result := Escape + Name[3];
    end;
  end;
end;

function TryParseKeys(const Notation: string; out Keys, Unknown: string): Boolean;
begin
  Keys := '';
  Unknown := '';
  var I := 1;
  while I <= Length(Notation) do
  begin
    if Notation[I] = '<' then
    begin
      var Close := Notation.IndexOf('>', I);
      if Close > I then
      begin
        var Name := Copy(Notation, I + 1, Close - I);
        var Key := KeyOfName(Name.ToLower);
        // Alt keeps the case of the letter
        if (Key <> '') and (Length(Key) = 2) then
          Key := Escape + Name[3];
        if (Key <> '') or (Name.ToLower = 'nop') then
        begin
          Keys := Keys + Key;
          I := Close + 2;
          Continue;
        end;
        if (Unknown = '') and not Name.Contains(' ') then
          Unknown := '<' + Name + '>';
      end;
    end;
    Keys := Keys + Notation[I];
    Inc(I);
  end;
  Result := Unknown = '';
end;

function ParseKeys(const Notation: string): string;
begin
  {$WARN unused-variable OFF}
  var Unknown: string;
  TryParseKeys(Notation, Result, Unknown);
end;

function ShowKeys(const Keys: string): string;
const
  Names: array[0..11] of string = (
    'Up',
    'Down',
    'Left',
    'Right',
    'Home',
    'End',
    'PageUp',
    'PageDown',
    'Insert',
    'Del',
    'BS',
    'S-Tab'
  );
begin
  Result := '';
  for var C in Keys do
    if C < ' ' then
      Result := Result + '^' + Char(Ord(C) + 64)
    else if C = #127 then
      Result := Result + '^?'
    else if not IsSpecialKey(C) then
      Result := Result + C
    else if C < KeyF1 then
      Result := Result + '<' + Names[Ord(C) - Ord(KeyUp)] + '>'
    else if C <= KeyF12 then
      Result := Result + '<F' + IntToStr(Ord(C) - Ord(KeyF1) + 1) + '>'
    else
      case C of
        KeyControlLeft: Result := Result + '<C-Left>';
        KeyControlRight: Result := Result + '<C-Right>';
        KeyShiftLeft: Result := Result + '<S-Left>';
        KeyShiftRight: Result := Result + '<S-Right>';
        KeyShiftUp: Result := Result + '<S-Up>';
        KeyShiftDown: Result := Result + '<S-Down>';
      end;
end;

end.
