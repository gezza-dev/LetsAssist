unit LetsAssistProxyApplyState;
{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

type
  { UI-thread state shared by the platform adapters. Each adapter still owns
    retiring connections and applying settings to its native transports. }
  TProxyApplyState = record
  private
    FPending, FFailed, FWatchRendezvous: Boolean;
    function GetBlocked: Boolean;
  public
    procedure Request(WatchRendezvous: Boolean = False);
    procedure BeginApply;
    procedure Succeeded;
    procedure Failed;
    function TakeRendezvousConnected(Ready: Boolean): Boolean;
    property Pending: Boolean read FPending;
    property Blocked: Boolean read GetBlocked;
  end;

implementation

function TProxyApplyState.GetBlocked: Boolean;
begin
  Result := FPending or FFailed;
end;

procedure TProxyApplyState.Request(WatchRendezvous: Boolean);
begin
  FPending := True;
  FWatchRendezvous := WatchRendezvous;
end;

procedure TProxyApplyState.BeginApply;
begin
  FPending := False;
end;

procedure TProxyApplyState.Succeeded;
begin
  FFailed := False;
end;

procedure TProxyApplyState.Failed;
begin
  FFailed := True;
  FWatchRendezvous := False;
end;

function TProxyApplyState.TakeRendezvousConnected(Ready: Boolean): Boolean;
begin
  Result := FWatchRendezvous and not Blocked and Ready;
  if Result then FWatchRendezvous := False;
end;

end.
