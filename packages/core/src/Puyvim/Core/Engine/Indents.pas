unit Puyvim.Core.Engine.Indents;

// How far a line should be indented, for `=` and for new lines. Simple rules for brackets and blocks, not those of Vim.

interface

uses
  Puyvim.Core.Engine.Session;

// In cells, from the lines above it
function WantedIndent(const Session: TSession; Line: Integer): Integer;
// Whether typing this text at the start of a line can change its indent, as `}` and `end` do
function EndsBlock(const Session: TSession; const Text: string): Boolean;

implementation

uses
  Puyvim.Core.Config.Options,
  System.SysUtils;

function FirstWord(const Text: string): string;
begin
  var I := 0;
  while (I < Length(Text)) and (Text[I + 1] in ['a'..'z', 'A'..'Z', '_', '0'..'9']) do
    Inc(I);
  Result := Text.Substring(0, I).ToLower;
end;

function LastWord(const Text: string): string;
begin
  var I := Length(Text);
  while (I > 0) and (Text[I] in ['a'..'z', 'A'..'Z', '_', '0'..'9']) do
    Dec(I);
  Result := Text.Substring(I).ToLower;
end;

// Without what follows the marker of a comment, as far as that can be told
function WithoutComment(const Text, Marker: string): string;
begin
  Result := Text;
  var At := Text.IndexOf(Marker);
  if (At >= 0) and (Text.Substring(0, At).IndexOf('''') < 0) and
      (Text.Substring(0, At).IndexOf('"') < 0) then
    Result := Text.Substring(0, At);
  Result := Result.TrimRight;
end;

function MarkerOf(const Language: string): string;
begin
  case Language of
    'python', 'sh', 'yaml', 'toml', 'make', 'dockerfile': Result := '#';
    'sql': Result := '--';
  else
    Result := '//';
  end;
end;

function EndsBlock(const Session: TSession; const Text: string): Boolean;
begin
  if (Text <> '') and (Text[1] in ['}', ')', ']']) then
    Exit(True);
  case Session.Document.Options.Text(TOption.Filetype) of
    'pascal':
      Result := (FirstWord(Text) = 'end') or (FirstWord(Text) = 'until') or
          (FirstWord(Text) = 'except') or (FirstWord(Text) = 'finally');
    'python':
      Result := (FirstWord(Text) = 'elif') or (FirstWord(Text) = 'else') or
          (FirstWord(Text) = 'except') or (FirstWord(Text) = 'finally');
    'sh':
      Result := (FirstWord(Text) = 'fi') or (FirstWord(Text) = 'done') or
          (FirstWord(Text) = 'esac') or (FirstWord(Text) = 'else') or
          (FirstWord(Text) = 'elif');
  else
    Result := False;
  end;
end;

function WantedIndent(const Session: TSession; Line: Integer): Integer;
begin
  var Document := Session.Document;
  var Above := Line - 1;
  while (Above >= 1) and (Document.LineAt(Above).Trim = '') do
    Dec(Above);
  if Above < 1 then
    Exit(0);
  var Step := Document.Options.IndentWidth;
  var Language := Document.Options.Text(TOption.Filetype);
  Result := Session.IndentOf(Above);
  var Before := WithoutComment(Document.LineAt(Above), MarkerOf(Language)).TrimLeft;
  // What the line above opens
  var Opens := (Before <> '') and (Before[Length(Before)] in ['{', '(', '[']);
  case Language of
    'pascal':
      Opens := Opens or (LastWord(Before) = 'begin') or (Before.ToLower = 'try') or
          (LastWord(Before) = 'repeat') or (Before.ToLower = 'except') or
          (Before.ToLower = 'finally') or (Before.ToLower = 'var') or (Before.ToLower = 'const') or
          (Before.ToLower = 'type') or
          (Before.ToLower = 'uses') or (LastWord(Before) = 'record') or
          ((LastWord(Before) = 'of') and (FirstWord(Before) = 'case'));
    'python':
      Opens := Opens or Before.EndsWith(':');
    'sh':
      Opens := Opens or (LastWord(Before) = 'then') or (LastWord(Before) = 'do') or
          (Before = 'else') or Before.EndsWith(' in');
    'yaml':
      Opens := Opens or Before.EndsWith(':');
  end;
  if Opens then
    Inc(Result, Step)
  else if (Language = 'python') and
      ((FirstWord(Before) = 'return') or (FirstWord(Before) = 'pass') or
      (FirstWord(Before) = 'raise') or
      (FirstWord(Before) = 'break') or (FirstWord(Before) = 'continue')) then
    Dec(Result, Step);
  if EndsBlock(Session, Document.LineAt(Line).TrimLeft) then
    Dec(Result, Step);
  if Result < 0 then
    Result := 0;
end;

end.
