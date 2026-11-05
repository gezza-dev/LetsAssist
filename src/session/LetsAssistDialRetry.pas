unit LetsAssistDialRetry;
{$mode objfpc}{$H+}
interface
type
  { One fresh socket before password entry, including an initial UDP send
    failure on Darwin. Never retry after reaching the password/authentication. }
  TDialRetry=class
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
procedure TDialRetry.BeginAttempt;
begin FArmed:=True; FUsed:=False; FDue:=0; end;
procedure TDialRetry.Cancel;
begin FArmed:=False; FUsed:=False; FDue:=0; end;
procedure TDialRetry.ReachedPeer;
begin Cancel; end;
procedure TDialRetry.ConnectionClosed(Now:QWord);
begin
  if FArmed and not FUsed then FDue:=Now+300
  else Cancel;
end;
function TDialRetry.Take(Now:QWord):Boolean;
begin
  Result:=(FDue<>0) and (Now>=FDue);
  if Result then begin FDue:=0; FUsed:=True; end;
end;
function TDialRetry.Pending:Boolean;
begin Result:=FDue<>0; end;
end.
