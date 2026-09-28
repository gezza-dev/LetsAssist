unit WindowsClipboardSecurity;

{$mode objfpc}{$H+}

interface
uses SysUtils,LetsAssistClipboardIntf;
type
  TWindowsTextClipboard=class(TInterfacedObject,ITextClipboard)
    function Sequence:QWord;
    function ReadText(out Text:UTF8String;out Revision:QWord):Boolean;
    function WriteText(const Text:UTF8String):QWord;
    function ClearIfUnchanged(const Text:UTF8String;Revision:QWord):Boolean;
  end;

function SetWindowsClipboardText(const AText: UnicodeString): Cardinal;
function ClearWindowsClipboardTextIfUnchanged(const AExpectedText: UnicodeString;
  AExpectedSequence: Cardinal): Boolean;

implementation

uses
  LetsAssistClipboardSecurity,
  LetsAssistProtocol,
  Windows;

function GetClipboardSequenceNumber: DWORD; stdcall; external 'user32.dll'
  name 'GetClipboardSequenceNumber';

procedure RaiseClipboardError(const AOperation: string); forward;

procedure OpenWindowsClipboard;
const
  OPEN_ATTEMPTS = 10;
  OPEN_RETRY_MS = 20;
var
  Attempt: Integer;
begin
  for Attempt := 1 to OPEN_ATTEMPTS do
  begin
    if OpenClipboard(0) then
      Exit;
    if Attempt < OPEN_ATTEMPTS then
      Sleep(OPEN_RETRY_MS);
  end;
  RaiseClipboardError('OpenClipboard');
end;

procedure RaiseClipboardError(const AOperation: string);
var
  ErrorCode: DWORD;
begin
  ErrorCode := GetLastError;
  raise EOSError.CreateFmt('%s failed (Windows error %d)',
    [AOperation, ErrorCode]);
end;

procedure SecureClearUnicodeString(var AValue: UnicodeString);
begin
  if Length(AValue) > 0 then
  begin
    UniqueString(AValue);
    FillChar(AValue[1], Length(AValue) * SizeOf(WideChar), 0);
  end;
  AValue := '';
end;

function SetWindowsClipboardText(const AText: UnicodeString): Cardinal;
var
  ByteCount: SizeUInt;
  ClipboardMemory: HGLOBAL;
  DataPointer: Pointer;
begin
  OpenWindowsClipboard;
  ClipboardMemory := 0;
  try
    if not EmptyClipboard then
      RaiseClipboardError('EmptyClipboard');

    ByteCount := (Length(AText) + 1) * SizeOf(WideChar);
    ClipboardMemory := GlobalAlloc(GMEM_MOVEABLE or GMEM_ZEROINIT,
      ByteCount);
    if ClipboardMemory = 0 then
      RaiseClipboardError('GlobalAlloc');
    DataPointer := GlobalLock(ClipboardMemory);
    if not Assigned(DataPointer) then
      RaiseClipboardError('GlobalLock');
    try
      if Length(AText) > 0 then
        Move(PWideChar(AText)^, DataPointer^,
          Length(AText) * SizeOf(WideChar));
    finally
      GlobalUnlock(ClipboardMemory);
    end;

    if SetClipboardData(CF_UNICODETEXT, ClipboardMemory) = 0 then
      RaiseClipboardError('SetClipboardData');
    ClipboardMemory := 0;
  finally
    if ClipboardMemory <> 0 then
      GlobalFree(ClipboardMemory);
    CloseClipboard;
  end;
  Result := GetClipboardSequenceNumber;
end;

function ClearWindowsClipboardTextIfUnchanged(const AExpectedText: UnicodeString;
  AExpectedSequence: Cardinal): Boolean;
var
  ClipboardMemory: HGLOBAL;
  ClipboardSequence: Cardinal;
  CurrentText: UnicodeString;
  DataPointer: PWideChar;
  MaxChars: SizeUInt;
  TextLength: SizeUInt;
begin
  Result := False;
  CurrentText := '';
  ClipboardSequence := GetClipboardSequenceNumber;
  if ClipboardSequence <> AExpectedSequence then
    Exit;
  OpenWindowsClipboard;
  try
    { Recheck after obtaining ownership to close the race with another writer. }
    ClipboardSequence := GetClipboardSequenceNumber;
    if ClipboardSequence <> AExpectedSequence then
      Exit;
    if not IsClipboardFormatAvailable(CF_UNICODETEXT) then
      Exit;
    ClipboardMemory := GetClipboardData(CF_UNICODETEXT);
    if ClipboardMemory = 0 then
      RaiseClipboardError('GetClipboardData');
    MaxChars := GlobalSize(ClipboardMemory) div SizeOf(WideChar);
    if MaxChars = 0 then
      RaiseClipboardError('GlobalSize');
    DataPointer := GlobalLock(ClipboardMemory);
    if not Assigned(DataPointer) then
      RaiseClipboardError('GlobalLock');
    try
      TextLength := 0;
      while (TextLength < MaxChars) and
        (DataPointer[TextLength] <> WideChar(#0)) do
        Inc(TextLength);
      if TextLength = MaxChars then
        raise EInvalidOp.Create('Clipboard Unicode text is not terminated');
      SetString(CurrentText, DataPointer, TextLength);
    finally
      GlobalUnlock(ClipboardMemory);
    end;

    if not SensitiveClipboardContentIsUnchanged(CurrentText,
      AExpectedText, ClipboardSequence, AExpectedSequence) then
      Exit;
    if not EmptyClipboard then
      RaiseClipboardError('EmptyClipboard');
    Result := True;
  finally
    SecureClearUnicodeString(CurrentText);
    CloseClipboard;
  end;
end;

function TWindowsTextClipboard.Sequence:QWord;
begin Result:=GetClipboardSequenceNumber;end;
function TWindowsTextClipboard.WriteText(const Text:UTF8String):QWord;
begin Result:=SetWindowsClipboardText(UTF8Decode(Text));end;
function TWindowsTextClipboard.ClearIfUnchanged(const Text:UTF8String;Revision:QWord):Boolean;
begin Result:=ClearWindowsClipboardTextIfUnchanged(UTF8Decode(Text),Cardinal(Revision));end;
function TWindowsTextClipboard.ReadText(out Text:UTF8String;out Revision:QWord):Boolean;
var Memory:HGLOBAL;Data:PWideChar;Limit,Count:SizeUInt;Value:UnicodeString;
begin
  Result:=False;Text:='';Revision:=Sequence;Value:='';
  OpenWindowsClipboard;
  try
    Revision:=Sequence;
    if not IsClipboardFormatAvailable(CF_UNICODETEXT) then Exit;
    Memory:=GetClipboardData(CF_UNICODETEXT);
    if Memory=0 then RaiseClipboardError('GetClipboardData');
    Limit:=GlobalSize(Memory) div SizeOf(WideChar);
    if Limit>LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE+1 then Limit:=LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE+1;
    Data:=GlobalLock(Memory);
    if Data=nil then RaiseClipboardError('GlobalLock');
    try
      Count:=0;
      while (Count<Limit) and (Data[Count]<>#0) do Inc(Count);
      if Count=Limit then Exit;
      SetString(Value,Data,Count);Text:=UTF8Encode(Value);
      Result:=Length(Text)<=LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE;
    finally GlobalUnlock(Memory);end;
  finally CloseClipboard;SecureClearUnicodeString(Value);end;
end;

end.
