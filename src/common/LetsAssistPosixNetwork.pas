unit LetsAssistPosixNetwork;
{$mode objfpc}{$H+}
interface
uses SysUtils, Dynlibs, LetsAssistCrypto, LetsAssistLanDiscovery,
  LetsAssistDeviceSigner, LetsAssistRendezvousClient;
type
  TPosixNativeInterface=packed record Address,Mask: Cardinal; end;
  TPosixNativeInterfaces=array[0..63] of TPosixNativeInterface;
  TPosixNetworkSupport=class
  private
    FLibrary:TLibHandle;
    FSeed:function(Candidate,Seed:PByte;Error:PChar;Capacity:SizeUInt):LongInt;cdecl;
    FFileSeed:function(Directory:PChar;Candidate,Seed:PByte;Error:PChar;Capacity:SizeUInt):LongInt;cdecl;
    FInterfaces:function(Data:Pointer;Capacity:LongInt):LongInt;cdecl;
    function Symbol(const Name:string):Pointer;
  public
    OpenSocket:function(Port:Word):LongInt;cdecl;
    CloseSocket:procedure(Socket:LongInt);cdecl;
    Send:function(Socket:LongInt;Address:Cardinal;Port:Word;Data:PChar;Bytes:LongInt):LongInt;cdecl;
    Receive:function(Socket:LongInt;Address:PCardinal;Port:PWord;Data:PChar;Capacity:LongInt):LongInt;cdecl;
    constructor Create(const Path:string);
    destructor Destroy;override;
    function LocalInterfaces:TLanInterfaces;
    function LocalIPv4Address:string;
    function DeviceSigner(Crypto:TOpaqueCryptoLibrary;const PrivateDirectory:string=''):IRendezvousSigner;
  end;
implementation
uses Sockets;
function TPosixNetworkSupport.Symbol(const Name:string):Pointer;
begin Result:=GetProcedureAddress(FLibrary,Name); if Result=nil then raise Exception.Create('Missing network ABI symbol: '+Name); end;
constructor TPosixNetworkSupport.Create(const Path:string);
var ABI:function:LongInt;cdecl;
begin
  inherited Create;
  FLibrary:=LoadLibrary(Path);
  if FLibrary=NilHandle then raise Exception.Create('Cannot load POSIX network runtime');
  Pointer(ABI):=Symbol('la_network_abi');
  if ABI()<>1 then raise Exception.Create('Unsupported macOS network ABI');
  Pointer(FFileSeed):=Symbol('la_signing_seed_vault');
  Pointer(FSeed):=GetProcedureAddress(FLibrary,'la_signing_seed'); Pointer(FInterfaces):=Symbol('la_lan_interfaces');
  Pointer(OpenSocket):=Symbol('la_lan_open'); Pointer(CloseSocket):=Symbol('la_lan_close');
  Pointer(Send):=Symbol('la_lan_send'); Pointer(Receive):=Symbol('la_lan_receive');
end;
destructor TPosixNetworkSupport.Destroy;
begin if FLibrary<>NilHandle then UnloadLibrary(FLibrary); inherited Destroy; end;
function TPosixNetworkSupport.LocalInterfaces:TLanInterfaces;
var Data:TPosixNativeInterfaces; N,I:Integer;
begin
  Result:=nil; N:=FInterfaces(@Data[0],Length(Data));
  if (N<0) or (N>Length(Data)) then raise Exception.Create('Cannot enumerate LAN interfaces');
  SetLength(Result,N);
  for I:=0 to N-1 do begin Result[I].Address:=Data[I].Address; Result[I].Mask:=Data[I].Mask; end;
end;
function TPosixNetworkSupport.LocalIPv4Address:string;
var Interfaces:TLanInterfaces;A:in_addr;
begin
  Result:='';Interfaces:=LocalInterfaces;
  if Length(Interfaces)=0 then Exit;
  A.s_addr:=Interfaces[0].Address;Result:=NetAddrToStr(A);
end;
function TPosixNetworkSupport.DeviceSigner(Crypto:TOpaqueCryptoLibrary;const PrivateDirectory:string):IRendezvousSigner;
var Candidate,Seed:TBytes; Error:array[0..511] of Char; Status:LongInt;
begin
  Candidate:=Crypto.RandomBytes(32); SetLength(Seed,32); FillChar(Error,SizeOf(Error),0);
  try
    if (PrivateDirectory='') and not Assigned(FSeed) then
      raise Exception.Create('A private device identity directory is required');
    if PrivateDirectory='' then Status:=FSeed(@Candidate[0],@Seed[0],@Error[0],SizeOf(Error))
    else Status:=FFileSeed(PChar(PrivateDirectory),@Candidate[0],@Seed[0],@Error[0],SizeOf(Error));
    if Status<>0 then raise Exception.Create('Device identity unavailable: '+StrPas(@Error[0]));
    Result:=TLetsAssistDeviceSigner.Create(Crypto,Seed);
  finally SecureClearBytes(Candidate); SecureClearBytes(Seed); end;
end;
end.
