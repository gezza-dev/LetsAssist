unit LetsAssistPosixPublicReceiver;
{$mode objfpc}{$H+}
interface
uses SysUtils,LetsAssistCrypto,LetsAssistRendezvousClient,
  LetsAssistAuthenticationThrottle,LetsAssistPublicReceiver;
type
  TPosixPublicReceiver=class(TPublicReceiverSession)
  private FDirectory:string;FOwnsDirectory:Boolean;
  protected
    procedure PrepareState;override;
    procedure CleanupState;override;
  public
    constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
      Throttle:TAuthenticationThrottle;const Runtime,ID,LocalAddress,Password,Relays:string;
      ListenPort:Word);
  end;
implementation
uses BaseUnix,LetsAssistNativeRendezvousTransport;
constructor TPosixPublicReceiver.Create(Crypto:TOpaqueCryptoLibrary;
  Signer:IRendezvousSigner;Throttle:TAuthenticationThrottle;
  const Runtime,ID,LocalAddress,Password,Relays:string;ListenPort:Word);
begin
  FDirectory:=IncludeTrailingPathDelimiter(GetTempDir)+'letsassist-receiver-'+
    IntToStr(GetProcessID)+'-'+IntToHex(GetTickCount64,16);
  inherited Create(Crypto,Signer,Throttle,ID,LocalAddress,{$IFDEF LINUX}'LetsAssist Linux'{$ELSE}'LetsAssist Mac'{$ENDIF},Password,Relays,
    Runtime+{$IFDEF LINUX}'libLetsAssistNetBird.so'{$ELSE}'libLetsAssistNetBird.dylib'{$ENDIF},FDirectory+'/state.json',ListenPort,
    @CreateNativeRendezvousTransport,@CreateNativeRendezvousTransport);
end;
procedure TPosixPublicReceiver.PrepareState;
begin
  FOwnsDirectory:=fpMkdir(PChar(FDirectory),&700)=0;
  if not FOwnsDirectory then
    raise Exception.Create('Cannot create private receiver state directory');
end;
procedure TPosixPublicReceiver.CleanupState;
begin
  if FOwnsDirectory then begin DeleteFile(FDirectory+'/state.json');RemoveDir(FDirectory);end;
end;
end.
