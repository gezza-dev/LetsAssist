unit LetsAssistSessionCodecSelection;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistProtocol, LetsAssistLog;
type
  TSendCodecCommand = function(const Message: UTF8String): Boolean of object;
  TApplyCodecSelection = procedure(Profile: TVideoCodecProfile; Revision: Cardinal) of object;
  TQueryCodecSelection = function(out Revision: Cardinal; out ErrorText: string): Boolean of object;
  TCodecSelectionChanged = procedure(Profile: TVideoCodecProfile) of object;
  TCodecSelectionLog = procedure(Level: TLogLevel; const Text: string) of object;
  { Shared GUI-thread controller. Native construction/application is injected;
    acknowledgements commit only after the first new key frame reached the wire. }
  TSessionCodecSelection = class
  private
    FSend: TSendCodecCommand;
    FApply: TApplyCodecSelection;
    FQuery: TQueryCodecSelection;
    FChanged: TCodecSelectionChanged;
    FLog: TCodecSelectionLog;
    FAvailable: TVideoCodecProfiles;
    FSelected, FRequested, FBackend, FReportedBackend: TVideoCodecProfile;
    FBackendRevision,FPeerBackendRevision:Cardinal;
    FInitialized, FReceiver, FPending, FWarned: Boolean;
    FRevision, FNextRevision: Cardinal;
    FRequestedAt: QWord;
    procedure Commit(Profile: TVideoCodecProfile);
  public
    constructor Create(Send: TSendCodecCommand; Apply: TApplyCodecSelection;
      Query: TQueryCodecSelection; Changed: TCodecSelectionChanged; Log: TCodecSelectionLog);
    procedure Synchronize(Ready, Receiver: Boolean; const Available: TVideoCodecProfiles;
      Initial: TVideoCodecProfile);
    function Request(Profile: TVideoCodecProfile; NowTick: QWord): Boolean;
    procedure Receive(const Message: UTF8String; NowTick: QWord);
    procedure Poll(NowTick: QWord);
    procedure ReportBackend(Profile:TVideoCodecProfile);
    function BackendProfile:TVideoCodecProfile;
    property Available: TVideoCodecProfiles read FAvailable;
    property Selected: TVideoCodecProfile read FSelected;
    property Pending: Boolean read FPending;
  end;
{ Windows 11 still reports kernel major version 10. Build 22000 is its
  first release. This policy does not change the supported Windows baseline. }
function PreferH264OnWindows(AMajorVersion, ABuildNumber: Cardinal): Boolean;

implementation
function PreferH264OnWindows(AMajorVersion, ABuildNumber: Cardinal): Boolean;
begin
  Result := (AMajorVersion < 10) or
    ((AMajorVersion = 10) and (ABuildNumber < 22000));
end;

constructor TSessionCodecSelection.Create(Send: TSendCodecCommand; Apply: TApplyCodecSelection;
 Query: TQueryCodecSelection; Changed: TCodecSelectionChanged; Log: TCodecSelectionLog);
begin inherited Create;FSend:=Send;FApply:=Apply;FQuery:=Query;FChanged:=Changed;FLog:=Log;end;
procedure TSessionCodecSelection.Synchronize(Ready, Receiver: Boolean;
 const Available: TVideoCodecProfiles; Initial: TVideoCodecProfile);
begin
 if not Ready then begin
   FInitialized:=False;FPending:=False;FAvailable:=[];FSelected:=vcpNone;FBackend:=vcpNone;FReportedBackend:=vcpNone;
   FPeerBackendRevision:=0;Exit;
 end;
 if FInitialized then Exit;
 FReceiver:=Receiver;FAvailable:=Available-[vcpNone];FSelected:=Initial;
 FPending:=False;FWarned:=False;FInitialized:=True;
end;
procedure TSessionCodecSelection.Commit(Profile: TVideoCodecProfile);
begin
 FSelected:=Profile;FBackend:=vcpNone;FReportedBackend:=vcpNone;FPending:=False;
 if Assigned(FChanged) then FChanged(Profile);
 if Assigned(FLog) then FLog(llInfo,'Session codec selected: '+CodecProfileName(Profile));
end;
function TSessionCodecSelection.Request(Profile: TVideoCodecProfile; NowTick: QWord): Boolean;
begin
 Result:=False;
 if not FInitialized or FReceiver or FPending or not (Profile in FAvailable) or
   (Profile=BackendProfile) or (FNextRevision=High(Cardinal)) then Exit;
 Inc(FNextRevision);FRevision:=FNextRevision;
 if not Assigned(FSend) or not FSend(EncodeCodecCommand(ccRequest,FRevision,Profile)) then Exit;
 FRequested:=Profile;FRequestedAt:=NowTick;FPending:=True;FWarned:=False;Result:=True;
end;
procedure TSessionCodecSelection.Receive(const Message: UTF8String; NowTick: QWord);
var Command:TCodecCommand;Revision:Cardinal;Profile:TVideoCodecProfile;
begin
 if not FInitialized or not DecodeCodecCommand(Message,Command,Revision,Profile) then Exit;
 if Command=ccBackend then begin
   { Sender status is advisory: it cannot change a pending selection or codec.
     Old peers ignore this optional command. Revisions reject delayed reports. }
   if not FReceiver and not FPending and (Revision>FPeerBackendRevision) and
     (Profile in FAvailable) and (CodecProfileCodec(Profile)=CodecProfileCodec(FSelected)) then begin
     FBackend:=Profile;FPeerBackendRevision:=Revision;
   end;
   Exit;
 end;
 if FReceiver then begin
   if Command<>ccRequest then Exit;
   if FPending or not (Profile in FAvailable) then begin
     if Assigned(FSend) then FSend(EncodeCodecCommand(ccError,Revision,Profile));Exit;
   end;
   if Profile=BackendProfile then begin
     if Assigned(FSend) then FSend(EncodeCodecCommand(ccApplied,Revision,Profile));Exit;
   end;
   try
     if not Assigned(FApply) then raise Exception.Create('Video sender unavailable');
     FApply(Profile,Revision);
     FRequested:=Profile;FRevision:=Revision;FRequestedAt:=NowTick;FPending:=True;FWarned:=False;
   except on E:Exception do begin
     if Assigned(FLog) then FLog(llWarning,'Codec selection rejected: '+E.Message);
     if Assigned(FSend) then FSend(EncodeCodecCommand(ccError,Revision,Profile));
   end;end;
 end else if FPending and (Revision=FRevision) and (Profile=FRequested) then begin
   if Command=ccApplied then Commit(Profile)
   else if Command=ccError then begin
     FPending:=False;
     if Assigned(FLog) then FLog(llWarning,'Codec selection rejected by the assisted peer');
   end;
 end;
end;
function TSessionCodecSelection.BackendProfile:TVideoCodecProfile;
begin
 if FBackend<>vcpNone then Result:=FBackend else Result:=FSelected;
end;
procedure TSessionCodecSelection.ReportBackend(Profile:TVideoCodecProfile);
begin
 if not FInitialized or not FReceiver or FPending or (Profile=vcpNone) or
   not (Profile in FAvailable) or (CodecProfileCodec(Profile)<>CodecProfileCodec(FSelected)) or
   (Profile=FReportedBackend) or (FBackendRevision=High(Cardinal)) then Exit;
 Inc(FBackendRevision);
 if Assigned(FSend) and FSend(EncodeCodecCommand(ccBackend,FBackendRevision,Profile)) then begin
   FReportedBackend:=Profile;FBackend:=Profile;
 end;
end;
procedure TSessionCodecSelection.Poll(NowTick: QWord);
var Revision:Cardinal;ErrorText:string;
begin
 if not FPending then Exit;
 if FReceiver and Assigned(FQuery) and FQuery(Revision,ErrorText) then begin
   if ErrorText<>'' then begin
     if Assigned(FSend) then FSend(EncodeCodecCommand(ccError,FRevision,FRequested));
     if Assigned(FLog) then FLog(llWarning,'Codec selection failed: '+ErrorText);
     FPending:=False;Exit;
   end;
   if Revision=FRevision then begin
     if Assigned(FSend) and FSend(EncodeCodecCommand(ccApplied,FRevision,FRequested)) then Commit(FRequested);
     Exit;
   end;
 end;
 if not FWarned and ((NowTick<FRequestedAt) or (NowTick-FRequestedAt>10000)) then begin
   FWarned:=True;
   { Reliable control/video streams: a timeout cannot undo a configuration
     already in flight. Keep selection locked until completion or disconnect. }
   if Assigned(FLog) then FLog(llWarning,'Codec selection still awaiting its first key frame/confirmation');
 end;
end;
end.
