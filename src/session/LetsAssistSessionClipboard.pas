unit LetsAssistSessionClipboard;
{$mode objfpc}{$H+}
interface
uses SysUtils,LetsAssistClipboardIntf,LetsAssistLog;
const
  PASSWORD_CLIPBOARD_LIFETIME_MS=60000;
  PASSWORD_CLIPBOARD_RETRY_MS=5000;
type
  TClipboardSend=procedure(const Text:UTF8String) of object;
  { Shared GUI-thread policy. A new session starts from the current revision:
    it never exports clipboard contents left there before authentication. }
  TSessionClipboard=class
  private
    FNative:ITextClipboard;
    FSend:TClipboardSend;
    FLogger:ILogger;
    FActive:Boolean;
    FSeen,FNextPoll,FSecretRevision,FSecretDeadline:QWord;
    FSecret:UTF8String;
    procedure Log(Level:TLogLevel;const Text:string);
    procedure ForgetSecret;
  public
    constructor Create(const Native:ITextClipboard;Send:TClipboardSend;Logger:ILogger);
    destructor Destroy;override;
    procedure SetActive(Value:Boolean);
    procedure Poll(Ready:Boolean;NowTick:QWord);
    procedure ApplyRemote(Ready:Boolean;const Text:UTF8String);
    procedure CopyConnectionDetails(const ID,Password:string;NowTick:QWord);
    procedure ClearCopiedPassword(OnlyIfExpired:Boolean;NowTick:QWord);
  end;
implementation
uses LetsAssistProtocol,LetsAssistClipboardSecurity;
procedure ClearText(var Text:UTF8String);
begin UniqueString(Text);if Text<>'' then FillChar(Text[1],Length(Text),0);Text:='';end;
constructor TSessionClipboard.Create(const Native:ITextClipboard;Send:TClipboardSend;Logger:ILogger);
begin inherited Create;FNative:=Native;FSend:=Send;FLogger:=Logger;end;
destructor TSessionClipboard.Destroy;
begin ClearCopiedPassword(False,GetTickCount64);ForgetSecret;inherited Destroy;end;
procedure TSessionClipboard.Log(Level:TLogLevel;const Text:string);
begin if Assigned(FLogger) then FLogger.Log(Level,Text);end;
procedure TSessionClipboard.ForgetSecret;
begin ClearText(FSecret);FSecretDeadline:=0;FSecretRevision:=0;end;
procedure TSessionClipboard.SetActive(Value:Boolean);
begin
  if Value=FActive then Exit;
  FActive:=False;FNextPoll:=0;
  if Value then begin FSeen:=FNative.Sequence;FActive:=True;end;
end;
procedure TSessionClipboard.ClearCopiedPassword(OnlyIfExpired:Boolean;NowTick:QWord);
begin
  if FSecretDeadline=0 then Exit;
  if OnlyIfExpired and not SensitiveClipboardLeaseExpired(FSecretDeadline,NowTick) then Exit;
  try
    if FNative.ClearIfUnchanged(FSecret,FSecretRevision) then begin
      FSeen:=FNative.Sequence;
      Log(llInfo,'Copied temporary password cleared from the clipboard');
    end;
    ForgetSecret;
  except on E:Exception do begin
    FSecretDeadline:=NowTick+PASSWORD_CLIPBOARD_RETRY_MS;
    Log(llWarning,'Copied temporary password could not be cleared: '+E.Message);
  end;end;
end;
procedure TSessionClipboard.CopyConnectionDetails(const ID,Password:string;NowTick:QWord);
var Text:UTF8String;
begin
  if (ID='') or (Password='') then Exit;
  Text:=UTF8String('ID: '+ID+LineEnding+'One-time password: '+Password);
  try
    FSecretRevision:=FNative.WriteText(Text);FSeen:=FSecretRevision;
    ClearText(FSecret);FSecret:=Text;FSecretDeadline:=NowTick+PASSWORD_CLIPBOARD_LIFETIME_MS;
    Log(llInfo,'ID and one-time password copied; clipboard clears in 60 seconds if unchanged');
  finally ClearText(Text);end;
end;
procedure TSessionClipboard.Poll(Ready:Boolean;NowTick:QWord);
var Text:UTF8String;Revision:QWord;Encoded:TBytes;
begin
  ClearCopiedPassword(True,NowTick);
  try
    SetActive(Ready);
    if not FActive or (NowTick<FNextPoll) then Exit;
    FNextPoll:=NowTick+200;
    Revision:=FNative.Sequence;
    if Revision=FSeen then Exit;
    try
      if not FNative.ReadText(Text,Revision) then begin FSeen:=Revision;Exit;end;
      FSeen:=Revision;
      if (FSecretDeadline<>0) and (Text=FSecret) then Exit;
      { Enforce the exact shared wire limit and UTF-8 validation before send. }
      Encoded:=EncodeClipboardText(Text);
      if Assigned(FSend) then FSend(Text);
    finally
      if Length(Encoded)>0 then FillChar(Encoded[0],Length(Encoded),0);
      ClearText(Text);
    end;
  except on E:Exception do Log(llWarning,'Local clipboard text could not be sent: '+E.Message);end;
end;
procedure TSessionClipboard.ApplyRemote(Ready:Boolean;const Text:UTF8String);
var Encoded:TBytes;
begin
  if not Ready then Exit;
  try
    SetActive(True);
    Encoded:=EncodeClipboardText(Text);
    FSeen:=FNative.WriteText(Text); // never echo an incoming write back to its sender
    Log(llInfo,Format('Remote clipboard text applied (%d UTF-8 bytes)',[Length(Text)]));
  except on E:Exception do Log(llError,'Remote clipboard text could not be applied: '+E.Message);end;
  if Length(Encoded)>0 then FillChar(Encoded[0],Length(Encoded),0);
end;
end.
