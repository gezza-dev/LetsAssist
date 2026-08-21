unit LetsAssistEndpoint;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  EEndpointError = class(Exception);

function NormalizeRemoteHost(const AValue: string): string;
function FormatRemoteEndpoint(const AHost: string; APort: Word): string;

implementation

function ContainsWhitespace(const AValue: string): Boolean;
var
  Character: Char;
begin
  for Character in AValue do
    if Character <= ' ' then
      Exit(True);
  Result := False;
end;

function NormalizeRemoteHost(const AValue: string): string;
begin
  Result := Trim(AValue);
  if Result = '' then
    raise EEndpointError.Create('Remote host is required');
  if Result[1] = '[' then
  begin
    if (Length(Result) < 3) or (Result[Length(Result)] <> ']') then
      raise EEndpointError.Create('Bracketed IPv6 host is invalid');
    Result := Copy(Result, 2, Length(Result) - 2);
  end
  else if (Pos('[', Result) > 0) or (Pos(']', Result) > 0) then
    raise EEndpointError.Create('Remote host contains an unmatched bracket');
  if (Result = '') or ContainsWhitespace(Result) then
    raise EEndpointError.Create('Remote host is invalid');
end;

function FormatRemoteEndpoint(const AHost: string; APort: Word): string;
begin
  if Pos(':', AHost) > 0 then
    Result := Format('[%s]:%d', [AHost, APort])
  else
    Result := Format('%s:%d', [AHost, APort]);
end;

end.
