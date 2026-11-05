unit LinuxClipboard;
{$mode objfpc}{$H+}
interface
uses SysUtils,qt5,LetsAssistClipboardIntf,LinuxScreenCapture;
type
  { Use a portal instance for authenticated session synchronization, and a
    separate local Qt instance for user-initiated connection-detail copies.
    An unavailable portal never falls back to the unfocused Qt clipboard. }
  TLinuxTextClipboard=class(TInterfacedObject,ITextClipboard)
  private
    FAccess:TLinuxDesktopAccess;
    FHook:QClipboard_hookH;
    FRevision:QWord;
    procedure Changed;cdecl;
  public
    constructor Create(Access:TLinuxDesktopAccess=nil);
    destructor Destroy;override;
    function Sequence:QWord;
    function ReadText(out Text:UTF8String;out Revision:QWord):Boolean;
    function WriteText(const Text:UTF8String):QWord;
    function ClearIfUnchanged(const Text:UTF8String;Revision:QWord):Boolean;
  end;
implementation
uses Clipbrd,LetsAssistProtocol,LetsAssistClipboardSecurity;
constructor TLinuxTextClipboard.Create(Access:TLinuxDesktopAccess);
begin
  inherited Create;FAccess:=Access;FRevision:=1;
  if Access=nil then begin
    FHook:=QClipboard_hook_Create(QGuiApplication_clipboard());
    QClipboard_hook_hook_dataChanged(FHook,@Changed);
  end;
end;
destructor TLinuxTextClipboard.Destroy;
begin if FHook<>nil then QClipboard_hook_Destroy(FHook);inherited Destroy;end;
procedure TLinuxTextClipboard.Changed;cdecl;
begin Inc(FRevision);end;
function TLinuxTextClipboard.Sequence:QWord;
begin if FAccess<>nil then Result:=FAccess.ClipboardSequence else Result:=FRevision;end;
function TLinuxTextClipboard.ReadText(out Text:UTF8String;out Revision:QWord):Boolean;
begin
  if FAccess<>nil then Exit(FAccess.ReadClipboard(Text,Revision));
  Text:='';Revision:=Sequence;Result:=False;
  if not Clipboard.HasFormat(CF_TEXT) then Exit;
  Text:=UTF8String(Clipboard.AsText);
  Result:=(Length(Text)<=LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE) and (Sequence=Revision);
  if not Result then begin UniqueString(Text);if Text<>'' then FillChar(Text[1],Length(Text),0);Text:='';end;
end;
function TLinuxTextClipboard.WriteText(const Text:UTF8String):QWord;
var Encoded:TBytes;
begin
  Encoded:=EncodeClipboardText(Text);
  try
    if FAccess<>nil then Result:=FAccess.WriteClipboard(Text)
    else begin Clipboard.AsText:=string(Text);Result:=Sequence;end;
  finally if Length(Encoded)>0 then FillChar(Encoded[0],Length(Encoded),0);end;
end;
function TLinuxTextClipboard.ClearIfUnchanged(const Text:UTF8String;Revision:QWord):Boolean;
var Current:UTF8String;CurrentRevision:QWord;
begin
  Result:=False;if Sequence<>Revision then Exit;
  try
    if not ReadText(Current,CurrentRevision) then Exit;
    if not SensitiveClipboardContentIsUnchanged(UTF8Decode(Current),UTF8Decode(Text),CurrentRevision,Revision) then Exit;
    if Sequence<>Revision then Exit;
    WriteText('');Result:=True;
  finally UniqueString(Current);if Current<>'' then FillChar(Current[1],Length(Current),0);end;
end;
end.
