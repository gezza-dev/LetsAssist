unit LetsAssistPosixLanDiscovery;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,SyncObjs,LetsAssistPosixNetwork,LetsAssistLanIdentity,
  LetsAssistLanDiscovery,LetsAssistCrypto,LetsAssistRendezvousClient,LetsAssistIdentityDial;
type
  TPosixLanDiscovery=class(TThread, ILanIdentityLookup)
  private
    FNative:TPosixNetworkSupport;
    FIdentity:TLanIdentity;
    FLock:TRTLCriticalSection;
    FWake:TEvent;
    FQuery,FFailure:string;
    FNextQuery:QWord;
    FReady,FAvailable:Boolean;
    procedure Status(Ready:Boolean;const Failure:string);
  protected
    procedure Execute;override;
  public
    constructor Create(Native:TPosixNetworkSupport;Crypto:TOpaqueCryptoLibrary;
      Signer:IRendezvousSigner;const Fingerprint:string);
    destructor Destroy;override;
    procedure BeginLookup(const ID:string);
    procedure CancelLookup;
    procedure SetListeningPort(Port:Word);
    function Lookup(out Host,Fingerprint,Failure:string;out Port:Word):Integer; overload;
    function Lookup(out Host,Fingerprint:string;out Port:Word):Integer; overload;
    function Failure:string;
    function Available:Boolean;
  end;
implementation
uses Sockets;
constructor TPosixLanDiscovery.Create(Native:TPosixNetworkSupport;Crypto:TOpaqueCryptoLibrary;
  Signer:IRendezvousSigner;const Fingerprint:string);
begin
  inherited Create(True); FreeOnTerminate:=False; InitCriticalSection(FLock);
  FNative:=Native; FWake:=TEvent.Create(nil,True,False,'');
  try FIdentity:=TLanIdentity.Create(Crypto,Signer,Fingerprint);
  except Terminate; Start; raise; end;
  Start;
end;
destructor TPosixLanDiscovery.Destroy;
begin
  Terminate; if Assigned(FWake) then FWake.SetEvent; WaitFor;
  FIdentity.Free; FWake.Free; DoneCriticalSection(FLock); inherited Destroy;
end;
procedure TPosixLanDiscovery.Status(Ready:Boolean;const Failure:string);
begin
  EnterCriticalSection(FLock); try FReady:=Ready; FFailure:=Failure;if not Ready then FAvailable:=False;
  finally LeaveCriticalSection(FLock); end;
end;
function TPosixLanDiscovery.Failure:string;
begin EnterCriticalSection(FLock); try Result:=FFailure; finally LeaveCriticalSection(FLock); end; end;
function TPosixLanDiscovery.Available:Boolean;
begin EnterCriticalSection(FLock);try Result:=FAvailable;finally LeaveCriticalSection(FLock);end;end;
procedure TPosixLanDiscovery.Execute;
var Socket,N,I,Budget:Integer; Interfaces:TLanInterfaces; NextRefresh,Now:QWord;
    Address:Cardinal; Port:Word; Buffer:array[0..1023] of Char;
    Packet,Reply:string; Discovery:TLanDiscovery;
  procedure Send(ToAddress:Cardinal;const Data:string);
  begin if Data<>'' then FNative.Send(Socket,ToAddress,LAN_DISCOVERY_PORT,PChar(Data),Length(Data)); end;
begin
  Socket:=-1; Discovery:=TLanDiscovery.Create;
  try
    try
      while not Terminated do begin
        Socket:=FNative.OpenSocket(LAN_DISCOVERY_PORT);
        if Socket<0 then begin
          Status(False,Format('Cannot open LAN discovery UDP port %d (OS error %d).',[LAN_DISCOVERY_PORT,-Socket]));
          FWake.WaitFor(1000); FWake.ResetEvent; Continue;
        end;
        NextRefresh:=0;
        try
          while not Terminated do begin
            Now:=GetTickCount64;
            if Now>=NextRefresh then begin
              Interfaces:=FNative.LocalInterfaces;
              Status(Length(Interfaces)>0,'');
              Packet:=Discovery.BeginRound(Interfaces);
              for I:=0 to High(Interfaces) do Send(Interfaces[I].Address or not Interfaces[I].Mask,Packet);
              NextRefresh:=Now+LAN_DISCOVERY_INTERVAL;
            end;
            EnterCriticalSection(FLock);
            try
              if FIdentity.Pending(Now) and (Now>=FNextQuery) then begin
                for I:=0 to High(Interfaces) do Send(Interfaces[I].Address or not Interfaces[I].Mask,FQuery);
                FNextQuery:=Now+500;
              end;
            finally LeaveCriticalSection(FLock); end;
            for Budget:=1 to 64 do begin
              N:=FNative.Receive(Socket,@Address,@Port,@Buffer[0],SizeOf(Buffer));
              if N=0 then Break;
              if N<0 then raise Exception.CreateFmt('LAN discovery receive error %d',[-N]);
              if (Port<>LAN_DISCOVERY_PORT) or not IsLocalLanPeer(Interfaces,Address) then Continue;
              SetString(Packet,@Buffer[0],N);
              if Copy(Packet,1,7)=LAN_ID_PREFIX then begin
                EnterCriticalSection(FLock);
                try Reply:=FIdentity.Receive(Address,Packet,Now);
                finally LeaveCriticalSection(FLock); end;
              end else Reply:=Discovery.Receive(Address,Packet,Now);
              Send(Address,Reply);
            end;
            EnterCriticalSection(FLock);
            try FAvailable:=Discovery.Available(Now);finally LeaveCriticalSection(FLock);end;
            FWake.WaitFor(50); FWake.ResetEvent;
          end;
        finally FNative.CloseSocket(Socket); Socket:=-1; end;
      end;
    except on E:Exception do Status(False,E.Message); end;
  finally if Socket>=0 then FNative.CloseSocket(Socket); Discovery.Free; end;
end;
procedure TPosixLanDiscovery.BeginLookup(const ID:string);
begin
  EnterCriticalSection(FLock);
  try
    if not FReady then begin
      if FFailure<>'' then raise Exception.Create(FFailure);
      raise Exception.Create('LAN discovery is not ready. Check the network connection.');
    end;
    FQuery:=FIdentity.BeginLookup(ID,GetTickCount64); FNextQuery:=0;
  finally LeaveCriticalSection(FLock); end;
  FWake.SetEvent;
end;
procedure TPosixLanDiscovery.CancelLookup;
begin EnterCriticalSection(FLock); try FIdentity.Cancel; FQuery:=''; finally LeaveCriticalSection(FLock); end; end;
procedure TPosixLanDiscovery.SetListeningPort(Port:Word);
begin EnterCriticalSection(FLock); try FIdentity.Port:=Port; finally LeaveCriticalSection(FLock); end; end;
function TPosixLanDiscovery.Lookup(out Host,Fingerprint:string;out Port:Word):Integer;
var Detail:string;
begin Result:=Lookup(Host,Fingerprint,Detail,Port);end;
function TPosixLanDiscovery.Lookup(out Host,Fingerprint,Failure:string;out Port:Word):Integer;
var A:in_addr;
begin
  Host:=''; Fingerprint:=''; Port:=0; Result:=0;
  EnterCriticalSection(FLock);
  try
    Failure:=FFailure;
    if FIdentity.FoundPort>0 then begin
      A.s_addr:=FIdentity.FoundAddress; Host:=NetAddrToStr(A);
      Port:=FIdentity.FoundPort; Fingerprint:=FIdentity.FoundFingerprint; Exit(1);
    end;
    if FIdentity.Pending(GetTickCount64) then Result:=-1;
  finally LeaveCriticalSection(FLock); end;
end;
end.
