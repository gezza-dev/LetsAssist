unit LetsAssistRendezvousFactory;
{$mode objfpc}{$H+}

interface

uses LetsAssistCrypto, LetsAssistLog, LetsAssistRendezvousClient,
  LetsAssistRendezvousRouter, LetsAssistPublicRendezvous;

{ The public route construction from MainForm.StartRendezvousPresence.
  Only the HTTP/WebSocket transport factories are platform dependent. }
function CreatePublicRendezvous(Crypto: TOpaqueCryptoLibrary;
  Signer: IRendezvousSigner; const Base, ID: string; Role: TRendezvousRole;
  PrimaryFactory, BackupFactory: TPublicTransportFactory;
  const Relays: string; Logger: TFileLogger = nil;
  ProbeTimeout: Cardinal = 8000; DisableNostr: Boolean = False): TRendezvousRouter;

implementation

uses LetsAssistRendezvousIntf;

function CreatePublicRendezvous(Crypto: TOpaqueCryptoLibrary;
  Signer: IRendezvousSigner; const Base, ID: string; Role: TRendezvousRole;
  PrimaryFactory, BackupFactory: TPublicTransportFactory;
  const Relays: string; Logger: TFileLogger;
  ProbeTimeout: Cardinal; DisableNostr: Boolean): TRendezvousRouter;
var Primary, Backup: IRendezvousTransport;
begin
  Primary := TPublicRendezvousTransport.Create(Crypto, Signer, pbNostr,
    Role, ID, PrimaryFactory, Logger, Relays);
  if DisableNostr then Primary := nil;
  Backup := TPublicRendezvousTransport.Create(Crypto, Signer, pbNtfy,
    Role, ID, BackupFactory, Logger);
  Result := TRendezvousRouter.Create(Base, ID, Role, '', Primary, Backup,
    Signer, ProbeTimeout);
end;

end.
