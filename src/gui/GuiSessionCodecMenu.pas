unit GuiSessionCodecMenu;
{$mode objfpc}{$H+}
interface
uses Classes, Menus, LetsAssistProtocol;
procedure UpdateSessionCodecMenu(Menu: TMenuItem; const Available: TVideoCodecProfiles;
  Selected: TVideoCodecProfile; Pending: Boolean; Click: TNotifyEvent);
implementation
procedure UpdateSessionCodecMenu(Menu: TMenuItem; const Available: TVideoCodecProfiles;
 Selected: TVideoCodecProfile; Pending: Boolean; Click: TNotifyEvent);
const Order:array[0..3] of TVideoCodecProfile=(vcpHevcHardware,vcpH264Hardware,vcpH264Software,vcpHevcSoftware);
var I,J:Integer;Profile:TVideoCodecProfile;Item:TMenuItem;
begin
 { Preserve the profile wire values and designer controls; reorder only their
   presentation, which is shared by all three platforms. }
 for I:=0 to High(Order) do
   for J:=I to Menu.Count-1 do
     if Menu.Items[J].Tag=Ord(Order[I]) then begin
       Menu.Items[J].MenuIndex:=I;Break;
     end;
 Menu.Enabled:=(Available<>[]) and not Pending;
 for I:=0 to Menu.Count-1 do begin
   Item:=Menu.Items[I];Profile:=TVideoCodecProfile(Item.Tag);
   Item.Caption:=CodecProfileName(Profile);Item.Visible:=Profile in Available;
   Item.RadioItem:=True;Item.AutoCheck:=False;Item.Checked:=Profile=Selected;
   Item.Enabled:=Menu.Enabled;Item.OnClick:=Click;
 end;
end;
end.
