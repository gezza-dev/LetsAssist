unit WindowsNetworkAvailability;
{$mode objfpc}{$H+}
interface
uses Classes, SyncObjs, LetsAssistLanDiscovery;
type
  TNetworkAvailabilityMonitor = class(TThread)
  private
    FWake: TEvent;
    FAvailable: LongInt;
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    function Available: Boolean;
  end;
function LocalNetworkAvailable: Boolean;
implementation
uses SysUtils, JwaIpHlpApi, JwaIpTypes, JwaIpRtrMib, WinSock2;

function LocalInterfaces: TLanInterfaces;
var Buffer, Routes: TBytes; Size, RouteSize, Code: Cardinal;
  Attempt, I, Count: Integer; Adapter: PIP_ADAPTER_ADDRESSES;
  Address: PIP_ADAPTER_UNICAST_ADDRESS; IP: PByte;
  Table: PMIB_IPADDRTABLE; Row: PMIB_IPADDRROW; Raw: Cardinal;
begin
  Result := nil; Size := 15000;
  for Attempt := 1 to 3 do
  begin
    SetLength(Buffer, Size);
    Code := GetAdaptersAddresses(AF_INET, GAA_FLAG_SKIP_ANYCAST or
      GAA_FLAG_SKIP_MULTICAST or GAA_FLAG_SKIP_DNS_SERVER, nil,
      PIP_ADAPTER_ADDRESSES(@Buffer[0]), @Size);
    if Code <> 111 then Break;
    if Size > 1024 * 1024 then Exit;
  end;
  if Code <> 0 then Exit;
  RouteSize := 16384;
  for Attempt := 1 to 3 do
  begin
    SetLength(Routes, RouteSize);
    Code := GetIpAddrTable(PMIB_IPADDRTABLE(@Routes[0]), RouteSize, False);
    if Code <> 122 then Break;
    if RouteSize > 1024 * 1024 then Exit;
  end;
  if Code <> 0 then Exit;
  Table := PMIB_IPADDRTABLE(@Routes[0]);
  Adapter := PIP_ADAPTER_ADDRESSES(@Buffer[0]);
  while Adapter <> nil do
  begin
    if (Adapter^.OperStatus = IfOperStatusUp) and
      ((Adapter^.IfType = 6) or (Adapter^.IfType = 71)) then
    begin
      Address := Adapter^.FirstUnicastAddress;
      while Address <> nil do
      begin
        if (Address^.Address.lpSockaddr <> nil) and
          (Address^.Address.iSockaddrLength >= SizeOf(sockaddr_in)) and
          (Address^.DadState = IpDadStatePreferred) then
        begin
          IP := @PSockAddrIn(Address^.Address.lpSockaddr)^.sin_addr;
          if (IP[0] <> 0) and (IP[0] <> 127) and
            not ((IP[0] = 169) and (IP[1] = 254)) then
          begin
            Raw := PCardinal(IP)^;
            Row := @Table^.table[0];
            for I := 0 to Integer(Table^.dwNumEntries) - 1 do
            begin
              if (Row^.dwAddr = Raw) and (Row^.dwIndex = Adapter^.Union.IfIndex) and
                (Row^.dwMask <> 0) then
              begin
                Count := Length(Result); SetLength(Result, Count + 1);
                Result[Count].Address := Raw; Result[Count].Mask := Row^.dwMask;
                Break;
              end;
              Inc(Row);
            end;
          end;
        end;
        Address := Address^.Next;
      end;
    end;
    Adapter := Adapter^.Next;
  end;
end;
function LocalNetworkAvailable: Boolean;
begin Result := Length(LocalInterfaces) <> 0; end;
constructor TNetworkAvailabilityMonitor.Create;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FWake := TEvent.Create(nil, True, False, '');
  Start;
end;

destructor TNetworkAvailabilityMonitor.Destroy;
begin
  Terminate;
  FWake.SetEvent;
  WaitFor;
  FWake.Free;
  inherited Destroy;
end;

procedure TNetworkAvailabilityMonitor.Execute;
var S: TSocket; Wsa: TWSAData; BindAddress, Source, Destination: sockaddr_in;
  Nonblocking: u_long; Option: Integer; SourceSize, Received, I, Budget: Integer;
  Packet, Reply: AnsiString; Bytes: array[0..255] of AnsiChar;
  Interfaces: TLanInterfaces; Discovery: TLanDiscovery; NextRound, Now: QWord;
  procedure Send(Address: Cardinal; const Data: AnsiString);
  begin
    if Data = '' then Exit;
    Destination := Default(sockaddr_in); Destination.sin_family := AF_INET;
    Destination.sin_port := htons(LAN_DISCOVERY_PORT);
    Destination.sin_addr.S_addr := Address;
    sendto(S, @Data[1], Length(Data), 0, @Destination, SizeOf(Destination));
  end;
begin
  if WSAStartup($0202, Wsa) <> 0 then Exit;
  Discovery := nil; S := INVALID_SOCKET;
  try
    Discovery := TLanDiscovery.Create;
    while not Terminated do
    begin
      S := socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
      if S <> INVALID_SOCKET then
      begin
        Option := 1;
        setsockopt(S, SOL_SOCKET, SO_BROADCAST, @Option, SizeOf(Option));
        BindAddress := Default(sockaddr_in); BindAddress.sin_family := AF_INET;
        BindAddress.sin_port := htons(LAN_DISCOVERY_PORT);
        Nonblocking := 1;
        if (bind(S, @BindAddress, SizeOf(BindAddress)) = 0) and
          (ioctlsocket(S, FIONBIO, Nonblocking) = 0) then
        begin
          NextRound := 0;
          while not Terminated do
          begin
            Now := GetTickCount64;
            if Now >= NextRound then
            begin
              Interfaces := LocalInterfaces;
              Packet := Discovery.BeginRound(Interfaces);
              for I := 0 to High(Interfaces) do
                Send(Interfaces[I].Address or not Interfaces[I].Mask, Packet);
              NextRound := Now + LAN_DISCOVERY_INTERVAL;
            end;
            for Budget := 1 to 64 do
            begin
              SourceSize := SizeOf(Source);
              Received := recvfrom(S, @Bytes[0], SizeOf(Bytes), 0, @Source, @SourceSize);
              if Received <= 0 then Break;
              if (Source.sin_family <> AF_INET) or
                (ntohs(Source.sin_port) <> LAN_DISCOVERY_PORT) then Continue;
              SetString(Packet, PAnsiChar(@Bytes[0]), Received);
              Reply := Discovery.Receive(Source.sin_addr.S_addr, Packet, Now);
              Send(Source.sin_addr.S_addr, Reply);
            end;
            InterlockedExchange(FAvailable, Ord(Discovery.Available(Now)));
            FWake.WaitFor(100);
          end;
        end;
        closesocket(S); S := INVALID_SOCKET;
      end;
      InterlockedExchange(FAvailable, 0);
      FWake.WaitFor(2000);
    end;
  except
    { Discovery is optional; never terminate the application for its failure. }
    InterlockedExchange(FAvailable, 0);
  end;
  if S <> INVALID_SOCKET then closesocket(S);
  Discovery.Free;
  WSACleanup;
end;
function TNetworkAvailabilityMonitor.Available: Boolean;
begin Result := InterlockedCompareExchange(FAvailable, 0, 0) <> 0; end;
end.