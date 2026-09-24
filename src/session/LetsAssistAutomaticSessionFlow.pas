unit LetsAssistAutomaticSessionFlow;
{$mode objfpc}{$H+}{$interfaces corba}
interface
uses LetsAssistSession, LetsAssistLog;
type
  { Application policy extracted from the Windows session event handlers.
    Authentication/capability checks remain in TSessionController. Windows
    drives individual transitions from its event queue; a polling adapter
    can use Advance. Neither path asks the person for additional consent. }
  TAutomaticSessionFlow = class
  private
    FControlRequested:Boolean;
    FLogger:ILogger;
    procedure Log(const Detail:string);
  public
    constructor Create(ALogger:ILogger=nil);
    procedure Reset;
    function AcceptSession(Session:TSessionController):Boolean;
    function RequestControl(Session:TSessionController):Boolean;
    function AcceptControl(Session:TSessionController):Boolean;
    procedure Advance(Session:TSessionController);
  end;
implementation
constructor TAutomaticSessionFlow.Create(ALogger:ILogger);
begin
  inherited Create;
  FLogger:=ALogger;
end;
procedure TAutomaticSessionFlow.Log(const Detail:string);
begin
  if Assigned(FLogger) then FLogger.Log(llInfo,Detail);
end;
procedure TAutomaticSessionFlow.Reset;
begin
  FControlRequested:=False;
end;
function TAutomaticSessionFlow.AcceptSession(Session:TSessionController):Boolean;
begin
  Result:=Assigned(Session) and Session.CanGrantConsent;
  if not Result then Exit;
  Log('Authenticated connection accepted automatically');
  Session.GrantConsent;
end;
function TAutomaticSessionFlow.RequestControl(Session:TSessionController):Boolean;
begin
  Result:=Assigned(Session) and not FControlRequested and Session.CanRequestControl;
  if not Result then Exit;
  { Record the attempt before sending: notifications may be synchronous.
    Denial or revocation must not start another automatic request. }
  FControlRequested:=True;
  Log('Requesting remote control');
  Session.RequestControl;
end;
function TAutomaticSessionFlow.AcceptControl(Session:TSessionController):Boolean;
begin
  Result:=Assigned(Session) and Session.CanGrantControl;
  if not Result then Exit;
  Log('Authenticated remote-control request accepted automatically');
  Session.GrantControl;
end;
procedure TAutomaticSessionFlow.Advance(Session:TSessionController);
begin
  if not Assigned(Session) then Exit;
  if Session.State in [ssIdle,ssFailed,ssListening,ssConnecting] then Reset;
  AcceptSession(Session);
  AcceptControl(Session);
  RequestControl(Session);
end;
end.
