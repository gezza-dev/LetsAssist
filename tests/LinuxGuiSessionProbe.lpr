program LinuxGuiSessionProbe;
{$mode objfpc}{$H+}
uses cthreads,cwstring,Interfaces,Forms,Menus,SysUtils,Classes,BaseUnix,MainForm,
 LetsAssistCursorProtocol,LetsAssistSession,LetsAssistSettingsStore,LetsAssistLogPaths,LetsAssistListeningPort;
var Form:TLetsAssistMainForm;Deadline:QWord;Directory,Mode,Password:string;
  Lines:TStringList;Submitted,Ready,CursorReady:Boolean;Cursor:TRemoteCursorState;I,PortalState:Integer;Detail,LastDetail:string;LastState:TSessionState;ResolutionTest:Boolean;ResolutionStage,OriginalWidth,OriginalHeight,J:Integer;Item:TMenuItem;ResolutionChangedAt:QWord;ChangedWidth,ChangedHeight:Integer;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
procedure SaveMarker(const Name,Value:string);
var File_:TStringList;
begin
 File_:=TStringList.Create;
 try File_.Text:=Value;File_.SaveToFile(Directory+'/'+Name);finally File_.Free;end;
end;
begin
 try
 fpUmask(&77);Application.Initialize;DesktopPublicReceiverTestDisabled:=True;DesktopInputTestDisabled:=True;DesktopClipboardTestDisabled:=True;
 ResolutionTest:=GetEnvironmentVariable('LETSASSIST_GUI_RESOLUTION_TEST')='1';ResolutionStage:=0;DesktopDisplayTransitionTestPoll:=ResolutionTest;
 Mode:=ParamStr(1);Directory:=ParamStr(2);Check((Mode='server') or (Mode='client'),'Expected server/client role');
 Check(Directory<>'','Expected a private fixture directory');
 EnableUnifiedSettings(LetsAssistDataDirectory);
 if Mode='server' then SaveListeningPort(LetsAssistDataDirectory+'listening-port.txt',45996)
 else SaveListeningPort(LetsAssistDataDirectory+'listening-port.txt',45997);
 Application.CreateForm(TLetsAssistMainForm,Form);
 try
  Form.Show;Deadline:=GetTickCount64+600000;LastState:=ssIdle;
  if Mode='server' then begin
   Check(Form.LocalPasswordEdit.Enabled,'Receiver startup failed: '+Form.StatusLabel.Caption);
   SaveMarker('password',Form.LocalPasswordEdit.Text);SaveMarker('server-ready','ready');
  end else begin
   Lines:=TStringList.Create;
   try Lines.LoadFromFile(Directory+'/password');Password:=Trim(Lines.Text);finally Lines.Free;end;
   Form.RemoteCombo.Text:='127.0.0.1:45996';Form.ConnectButtonClick(Form.ConnectButton);
  end;
  Submitted:=False;Ready:=False;CursorReady:=False;
  repeat
   Application.ProcessMessages;Sleep(10);
   if Form.SessionController.State<>LastState then begin
    LastState:=Form.SessionController.State;WriteLn('SESSION_STATE ',Ord(LastState));Flush(Output);
   end;
   if Mode='server' then begin
    PortalState:=Form.DesktopAccess.State(Detail);
    if not CursorReady and Form.DesktopAccess.ReadCursor(Cursor) then begin
     Check(Cursor.ImageWidth>0,'A live cursor image was not received');CursorReady:=True;
     SaveMarker('cursor-ready','ready');WriteLn('PASS real GUI receiver: selected monitor and separate cursor metadata');Flush(Output);
    end;
    if (Detail<>LastDetail) then begin LastDetail:=Detail;WriteLn('PORTAL_STATE ',PortalState,' ',Detail);Flush(Output);end;
   end;
   if (Mode='client') and not Submitted and Assigned(Form.PasswordPrompt) and Form.PasswordPrompt.Visible then begin
    Form.PasswordPrompt.FPasswordEdit.Text:=Password;Form.PasswordPrompt.PasswordChanged(nil);
    Form.PasswordPrompt.ConfirmClicked(nil);FillChar(Password[1],Length(Password),0);Password:='';Submitted:=True;
   end;
   if (Mode='client') and Assigned(Form.RemoteWindow) then Form.RemoteWindow.Input.OnInput:=nil;
   if Submitted and (LastState in [ssIdle,ssListening]) then raise Exception.Create('Authenticated GUI session disconnected before verification completed');
   if Form.SessionController.State=ssFailed then raise Exception.Create('Session failed: '+Form.StatusLabel.Caption);
   if (Mode='client') and Assigned(Form.RemoteWindow) and Form.RemoteWindow.Visible and
     (Form.RemoteWindow.ImageRemoteVideo.Picture.Width>0) and FileExists(Directory+'/cursor-ready') then begin
      if ResolutionTest then begin
       if ResolutionStage=0 then begin
        OriginalWidth:=Form.RemoteWindow.ImageRemoteVideo.Picture.Width;OriginalHeight:=Form.RemoteWindow.ImageRemoteVideo.Picture.Height;
        ResolutionStage:=1;
       end;
       if (ResolutionStage=1) and Form.RemoteWindow.ScreenResolutionMenu.Enabled then
        for J:=0 to Form.RemoteWindow.ScreenResolutionMenu.Count-1 do begin
         Item:=Form.RemoteWindow.ScreenResolutionMenu.Items[J];
         if Item.Enabled and not Item.Checked and (Pos('1024 x 640',Item.Caption)>0) then begin
          WriteLn('RESOLUTION_REQUEST lower mode');Flush(Output);ResolutionStage:=2;Item.Click;Break;
         end;
        end;
       if (ResolutionStage=2) and ((Form.RemoteWindow.ImageRemoteVideo.Picture.Width<>OriginalWidth) or
         (Form.RemoteWindow.ImageRemoteVideo.Picture.Height<>OriginalHeight)) and Form.RemoteWindow.ScreenResolutionMenu.Enabled then begin
        WriteLn('PASS changed mode delivered decoded video');Flush(Output);
        ResolutionStage:=5;ResolutionChangedAt:=GetTickCount64;
       end;
       { The shared receiver deliberately rejects mode changes less than 250 ms apart. }
       if (ResolutionStage=5) and (GetTickCount64-ResolutionChangedAt>=750) and Form.RemoteWindow.ScreenResolutionMenu.Enabled then begin
        for J:=0 to Form.RemoteWindow.ScreenResolutionMenu.Count-1 do begin
         Item:=Form.RemoteWindow.ScreenResolutionMenu.Items[J];
         if Item.Enabled and not Item.Checked and (Pos('1280 x 720',Item.Caption)>0) then begin
          ChangedWidth:=Form.RemoteWindow.ImageRemoteVideo.Picture.Width;ChangedHeight:=Form.RemoteWindow.ImageRemoteVideo.Picture.Height;
          ResolutionStage:=6;Item.Click;Break;
         end;
        end;
       end;
       if (ResolutionStage=6) and ((Form.RemoteWindow.ImageRemoteVideo.Picture.Width<>ChangedWidth) or
         (Form.RemoteWindow.ImageRemoteVideo.Picture.Height<>ChangedHeight)) and Form.RemoteWindow.ScreenResolutionMenu.Enabled then begin
        WriteLn('PASS second changed mode delivered decoded video');Flush(Output);
        ResolutionStage:=7;ResolutionChangedAt:=GetTickCount64;
       end;
       if (ResolutionStage=7) and (GetTickCount64-ResolutionChangedAt>=750) and Form.RemoteWindow.ScreenResolutionMenu.Enabled then begin
        Item:=Form.RemoteWindow.ScreenResolutionMenu.Items[0];Check(Item.Enabled,'Original mode is not available for restoration');
        ResolutionStage:=3;Item.Click;
       end;
       if (ResolutionStage=3) and (Form.RemoteWindow.ImageRemoteVideo.Picture.Width=OriginalWidth) and
         (Form.RemoteWindow.ImageRemoteVideo.Picture.Height=OriginalHeight) then begin
        ResolutionStage:=4;WriteLn('PASS original mode restored with continuous authenticated video');Flush(Output);
       end;
       if ResolutionStage<>4 then Continue;
      end;
      SaveMarker('video-ready','ready');Ready:=True;
      for I:=1 to 30 do begin Application.ProcessMessages;Sleep(20);end;
      Form.StopButtonClick(nil);Break;
   end;
   if (Mode='server') and FileExists(Directory+'/video-ready') then begin
    if ResolutionTest then begin
     Check(DesktopDisplayTransitionTestPollCount>=3,'Reentrant GUI polling was not exercised during all mode transitions');
     WriteLn('PASS three mode transitions with forced reentrant GUI polls');Flush(Output);
    end;
    Ready:=True;Break;
   end;
  until GetTickCount64>=Deadline;
  Check(Ready,'Authenticated GUI session did not deliver video before deadline: '+Form.StatusLabel.Caption);
  WriteLn('PASS real GUI session role=',Mode,': authentication, original forms, portal and video delivery');
 finally Form.Free;end;
 except on E:Exception do begin WriteLn(StdErr,'FAIL GUI session: ',E.Message);Halt(1);end;end;
end.
