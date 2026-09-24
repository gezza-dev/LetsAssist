unit MacDialRetry;
{$mode objfpc}{$H+}
interface
type
  { One fresh socket before password entry. In particular, a macOS privacy
    cache refresh after rebuilding an app can invalidate its first UDP socket. }
  TMacDialRetry=class
  private FArmed,FUsed:Boolean; FDue:QWord;
  public
    procedure BeginAttempt;
    procedure Cancel;
    procedure ReachedPeer;
    procedure ConnectionClosed(Now:QWord);
    function Take(Now:QWord):Boolean;
    function Pending:Boolean;
  end;
implementation
procedure TMacDialRetry.BeginAttempt;
begin FArmed:=True; FUsed:=False; FDue:=0; end;
procedure TMacDialRetry.Cancel;
begin FArmed:=False; FUsed:=False; FDue:=0; end;
procedure TMacDialRetry.ReachedPeer;
begin Cancel; end;
procedure TMacDialRetry.ConnectionClosed(Now:QWord);
begin
  if FArmed and not FUsed then FDue:=Now+300
  else Cancel;
end;
function TMacDialRetry.Take(Now:QWord):Boolean;
begin
  Result:=(FDue<>0) and (Now>=FDue);
  if Result then begin FDue:=0; FUsed:=True; end;
end;
function TMacDialRetry.Pending:Boolean;
begin Result:=FDue<>0; end;
end.
