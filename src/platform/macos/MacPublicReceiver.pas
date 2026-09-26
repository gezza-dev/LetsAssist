unit MacPublicReceiver;
{$mode objfpc}{$H+}
interface
uses SysUtils,LetsAssistCrypto,LetsAssistRendezvousClient,
  LetsAssistAuthenticationThrottle,LetsAssistPublicReceiver;
type
  TMacPublicReceiver=class(TPublicReceiverSession)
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
uses BaseUnix,MacPublicDial;
constructor TMacPublicReceiver.Create(Crypto:TOpaqueCryptoLibrary;
  Signer:IRendezvousSigner;Throttle:TAuthenticationThrottle;
  const Runtime,ID,LocalAddress,Password,Relays:string;ListenPort:Word);
begin
  FDirectory:=IncludeTrailingPathDelimiter(GetTempDir)+'letsassist-receiver-'+
    IntToStr(GetProcessID)+'-'+IntToHex(GetTickCount64,16);
  inherited Create(Crypto,Signer,Throttle,ID,LocalAddress,'LetsAssist Mac',Password,Relays,
    Runtime+'libLetsAssistNetBird.dylib',FDirectory+'/state.json',ListenPort,
    @CreateMacRendezvousTransport,@CreateMacRendezvousTransport);
end;
procedure TMacPublicReceiver.PrepareState;
begin
  FOwnsDirectory:=fpMkdir(PChar(FDirectory),&700)=0;
  if not FOwnsDirectory then
    raise Exception.Create('Cannot create private receiver state directory');
end;
procedure TMacPublicReceiver.CleanupState;
begin
  if FOwnsDirectory then begin DeleteFile(FDirectory+'/state.json');RemoveDir(FDirectory);end;
end;
end.
