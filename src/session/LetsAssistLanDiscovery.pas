unit LetsAssistLanDiscovery;
{$mode objfpc}{$H+}
interface
uses SysUtils, Classes;
const LAN_DISCOVERY_PORT = 45829;
  LAN_DISCOVERY_INTERVAL = 5000;
  LAN_DISCOVERY_EXPIRY = 12000;
type
  TLanInterface = record Address, Mask: Cardinal; end;
  TLanInterfaces = array of TLanInterface;
  TLanDiscovery = class
  private
    FIdentity, FChallenge: string;
    FInterfaces: TLanInterfaces;
    FConfirmedUntil: QWord;
    FRequests: Integer;
    FPending: array[0..63] of record Address: Cardinal; Identity: string; end;
    FPendingCount: Integer;
    function IsLocalPeer(Address: Cardinal): Boolean;
  public
    constructor Create;
    function BeginRound(const Interfaces: TLanInterfaces): string;
    function Receive(Address: Cardinal; const Packet: string; Now: QWord): string;
    function Available(Now: QWord): Boolean;
  end;
function IsLocalLanPeer(const Interfaces:TLanInterfaces;Address:Cardinal):Boolean;
implementation
function NewToken: string;
var G: TGUID;
begin
  if CreateGUID(G) <> 0 then raise Exception.Create('Cannot create discovery token');
  Result := StringReplace(StringReplace(StringReplace(GUIDToString(G), '{', '', []), '}', '', []), '-', '', [rfReplaceAll]);
end;
function ValidToken(const S: string): Boolean;
var C: Char;
begin
  Result := False;
  if Length(S) <> 32 then Exit;
  for C in S do if not (C in ['0'..'9', 'A'..'F']) then Exit;
  Result := True;
end;
constructor TLanDiscovery.Create;
begin inherited Create; FIdentity := NewToken; end;
function IsLocalLanPeer(const Interfaces:TLanInterfaces;Address:Cardinal):Boolean;
var I: Integer;
begin
  Result := False;
  for I := 0 to High(Interfaces) do
    if Address = Interfaces[I].Address then Exit; { Same computer, all instances. }
  for I := 0 to High(Interfaces) do
    if (Interfaces[I].Mask <> 0) and
      ((Address and Interfaces[I].Mask) = (Interfaces[I].Address and Interfaces[I].Mask)) and
      ((Address and not Interfaces[I].Mask) <> 0) and
      ((Address or Interfaces[I].Mask) <> High(Cardinal)) then Exit(True);
end;
function TLanDiscovery.IsLocalPeer(Address:Cardinal):Boolean;
begin Result:=IsLocalLanPeer(FInterfaces,Address);end;
function TLanDiscovery.BeginRound(const Interfaces: TLanInterfaces): string;
var I: Integer; Changed: Boolean;
begin
  Changed := Length(Interfaces) <> Length(FInterfaces);
  if not Changed then
    for I := 0 to High(Interfaces) do
      if (Interfaces[I].Address <> FInterfaces[I].Address) or
        (Interfaces[I].Mask <> FInterfaces[I].Mask) then Changed := True;
  if Changed then FConfirmedUntil := 0;
  FInterfaces := Copy(Interfaces);
  FChallenge := NewToken;
  FPendingCount := 0; FRequests := 0;
  Result := 'LA-LAN1|H|' + FIdentity;
end;
function TLanDiscovery.Receive(Address: Cardinal; const Packet: string; Now: QWord): string;
var Parts: TStringList; I: Integer;
begin
  Result := '';
  if (Length(Packet) > 112) or not IsLocalPeer(Address) then Exit;
  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True; Parts.Delimiter := '|'; Parts.QuoteChar := #0;
    Parts.DelimitedText := Packet;
    if (Parts.Count < 3) or (Parts[0] <> 'LA-LAN1') or
      not ValidToken(Parts[2]) or (Parts[2] = FIdentity) then Exit;
    if (Parts.Count = 3) and (Parts[1] = 'H') then
    begin
      for I := 0 to FPendingCount - 1 do
        if (FPending[I].Address = Address) and (FPending[I].Identity = Parts[2]) then Exit;
      if FPendingCount = Length(FPending) then Exit;
      FPending[FPendingCount].Address := Address;
      FPending[FPendingCount].Identity := Parts[2];
      Inc(FPendingCount);
      Result := 'LA-LAN1|Q|' + FIdentity + '|' + Parts[2] + '|' + FChallenge;
    end
    else if (Parts.Count = 5) and (Parts[3] = FIdentity) and ValidToken(Parts[4]) then
    begin
      if (Parts[1] = 'Q') and (FRequests < 64) then
      begin
        Inc(FRequests);
        Result := 'LA-LAN1|A|' + FIdentity + '|' + Parts[2] + '|' + Parts[4];
      end
      else if (Parts[1] = 'A') and (Parts[4] = FChallenge) then
        for I := 0 to FPendingCount - 1 do
          if (FPending[I].Address = Address) and (FPending[I].Identity = Parts[2]) then
          begin
            FConfirmedUntil := Now + LAN_DISCOVERY_EXPIRY;
            FPending[I].Identity := ''; { A repeated response cannot renew presence. }
            Break;
          end;
    end;
  finally Parts.Free; end;
end;
function TLanDiscovery.Available(Now: QWord): Boolean;
begin Result := (FConfirmedUntil <> 0) and (Now < FConfirmedUntil); end;
end.
