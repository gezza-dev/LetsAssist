program SessionClipboardTests;
{$mode objfpc}{$H+}{$codepage utf8}
{$ifdef darwin}{$modeswitch objectivec1}{$endif}
uses
  {$ifdef linux}cthreads, cwstring,{$endif}
  {$ifdef darwin}cthreads, Interfaces, CocoaAll, MacClipboard,{$endif}
  SysUtils, LetsAssistClipboardIntf, LetsAssistSessionClipboard,
  LetsAssistProtocol, LetsAssistLog;
type
  TFakeClipboard = class(TInterfacedObject, ITextClipboard)
    Text: UTF8String;
    Revision: QWord;
    HasText, FailClear: Boolean;
    Reads, Clears: Integer;
    function Sequence: QWord;
    function ReadText(out Value: UTF8String; out Seq: QWord): Boolean;
    function WriteText(const Value: UTF8String): QWord;
    function ClearIfUnchanged(const Value: UTF8String; Seq: QWord): Boolean;
  end;
  TRecorder = class(TObject, ILogger)
    Sent: Integer;
    LastText: UTF8String;
    Logs: string;
    procedure Send(const Text: UTF8String);
    procedure Log(Level: TLogLevel; const Text: string);
  end;
procedure Check(Value: Boolean; const MessageText: string);
begin if not Value then raise Exception.Create(MessageText); end;
function TFakeClipboard.Sequence: QWord;
begin Result := Revision; end;
function TFakeClipboard.ReadText(out Value: UTF8String; out Seq: QWord): Boolean;
begin Inc(Reads); Value := Text; Seq := Revision; Result := HasText; end;
function TFakeClipboard.WriteText(const Value: UTF8String): QWord;
begin Inc(Revision); Text := Value; HasText := True; Result := Revision; end;
function TFakeClipboard.ClearIfUnchanged(const Value: UTF8String; Seq: QWord): Boolean;
begin
  Inc(Clears);
  if FailClear then raise Exception.Create('Clipboard busy');
  Result := HasText and (Value = Text) and (Seq = Revision);
  if Result then begin WriteText(''); HasText := False; end;
end;
procedure TRecorder.Send(const Text: UTF8String);
begin Inc(Sent); LastText := Text; end;
procedure TRecorder.Log(Level: TLogLevel; const Text: string);
begin Logs := Logs + Text + LineEnding; end;
procedure TestSharedPolicy;
var Native: TFakeClipboard; Board: ITextClipboard; Policy: TSessionClipboard;
  Events: TRecorder; Before: Integer; Secret: UTF8String;
begin
  Native := TFakeClipboard.Create; Board := Native;
  Native.Revision := QWord(High(Cardinal)) + 10;
  Events := TRecorder.Create;
  Policy := TSessionClipboard.Create(Board, @Events.Send, Events);
  try
    Native.WriteText('pre-session private text');
    Policy.Poll(False, 0);
    Policy.ApplyRemote(False, 'unauthenticated text');
    Check((Native.Reads = 0) and (Native.Text = 'pre-session private text'), 'Inactive access');
    Policy.Poll(True, 1000);
    Check(Events.Sent = 0, 'Exported pre-session clipboard');
    Native.WriteText('àèìòù Ελληνικά 日本語 😀' + #10 + 'second line');
    Policy.Poll(True, 1200);
    Check((Events.Sent = 1) and (Events.LastText = Native.Text), 'Unicode outgoing');
    Policy.ApplyRemote(True, 'remote Unicode è 😀');
    Check(Native.Text = 'remote Unicode è 😀', 'Incoming text');
    Policy.Poll(True, 1400);
    Check(Events.Sent = 1, 'Echoed remote clipboard');
    Native.WriteText('new local copy'); Policy.Poll(True, 1600);
    Check(Events.Sent = 2, 'Suppressed subsequent local copy');
    Native.WriteText(''); Policy.Poll(True, 1800);
    Check((Events.Sent = 3) and (Events.LastText = ''), 'Empty text');
    Native.WriteText(StringOfChar('x', LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE));
    Policy.Poll(True, 2000);
    Check(Events.Sent = 4, 'Wire limit boundary');
    Native.WriteText(StringOfChar('x', LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE + 1));
    Policy.Poll(True, 2200);
    Check(Events.Sent = 4, 'Oversize sent');
    Native.WriteText(UTF8String(#$ff)); Policy.Poll(True, 2400);
    Check(Events.Sent = 4, 'Invalid UTF-8 sent');
    Native.WriteText('binary placeholder'); Native.HasText := False;
    Policy.Poll(True, 2600); Check(Events.Sent = 4, 'Non-text sent');
    Policy.SetActive(False); Native.WriteText('between sessions');
    Policy.Poll(True, 2800); Check(Events.Sent = 4, 'Reconnect exported old clipboard');

    Policy.CopyConnectionDetails('049 443 012 253', 'test-secret-ONLY', 3000);
    Secret := 'ID: 049 443 012 253' + LineEnding + 'One-time password: test-secret-ONLY';
    Check(Native.Text = Secret, 'Windows connection-details format');
    Native.WriteText(Secret); Policy.Poll(True, 3200);
    Check(Events.Sent = 4, 'Automatically exported copied password');
    Policy.Poll(False, 63000);
    Check(Native.Text = Secret, 'Cleared newer copy with identical content');
    Policy.CopyConnectionDetails('test-id', 'test-secret-ONLY', 64000);
    Policy.Poll(False, 123999); Check(Native.HasText, 'Cleared before 60 seconds');
    Policy.Poll(False, 124000); Check(not Native.HasText, 'Did not expire password');
    Policy.CopyConnectionDetails('test-id', 'test-secret-ONLY', 125000);
    Native.WriteText('user replacement'); Policy.ClearCopiedPassword(False, 125001);
    Check(Native.Text = 'user replacement', 'Cleared user replacement');
    Policy.CopyConnectionDetails('test-id', 'test-secret-ONLY', 130000);
    Native.FailClear := True; Policy.Poll(False, 190000); Before := Native.Clears;
    Native.FailClear := False; Policy.Poll(False, 194999);
    Check(Native.Clears = Before, 'Retried before 5 seconds');
    Policy.Poll(False, 195000); Check(not Native.HasText, 'Failed retry');
    Policy.CopyConnectionDetails('test-id', 'test-secret-ONLY', 200000);
    FreeAndNil(Policy); Check(not Native.HasText, 'Shutdown left copied password');
    Check((Pos('test-secret-ONLY', Events.Logs) = 0) and
      (Pos('new local copy', Events.Logs) = 0), 'Clipboard content leaked to logs');
    WriteLn('Shared clipboard policy: PASS');
  finally Policy.Free; Events.Free; Board := nil; end;
end;
{$ifdef darwin}
procedure TestMacClipboard;
var Pool: NSAutoreleasePool; Board: NSPasteboard; Native: ITextClipboard;
  Text, Sample: UTF8String; Seq, ReadSeq: QWord;
begin
  Pool := NSAutoreleasePool.alloc.init;
  Board := NSPasteboard.pasteboardWithUniqueName;
  Native := TMacTextClipboard.Create(Board);
  try
    Sample := 'àèìòù Ελληνικά 日本語 😀' + #10 + 'second line';
    Seq := Native.WriteText(Sample);
    Check(Native.ReadText(Text, ReadSeq) and (Text = Sample) and (Seq = ReadSeq), 'NSPasteboard Unicode');
    Check(Native.ClearIfUnchanged(Sample, Seq), 'NSPasteboard conditional clear');
    Check(not Native.ReadText(Text, ReadSeq), 'NSPasteboard should have no text');
    Seq := Native.WriteText(Sample); Native.WriteText(Sample);
    Check(not Native.ClearIfUnchanged(Sample, Seq), 'NSPasteboard newer identical text');
    Seq := Native.WriteText(Sample); Native.WriteText('replacement');
    Check(not Native.ClearIfUnchanged(Sample, Seq), 'NSPasteboard replacement');
    Native.WriteText(''); Check(Native.ReadText(Text, ReadSeq) and (Text = ''), 'NSPasteboard empty text');
    Native.WriteText(StringOfChar('x', LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE));
    Check(Native.ReadText(Text, ReadSeq), 'NSPasteboard limit');
    Native.WriteText(StringOfChar('x', LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE + 1));
    Check(not Native.ReadText(Text, ReadSeq), 'NSPasteboard oversize');
    WriteLn('Native macOS private pasteboard: PASS');
  finally Native := nil; Board.releaseGlobally; Pool.release; end;
end;
{$endif}
begin
  try
    TestSharedPolicy;
    {$ifdef darwin}TestMacClipboard;{$endif}
  except on E: Exception do begin WriteLn(StdErr, E.Message); Halt(1); end; end;
end.
