unit WindowsFontSmoothing;
{$mode objfpc}{$H+}
interface
uses Windows, Classes, SysUtils, LetsAssistCaptureIntf;
const FONT_STANDARD=1; FONT_CLEARTYPE=2;
type
  TFontSmoothingState=record
    Enabled:Boolean;
    Kind:DWORD;
  end;
  IFontSmoothingBackend=interface
    ['{69FD9219-B49A-48EA-9F06-D5300F61F777}']
    function ReadState:TFontSmoothingState;
    procedure SetKind(Kind:DWORD);
    function RequestRedraw:ICaptureStartupGate;
    function LogonScope:string;
  end;
  { UI thread only. Pending recovery is durable before touching the desktop. }
  TFontSmoothingGuard=class
  private
    FBackend:IFontSmoothingBackend;
    FPath,FScope,FOriginalScope:string;
    FOriginal:TFontSmoothingState;
    FPending:Boolean;
    FMutex:THandle;
    FCaptureStartupGate:ICaptureStartupGate;
    procedure Journal(Pending:Boolean);
  public
    constructor Create(const Directory:string; const Backend:IFontSmoothingBackend=nil);
    destructor Destroy;override;
    procedure Apply;
    procedure Restore;
    property Pending:Boolean read FPending;
    property CaptureStartupGate:ICaptureStartupGate read FCaptureStartupGate;
  end;
function CreateSystemFontSmoothingBackend:IFontSmoothingBackend;
implementation
uses LetsAssistSettingsStore, WindowsDesktopRedraw;
const GET_SMOOTHING=$004A;GET_KIND=$200A;SET_KIND=$200B;
{$push}{$packrecords c}
type
  TLogonString=record Len,MaxLen:Word;Buffer:PWideChar;end;
  PLogonData=^TLogonData;
  TLogonData=record
    Size:ULONG;LogonId:LUID;
    UserName,Domain,AuthenticationPackage:TLogonString;
    LogonType,Session:ULONG;Sid:PSID;LogonTime:Int64;
  end;
{$pop}
function GetLogonData(Id:Pointer;out Data:PLogonData):LongInt;stdcall;external 'secur32.dll' name 'LsaGetLogonSessionData';
function FreeLogonData(Data:Pointer):LongInt;stdcall;external 'secur32.dll' name 'LsaFreeReturnBuffer';
type
  TSystemFontSmoothingBackend=class(TInterfacedObject,IFontSmoothingBackend)
    function ReadState:TFontSmoothingState;
    procedure SetKind(Kind:DWORD);
    function RequestRedraw:ICaptureStartupGate;
    function LogonScope:string;
  end;
function CreateSystemFontSmoothingBackend:IFontSmoothingBackend;
begin Result:=TSystemFontSmoothingBackend.Create;end;
function TSystemFontSmoothingBackend.RequestRedraw:ICaptureStartupGate;
begin Result:=RequestWindowsDesktopRedraw;end;
function TSystemFontSmoothingBackend.ReadState:TFontSmoothingState;
var Enabled:BOOL;Kind:DWORD;
begin
  if not SystemParametersInfoW(GET_SMOOTHING,0,@Enabled,0) then RaiseLastOSError;
  if not SystemParametersInfoW(GET_KIND,0,@Kind,0) then RaiseLastOSError;
  Result.Enabled:=Enabled;Result.Kind:=Kind;
end;
procedure TSystemFontSmoothingBackend.SetKind(Kind:DWORD);
var S:TFontSmoothingState;
begin
  { pvParam carries the value, not an address. No SPIF_UPDATEINIFILE: temporary. }
  if not SystemParametersInfoW(SET_KIND,0,Pointer(PtrUInt(Kind)),SPIF_SENDCHANGE) then RaiseLastOSError;
  S:=ReadState;
  if S.Kind<>Kind then raise Exception.Create('Windows did not apply font smoothing type');
end;
function TSystemFontSmoothingBackend.LogonScope:string;
var Token:THandle;Stats:TTokenStatistics;Bytes:DWORD;Data:PLogonData;
begin
  if not OpenProcessToken(GetCurrentProcess,TOKEN_QUERY,Token) then RaiseLastOSError;
  try
    if not GetTokenInformation(Token,TokenStatistics,@Stats,SizeOf(Stats),Bytes) then RaiseLastOSError;
    Data:=nil;
    if GetLogonData(@Stats.AuthenticationId,Data)<>0 then
      raise Exception.Create('Cannot identify the Windows logon session');
    try
      if (Data=nil) or (Data^.Size<SizeOf(TLogonData)) or (Data^.LogonTime=0) then
        raise Exception.Create('Invalid Windows logon session');
      Result:=IntToHex(Stats.AuthenticationId,16)+'-'+IntToHex(Data^.LogonTime,16)+'-'+IntToStr(Data^.Session);
    finally if Data<>nil then FreeLogonData(Data);end;
  finally CloseHandle(Token);end;
end;
procedure TFontSmoothingGuard.Journal(Pending:Boolean);
var L:TStringList;
begin
  L:=TStringList.Create;
  try
    L.Add(BoolToStr(Pending,True));L.Add(BoolToStr(FOriginal.Enabled,True));
    L.Add(IntToStr(FOriginal.Kind));L.Add(FOriginalScope);
    WriteSettings(FPath,L);
  finally L.Free;end;
end;
constructor TFontSmoothingGuard.Create(const Directory:string;const Backend:IFontSmoothingBackend);
var L:TStringList;Kind:Int64;HasPending,Enabled:Boolean;Err:DWORD;
begin
  inherited Create;
  FPath:=IncludeTrailingPathDelimiter(Directory)+'font-smoothing-recovery.txt';
  FBackend:=Backend;if FBackend=nil then FBackend:=CreateSystemFontSmoothingBackend;
  FScope:=FBackend.LogonScope;
  if FScope='' then raise Exception.Create('Missing font smoothing recovery scope');
  FMutex:=CreateMutexW(nil,False,PWideChar(UTF8Decode('Local\LetsAssist.FontSmoothing.'+FScope)));
  Err:=GetLastError;
  if FMutex=0 then RaiseLastOSError;
  if Err=ERROR_ALREADY_EXISTS then begin
    CloseHandle(FMutex);FMutex:=0;
    raise Exception.Create('Font smoothing is already managed by another LetsAssist instance');
  end;
  L:=TStringList.Create;
  try
    if SettingsExist(FPath) then begin
      ReadSettings(FPath,L);
      if (L.Count<>4) or not TryStrToBool(L[0],HasPending) or
        not TryStrToBool(L[1],Enabled) or not TryStrToInt64(L[2],Kind) then
        raise Exception.Create('Invalid font smoothing recovery record');
      if HasPending and (not Enabled or (Kind<>FONT_CLEARTYPE) or (L[3]='')) then
        raise Exception.Create('Unsafe font smoothing recovery record');
      FOriginal.Enabled:=Enabled;FOriginal.Kind:=Kind;FOriginalScope:=L[3];FPending:=HasPending;
    end;
  finally L.Free;end;
end;
procedure TFontSmoothingGuard.Apply;
var S:TFontSmoothingState;
begin
  if FPending then Exit;
  S:=FBackend.ReadState;
  if not S.Enabled or (S.Kind<>FONT_CLEARTYPE) then Exit;
  FOriginal:=S;FOriginalScope:=FScope;
  Journal(True);FPending:=True;
  FBackend.SetKind(FONT_STANDARD);
  FCaptureStartupGate:=FBackend.RequestRedraw;
end;
procedure TFontSmoothingGuard.Restore;
var S:TFontSmoothingState;
begin
  if not FPending then Exit;
  FCaptureStartupGate:=nil;
  if FOriginalScope=FScope then begin
    S:=FBackend.ReadState;
    { Restore only the state we applied. Preserve detectable user changes. }
    if S.Enabled and (S.Kind=FONT_STANDARD) then begin
      FBackend.SetKind(FOriginal.Kind);
      FBackend.RequestRedraw;
    end;
  end;
  Journal(False);FPending:=False;
end;
destructor TFontSmoothingGuard.Destroy;
begin
  try if (FMutex<>0) and Assigned(FBackend) then Restore;except { Durable retry next startup. }end;
  FBackend:=nil;
  if FMutex<>0 then CloseHandle(FMutex);
  inherited Destroy;
end;
end.
