unit LetsAssistOverlaySession;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistOverlayNetwork, LetsAssistNetBirdTasks;
const
  OVERLAY_WAIT_TIMEOUT_MS = 30 * 1000;
type
  TOverlayDialAction = (odaWait, odaDial, odaUnavailable, odaTimeout);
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
    function NextDialAction(ANow: QWord): TOverlayDialAction;
    function PrepareRelay(out APort: Integer): Boolean;
    procedure DialStarted;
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
procedure TOverlaySession.DialStarted;
begin FallbackHeld:=False;DeadlineTick:=0;end;
procedure TOverlaySession.TakeFallback(out AHost:string;out APort:Word);
begin
  AHost:=FallbackHost;APort:=FallbackPort;
  FallbackHost:='';DialStarted;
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
