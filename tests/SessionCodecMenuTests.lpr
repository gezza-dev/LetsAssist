program SessionCodecMenuTests;
{$mode objfpc}{$H+}
uses cthreads, Interfaces, Forms, SysUtils, Classes, Menus,
  RemoteSessionForm, GuiSessionCodecMenu, LetsAssistProtocol;
type TClick=class
 Profile:TVideoCodecProfile;
 procedure Click(Sender:TObject);
end;
procedure TClick.Click(Sender:TObject);begin Profile:=TVideoCodecProfile(TMenuItem(Sender).Tag);end;
procedure Check(Value:Boolean;const Text:string);begin if not Value then raise Exception.Create(Text);end;
var V:TRemoteSessionForm;C:TClick;
begin
 try
  Application.Initialize;V:=TRemoteSessionForm.Create(nil);C:=TClick.Create;
  try
   Check(V.CodecMenu.GetParentMenu=V.ActionsMenu,'Codec belongs to Control actions');
   Check(V.QualityMonitorItem.GetParentMenu=V.ActionsMenu,'Session monitor belongs to Control actions');
   Check(V.QualityMonitorItem.MenuIndex=1,'Session monitor is the second Control actions item');
   Check(V.CodecMenu.MenuIndex=V.QualityMonitorItem.MenuIndex+1,'Codec immediately below Session monitor');
   Check(V.CodecMenu.Count=4,'Original shared LFM codec children');
   UpdateSessionCodecMenu(V.CodecMenu,[vcpH264Hardware,vcpH264Software,vcpHevcHardware],vcpH264Hardware,False,@C.Click);
   Check(V.CodecMenu.Enabled and V.CodecH264HardwareItem.Checked,'Initial menu state');
   Check((V.CodecHevcHardwareItem.MenuIndex=0) and (V.CodecH264HardwareItem.MenuIndex=1) and
     (V.CodecH264SoftwareItem.MenuIndex=2),'Expected H.265 hardware, H.264 hardware, H.264 software');
   Check(V.CodecHevcHardwareItem.Caption='H.265 hardware','Concise hardware HEVC caption');
   Check(not V.CodecHevcSoftwareItem.Visible,'Unsupported software HEVC must not be offered');
   Check(V.CodecH264SoftwareItem.Visible,'Available software encoder');
   V.CodecHevcHardwareItem.Click;Check(C.Profile=vcpHevcHardware,'HEVC item callback');
   UpdateSessionCodecMenu(V.CodecMenu,[vcpH264Hardware,vcpHevcHardware],vcpHevcHardware,True,@C.Click);
   Check(not V.CodecMenu.Enabled and not V.CodecH264HardwareItem.Enabled,'Pending selection locked');
   Check(V.CodecHevcHardwareItem.Checked and not V.CodecH264HardwareItem.Checked,'Committed radio selection');
   UpdateSessionCodecMenu(V.CodecMenu,[],vcpNone,False,@C.Click);
   Check(not V.CodecMenu.Enabled and not V.CodecH264HardwareItem.Visible,'Legacy/disconnected catalog cleared');
  finally C.Free;V.Free;end;
  WriteLn('PASS shared original LFM, Codec under Control actions, actual catalog, radio/check state, callbacks and pending/legacy state');
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
