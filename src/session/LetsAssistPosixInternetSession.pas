unit LetsAssistPosixInternetSession;
{$mode objfpc}{$H+}
interface
uses SysUtils,LetsAssistCrypto,LetsAssistRendezvousClient,LetsAssistRendezvousIntf,
  LetsAssistInternetSession;
type
  TPosixInternetState=TInternetState;
  TPosixInternetSession=class(TInternetSession)
  private FRuntime,FDirectory:string;FOwnsDirectory:Boolean;
  protected
    procedure LoadConfiguration(out Config:TInternetConfig);override;
    function CreateHTTP(Cleanup:Boolean):IRendezvousTransport;override;
    function PrepareState(Persistent:Boolean;out ConfigPath:string):string;override;
    procedure CleanupState;override;
  public
    constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
      const Runtime,ID,LocalID:string;const Relays:string='');
  end;
const
  misLookingUp=LetsAssistInternetSession.misLookingUp;
  misPassword=LetsAssistInternetSession.misPassword;
  misAuthenticating=LetsAssistInternetSession.misAuthenticating;
  misPreparing=LetsAssistInternetSession.misPreparing;
  misPreparingProxy=LetsAssistInternetSession.misPreparingProxy;
  misReady=LetsAssistInternetSession.misReady;
  misStopping=LetsAssistInternetSession.misStopping;
  misStopped=LetsAssistInternetSession.misStopped;
  misFailed=LetsAssistInternetSession.misFailed;
function ParsePosixOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
implementation
uses BaseUnix,LetsAssistNativeNetBirdSettings,LetsAssistNativeRendezvousTransport,LetsAssistNativeHttpTransport,LetsAssistOverlayEndpoint,
  LetsAssistInternetBootstrap,LetsAssistLogPaths;
function ParsePosixOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
begin Result:=ParseOverlayEndpoint(Payload,Host,Port);end;
constructor TPosixInternetSession.Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
  const Runtime,ID,LocalID:string;const Relays:string);
begin
  FRuntime:=Runtime;
  inherited Create(Crypto,Signer,Runtime+{$IFDEF LINUX}'libLetsAssistNetBird.so'{$ELSE}'libLetsAssistNetBird.dylib'{$ENDIF},ID,LocalID,{$IFDEF LINUX}'LetsAssist Linux'{$ELSE}'LetsAssist Mac'{$ENDIF},Relays,
    @CreateNativeInteractiveRendezvousTransport,@CreateNativeInteractiveRendezvousTransport);
end;
procedure TPosixInternetSession.LoadConfiguration(out Config:TInternetConfig);
var Store:TNativeNetBirdSettings;Saved:TNativeNetBirdConfig;
begin
  Config:=Default(TInternetConfig);Saved:=Default(TNativeNetBirdConfig);
  Store:=TNativeNetBirdSettings.Create(FRuntime+{$IFDEF LINUX}'libletsassist_settings.so'{$ELSE}'libletsassist_settings.dylib'{$ENDIF});
  try
    if not Store.Load(Saved) then Exit;
    if Saved.Kind=nckToken then
      Config:=SelectInternetCredential(True,True,Saved.ManagementURL,Saved.Secret,Saved.OtherSecret)
    else Config:=SelectInternetCredential(True,False,Saved.ManagementURL,Saved.OtherSecret,Saved.Secret);
  finally Store.Free;ClearNativeSecret(Saved.Secret);ClearNativeSecret(Saved.OtherSecret);end;
end;
function TPosixInternetSession.CreateHTTP(Cleanup:Boolean):IRendezvousTransport;
var Timeout:Cardinal;
begin
  if Cleanup then Timeout:=5000 else Timeout:=10000;
  Result:=TNativeHttpTransport.Create(FRuntime+{$IFDEF LINUX}'libLetsAssistNetBird.so'{$ELSE}'libletsassist_http.dylib'{$ENDIF},False,1048576,Timeout,not Cleanup);
end;
function TPosixInternetSession.PrepareState(Persistent:Boolean;out ConfigPath:string):string;
var Directory,FileName:string;Info:Stat;I:Integer;
begin
  ConfigPath:='';
  if Persistent then begin
    Directory:=LetsAssistDataDirectory+'netbird';
    if (fpMkdir(PChar(Directory),&700)<>0) and (fpGetErrNo<>ESysEEXIST) then RaiseLastOSError;
    if (fpLStat(PChar(Directory),Info)<>0) or not FPS_ISDIR(Info.st_mode) or
      (Info.st_uid<>fpGetEUid) or ((Info.st_mode and &77)<>0) then
      raise Exception.Create('The private network state could not be stored');
    ConfigPath:=Directory+'/netbird-config.json';Result:=Directory+'/netbird-state.json';
    for I:=0 to 1 do begin
      if I=0 then FileName:=ConfigPath else FileName:=Result;
      if fpLStat(PChar(FileName),Info)=0 then begin
        if not FPS_ISREG(Info.st_mode) or (Info.st_uid<>fpGetEUid) or
          (Info.st_nlink<>1) or ((Info.st_mode and &77)<>0) then
          raise Exception.Create('The private network state could not be stored');
      end else if fpGetErrNo<>ESysENOENT then RaiseLastOSError;
    end;
    Exit;
  end;
  FDirectory:=IncludeTrailingPathDelimiter(GetTempDir)+'letsassist-overlay-'+IntToStr(GetProcessID)+'-'+IntToHex(GetTickCount64,16);
  FOwnsDirectory:=fpMkdir(PChar(FDirectory),&700)=0;
  if not FOwnsDirectory then raise Exception.Create('NetBird could not start the private network.');
  Result:=FDirectory+'/state.json';
end;
procedure TPosixInternetSession.CleanupState;
begin
  if FOwnsDirectory then begin DeleteFile(FDirectory+'/state.json');RemoveDir(FDirectory);FOwnsDirectory:=False;end;
end;
end.
