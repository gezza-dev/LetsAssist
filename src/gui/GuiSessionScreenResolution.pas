unit GuiSessionScreenResolution;
{$mode objfpc}{$H+}
interface
uses Classes, Menus, LetsAssistSessionScreenResolution;
type
  TSessionResolutionMenu = class(TComponent)
  private
    FMenu:TMenuItem;
    FController:TSessionScreenResolution;
    FAllowed, FPopupOpen, FRefreshAfterClose, FRefreshQueued: Boolean;
    FNextQuery:QWord;
    procedure Selected(Sender:TObject);
    procedure RefreshAfterPopup(Data:PtrInt);
  public
    constructor Create(AOwner:TComponent;Menu:TMenuItem;Controller:TSessionScreenResolution);reintroduce;
    destructor Destroy;override;
    procedure MenuOpening(Sender:TObject);
    procedure MenuClosed(Sender:TObject);
    procedure Update(Negotiated,CanControl:Boolean;NowTick:QWord);
  end;
implementation
uses SysUtils,Forms,LetsAssistDisplayModes,LetsAssistStrings;
constructor TSessionResolutionMenu.Create(AOwner:TComponent;Menu:TMenuItem;Controller:TSessionScreenResolution);
begin inherited Create(AOwner);FMenu:=Menu;FController:=Controller;end;
destructor TSessionResolutionMenu.Destroy;
begin Application.RemoveAsyncCalls(Self);inherited Destroy;end;
procedure TSessionResolutionMenu.RefreshAfterPopup(Data:PtrInt);
begin
  FRefreshQueued:=False;
  if FAllowed and not FPopupOpen then FRefreshAfterClose:=True;
end;
procedure TSessionResolutionMenu.Selected(Sender:TObject);
begin
  FController.RequestMode(FAllowed,TMenuItem(Sender).Tag,GetTickCount64);
  Update(FAllowed,FAllowed,GetTickCount64);
end;
procedure TSessionResolutionMenu.MenuOpening(Sender:TObject);
begin
  { Native menu tracking may suspend owner-thread timers. Keep the already
    fetched catalog usable and refresh it after the popup has closed. }
  {$IFDEF LINUX}Application.RemoveAsyncCalls(Self);FRefreshQueued:=False;FRefreshAfterClose:=False;{$ENDIF}
  FPopupOpen := True;
end;
procedure TSessionResolutionMenu.MenuClosed(Sender:TObject);
begin
  FPopupOpen := False;
  {$IFDEF LINUX}
  { Qt posts item activation after popup close. Do not start a catalog
    request in a timer before that activation has delivered the user's mode. }
  if not FRefreshQueued then begin
    FRefreshQueued:=True;Application.QueueAsyncCall(@RefreshAfterPopup,0);
  end;
  {$ELSE}FRefreshAfterClose:=True;{$ENDIF}
end;
procedure TSessionResolutionMenu.Update(Negotiated,CanControl:Boolean;NowTick:QWord);
var Modes:TDisplayModes;Order:TDisplayModeIndices;I,Row,DefaultIndex,Count:Integer;
  Item:TMenuItem;
  procedure SetModeItem(Position,ModeIndex:Integer;const Mode:TDisplayMode;IsDefault:Boolean);
  var Caption:string;
  begin
    Item:=FMenu.Items[Position];
    Caption:=Format('%d x %d',[Mode.Width,Mode.Height]);
    if IsDefault then Caption:=Caption+' ('+StrDefaultDisplayMode+')';
    Item.Caption:=Caption;
    Item.Tag:=ModeIndex;Item.RadioItem:=True;Item.AutoCheck:=False;
    Item.Checked:=(ModeIndex>=0) and (FController.Selected>0) and
      (FController.Selected<=Cardinal(Length(Modes))) and
      (Mode.Width=Modes[FController.Selected-1].Width) and
      (Mode.Height=Modes[FController.Selected-1].Height);
    Item.OnClick:=@Selected;
    Item.Enabled:=(ModeIndex>=0) and not FController.Pending and CanControl;
  end;
begin
  FAllowed:=Negotiated and CanControl;FController.Poll(NowTick);
  if not FAllowed then begin
    FMenu.Enabled:=False;FPopupOpen:=False;FRefreshAfterClose:=False;FNextQuery:=0;
    Exit;
  end;
  { Changing captions or rebuilding items during native menu tracking can
    reopen the submenu repeatedly. Apply catalog changes after it closes. }
  if FPopupOpen then Exit;
  if not FController.Pending and
    (FRefreshAfterClose or (not FController.HaveCatalog and (NowTick>=FNextQuery))) then begin
    FRefreshAfterClose := False;
    FNextQuery:=NowTick+2000;FController.RequestCatalog(True,NowTick);
  end;
  Modes:=FController.Modes;
  Order:=OrderedDisplayModeIndices(Modes,FController.DefaultMode,
    FController.HaveDefaultMode,DefaultIndex);
  Count:=Length(Order);
  if FController.HaveDefaultMode then Inc(Count,2);
  while FMenu.Count>Count do FMenu.Items[FMenu.Count-1].Free;
  while FMenu.Count<Count do begin Item:=TMenuItem.Create(FMenu);FMenu.Add(Item);end;
  Row:=0;
  if FController.HaveDefaultMode then begin
    { Retain the original default even if temporarily unavailable; do not
      silently replace it with the newly selected mode. }
    SetModeItem(0,DefaultIndex,FController.DefaultMode,True);
    Item:=FMenu.Items[1];Item.Caption:='-';Item.Tag:=-1;Item.Checked:=False;
    Item.RadioItem:=False;Item.OnClick:=nil;Item.Enabled:=False;Row:=2;
  end;
  for I:=0 to High(Order) do
    SetModeItem(Row+I,Order[I],Modes[Order[I]],False);
  FMenu.Enabled:=FController.HaveCatalog and (Length(Modes)>0) and not FController.Pending;
end;
end.
