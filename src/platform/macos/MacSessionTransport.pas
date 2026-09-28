unit MacSessionTransport;
{$mode objfpc}{$H+}
{$interfaces corba}
interface
uses SysUtils, Classes, LetsAssistTransportIntf, LetsAssistLog,
  MsQuicTransport, MsQuicCredentialIntf;
type
  TQueuedTransportEvent = record
    IsData, IsFile: Boolean;
    Generation: QWord;
    FilePacket: UTF8String;
    State: TTransportState;
    Detail: string;
    Data: TBytes;
  end;
  TQueuedTransportEvents = array of TQueuedTransportEvent;
  { All controller calls and Pump belong to one owner thread. MsQuic workers
    only append events; they never call the session controller or LCL. }
  TMacSessionTransport = class(TObject, ILetsAssistTransport, ILetsAssistTransportObserver,
    ILetsAssistVideoTransport, ILetsAssistFileTransport, ILetsAssistDiagnosticTransport)
  private
    FTransport: TMsQuicTransport;
    FObserver: ILetsAssistTransportObserver;
    FLock: TRTLCriticalSection;
    FEvents: TQueuedTransportEvents;
    FBytes: SizeInt;
    FOverflow: Boolean;
    FFileHandler: TFilePacketHandler;
    FFileBytes, FFileCount: SizeInt;
    FGeneration: QWord;
    procedure FilePacketReceived(const Packet: UTF8String);
    procedure Enqueue(const Event: TQueuedTransportEvent);
    procedure ClearQueue;
  public
    constructor Create(Logger: ILogger; const LibraryPath: string;
      Credential: IMsQuicCredentialSource; LoopbackOnly: Boolean = False);
    destructor Destroy; override;
    { Video callbacks feed the existing parser/async decoder directly. The
      observer owns no GUI; SetVideoObserver(nil) joins outstanding callbacks. }
    procedure SetVideoObserver(Observer: ILetsAssistVideoTransportObserver);
    procedure OpenVideoSend;
    procedure SendVideo(const Data: TBytes);
    procedure FinishVideoSend;
    procedure ResetVideo;
    function VideoSendClosed: Boolean;
    function PendingVideoBytes: QWord;
    function VideoSendStatistics: TVideoTransportSendStatistics;
    function ControlSendStatistics:TControlTransportStatistics;
    function CanSendDiagnostic:Boolean;
    function TrySendDiagnostic(const Data:TBytes):Boolean;
    function TrySendFile(const Data: TBytes): Boolean;
    procedure SetFileHandler(Handler: TFilePacketHandler);
    procedure SetFileForeground(Foreground: Boolean);
    procedure Pump;
    procedure SetObserver(Observer: ILetsAssistTransportObserver);
    procedure StartListener(Port: Word);
    procedure Connect(const Host: string; Port: Word);
    procedure Send(const Data: TBytes);
    procedure SendFinal(const Data: TBytes);
    procedure Disconnect;
    procedure Stop;
    function State: TTransportState;
    function AuthenticationChannelBinding: TBytes;
    procedure TransportStateChanged(AState: TTransportState; const Detail: string);
    procedure TransportDataReceived(const Data: TBytes);
  end;
implementation
function TMacSessionTransport.ControlSendStatistics:TControlTransportStatistics;
begin Result:=FTransport.ControlSendStatistics;end;
function TMacSessionTransport.CanSendDiagnostic:Boolean;
begin Result:=FTransport.CanSendDiagnostic;end;
function TMacSessionTransport.TrySendDiagnostic(const Data:TBytes):Boolean;
begin Result:=FTransport.TrySendDiagnostic(Data);end;
function TMacSessionTransport.TrySendFile(const Data: TBytes): Boolean;
begin Result := FTransport.TrySendFile(Data); end;
procedure TMacSessionTransport.SetFileHandler(Handler: TFilePacketHandler);
begin FFileHandler := Handler; end;
procedure TMacSessionTransport.SetFileForeground(Foreground: Boolean);
begin FTransport.SetFileForeground(Foreground); end;
procedure TMacSessionTransport.FilePacketReceived(const Packet: UTF8String);
var Event: TQueuedTransportEvent;
begin
  Event := Default(TQueuedTransportEvent);
  Event.IsFile := True; Event.FilePacket := Packet; Enqueue(Event);
end;
procedure TMacSessionTransport.SetVideoObserver(Observer: ILetsAssistVideoTransportObserver);
begin FTransport.SetVideoObserver(Observer); end;
procedure TMacSessionTransport.OpenVideoSend;
begin FTransport.OpenVideoSend; end;
procedure TMacSessionTransport.SendVideo(const Data: TBytes);
begin FTransport.SendVideo(Data); end;
procedure TMacSessionTransport.FinishVideoSend;
begin FTransport.FinishVideoSend; end;
procedure TMacSessionTransport.ResetVideo;
begin FTransport.ResetVideo; end;
function TMacSessionTransport.VideoSendClosed: Boolean;
begin Result := FTransport.VideoSendClosed; end;
function TMacSessionTransport.PendingVideoBytes: QWord;
begin Result := FTransport.PendingVideoBytes; end;
function TMacSessionTransport.VideoSendStatistics: TVideoTransportSendStatistics;
begin Result := FTransport.VideoSendStatistics; end;
constructor TMacSessionTransport.Create(Logger: ILogger; const LibraryPath: string;
  Credential: IMsQuicCredentialSource; LoopbackOnly: Boolean);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FTransport := TMsQuicTransport.Create(Logger, LibraryPath, Credential, LoopbackOnly);
  FTransport.SetObserver(Self);
  FTransport.SetFileHandler(@FilePacketReceived);
end;
destructor TMacSessionTransport.Destroy;
begin
  FObserver := nil;
  { Stop/close joins native callbacks before the queue and lock are destroyed. }
  FTransport.Free;
  ClearQueue;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;
procedure TMacSessionTransport.ClearQueue;
begin
  EnterCriticalSection(FLock);
  try
    Inc(FGeneration); FEvents := nil; FBytes := 0; FFileBytes := 0;
    FFileCount := 0; FOverflow := False;
  finally LeaveCriticalSection(FLock); end;
end;
procedure TMacSessionTransport.Enqueue(const Event: TQueuedTransportEvent);
var N: SizeInt;
begin
  EnterCriticalSection(FLock);
  try
    if FOverflow then Exit;
    N := Length(FEvents);
    { Separate bounded file backlog: one 8 MiB flow-control window expands
      to about 11 MiB in the existing base64 protocol. Never drop a chunk. }
    if (N >= 4096) or (FBytes + Length(Event.Data) > 4 * 1024 * 1024) or
      (Event.IsFile and ((Length(Event.FilePacket)>60000) or
       (FFileCount>=512) or (FFileBytes+Length(Event.FilePacket)>32*1024*1024))) then
    begin FOverflow := True; Exit; end;
    SetLength(FEvents, N + 1);
    FEvents[N] := Event; FEvents[N].Generation := FGeneration;
    if Event.IsFile then begin Inc(FFileCount); Inc(FFileBytes, Length(Event.FilePacket)); end;
    Inc(FBytes, Length(Event.Data));
  finally LeaveCriticalSection(FLock); end;
end;
procedure TMacSessionTransport.Pump;
var Events: TQueuedTransportEvents; Event: TQueuedTransportEvent; Overflow: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Events := FEvents; FEvents := nil; FBytes := 0; FFileCount := 0; FFileBytes := 0;
    Overflow := FOverflow; FOverflow := False;
  finally LeaveCriticalSection(FLock); end;
  if Overflow then
  begin
    FTransport.Stop;
    ClearQueue;
    if Assigned(FObserver) then
      FObserver.TransportStateChanged(tsFailed, 'Session event queue limit exceeded');
    Exit;
  end;
  for Event in Events do
    if Event.Generation = FGeneration then
      if Event.IsFile then begin
        if Assigned(FFileHandler) then FFileHandler(Event.FilePacket);
      end else if Assigned(FObserver) then
      if Event.IsData then FObserver.TransportDataReceived(Event.Data)
      else FObserver.TransportStateChanged(Event.State, Event.Detail);
end;
procedure TMacSessionTransport.SetObserver(Observer: ILetsAssistTransportObserver);
begin FObserver := Observer; end;
procedure TMacSessionTransport.StartListener(Port: Word);
begin FTransport.Stop; ClearQueue; FTransport.StartListener(Port); end;
procedure TMacSessionTransport.Connect(const Host: string; Port: Word);
begin FTransport.Stop; ClearQueue; FTransport.Connect(Host, Port); end;
procedure TMacSessionTransport.Send(const Data: TBytes);
begin FTransport.Send(Data); end;
procedure TMacSessionTransport.SendFinal(const Data: TBytes);
begin FTransport.SendFinal(Data); end;
procedure TMacSessionTransport.Disconnect;
begin FTransport.Disconnect; end;
procedure TMacSessionTransport.Stop;
begin
  FTransport.Stop;
  ClearQueue;
  { Explicit cancellation discards events from the terminated connection. }
  TransportStateChanged(tsIdle, 'Transport stopped');
end;
function TMacSessionTransport.State: TTransportState;
begin Result := FTransport.State; end;
function TMacSessionTransport.AuthenticationChannelBinding: TBytes;
begin Result := FTransport.AuthenticationChannelBinding; end;
procedure TMacSessionTransport.TransportStateChanged(AState: TTransportState; const Detail: string);
var Event: TQueuedTransportEvent;
begin
  Event := Default(TQueuedTransportEvent); Event.State := AState; Event.Detail := Detail;
  Enqueue(Event);
end;
procedure TMacSessionTransport.TransportDataReceived(const Data: TBytes);
var Event: TQueuedTransportEvent;
begin
  Event := Default(TQueuedTransportEvent); Event.IsData := True; Event.Data := Copy(Data);
  Enqueue(Event);
end;
end.
