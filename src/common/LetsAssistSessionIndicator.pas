unit LetsAssistSessionIndicator;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface
uses Classes, SysUtils;
const
  SESSION_INDICATOR_TOP_MARGIN = 8;
  SESSION_INDICATOR_PADDING_X = 12;
  SESSION_INDICATOR_PADDING_Y = 5;
  SESSION_INDICATOR_ALPHA = 230;
type
  TLocalBannerGesture = record
    Pressed: Boolean;
    function Filter(Down, Inside, Enabled, Remote: Boolean;
      out Toggle: Boolean): Boolean;
  end;
  { The existing Windows visibility policy; native backends own their windows.
    Callers supply live session state, never a cached GUI state. }
  TSessionIndicator = class
  private
    FOnControlToggleRequested:TNotifyEvent;
    FSuspended:Boolean;
  public
    procedure RequestControlToggle;
    property OnControlToggleRequested:TNotifyEvent read FOnControlToggleRequested write FOnControlToggleRequested;
    procedure Update(Receiver,Ready,ControlActive:Boolean;Suspended:Boolean=False);
    property ControlSuspended:Boolean read FSuspended;
    procedure Show(ControlActive:Boolean);virtual;abstract;
    procedure Hide;virtual;abstract;
  end;
procedure SessionIndicatorPosition(ScreenWidth,IndicatorWidth,TopMargin:Integer;out X,Y:Integer);
implementation
function TLocalBannerGesture.Filter(Down, Inside, Enabled, Remote: Boolean;
  out Toggle: Boolean): Boolean;
begin
  Result:=False;Toggle:=False;
  if Remote then Exit; { Never consume or arm a gesture from remote input. }
  if Down then begin
    Pressed:=Enabled and Inside;Result:=Pressed;
  end else if Pressed then begin
    Pressed:=False;Result:=True;Toggle:=Enabled and Inside;
  end;
end;
procedure TSessionIndicator.RequestControlToggle;
begin if Assigned(FOnControlToggleRequested) then FOnControlToggleRequested(Self);end;
procedure TSessionIndicator.Update(Receiver,Ready,ControlActive:Boolean;Suspended:Boolean);
begin
  FSuspended:=Receiver and Ready and Suspended and not ControlActive;
  if Receiver and Ready then Show(ControlActive) else Hide;
end;
procedure SessionIndicatorPosition(ScreenWidth,IndicatorWidth,TopMargin:Integer;out X,Y:Integer);
begin
  if (ScreenWidth<=0) or (IndicatorWidth<=0) or (IndicatorWidth>ScreenWidth) or (TopMargin<0) then
    raise EArgumentOutOfRangeException.Create('Session indicator dimensions are invalid');
  X:=(ScreenWidth-IndicatorWidth) div 2;Y:=TopMargin;
end;
end.
