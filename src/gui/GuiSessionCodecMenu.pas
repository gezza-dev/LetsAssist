unit GuiSessionCodecMenu;
{$mode objfpc}{$H+}
interface
uses Classes, Menus, LetsAssistProtocol;
procedure UpdateSessionCodecMenu(Menu: TMenuItem; const Available: TVideoCodecProfiles;
  Selected: TVideoCodecProfile; Pending: Boolean; Click: TNotifyEvent);
implementation
procedure UpdateSessionCodecMenu(Menu: TMenuItem; const Available: TVideoCodecProfiles;
 Selected: TVideoCodecProfile; Pending: Boolean; Click: TNotifyEvent);
var I:Integer;Profile:TVideoCodecProfile;Item:TMenuItem;
begin
 Menu.Enabled:=(Available<>[]) and not Pending;
 for I:=0 to Menu.Count-1 do begin
   Item:=Menu.Items[I];Profile:=TVideoCodecProfile(Item.Tag);
   Item.Caption:=CodecProfileName(Profile);Item.Visible:=Profile in Available;
   Item.RadioItem:=True;Item.AutoCheck:=False;Item.Checked:=Profile=Selected;
   Item.Enabled:=Menu.Enabled;Item.OnClick:=Click;
 end;
end;
end.
