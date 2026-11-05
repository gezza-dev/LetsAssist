unit LetsAssistLclRemoteInput;
{$mode objfpc}{$H+}
interface
uses SysUtils, Types, LetsAssistRemoteInputIntf;
type
  TLclInputEvent = procedure(const Event: TRemoteInputEvent) of object;
  { UI-thread sender only. Permission belongs to the authenticated session. }
  TLclRemoteInput = class
  private
    FPermitted, FCaptured, FAllowText: Boolean;
    FKeys: array[0..255] of Word;
    FButtons: set of TRemotePointerButton;
    FCtrl, FShift, FAlt: Boolean;
    FOnInput: TLclInputEvent;
    procedure Emit(const Event: TRemoteInputEvent);
    procedure KeyEvent(Usage: Word; Pressed: Boolean);
    procedure SyncModifiers(Ctrl, Shift, Alt: Boolean);
  public
    procedure SetPermission(Value: Boolean);
    procedure Capture;
    procedure Release;
    procedure PointerMove(X,Y: Word);
    procedure PointerButton(Button: TRemotePointerButton; Pressed: Boolean;
      Ctrl, Shift, Alt: Boolean);
    procedure Wheel(Delta: Integer);
    function KeyDown(Key: Word; Ctrl, Shift, Alt, Meta: Boolean): Boolean;
    function KeyUp(Key: Word; Ctrl, Shift, Alt: Boolean): Boolean;
    procedure Text(const Value: UTF8String);
    property Captured: Boolean read FCaptured;
    property OnInput: TLclInputEvent read FOnInput write FOnInput;
  end;
function NormalizeLclImagePoint(const Display: TRect; X,Y: Integer;
  out NX, NY: Word): Boolean;
implementation
uses Math, LetsAssistInputProtocol;
function NormalizeLclImagePoint(const Display: TRect; X,Y: Integer;
  out NX,NY: Word): Boolean;
begin
  NX:=0; NY:=0;
  Result:=(Display.Width>1) and (Display.Height>1) and
    (X>=Display.Left) and (X<Display.Right) and (Y>=Display.Top) and (Y<Display.Bottom);
  if Result then begin
    NX:=Word(Int64(X-Display.Left)*65535 div (Display.Width-1));
    NY:=Word(Int64(Y-Display.Top)*65535 div (Display.Height-1));
  end;
end;
{ LCL virtual keys. Text uses the widgetset's composed Unicode; shortcuts
  use USB HID page 7. }
function KeyUsage(Key: Word): Word;
begin
  Result:=0;
  case Key of
    $41..$5A: Result:=4+Key-$41;
    $31..$39: Result:=30+Key-$31;
    $30: Result:=39;
    $08: Result:=42; $09: Result:=43; $0D: Result:=40;
    $1B: Result:=41; $20: Result:=44;
    $21: Result:=75; $22: Result:=78; $23: Result:=77; $24: Result:=74;
    $25: Result:=80; $26: Result:=82; $27: Result:=79; $28: Result:=81;
    $2D: Result:=73; $2E: Result:=76;
    $70..$7B: Result:=58+Key-$70;
  end;
end;
function IsModifier(Key: Word): Boolean;
begin Result:=Key in [$10,$11,$12,$14,$A0..$A5]; end;
function IsTextKey(Key: Word): Boolean;
begin
  Result:=not (IsModifier(Key) or (Key in [$08,$09,$0D,$1B,$21..$28,
    $2C..$2E,$5B..$5D,$70..$87,$90,$91]));
end;
procedure TLclRemoteInput.Emit(const Event: TRemoteInputEvent);
begin
  if FPermitted and FCaptured and Assigned(FOnInput) then FOnInput(Event);
end;
procedure TLclRemoteInput.KeyEvent(Usage: Word; Pressed: Boolean);
var E: TRemoteInputEvent;
begin
  E:=Default(TRemoteInputEvent); E.Kind:=riekKey; E.HidUsagePage:=7; E.HidUsageId:=Usage;
  if Pressed then E.Action:=riaPress else E.Action:=riaRelease;
  Emit(E);
end;
procedure TLclRemoteInput.SyncModifiers(Ctrl, Shift, Alt: Boolean);
begin
  if FCtrl<>Ctrl then begin KeyEvent(224,Ctrl); FCtrl:=Ctrl; end;
  if FShift<>Shift then begin KeyEvent(225,Shift); FShift:=Shift; end;
  if FAlt<>Alt then begin KeyEvent(226,Alt); FAlt:=Alt; end;
end;
procedure TLclRemoteInput.SetPermission(Value: Boolean);
begin
  if Value=FPermitted then Exit;
  { On revocation the peer already releases its injected state; do not send
    releases after permission was withdrawn. }
  FPermitted:=Value; FCaptured:=False; FAllowText:=False;
  FillChar(FKeys,SizeOf(FKeys),0); FButtons:=[];
  FCtrl:=False; FShift:=False; FAlt:=False;
end;
procedure TLclRemoteInput.Capture;
begin if FPermitted then FCaptured:=True; end;
procedure TLclRemoteInput.Release;
var I: Integer; B: TRemotePointerButton;
begin
  try
    for I:=0 to High(FKeys) do if FKeys[I]<>0 then KeyEvent(FKeys[I],False);
    for B:=rpbLeft to rpbForward do if B in FButtons then PointerButton(B,False,False,False,False);
    SyncModifiers(False,False,False);
  finally
    FillChar(FKeys,SizeOf(FKeys),0); FButtons:=[];
    FCtrl:=False; FShift:=False; FAlt:=False;
    FCaptured:=False; FAllowText:=False;
  end;
end;
procedure TLclRemoteInput.PointerMove(X,Y: Word);
var E: TRemoteInputEvent;
begin
  E:=Default(TRemoteInputEvent); E.Kind:=riekPointerMove; E.NormalizedX:=X; E.NormalizedY:=Y; Emit(E);
end;
procedure TLclRemoteInput.PointerButton(Button: TRemotePointerButton; Pressed: Boolean;
  Ctrl, Shift, Alt: Boolean);
var E: TRemoteInputEvent;
begin
  if not FCaptured or not FPermitted or (Button=rpbNone) then Exit;
  if Pressed=(Button in FButtons) then Exit;
  if Pressed then SyncModifiers(Ctrl,Shift,Alt);
  E:=Default(TRemoteInputEvent); E.Kind:=riekPointerButton; E.Button:=Button;
  if Pressed then E.Action:=riaPress else E.Action:=riaRelease;
  Emit(E);
  if Pressed then Include(FButtons,Button) else Exclude(FButtons,Button);
end;
procedure TLclRemoteInput.Wheel(Delta: Integer);
var E: TRemoteInputEvent;
begin
  if Delta=0 then Exit;
  E:=Default(TRemoteInputEvent); E.Kind:=riekPointerWheel;
  E.WheelDelta:=EnsureRange(Delta,-INPUT_WHEEL_DELTA_LIMIT,INPUT_WHEEL_DELTA_LIMIT); Emit(E);
end;
function TLclRemoteInput.KeyDown(Key: Word; Ctrl, Shift, Alt, Meta: Boolean): Boolean;
var Usage: Word;
begin
  Result:=False;
  if not FCaptured or not FPermitted then Exit;
  { The platform Meta key remains local. Control+Shift+Escape releases capture locally. }
  if Meta or (Key in [$5B,$5C]) then begin Release; Exit; end;
  if (Key=$1B) and Ctrl and Shift then begin Release; Exit(True); end;
  if IsModifier(Key) then Exit(True);
  {$IFDEF LINUX}
  { Qt/Wayland's GroupSwitch (AltGr) is composed by the widgetset and does
    not appear as LCL Ctrl/Alt flags. Ordinary Alt remains a shortcut. }
  FAllowText:=IsTextKey(Key) and not Ctrl and not Alt;
  {$ELSE}
  FAllowText:=IsTextKey(Key) and not Ctrl;
  {$ENDIF}
  if FAllowText then begin SyncModifiers(False,False,False); Exit; end;
  Usage:=KeyUsage(Key);
  if Usage=0 then begin FAllowText:=False; Exit(True); end;
  SyncModifiers(Ctrl,Shift,Alt);
  KeyEvent(Usage,True); FKeys[Key]:=Usage; Result:=True;
end;
function TLclRemoteInput.KeyUp(Key: Word; Ctrl, Shift, Alt: Boolean): Boolean;
begin
  Result:=False;
  if not FCaptured or not FPermitted then Exit;
  if (Key<=High(FKeys)) and (FKeys[Key]<>0) then begin
    KeyEvent(FKeys[Key],False); FKeys[Key]:=0; Result:=True;
  end;
  { Release modifiers promptly even if their up event changes classification. }
  SyncModifiers(FCtrl and Ctrl,FShift and Shift,FAlt and Alt);
  if IsModifier(Key) then Result:=True;
end;
procedure TLclRemoteInput.Text(const Value: UTF8String);
var S: UnicodeString; I: Integer; C: Cardinal; E: TRemoteInputEvent;
begin
  if not FPermitted or not FCaptured or not FAllowText then Exit;
  S:=UTF8Decode(Value); I:=1;
  while I<=Length(S) do begin
    C:=Ord(S[I]); Inc(I);
    if (C>=$D800) and (C<=$DBFF) then begin
      if (I>Length(S)) or (Ord(S[I])<$DC00) or (Ord(S[I])>$DFFF) then Continue;
      C:=$10000+((C-$D800) shl 10)+(Ord(S[I])-$DC00); Inc(I);
    end;
    if (C<$20) or (C=$7F) or ((C>=$D800) and (C<=$DFFF)) then Continue;
    E:=Default(TRemoteInputEvent); E.Kind:=riekText; E.CodePoint:=C; Emit(E);
  end;
end;
end.
