unit LetsAssistOverlaySession;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistOverlayNetwork, LetsAssistNetBirdTasks;
const
  OVERLAY_WAIT_TIMEOUT_MS = 30 * 1000;
  OVERLAY_IDLE_TIMEOUT_MS = 60 * 1000;
type
  TProxyPathAction = (ppaWait, ppaReady, ppaFailed);
  TAssistantPathAction=(apaWait,apaProxyWait,apaReady,apaUnavailable,apaTimeout,apaProxyFailed,apaRelayFailed);
  TOverlayDialAction = (odaWait, odaDial, odaUnavailable, odaTimeout);
  TFallbackDecision=(fdUnavailable,fdProxyBlocked,fdReady);
  TOverlaySessionEvent = procedure of object;
  TOverlayNetworkClass = class of TOverlayNetwork;
  { Extracted from the Windows main form. One owner thread drives this object:
    the UI timer on Windows, the Internet worker on Mac. Platform adapters
    supply library/state paths and credential cleanup, never dial policy. }
  TOverlaySession = class
  private
    FNetworkClass: TOverlayNetworkClass;
    FBeforeLeave, FWithdraw: TOverlaySessionEvent;
    FStopping: Boolean;
    FLocalOfferReceived,FHasDialed:Boolean;
  public
    Network: TOverlayNetwork;
    Mint: TNetBirdMintTask;
    Keys: TSessionKeys;
    Expected, FallbackHeld: Boolean;
    FallbackHost, PeerAddress, PrepareReported: string;
    FallbackPort, PeerPort: Word;
    DeadlineTick, PrepareDeadlineTick: QWord;
    PreparedPort: Integer;
    constructor Create(AWithdraw: TOverlaySessionEvent;
      ABeforeLeave: TOverlaySessionEvent = nil;
      ANetworkClass: TOverlayNetworkClass = nil);
    destructor Destroy; override;
    function BeginJoin(const ALibrary, ADevice, AKey, AManagement,
      AConfigPath, AStatePath: string): Boolean;
    function Poll: TOverlayState;
    procedure HoldAddress(const AHost: string; APort: Word; ANow: QWord);
    function OfferLocalAddress(const Host:string;Port:Word;NowTick:QWord):Boolean;
    function SelectFallback(UseProxy:Boolean;out Host:string;out Port:Word):TFallbackDecision;
    function NextDialAction(ANow: QWord): TOverlayDialAction;
    function PrepareRelay(out APort: Integer): Boolean;
    function PrepareReceiver(AListenPort: Word; out Payload: UTF8String): Boolean;
    function PrepareProxyPath(ANow:QWord;AWallNow:TDateTime;
      out Description,Failure:string):TProxyPathAction;
    function PrepareAssistant(ANow:QWord;AWallNow:TDateTime;UseProxy:Boolean;
      out LocalPort:Integer;out Description,Failure:string):TAssistantPathAction;
    procedure DialStarted;
    property HasDialed:Boolean read FHasDialed;
    procedure TakeFallback(out AHost: string; out APort: Word);
    { Joins any mint in flight, snapshots diagnostics, stops network, then
      withdraws keys. Errors in one stage must not skip subsequent teardown. }
    procedure Stop(out AFailure: string);
  end;
implementation
uses LetsAssistCrypto;
constructor TOverlaySession.Create(AWithdraw: TOverlaySessionEvent;
  ABeforeLeave: TOverlaySessionEvent; ANetworkClass: TOverlayNetworkClass);
begin
  inherited Create;
  FWithdraw:=AWithdraw; FBeforeLeave:=ABeforeLeave;
  FNetworkClass:=ANetworkClass;
  if FNetworkClass=nil then FNetworkClass:=TOverlayNetwork;
end;
destructor TOverlaySession.Destroy;
var Failure:string;
begin Stop(Failure); inherited Destroy; end;
function TOverlaySession.BeginJoin(const ALibrary,ADevice,AKey,AManagement,
  AConfigPath,AStatePath:string):Boolean;
begin
  Result:=False;
  if FStopping or Assigned(Network) or (AKey='') then Exit;
  try
    Network:=FNetworkClass.Create(ALibrary);
    Network.Join(ADevice,AKey,AManagement,AConfigPath,AStatePath);
    Expected:=True;Result:=True;
  except
    Expected:=False;FreeAndNil(Network);raise;
  end;
end;
function TOverlaySession.Poll:TOverlayState;
begin
  Result:=ovsIdle;
  if FStopping or not Assigned(Network) then Exit;
  Result:=Network.Poll;
  if Result=ovsFailed then Expected:=False;
end;
procedure TOverlaySession.HoldAddress(const AHost:string;APort:Word;ANow:QWord);
begin
  if FStopping then Exit;
  PreparedPort:=0;PrepareDeadlineTick:=0;PrepareReported:='';
  FallbackHost:=AHost;FallbackPort:=APort;FallbackHeld:=True;
  DeadlineTick:=ANow+OVERLAY_WAIT_TIMEOUT_MS;
end;
function TOverlaySession.NextDialAction(ANow:QWord):TOverlayDialAction;
begin
  Result:=odaWait;
  if FStopping or not FallbackHeld then Exit;
  if Assigned(Network) and (Network.State=ovsJoined) and (PeerAddress<>'') then
    Result:=odaDial
  else if not Expected then Result:=odaUnavailable
  else if (DeadlineTick>0) and (ANow>=DeadlineTick) then Result:=odaTimeout;
end;
function TOverlaySession.OfferLocalAddress(const Host:string;Port:Word;NowTick:QWord):Boolean;
begin
  Result:=False;
  if FStopping or FHasDialed or FLocalOfferReceived or (Host='') or (Port=0) then Exit;
  FLocalOfferReceived:=True;
  if not FallbackHeld then HoldAddress(Host,Port,NowTick)
  else begin FallbackHost:=Host;FallbackPort:=Port;end;
  Result:=True;
end;
function TOverlaySession.SelectFallback(UseProxy:Boolean;out Host:string;out Port:Word):TFallbackDecision;
begin
  Host:='';Port:=0;
  if UseProxy then Exit(fdProxyBlocked);
  if FStopping or not FallbackHeld or (FallbackHost='') or (FallbackPort=0) then Exit(fdUnavailable);
  TakeFallback(Host,Port);Result:=fdReady;
end;
function TOverlaySession.PrepareReceiver(AListenPort:Word;out Payload:UTF8String):Boolean;
begin
  Payload:='';Result:=False;
  if FStopping or not Assigned(Network) or (Network.State<>ovsJoined) or
    (Network.Address='') or (AListenPort=0) then Exit;
  if not Network.ListenThrough(AListenPort) then Exit;
  Payload:=UTF8String(Format('overlay %s %d',[Network.Address,OVERLAY_QUIC_PORT]));
  Result:=True;
end;
function TOverlaySession.PrepareRelay(out APort:Integer):Boolean;
begin
  APort:=0;Result:=False;
  if FStopping or not Assigned(Network) or (Network.State<>ovsJoined) or
    (PeerAddress='') or (PeerPort=0) then Exit;
  if PreparedPort=0 then
    if not Network.DialThrough(PeerAddress,PeerPort,PreparedPort) then begin
      PreparedPort:=0;Exit;
    end;
  if (PreparedPort<1) or (PreparedPort>65535) then begin PreparedPort:=0;Exit;end;
  APort:=PreparedPort;Result:=True;
end;
{ Windows' original pre-QUIC gate. Opening a local UDP socket alone says
  nothing about delivery through the proxy; require fresh peer status and the
  bridge's 1200-byte round trip before starting MsQuic's timer. }
function TOverlaySession.PrepareProxyPath(ANow:QWord;AWallNow:TDateTime;
  out Description,Failure:string):TProxyPathAction;
var Paths:string;Taken:TDateTime;Ready:Boolean;Port:Integer;
begin
  Result:=ppaWait;Description:='';Failure:='';
  if FStopping or not Assigned(Network) then Exit;
  if PrepareDeadlineTick=0 then begin
    PrepareDeadlineTick:=ANow+OVERLAY_WAIT_TIMEOUT_MS;PrepareReported:='';
  end;
  if PreparedPort=0 then
    if not PrepareRelay(Port) then begin
      Failure:='The proxy path probe could not start: '+Network.Failure;
      Exit(ppaFailed);
    end;
  Paths:=Network.PeerPaths(Taken);
  Ready:=OverlayPeerPathReady(Paths,PeerAddress,Description);
  if (Taken=0) or (Abs(AWallNow-Taken)*86400>5) then begin
    Ready:=False;Description:='awaiting fresh peer status';
  end;
  if ANow>=PrepareDeadlineTick then begin
    Failure:='The proxy connection to the remote computer was not ready within 30 seconds';
    Exit(ppaFailed);
  end;
  if not Ready or (Pos('probe-ready=true',Network.RelayStats)=0) then Exit;
  PrepareDeadlineTick:=0;Result:=ppaReady;
end;
function TOverlaySession.PrepareAssistant(ANow:QWord;AWallNow:TDateTime;
  UseProxy:Boolean;out LocalPort:Integer;out Description,Failure:string):TAssistantPathAction;
begin
  LocalPort:=0;Description:='';Failure:='';Result:=apaWait;
  case NextDialAction(ANow) of
    odaWait:Exit;
    odaUnavailable:Exit(apaUnavailable);
    odaTimeout:Exit(apaTimeout);
  end;
  if UseProxy then case PrepareProxyPath(ANow,AWallNow,Description,Failure) of
    ppaWait:Exit(apaProxyWait);
    ppaFailed:Exit(apaProxyFailed);
  end;
  if not PrepareRelay(LocalPort) then begin
    if Assigned(Network) then Failure:=Network.Failure;
    Exit(apaRelayFailed);
  end;
  Result:=apaReady;
end;

procedure TOverlaySession.DialStarted;
begin FHasDialed:=True;FallbackHeld:=False;DeadlineTick:=0;end;
procedure TOverlaySession.TakeFallback(out AHost:string;out APort:Word);
begin
  AHost:='';APort:=0;if not FallbackHeld then Exit;
  AHost:=FallbackHost;APort:=FallbackPort;
  FallbackHost:='';FallbackPort:=0;DialStarted;
end;
procedure TOverlaySession.Stop(out AFailure:string);
var MintFailure,MintNotice:string;
  procedure AddFailure(const Detail:string);
  begin
    if AFailure<>'' then AFailure:=AFailure+'; ';
    AFailure:=AFailure+Detail;
  end;
begin
  AFailure:='';
  if FStopping then Exit;
  FStopping:=True;
  try
    PreparedPort:=0;PrepareDeadlineTick:=0;PrepareReported:='';
    FallbackHeld:=False;FallbackHost:='';FallbackPort:=0;
    FLocalOfferReceived:=False;FHasDialed:=False;
    PeerAddress:='';PeerPort:=0;DeadlineTick:=0;Expected:=False;
    if Assigned(Mint) then begin
      { Preserve the Windows rule: let the outstanding request finish so
        every key ID it created can be withdrawn, even after cancellation. }
      try
        Mint.WaitFor;Mint.Outcome(Keys,MintFailure,MintNotice);
      except on E:Exception do AddFailure(E.Message);end;
      try FreeAndNil(Mint);except on E:Exception do AddFailure(E.Message);end;
    end;
    if Assigned(Network) then begin
      try
        if Assigned(FBeforeLeave) then FBeforeLeave;
      except on E:Exception do AddFailure(E.Message);end;
      try FreeAndNil(Network);except on E:Exception do AddFailure(E.Message);end;
    end;
    if (Keys.TechnicianKeyId<>'') or (Keys.AssistedKeyId<>'') then
      try
        if Assigned(FWithdraw) then FWithdraw
        else AddFailure('Session key cleanup handler is missing');
      except on E:Exception do AddFailure(E.Message);end;
  finally
    SecureClearString(Keys.TechnicianKey);SecureClearString(Keys.AssistedKey);
    Keys:=Default(TSessionKeys);FStopping:=False;
  end;
end;
end.
