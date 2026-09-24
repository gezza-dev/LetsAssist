unit LetsAssistEndpoint;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  EEndpointError = class(Exception);

  TRemoteTargetKind = (rtkEmpty, rtkLegacyIdentity, rtkIdentity, rtkAddress);

  TRemoteEndpoint = record
    Host: string;
    Port: Word;
  end;

{ Windows Connect classification; endpoint validation still happens only
  after the caller has checked whether another session is running. }
function ClassifyRemoteTarget(const AValue: string): TRemoteTargetKind;
function NormalizeRemoteHost(const AValue: string): string;
function ParseRemoteEndpoint(const AValue: string; ADefaultPort: Word): TRemoteEndpoint;
function FormatRemoteEndpoint(const AHost: string; APort: Word): string;

implementation

function ClassifyRemoteTarget(const AValue: string): TRemoteTargetKind;
var Value:string; Character:Char; Digits:Integer;
begin
  Value:=Trim(AValue);
  if Value='' then Exit(rtkEmpty);
  Digits:=0;
  for Character in Value do
    if Character in ['0'..'9'] then Inc(Digits)
    else if Character<>' ' then Exit(rtkAddress);
  case Digits of
    9: Result:=rtkLegacyIdentity;
    12: Result:=rtkIdentity;
  else Result:=rtkAddress;
  end;
end;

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

function ParseEndpointPort(const AValue: string): Word;
var
  ParsedPort: Integer;
begin
  if (AValue = '') or (not TryStrToInt(AValue, ParsedPort)) or
    (ParsedPort < 1) or (ParsedPort > High(Word)) then
    raise EEndpointError.Create('Remote port must be between 1 and 65535');
  Result := Word(ParsedPort);
end;

function ParseRemoteEndpoint(const AValue: string; ADefaultPort: Word): TRemoteEndpoint;
var
  ClosingBracket: SizeInt;
  ColonCount: SizeInt;
  ColonPosition: SizeInt;
  Character: Char;
  HostPart: string;
  PortPart: string;
  Value: string;
begin
  if ADefaultPort = 0 then
    raise EEndpointError.Create('Default remote port must be between 1 and 65535');
  Value := Trim(AValue);
  if Value = '' then
    raise EEndpointError.Create('Remote host is required');

  Result.Port := ADefaultPort;
  if Value[1] = '[' then
  begin
    ClosingBracket := Pos(']', Value);
    if ClosingBracket = 0 then
      raise EEndpointError.Create('Bracketed IPv6 endpoint is invalid');
    HostPart := Copy(Value, 1, ClosingBracket);
    PortPart := Copy(Value, ClosingBracket + 1, MaxInt);
    if PortPart <> '' then
    begin
      if PortPart[1] <> ':' then
        raise EEndpointError.Create('Unexpected text after bracketed IPv6 host');
      Result.Port := ParseEndpointPort(Copy(PortPart, 2, MaxInt));
    end;
    Result.Host := NormalizeRemoteHost(HostPart);
    Exit;
  end;

  ColonCount := 0;
  ColonPosition := 0;
  for Character in Value do
    if Character = ':' then
    begin
      Inc(ColonCount);
      ColonPosition := Pos(':', Value);
    end;

  if ColonCount = 1 then
  begin
    HostPart := Copy(Value, 1, ColonPosition - 1);
    PortPart := Copy(Value, ColonPosition + 1, MaxInt);
    Result.Host := NormalizeRemoteHost(HostPart);
    Result.Port := ParseEndpointPort(PortPart);
  end
  else
    Result.Host := NormalizeRemoteHost(Value);
end;

function FormatRemoteEndpoint(const AHost: string; APort: Word): string;
begin
  if Pos(':', AHost) > 0 then
    Result := Format('[%s]:%d', [AHost, APort])
  else
    Result := Format('%s:%d', [AHost, APort]);
end;

end.
