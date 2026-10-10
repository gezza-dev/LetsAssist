Unit GuiSessionResources;
{$mode objfpc}{$H+}

Interface

Uses Menus,FileTransferForm,LetsAssistSession,LetsAssistSessionLifecycle,
LetsAssistSessionClipboard,LetsAssistSessionVideoQuality,LetsAssistSessionWallpaper,
LetsAssistSessionScreenResolution,LetsAssistSessionDiagnostics,LetsAssistLog;

Type
  TQualitySelection = Procedure (Index:Integer) Of object;
  TSessionResources = Record
    Clipboard: TSessionClipboard;
    Files: TFileTransferForm;
    Resolution: TSessionScreenResolution;
    Quality: TSessionVideoQuality;
    Wallpaper: TSessionWallpaperReceiver;
    WallpaperRequest: TSessionWallpaperRequest;
    Diagnostics: TSessionDiagnostics;
    Logger: TFileLogger;
    WallpaperItem: TMenuItem;
    SelectQuality: TQualitySelection;
  End;
function ToggleSessionIndicatorControl(Session:TSessionController):Boolean;
Procedure ApplySessionResourceAction(Action:TSessionLifecycleAction;
                                     Const T:TSessionTransition;Session:TSessionController;Receiver:
                                     Boolean;
                                     Const Resources:TSessionResources);

Implementation

Uses SysUtils,LetsAssistLogPaths;
function ToggleSessionIndicatorControl(Session:TSessionController):Boolean;
begin
  Result:=Assigned(Session) and Session.ToggleRemoteControlSuspension;
end;
Procedure ApplySessionResourceAction(Action:TSessionLifecycleAction;
                                     Const T:TSessionTransition;Session:TSessionController;Receiver:
                                     Boolean;
                                     Const Resources:TSessionResources);
Begin
  With Resources Do
    Case Action Of
      slaClipboard: If Assigned(Clipboard) Then
                      Clipboard.SetActive((T.State=ssReady) and Assigned(Session) and Session.
                      CanExchangeClipboard);
      slaFiles: If Assigned(Files) Then Files.SetConnection(False,'','');
      slaWallpaper:
                    Begin
                      If Assigned(Wallpaper) Then Wallpaper.Restore(GetTickCount64);
                      If Assigned(WallpaperRequest) Then WallpaperRequest.Reset;
                      If Assigned(WallpaperItem) Then
                        Begin
                          WallpaperItem.Checked := False;
                          WallpaperItem.Enabled := False;
                        End;
                    End;
      slaQuality:
                  Begin
                    If Assigned(Quality) Then Quality.Reset;
                    If Assigned(SelectQuality) Then SelectQuality(0);
                  End;
      slaFinishConnection: begin
        if Assigned(Resolution) then Resolution.Reset;
        if Assigned(Clipboard) then Clipboard.ClearCopiedPassword(False,GetTickCount64);
      end;
      slaStartDiagnostics: If Assigned(Diagnostics) Then Diagnostics.Start(Receiver);
      slaFinishDiagnostics: If Assigned(Diagnostics) Then Diagnostics.Finalize;
      slaEndLog: If Assigned(Logger) Then Logger.EndSession;
      slaSweepLogs: If Assigned(Diagnostics) Then Diagnostics.SweepOldLogs(LetsAssistDataDirectory);
    End;
End;
End.
