program LinuxResolutionMenuTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,Classes,SysUtils,Menus,qt5,qtwidgets,
 GuiSessionScreenResolution,LetsAssistSessionScreenResolution,LetsAssistDisplayResolutionProtocol;
type TPeer=class
 Last:UTF8String;Sent:Integer;
 function Send(const Text:UTF8String):Boolean;
end;
function TPeer.Send(const Text:UTF8String):Boolean;
begin Last:=Text;Inc(Sent);Result:=True;end;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
var Form:TForm;Popup:TPopupMenu;Menu,Item,Fit:TMenuItem;Adapter:TSessionResolutionMenu;
 Controller:TSessionScreenResolution;Peer:TPeer;M,Request:TResolutionMessage;I,Before:Integer;
begin
 try
 Application.Initialize;Peer:=TPeer.Create;Form:=TForm.Create(nil);
 Controller:=TSessionScreenResolution.Create(@Peer.Send,nil,nil);
 try
  Popup:=TPopupMenu.Create(Form);Menu:=TMenuItem.Create(Popup);Menu.Caption:='Resolution';Popup.Items.Add(Menu);
  Adapter:=TSessionResolutionMenu.Create(Form,Menu,Controller);
  Adapter.Update(True,True,GetTickCount64);
  Check(DecodeResolutionMessage(Peer.Last,Request),'Catalog request missing');
  M:=Default(TResolutionMessage);M.Command:=rcCatalog;M.Sequence:=Request.Sequence;M.Catalog:=4;M.Selected:=1;
  SetLength(M.Modes,2);
  for I:=0 to 1 do begin
   M.Modes[I].NativeId:=I+1;M.Modes[I].Width:=1920-I*640;M.Modes[I].Height:=1080-I*360;
   M.Modes[I].PixelWidth:=M.Modes[I].Width;M.Modes[I].PixelHeight:=M.Modes[I].Height;
  end;
  Controller.Receive(True,False,EncodeResolutionMessage(M));Adapter.Update(True,True,GetTickCount64);
  Fit:=TMenuItem.Create(Popup);Fit.Caption:='Fit';Fit.RadioItem:=True;Fit.GroupIndex:=31;Popup.Items.Add(Fit);
  Item:=nil;
  for I:=0 to Menu.Count-1 do if Pos('1280 x 720',Menu.Items[I].Caption)>0 then Item:=Menu.Items[I];
  Check(Item<>nil,'Alternative resolution missing');Before:=Peer.Sent;
  Adapter.MenuOpening(nil);
  QAction_trigger(TQtMenu(Item.Handle).actionHandle);
  Adapter.MenuClosed(nil);
  { Qt posts the item activation; a UI timer can run after close first. }
  Adapter.Update(True,True,GetTickCount64);
  Application.ProcessMessages;Sleep(20);Application.ProcessMessages;
  Check(Peer.Sent=Before+1,'Native Qt resolution click did not send exactly one mode request');
  Check(DecodeResolutionMessage(Peer.Last,Request) and (Request.Command=rcSet) and (Request.Selected=2),
    'Native Qt resolution click sent the wrong mode');
  WriteLn('PASS native Qt action -> LCL resolution menu -> correlated wire mode request');
 finally Form.Free;Controller.Free;Peer.Free;end;
 except on E:Exception do begin WriteLn(StdErr,'FAIL resolution menu: ',E.Message);Halt(1);end;end;
end.
