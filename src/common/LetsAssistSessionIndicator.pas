unit LetsAssistSessionIndicator;
{$mode objfpc}{$H+}
interface
uses SysUtils;
const
  SESSION_INDICATOR_TOP_MARGIN = 8;
  SESSION_INDICATOR_PADDING_X = 12;
  SESSION_INDICATOR_PADDING_Y = 5;
  SESSION_INDICATOR_ALPHA = 230;
type
  { The existing Windows visibility policy; native backends own their windows.
    Callers supply live session state, never a cached GUI state. }
  TSessionIndicator = class
  public
    procedure Update(Receiver,Ready,ControlActive:Boolean);
    procedure Show(ControlActive:Boolean);virtual;abstract;
    procedure Hide;virtual;abstract;
  end;
procedure SessionIndicatorPosition(ScreenWidth,IndicatorWidth,TopMargin:Integer;out X,Y:Integer);
implementation
procedure TSessionIndicator.Update(Receiver,Ready,ControlActive:Boolean);
begin if Receiver and Ready then Show(ControlActive) else Hide;end;
procedure SessionIndicatorPosition(ScreenWidth,IndicatorWidth,TopMargin:Integer;out X,Y:Integer);
begin
  if (ScreenWidth<=0) or (IndicatorWidth<=0) or (IndicatorWidth>ScreenWidth) or (TopMargin<0) then
    raise EArgumentOutOfRangeException.Create('Session indicator dimensions are invalid');
  X:=(ScreenWidth-IndicatorWidth) div 2;Y:=TopMargin;
end;
end.
