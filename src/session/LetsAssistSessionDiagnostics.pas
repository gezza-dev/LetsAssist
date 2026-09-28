unit LetsAssistSessionDiagnostics;
{$mode objfpc}{$H+}
{$interfaces corba}
interface
uses Classes, SysUtils, LetsAssistLog, LetsAssistLogArchive, LetsAssistSession;
type
  TDiagnosticStopDesktop = procedure of object;
  TDiagnosticLogEvent = procedure(Level:TLogLevel;const Message:string) of object;
  { Windows' archive lifecycle shared by both GUIs. Tick/Start/BeginClose and
    Finalize run on the owner thread; Receive may run on a transport worker. }
  TSessionDiagnostics = class
  private
    FArchive:TLogArchive;
    FSession:TSessionController;
    FLogger:TFileLogger;
    FStopDesktop:TDiagnosticStopDesktop;
    FLog:TDiagnosticLogEvent;
    FRoot,FDirectory:string;
    FInbox:TStringList;
    FLock:TRTLCriticalSection;
    FDeadline,FStarted,FLastProgress,FNextPacket:QWord;
    FDelivered:Int64;
    function GetActive:Boolean;
    function GetClosing:Boolean;
  public
    constructor Create(Session:TSessionController;Logger:TFileLogger;
      const Root,Directory:string;StopDesktop:TDiagnosticStopDesktop;LogEvent:TDiagnosticLogEvent=nil);
    destructor Destroy;override;
    procedure SweepOldLogs(const DataRoot:string);
    procedure Start(Sender:Boolean);
    procedure Receive(const Packet:UTF8String);
    function BeginClose:Boolean;
    procedure Tick;
    procedure Finalize;
    property Active:Boolean read GetActive;
    property Closing:Boolean read GetClosing;
  end;
implementation
uses LetsAssistProtocol, LetsAssistLogPaths;
constructor TSessionDiagnostics.Create(Session:TSessionController;Logger:TFileLogger;
 const Root,Directory:string;StopDesktop:TDiagnosticStopDesktop;LogEvent:TDiagnosticLogEvent);
begin
 inherited Create;FSession:=Session;FLogger:=Logger;FRoot:=Root;
 FDirectory:=Directory;FStopDesktop:=StopDesktop;
 FLog:=LogEvent;if not Assigned(FLog) then FLog:=@Logger.Log;
 InitCriticalSection(FLock);FInbox:=TStringList.Create;
end;
destructor TSessionDiagnostics.Destroy;
begin Finalize;FArchive.Free;FInbox.Free;DoneCriticalSection(FLock);inherited Destroy;end;
function TSessionDiagnostics.GetActive:Boolean;
begin Result:=Assigned(FArchive) and FArchive.Active;end;
function TSessionDiagnostics.GetClosing:Boolean;
begin Result:=FDeadline<>0;end;
procedure TSessionDiagnostics.SweepOldLogs(const DataRoot:string);
var Removed:Integer;
begin
 try
  Removed:=PruneDiagnosticLogs(DataRoot,FLogger.FileName,FLogger.ApplicationFileName,Now);
  if Removed>0 then FLog(llInfo,Format('Removed %d diagnostic files older than 30 days',[Removed]));
 except on E:Exception do FLog(llWarning,'Log retention deferred: '+E.Message);end;
end;
procedure TSessionDiagnostics.Start(Sender:Boolean);
begin
 if not FSession.DiagnosticLogsNegotiated or not FLogger.SessionActive or Active then Exit;
 try
  if not Assigned(FArchive) then FArchive:=TLogArchive.Create(FRoot,FLogger.FileName);
  EnterCriticalSection(FLock);
  try FInbox.Clear;finally LeaveCriticalSection(FLock);end;
  FArchive.SelectSessionSource(FLogger.FileName);
  FArchive.Start(Sender,LOG_ARCHIVE_WINDOW,
    (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_LOG_COMPRESSION)<>0);
  FDeadline:=0;FNextPacket:=0;
  FLog(llInfo,'Diagnostic transfer started: '+FArchive.TransferStatistics);
 except on E:Exception do begin
  if Assigned(FArchive) then FArchive.Stop;
  FLog(llWarning,'Diagnostic archive unavailable: '+E.Message);
 end;end;
end;
procedure TSessionDiagnostics.Receive(const Packet:UTF8String);
begin
 if not FSession.DiagnosticLogsNegotiated or not IsArchivePacket(Packet) then Exit;
 EnterCriticalSection(FLock);
 try
  if (Length(Packet)<=1900) and (FInbox.Count<32) then FInbox.Add(string(Packet));
 finally LeaveCriticalSection(FLock);end;
end;
procedure TSessionDiagnostics.Finalize;
var Path:string;
begin
 if Active then begin
  try
   if not FArchive.Sender then begin
    Path:=FArchive.SaveReceivedLog(FDirectory);
    if Path<>'' then FLog(llInfo,'Assisted session log saved: '+ExtractFileName(Path));
   end;
  except on E:Exception do FLog(llWarning,
   'Diagnostic export incomplete; received data retained: '+E.Message);end;
  FArchive.Stop;
 end;
 FDeadline:=0;
 EnterCriticalSection(FLock);
 try FInbox.Clear;finally LeaveCriticalSection(FLock);end;
end;
function TSessionDiagnostics.BeginClose:Boolean;
begin
 Result:=Active and (FSession.State=ssReady);
 if not Result or Closing then Exit;
 FStarted:=GetTickCount64;FLastProgress:=FStarted;FDeadline:=FStarted+5000;
 FDelivered:=FArchive.DeliveredBytes;
 if Assigned(FStopDesktop) then FStopDesktop;
 FLog(llInfo,'Remote desktop stopped; final diagnostic snapshot follows');
 FArchive.BeginClose(FLogger.SnapshotSize);
end;
procedure TSessionDiagnostics.Tick;
var Batch:TStringList;I:Integer;Packet:UTF8String;NowTick:QWord;WasClosing:Boolean;
begin
 if not Active or (FSession.State<>ssReady) then Exit;
 Batch:=TStringList.Create;
 try
  EnterCriticalSection(FLock);
  try Batch.Assign(FInbox);FInbox.Clear;finally LeaveCriticalSection(FLock);end;
  try
   for I:=0 to Batch.Count-1 do FArchive.Receive(UTF8String(Batch[I]));
   if FArchive.RemoteClosing then BeginClose;
   NowTick:=GetTickCount64;
   if Closing then begin
    if FArchive.DeliveredBytes>FDelivered then begin
     FDelivered:=FArchive.DeliveredBytes;FLastProgress:=NowTick;
    end;
    FDeadline:=ArchiveDrainDeadline(NowTick,FStarted,FLastProgress);
   end;
   if (NowTick>=FNextPacket) and FSession.CanSendLogLines then begin
    FNextPacket:=NowTick+50;Packet:=FArchive.NextPacket(NowTick);
    if (Packet<>'') and not FSession.SendLogLines(Packet) then FArchive.RetryPacket(Packet);
   end;
   if (FSession.State=ssReady) and Closing and
     (FArchive.CloseReady or (NowTick>=FDeadline)) then begin
    FDeadline:=0;
    if FArchive.CloseReady then begin
     FLog(llInfo,'Diagnostic drain completed: '+FArchive.TransferStatistics);
     FSession.Disconnect('Remote desktop stopped; diagnostic drain completed');
    end else begin
     FLog(llWarning,'Diagnostic drain deadline reached; original logs retained: '+FArchive.TransferStatistics);
     FSession.Disconnect('Remote desktop stopped; diagnostic drain deadline reached');
    end;
   end;
  except on E:Exception do begin
   FLog(llWarning,'Durable log transfer paused; originals retained: '+E.Message);
   WasClosing:=Closing or FArchive.RemoteClosing;
   Finalize;
   if WasClosing then FSession.Disconnect('Diagnostic transfer unavailable');
  end;end;
 finally Batch.Free;end;
end;
end.
