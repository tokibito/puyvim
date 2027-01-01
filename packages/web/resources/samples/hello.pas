program Hello;

uses
  System.SysUtils;

// 1から順に数える
function Count(Last: Integer): string;
begin
  Result := '';
  for var I := 1 to Last do
    Result := Result + IntToStr(I) + ' ';
end;

begin
  WriteLn('Hello from Puy! ', Count(5));
end.
