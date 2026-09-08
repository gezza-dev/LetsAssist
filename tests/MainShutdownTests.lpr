program MainShutdownTests;
{$mode objfpc}{$H+}
uses Interfaces, Classes, Forms, SysUtils, MainForm, LetsAssistSession,
  LetsAssistProtocol, RemoteSessionForm;

type
  TDelayedWorker = class(TThread)
  protected
    procedure Execute; override;
  end;

procedure TDelayedWorker.Execute;
begin Sleep(2000); end;

procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;

var Main: TLetsAssistMainForm; CanClose: Boolean; Started: QWord;
begin
  try
    RequireDerivedFormResource := True;
    Application.Initialize;
    Application.CreateForm(TLetsAssistMainForm, Main);
    try
      Main.Show;
      Main.TimerUi.Enabled := False;
      Main.FSession.StopListening;
      Main.DrainUiEvents;
      if not Assigned(Main.FRemoteSessionForm) then
        Main.FRemoteSessionForm := TRemoteSessionForm.Create(Main);
      Main.FSessionRole := urReceiver;
      Main.WindowState := wsMinimized;
      Main.StopVideoSession(False);
      Check(Main.WindowState = wsMinimized, 'Video stop restored assisted window');
      Main.FRetiringThreads.Add(TDelayedWorker.Create(False));
      Main.FSessionState := ssDisconnecting;
      Main.SessionStateChanged(ssIdle, 'Shutdown regression');
      Main.DrainUiEvents;
      Check(Main.WindowState = wsMinimized, 'Idle handler restored before cleanup');
      Main.TimerUiTimer(nil);
      Check(Main.WindowState = wsMinimized, 'Pending worker allowed early restore');
      Started := GetTickCount64;
      while (Main.FRetiringThreads.Pending > 0) and
        (GetTickCount64 - Started < 10000) do Sleep(10);
      Check(Main.FRetiringThreads.Pending = 0, 'Cleanup workers did not exit');
      Main.TimerUiTimer(nil);
      Check(Main.WindowState = wsNormal, 'Completed cleanup did not restore window');
      Main.FRetiringThreads.Add(TDelayedWorker.Create(False));
      Started := GetTickCount64;
      Main.ArchiveCloseQuery(nil, CanClose);
      Check(not CanClose, 'Application closed with a pending worker');
      Check(GetTickCount64 - Started < 500, 'Close query blocked the UI');
      Check(Assigned(Main.FCrypto), 'Crypto released before worker termination');
      while (Main.FRetiringThreads.Pending > 0) and
        (GetTickCount64 - Started < 20000) do Sleep(10);
      Main.ArchiveCloseQuery(nil, CanClose);
      Check(CanClose, 'Application remained blocked after workers ended');
    finally Main.Free; end;
    WriteLn('Assisted restore after cleanup and deferred application close: OK');
  except
    on E: Exception do begin WriteLn(E.ClassName, ': ', E.Message); Halt(1); end;
  end;
end.
