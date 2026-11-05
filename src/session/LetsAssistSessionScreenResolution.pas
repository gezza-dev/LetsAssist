unit LetsAssistSessionScreenResolution;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses SysUtils, LetsAssistLog, LetsAssistDisplayModes,
  LetsAssistDisplayResolutionProtocol;
type
  TSendResolution = function(const Message: UTF8String): Boolean of object;
  TApplyResolution = procedure(NativeId: Cardinal) of object;
  TResolutionLog = procedure(Level: TLogLevel; const Message: string) of object;
  { Owner-thread policy. Native backends only enumerate/apply/restore modes;
    the common controller correlates replies and rejects stale mode catalogs. }
  TSessionScreenResolution = class
  private
    FBackend: IDisplayModeControl;
    FSend: TSendResolution;
    FApply: TApplyResolution;
    FLog: TResolutionLog;
    FSequence, FPendingSequence, FCatalog, FReceiverCatalog, FSelected: Cardinal;
    FPendingAt, FLastReceiverRequest: QWord;
    FPending, FSetPending, FHaveCatalog: Boolean;
    FModes, FReceiverModes: TDisplayModes;
    FDefaultMode: TDisplayMode;
    FHaveDefaultMode: Boolean;
    FDesktopLayout, FPendingLayout: TDesktopLayout;
    procedure ReplyCatalog(Sequence: Cardinal);
  public
    constructor Create(Send: TSendResolution; Apply: TApplyResolution; Logger: TResolutionLog);
    destructor Destroy; override;
    procedure SetBackend(const Backend: IDisplayModeControl);
    procedure Reset;
    function RequestCatalog(Allowed: Boolean; NowTick: QWord): Boolean;
    function RequestMode(Allowed: Boolean; Index: Integer; NowTick: QWord): Boolean;
    function Receive(Allowed, Receiver: Boolean; const Message: UTF8String): Boolean;
    procedure Poll(NowTick: QWord);
    property DesktopLayout: TDesktopLayout read FDesktopLayout;
    property Modes: TDisplayModes read FModes;
    property Selected: Cardinal read FSelected;
    property DefaultMode: TDisplayMode read FDefaultMode;
    property HaveDefaultMode: Boolean read FHaveDefaultMode;
    property Pending: Boolean read FPending;
    property HaveCatalog: Boolean read FHaveCatalog;
    property Backend: IDisplayModeControl read FBackend;
  end;
implementation
constructor TSessionScreenResolution.Create(Send: TSendResolution; Apply: TApplyResolution; Logger: TResolutionLog);
begin inherited Create;FSend:=Send;FApply:=Apply;FLog:=Logger;end;
destructor TSessionScreenResolution.Destroy;
begin Reset;inherited Destroy;end;
procedure TSessionScreenResolution.SetBackend(const Backend: IDisplayModeControl);
begin
  if Assigned(FBackend) then Exit; { Keep the original mode throughout this session. }
  FBackend:=Backend;FReceiverModes:=nil;
end;
procedure TSessionScreenResolution.Reset;
begin
  FPending:=False;FSetPending:=False;FHaveCatalog:=False;
  FModes:=nil;FReceiverModes:=nil;FSelected:=0;FCatalog:=0;FLastReceiverRequest:=0;
  FDesktopLayout:=Default(TDesktopLayout);FPendingLayout:=Default(TDesktopLayout);
  FHaveDefaultMode:=False;FDefaultMode:=Default(TDisplayMode);
  if Assigned(FBackend) then begin
    try FBackend.Restore;
    except on E:Exception do begin
      if Assigned(FLog) then FLog(llWarning,'Screen resolution restore failed: '+E.Message);
      Exit; { Retain the restoration guard for a later cleanup attempt. }
    end;end;
    FBackend:=nil;
  end;
end;
procedure TSessionScreenResolution.ReplyCatalog(Sequence: Cardinal);
var M:TResolutionMessage;Current:Cardinal;I:Integer;LayoutControl:IDisplayLayoutControl;
begin
  M:=Default(TResolutionMessage);M.Command:=rcCatalog;M.Sequence:=Sequence;
  FReceiverModes:=FBackend.Modes(Current);
  if FReceiverCatalog=High(Cardinal) then FReceiverCatalog:=0;
  Inc(FReceiverCatalog);M.Catalog:=FReceiverCatalog;M.Modes:=FReceiverModes;
  for I:=0 to High(FReceiverModes) do
    if FReceiverModes[I].NativeId=Current then M.Selected:=I+1;
  { Optional sidecar before the correlated catalog: older peers ignore this
    unknown command and still receive their unchanged catalog. No video data
    or framing changes. Its geometry uses the assisted display, not the viewer. }
  if Assigned(FSend) and Supports(FBackend,IDisplayLayoutControl,LayoutControl) then begin
    M.Command:=rcLayout;M.Layout:=LayoutControl.DesktopLayout;
    if M.Layout.Height>0 then FSend(EncodeResolutionMessage(M));
    M.Command:=rcCatalog;
  end;
  if Assigned(FSend) then FSend(EncodeResolutionMessage(M));
end;
function TSessionScreenResolution.RequestCatalog(Allowed:Boolean;NowTick:QWord):Boolean;
var M:TResolutionMessage;
begin
  Result:=False;if not Allowed or FPending or not Assigned(FSend) then Exit;
  if FSequence=High(Cardinal) then FSequence:=0;
  Inc(FSequence);M:=Default(TResolutionMessage);M.Command:=rcList;M.Sequence:=FSequence;
  FPendingLayout:=Default(TDesktopLayout);
  FPending:=True;FSetPending:=False;FPendingSequence:=FSequence;FPendingAt:=NowTick;
  Result:=FSend(EncodeResolutionMessage(M));if not Result then FPending:=False;
end;
function TSessionScreenResolution.RequestMode(Allowed:Boolean;Index:Integer;NowTick:QWord):Boolean;
var M:TResolutionMessage;
begin
  Result:=False;
  if not Allowed or FPending or not FHaveCatalog or (Index<0) or
    (Index>=Length(FModes)) or not Assigned(FSend) then begin
    if Assigned(FLog) then FLog(llWarning,Format('Screen resolution request not sent: allowed=%s pending=%s catalog=%s index=%d count=%d',
      [BoolToStr(Allowed,True),BoolToStr(FPending,True),BoolToStr(FHaveCatalog,True),Index,Length(FModes)]));
    Exit;
  end;
  if FSequence=High(Cardinal) then FSequence:=0;
  Inc(FSequence);M:=Default(TResolutionMessage);M.Command:=rcSet;
  M.Sequence:=FSequence;M.Catalog:=FCatalog;M.Selected:=Index+1;
  FPendingLayout:=Default(TDesktopLayout);
  FPending:=True;FSetPending:=True;FPendingSequence:=FSequence;FPendingAt:=NowTick;
  Result:=FSend(EncodeResolutionMessage(M));if not Result then FPending:=False;
  if Assigned(FLog) then FLog(llInfo,Format('Screen resolution request: %dx%d sequence=%d sent=%s',
    [FModes[Index].Width,FModes[Index].Height,M.Sequence,BoolToStr(Result,True)]));
end;
function TSessionScreenResolution.Receive(Allowed,Receiver:Boolean;const Message:UTF8String):Boolean;
var M,Error:TResolutionMessage;Fresh:TDisplayModes;Current:Cardinal;I:Integer;Found:Boolean;
begin
  Result:=False;
  if not Allowed or not DecodeResolutionMessage(Message,M) then Exit;
  if Receiver then begin
    if not (M.Command in [rcList,rcSet]) then Exit;
    { Bound costly native operations even for an authenticated peer. }
    try
      if not Assigned(FBackend) then raise Exception.Create('Video sender is not ready');
      if M.Command=rcSet then begin
        if (FLastReceiverRequest<>0) and (GetTickCount64-FLastReceiverRequest<250) then
          raise Exception.Create('Screen resolution changes are too frequent');
        if (M.Catalog<>FReceiverCatalog) or (M.Selected=0) or
          (M.Selected>Cardinal(Length(FReceiverModes))) then
          raise Exception.Create('Stale screen resolution catalog');
        Fresh:=FBackend.Modes(Current);Found:=False;
        for I:=0 to High(Fresh) do
          if (Fresh[I].NativeId=FReceiverModes[M.Selected-1].NativeId) and
            (Fresh[I].Width=FReceiverModes[M.Selected-1].Width) and
            (Fresh[I].Height=FReceiverModes[M.Selected-1].Height) and
            (Fresh[I].PixelWidth=FReceiverModes[M.Selected-1].PixelWidth) and
            (Fresh[I].PixelHeight=FReceiverModes[M.Selected-1].PixelHeight) then Found:=True;
        if not Found then raise Exception.Create('Screen mode is no longer available');
        if not Assigned(FApply) then raise Exception.Create('Video sender is not available');
        if Current<>FReceiverModes[M.Selected-1].NativeId then begin
          FApply(FReceiverModes[M.Selected-1].NativeId);
          FLastReceiverRequest:=GetTickCount64;
        end;
        if Assigned(FLog) then FLog(llInfo,Format('Remote screen resolution applied: %dx%d',
          [FReceiverModes[M.Selected-1].Width,FReceiverModes[M.Selected-1].Height]));
      end;
      ReplyCatalog(M.Sequence);
    except on E:Exception do begin
      if Assigned(FLog) then FLog(llWarning,'Screen resolution command failed: '+E.Message);
      Error:=Default(TResolutionMessage);Error.Command:=rcError;Error.Sequence:=M.Sequence;
      if Assigned(FSend) then FSend(EncodeResolutionMessage(Error));
    end;end;
  end else if FPending and (M.Sequence=FPendingSequence) then begin
    if M.Command=rcLayout then begin
      FPendingLayout:=M.Layout;
    end else if M.Command=rcCatalog then begin
      FDesktopLayout:=FPendingLayout;
      FModes:=M.Modes;FSelected:=M.Selected;FCatalog:=M.Catalog;
      if not FHaveDefaultMode and (M.Selected>0) and
        (M.Selected<=Cardinal(Length(M.Modes))) then begin
        FDefaultMode:=M.Modes[M.Selected-1];FHaveDefaultMode:=True;
      end;
      if FSetPending and Assigned(FLog) and (M.Selected>0) and (M.Selected<=Cardinal(Length(M.Modes))) then
        FLog(llInfo,Format('Screen resolution confirmed by receiver: %dx%d sequence=%d',
          [M.Modes[M.Selected-1].Width,M.Modes[M.Selected-1].Height,M.Sequence]));
      FHaveCatalog:=True;FPending:=False;
    end else if M.Command=rcError then begin
      Result:=FSetPending;FPending:=False;FHaveCatalog:=False;
    end;
  end;
end;
procedure TSessionScreenResolution.Poll(NowTick:QWord);
begin
  if FPending and ((NowTick<FPendingAt) or (NowTick-FPendingAt>10000)) then begin
    FPending:=False;FHaveCatalog:=False;
    if Assigned(FLog) then FLog(llWarning,'Screen resolution confirmation timed out');
  end;
end;
end.
