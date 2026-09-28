unit MacClipboard;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses SysUtils,CocoaAll,LetsAssistClipboardIntf;
type
  TMacTextClipboard=class(TInterfacedObject,ITextClipboard)
  private FBoard:NSPasteboard;
  public
    constructor Create(Board:NSPasteboard=nil);
    destructor Destroy;override;
    function Sequence:QWord;
    function ReadText(out Text:UTF8String;out Revision:QWord):Boolean;
    function WriteText(const Text:UTF8String):QWord;
    function ClearIfUnchanged(const Text:UTF8String;Revision:QWord):Boolean;
  end;
implementation
uses LetsAssistProtocol,LetsAssistClipboardSecurity;
constructor TMacTextClipboard.Create(Board:NSPasteboard);
begin
  inherited Create;if Board=nil then Board:=NSPasteboard.generalPasteboard;
  FBoard:=Board;FBoard.retain;
end;
destructor TMacTextClipboard.Destroy;
begin FBoard.release;inherited Destroy;end;
function TMacTextClipboard.Sequence:QWord;
begin Result:=QWord(FBoard.changeCount);end;
function TMacTextClipboard.ReadText(out Text:UTF8String;out Revision:QWord):Boolean;
var Value:NSString;Count:NSUInteger;
begin
  Text:='';Revision:=Sequence;Result:=False;
  Value:=FBoard.stringForType(NSSTR('public.utf8-plain-text'));
  if Value=nil then Exit;
  Count:=Value.lengthOfBytesUsingEncoding(NSUTF8StringEncoding);
  if Count>LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE then Exit;
  SetString(Text,Value.UTF8String,Count);
  Result:=Sequence=Revision;
end;
function TMacTextClipboard.WriteText(const Text:UTF8String):QWord;
var Value:NSString;
begin
  Value:=NSString.alloc.initWithBytes_length_encoding(PChar(Text),Length(Text),NSUTF8StringEncoding);
  if Value=nil then raise Exception.Create('Invalid UTF-8 clipboard text');
  try
    FBoard.clearContents;
    if not FBoard.setString_forType(Value,NSSTR('public.utf8-plain-text')) then
      raise Exception.Create('Cannot write clipboard text');
    Result:=Sequence;
  finally Value.release;end;
end;
function TMacTextClipboard.ClearIfUnchanged(const Text:UTF8String;Revision:QWord):Boolean;
var Current:UTF8String;CurrentRevision:QWord;
begin
  Result:=False;if Sequence<>Revision then Exit;
  try
    if not ReadText(Current,CurrentRevision) then Exit;
    if not SensitiveClipboardContentIsUnchanged(UTF8Decode(Current),UTF8Decode(Text),
      CurrentRevision,Revision) then Exit;
    { NSPasteboard has no Windows-style exclusive lock. Recheck immediately
      before clearing so a newer owner observed here is always preserved. }
    if Sequence<>Revision then Exit;
    FBoard.clearContents;Result:=True;
  finally UniqueString(Current);if Current<>'' then FillChar(Current[1],Length(Current),0);end;
end;
end.
