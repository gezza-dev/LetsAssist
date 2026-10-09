program ScreenResolutionMenuTests;
{$mode objfpc}{$H+}
uses {$ifdef UNIX}cthreads,{$endif} Interfaces, Forms, SysUtils, Menus,
  RemoteSessionForm, GuiSessionScreenResolution, LetsAssistSessionScreenResolution,
  LetsAssistDisplayModes, LetsAssistDisplayResolutionProtocol
  {$ifdef Darwin}, MacOSAll, MacDisplayModes{$endif};
type
  TPeer = class
    Last: UTF8String;
    function Send(const Message: UTF8String): Boolean;
  end;
function TPeer.Send(const Message: UTF8String): Boolean;
begin Last := Message; Result := True; end;
procedure Check(Value: Boolean; const Message: string);
begin if not Value then raise Exception.Create(Message); end;
var
  Form: TRemoteSessionForm;
  Peer: TPeer;
  Controller: TSessionScreenResolution;
  Menu: TSessionResolutionMenu;
  Reply, Request: TResolutionMessage;
  Temp: TDisplayMode;
  DefaultItem:TMenuItem;
  HeldEnabled:Boolean;
  I:Integer;
  {$ifdef Darwin}
  Backend: IDisplayModeControl;
  LayoutControl: IDisplayLayoutControl;
  LayoutInfo:TDesktopLayout;
  Modes: TDisplayModes;
  Current: Cardinal;
  Found: Boolean;
  {$endif}
begin
  try
    Application.Initialize;
    Form := TRemoteSessionForm.Create(nil);
    Peer := TPeer.Create;
    Controller := TSessionScreenResolution.Create(@Peer.Send, nil, nil);
    try
      Check(Form.ScreenResolutionMenu.MenuIndex = 0, 'Screen resolution is not first');
      Check(Form.ScreenResolutionMenu.GetParentMenu = Form.DisplayMenu,
        'Screen resolution is not inside Display settings');
      Menu := TSessionResolutionMenu.Create(Form, Form.ScreenResolutionMenu, Controller);
      Menu.Update(False, True, 0);
      Check(not Form.ScreenResolutionMenu.Enabled, 'Older peer offered unavailable feature');
      Menu.Update(True, True, GetTickCount64);
      Check(DecodeResolutionMessage(Peer.Last, Request) and (Request.Command = rcList),
        'Catalog not requested');
      Reply := Default(TResolutionMessage);
      Reply.Command := rcCatalog; Reply.Sequence := Request.Sequence;
      Reply.Catalog := 1; Reply.Selected := 1;
      SetLength(Reply.Modes, 4);
      Reply.Modes[0].Width := 1280; Reply.Modes[0].Height := 720;
      Reply.Modes[0].PixelWidth := 2560; Reply.Modes[0].PixelHeight := 1440;
      Reply.Modes[1].Width := 1920; Reply.Modes[1].Height := 1080;
      Reply.Modes[1].PixelWidth := 3840; Reply.Modes[1].PixelHeight := 2160;
      Reply.Modes[2].Width := 1920; Reply.Modes[2].Height := 1080;
      Reply.Modes[2].PixelWidth := 1920; Reply.Modes[2].PixelHeight := 1080;
      Reply.Modes[3].Width := 2560; Reply.Modes[3].Height := 1440;
      Reply.Modes[3].PixelWidth := 5120; Reply.Modes[3].PixelHeight := 2880;
      Controller.Receive(True, False, EncodeResolutionMessage(Reply));
      Menu.Update(True, True, GetTickCount64);
      Check(Form.ScreenResolutionMenu.Enabled and (Form.ScreenResolutionMenu.Count = 4),
        'Retina-only mode menu missing');
      Check(Form.ScreenResolutionMenu.Items[0].Caption='1280 x 720 (default)',
        'Initial default mode not pinned');
      Check(Form.ScreenResolutionMenu.Items[1].IsLine, 'Default mode separator missing');
      Check((Form.ScreenResolutionMenu.Items[2].Tag=3) and
        (Form.ScreenResolutionMenu.Items[3].Tag=1), 'Descending geometry order');
      Check(Form.ScreenResolutionMenu.Items[0].Checked, 'Current mode not selected');
      Form.ScreenResolutionMenu.Items[3].Click;
      Check(DecodeResolutionMessage(Peer.Last, Request) and (Request.Command = rcSet)
        and (Request.Selected = 2), 'Sorted menu sent wrong native catalog index');
      Check(not Form.ScreenResolutionMenu.Enabled and Form.ScreenResolutionMenu.Items[0].Checked,
        'Pending change committed before acknowledgement');
      Reply.Sequence := Request.Sequence; Reply.Catalog := 2; Reply.Selected := 1;
      Temp:=Reply.Modes[0];Reply.Modes[0]:=Reply.Modes[1];Reply.Modes[1]:=Temp;
      Controller.Receive(True, False, EncodeResolutionMessage(Reply));
      Menu.Update(True, True, GetTickCount64);
      Check(Form.ScreenResolutionMenu.Items[3].Checked and
        not Form.ScreenResolutionMenu.Items[0].Checked, 'Radio selection not confirmed');
      Check((Form.ScreenResolutionMenu.Items[0].Caption='1280 x 720 (default)') and
        (Form.ScreenResolutionMenu.Items[0].Tag=1) and
        (Form.ScreenResolutionMenu.Items[2].Caption='2560 x 1440') and
        (Form.ScreenResolutionMenu.Items[3].Caption='1920 x 1080'),
        'New current mode/native enumeration order changed presentation order');
      Menu.MenuOpening(Form.DisplayMenu);
      Check(not Controller.Pending, 'Popup request would block selection during native menu tracking');
      DefaultItem:=Form.ScreenResolutionMenu.Items[0];
      for I:=1 to 20 do Menu.Update(True,True,GetTickCount64);
      Check((Form.ScreenResolutionMenu.Items[0]=DefaultItem) and
        Form.ScreenResolutionMenu.Enabled and not Controller.Pending,
        'Timer update rebuilt or disabled an open resolution menu');
      Menu.MenuClosed(Form.DisplayMenu);Menu.Update(True, True, GetTickCount64);
      Check(Controller.Pending, 'Closed popup does not refresh mode catalog');
      DecodeResolutionMessage(Peer.Last,Request);
      Reply.Sequence:=Request.Sequence;Reply.Catalog:=3;Reply.Selected:=1;
      Reply.Modes[1].Width:=1600;Reply.Modes[1].Height:=900;
      Reply.Modes[1].PixelWidth:=3200;Reply.Modes[1].PixelHeight:=1800;
      HeldEnabled:=DefaultItem.Enabled;
      Menu.MenuOpening(Form.DisplayMenu);
      Controller.Receive(True,False,EncodeResolutionMessage(Reply));
      Menu.Update(True,True,GetTickCount64);
      Check((Form.ScreenResolutionMenu.Items[0]=DefaultItem) and
        (DefaultItem.Tag=1) and (DefaultItem.Enabled=HeldEnabled),
        'Late catalog changed items during native popup tracking');
      Menu.MenuClosed(Form.DisplayMenu);Menu.Update(True,True,GetTickCount64);
      Check((Form.ScreenResolutionMenu.Items[0].Caption='1280 x 720 (default)') and
        not Form.ScreenResolutionMenu.Items[0].Enabled and
        (Form.ScreenResolutionMenu.Items[0].Tag=-1), 'Unavailable default silently replaced');
      Controller.Reset; Menu.Update(False, False, GetTickCount64);
      Check(not Form.ScreenResolutionMenu.Enabled, 'Disconnected menu enabled');
      Menu.MenuOpening(Form.DisplayMenu);Controller.Reset;
      Menu.Update(False, False, GetTickCount64);Menu.Update(True, True, GetTickCount64);
      Check(Controller.Pending, 'Abandoned popup blocked catalog at reconnection');
      Controller.Reset;
      Check(not Controller.HaveDefaultMode, 'Default leaked into next session');
      Menu.Update(False,False,GetTickCount64);
      Menu.Update(True, True, GetTickCount64);DecodeResolutionMessage(Peer.Last,Request);
      Reply.Sequence:=Request.Sequence;Reply.Catalog:=3;Reply.Selected:=3;
      Controller.Receive(True,False,EncodeResolutionMessage(Reply));
      Menu.Update(True,True,GetTickCount64);
      Check((Form.ScreenResolutionMenu.Count=4) and
        (Form.ScreenResolutionMenu.Items[0].Caption='1920 x 1080 (default)'),
        'Ordinary display filtering/default incorrect');
      Controller.Reset;
      {$ifdef Darwin}
      { Read-only: never switch the actual screen used by the user or test runner. }
      Backend := CreateMacDisplayModeControl(CGMainDisplayID);
      Modes := Backend.Modes(Current); Found := False;
      Check(Length(Modes) > 0, 'No native supported display modes');
      for I := 0 to High(Modes) do
      begin
        Check((Modes[I].Width > 0) and (Modes[I].Height > 0) and
          (Modes[I].PixelWidth > 0) and (Modes[I].PixelHeight > 0), 'Invalid native geometry');
        Found := Found or (Modes[I].NativeId = Current);
      end;
      Check(Found, 'Current native mode not in supported catalog');
      Check(Supports(Backend,IDisplayLayoutControl,LayoutControl),'Native desktop layout interface missing');
      LayoutInfo:=LayoutControl.DesktopLayout;
      WriteLn('Native menu layout: ',LayoutInfo.Height,' logical height, ',LayoutInfo.TopInset,' top inset');
      Check((LayoutInfo.Height>0) and (LayoutInfo.TopInset>0) and
        (LayoutInfo.TopInset<LayoutInfo.Height div 4),'Native menu geometry invalid');
      LayoutControl:=nil;
      WriteLn('Native read-only catalog: ', Length(Modes), ' modes');
      Backend := nil;
      {$endif}
    finally Form.Free; Controller.Free; Peer.Free; end;
    WriteLn('PASS original LFM, menu order, capability, Retina, confirmed selection, popup refresh and native catalog');
  except on E: Exception do begin WriteLn(StdErr, E.Message); Halt(1); end; end;
end.
