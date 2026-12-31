unit Puyvim.Core.Text.Positions;

interface

type
  // Lines count from 1. Columns count the UTF-16 code units of the line from 0
  TPos = record
    Line: Integer;
    Col: Integer;
    class function At(ALine, ACol: Integer): TPos; static;
    function IsBefore(const Other: TPos): Boolean;
    function IsSame(const Other: TPos): Boolean;
    // A line of 0 stands for no position
    function IsSet: Boolean;
  end;

  // Lines to read, whether they are in a buffer or not
  TLineSource = class abstract
  public
    function LineCount: Integer; virtual; abstract;
    function LineAt(Line: Integer): string; virtual; abstract;
  end;

  TTextLines = class(TLineSource)
  private
    FLines: TArray<string>;
  public
    constructor Create(const Lines: TArray<string>);
    function LineCount: Integer; override;
    function LineAt(Line: Integer): string; override;
    // For a caller that looks at one line after the other
    procedure SetSingle(const Line: string);
  end;

implementation

class function TPos.At(ALine, ACol: Integer): TPos;
begin
  Result := Default(TPos);
  Result.Line := ALine;
  Result.Col := ACol;
end;

function TPos.IsBefore(const Other: TPos): Boolean;
begin
  Result := (Line < Other.Line) or ((Line = Other.Line) and (Col < Other.Col));
end;

function TPos.IsSame(const Other: TPos): Boolean;
begin
  Result := (Line = Other.Line) and (Col = Other.Col);
end;

function TPos.IsSet: Boolean;
begin
  Result := Line > 0;
end;

constructor TTextLines.Create(const Lines: TArray<string>);
begin
  inherited Create;
  FLines := Lines;
end;

function TTextLines.LineCount: Integer;
begin
  Result := Length(FLines);
end;

function TTextLines.LineAt(Line: Integer): string;
begin
  Result := FLines[Line - 1];
end;

procedure TTextLines.SetSingle(const Line: string);
begin
  SetLength(FLines, 1);
  FLines[0] := Line;
end;

end.
