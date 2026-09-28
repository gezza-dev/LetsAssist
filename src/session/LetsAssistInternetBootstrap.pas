unit LetsAssistInternetBootstrap;
{$mode objfpc}{$H+}
interface
uses SysUtils,LetsAssistOverlaySession,LetsAssistNetBirdTasks,LetsAssistHttpIntf,
  LetsAssistNetworkCredential;
type
  TInternetCredentialKind=(icNone,icToken,icSetupKey);
  TInternetConfig=record
    ManagementURL,Secret:string;
    Kind:TInternetCredentialKind;
  end;
  TInternetPreparation=(ipLocal,ipMinting,ipJoining,ipFailed);
  TSendSessionCredential=function(const Credential:TNetworkCredential):Boolean of object;
  TJoinSessionNetwork=function(const Key,Management:string;Persistent:Boolean):Boolean of object;
  { One provisioning sequence for both GUI-driven Windows and worker-driven Mac.
    The overlay owner retains partial key IDs on failure for Stop/withdrawal. }
  TInternetBootstrap=class
  private
    FOverlay:TOverlaySession;
    FSend:TSendSessionCredential;
    FJoin:TJoinSessionNetwork;
    FManagement:string;
  public
    constructor Create(Overlay:TOverlaySession;Send:TSendSessionCredential;
      Join:TJoinSessionNetwork);
    function BeginMint(HTTP:IHttpClient;const Management,Token,Name:string):Boolean;
    function BeginSelected(HTTP:IHttpClient;const Config:TInternetConfig;
      const Name:string;out Failure:string):TInternetPreparation;
    function Collect(out Failure,Notice:string):TNetBirdTaskState;
    function UseMintedKeys(const Management:string;out Failure:string):Boolean;
  end;
function SelectInternetCredential(Loaded,UseToken:Boolean;
  const Management,Token,SetupKey:string):TInternetConfig;
implementation
uses LetsAssistCrypto;
function SelectInternetCredential(Loaded,UseToken:Boolean;
  const Management,Token,SetupKey:string):TInternetConfig;
begin
  Result:=Default(TInternetConfig);Result.ManagementURL:=Management;
  if not Loaded then Exit;
  if UseToken then begin Result.Secret:=Token;Result.Kind:=icToken;end
  else begin Result.Secret:=SetupKey;Result.Kind:=icSetupKey;end;
  { The explicit selection wins even when the other credential is present. }
  if Trim(Result.Secret)='' then begin SecureClearString(Result.Secret);Result.Kind:=icNone;end;
end;
constructor TInternetBootstrap.Create(Overlay:TOverlaySession;Send:TSendSessionCredential;Join:TJoinSessionNetwork);
begin
  inherited Create;FOverlay:=Overlay;FSend:=Send;FJoin:=Join;
  if not Assigned(Overlay) or not Assigned(Send) or not Assigned(Join) then
    raise Exception.Create('Invalid Internet provisioning callbacks');
end;
function TInternetBootstrap.BeginMint(HTTP:IHttpClient;const Management,Token,Name:string):Boolean;
begin
  Result:=False;
  if Assigned(FOverlay.Mint) or (Token='') then Exit;
  FManagement:=Management;
  FOverlay.Mint:=TNetBirdMintTask.Create(HTTP,Management,Token,Name);
  FOverlay.Expected:=True;Result:=True;
end;
function TInternetBootstrap.BeginSelected(HTTP:IHttpClient;const Config:TInternetConfig;
  const Name:string;out Failure:string):TInternetPreparation;
var Credential:TNetworkCredential;
begin
  Failure:='';Result:=ipLocal;Credential:=Default(TNetworkCredential);
  if (Config.Kind=icNone) or (Trim(Config.Secret)='') then Exit;
  try
    try
      if Config.Kind=icToken then begin
        if not BeginMint(HTTP,Config.ManagementURL,Config.Secret,Name) then
          raise Exception.Create('The session keys could not be asked for');
        Exit(ipMinting);
      end;
      Credential.SetupKey:=Config.Secret;Credential.ManagementUrl:=Config.ManagementURL;
      if not FSend(Credential) then raise Exception.Create('The network credential could not be sent');
      SecureClearString(Credential.SetupKey);
      if not FJoin(Config.Secret,Config.ManagementURL,True) then
        raise Exception.Create('NetBird could not start the private network.');
      FOverlay.Expected:=True;Result:=ipJoining;
    except on E:Exception do begin
      Failure:=E.Message;FOverlay.Expected:=False;Result:=ipFailed;
    end;end;
  finally SecureClearString(Credential.SetupKey);end;
end;
function TInternetBootstrap.Collect(out Failure,Notice:string):TNetBirdTaskState;
begin
  Failure:='';Notice:='';Result:=ntPending;
  if not Assigned(FOverlay.Mint) then Exit;
  Result:=FOverlay.Mint.Outcome(FOverlay.Keys,Failure,Notice);
  if Result=ntPending then Exit;
  FOverlay.Mint.WaitFor;FreeAndNil(FOverlay.Mint);
  if Result=ntDone then begin
    if not UseMintedKeys(FManagement,Failure) then Result:=ntFailed;
  end else FOverlay.Expected:=False;
end;
function TInternetBootstrap.UseMintedKeys(const Management:string;out Failure:string):Boolean;
var Credential:TNetworkCredential;
begin
  Result:=False;Failure:='';Credential:=Default(TNetworkCredential);
  try
    try
      if FOverlay.HasDialed then
        raise Exception.Create('The session credential could not be sent');
      if (FOverlay.Keys.AssistedKey='') or (FOverlay.Keys.TechnicianKey='') then
        raise Exception.Create('The session keys are incomplete');
      Credential.SetupKey:=FOverlay.Keys.AssistedKey;Credential.ManagementUrl:=Management;
      if not FSend(Credential) then raise Exception.Create('The session credential could not be sent');
      SecureClearString(Credential.SetupKey);SecureClearString(FOverlay.Keys.AssistedKey);
      if not FJoin(FOverlay.Keys.TechnicianKey,Management,False) then
        raise Exception.Create('NetBird could not start the private network.');
      Result:=True;
    except on E:Exception do Failure:=E.Message;end;
  finally
    SecureClearString(Credential.SetupKey);
    SecureClearString(FOverlay.Keys.AssistedKey);SecureClearString(FOverlay.Keys.TechnicianKey);
    if not Result then FOverlay.Expected:=False;
  end;
end;
end.
