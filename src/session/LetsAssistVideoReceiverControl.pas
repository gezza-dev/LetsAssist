unit LetsAssistVideoReceiverControl;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistLog, LetsAssistProtocol, LetsAssistVideoRecovery,
  LetsAssistLatestVideoFrame, LetsAssistAsyncVideoDecoder, LetsAssistVideoEncodingPipeline;
type
  TVideoKeyFrameRequest=procedure of object;
  TVideoFeedbackSend=procedure(const Feedback:TVideoReceiverFeedback) of object;
  TVideoReceiverLog=procedure(Level:TLogLevel;const Text:string) of object;
  { Native presenters supply counters only. An inactive presenter uses the
    original latest-frame GUI queue counters on either platform. }
  TVideoPresentationFeedback=record
    Active:Boolean;
    FramesPresented,FramesReplaced,LastQueueAgeMilliseconds:QWord;
  end;
  { MainForm Windows receiver policy: feedback cadence, accounting, target
    rebind deferral and bounded stall/decoder recovery. UI-thread only. }
  TSessionVideoReceiverControl=class
  private
    FRecovery:TVideoRecoveryController;
    FRateSnapshot:TVideoRateSnapshot;
    FLastStaleFrames,FDecoderRequests,FNextFeedback:QWord;
    FDeferFeedback:Boolean;
    FRequest:TVideoKeyFrameRequest;
    FSend:TVideoFeedbackSend;
    FLog:TVideoReceiverLog;
    procedure Log(Level:TLogLevel;const Text:string);
    function GetStatistics:TVideoRecoveryStatistics;
  public
    constructor Create(StartTick:QWord;Request:TVideoKeyFrameRequest;
      Send:TVideoFeedbackSend;Logger:TVideoReceiverLog);
    destructor Destroy;override;
    procedure TargetRecreated;
    procedure NoteSenderActivity(const Activity:TVideoSenderActivity;ReceivedTick:QWord);
    procedure Observe(NowTick:QWord;const Frames:TLatestVideoFrameStatistics;
      const Decoder:TAsyncVideoDecoderStatistics);
    function FeedbackDue(NowTick:QWord):Boolean;
    procedure SendSample(NowTick:QWord;const Frames:TLatestVideoFrameStatistics;
      const Presenter:TVideoPresentationFeedback;DecodeBacklog,LostPackets:QWord;Cpu:Word);
    procedure Poll(NowTick:QWord;const Frames:TLatestVideoFrameStatistics;
      Decoder:TAsyncVideoDecoder;const Presenter:TVideoPresentationFeedback;
      Cpu:Word;CanSendFeedback:Boolean);
    property Statistics:TVideoRecoveryStatistics read GetStatistics;
  end;
implementation
uses LetsAssistVideoSenderAdaptation;
function ClampToWord(Value:QWord):Word;
begin if Value>High(Word) then Result:=High(Word) else Result:=Value;end;
constructor TSessionVideoReceiverControl.Create(StartTick:QWord;Request:TVideoKeyFrameRequest;
  Send:TVideoFeedbackSend;Logger:TVideoReceiverLog);
begin
  inherited Create;FRequest:=Request;FSend:=Send;FLog:=Logger;
  FRecovery:=TVideoRecoveryController.Create(VIDEO_RECOVERY_STALL_TIMEOUT_MS,
    VIDEO_RECOVERY_COOLDOWN_MS,VIDEO_RECOVERY_MAXIMUM_CONSECUTIVE_REQUESTS);
  FRateSnapshot.TimestampMilliseconds:=StartTick;
  FNextFeedback:=StartTick+VIDEO_FEEDBACK_INTERVAL_MS;
end;
destructor TSessionVideoReceiverControl.Destroy;
begin FRecovery.Free;inherited Destroy;end;
procedure TSessionVideoReceiverControl.Log(Level:TLogLevel;const Text:string);
begin if Assigned(FLog) then FLog(Level,Text);end;
function TSessionVideoReceiverControl.GetStatistics:TVideoRecoveryStatistics;
begin Result:=FRecovery.Statistics;end;
procedure TSessionVideoReceiverControl.TargetRecreated;
begin FDeferFeedback:=True;end;
procedure TSessionVideoReceiverControl.NoteSenderActivity(const Activity:TVideoSenderActivity;ReceivedTick:QWord);
begin FRecovery.NoteSenderActivity(Activity,ReceivedTick);end;
procedure TSessionVideoReceiverControl.Observe(NowTick:QWord;
  const Frames:TLatestVideoFrameStatistics;const Decoder:TAsyncVideoDecoderStatistics);
begin
  if FRecovery.Observe(NowTick,Frames.FramesReceived,Frames.LastFrameTimestampMilliseconds) then
    try
      if Assigned(FRequest) then FRequest;
      Log(llWarning,Format('Automatic video recovery requested after %d '+
        'seconds without decoded progress or verified sender idle',[VIDEO_RECOVERY_STALL_TIMEOUT_MS div 1000]));
    except on E:Exception do Log(llError,'Automatic video recovery request failed: '+E.Message);end;
  if Decoder.KeyFrameRequests>FDecoderRequests then begin
    FDecoderRequests:=Decoder.KeyFrameRequests;
    try
      if Assigned(FRequest) then FRequest;
      Log(llWarning,Format('Assistant decoder recovery: overflow/backend discards %d/%d; '+
        'key frame requested (queue age max %d ms, decode call max %d ms)',
        [Decoder.PacketsDroppedOnOverflow,Decoder.PacketsDroppedOnBackendRecovery,
         Decoder.MaximumQueueAgeMilliseconds,Decoder.MaximumDecodeCallMilliseconds]));
    except on E:Exception do Log(llError,'Decoder recovery key-frame request failed: '+E.Message);end;
  end;
end;
function TSessionVideoReceiverControl.FeedbackDue(NowTick:QWord):Boolean;
begin Result:=NowTick>=FNextFeedback;end;
procedure TSessionVideoReceiverControl.SendSample(NowTick:QWord;
  const Frames:TLatestVideoFrameStatistics;const Presenter:TVideoPresentationFeedback;
  DecodeBacklog,LostPackets:QWord;Cpu:Word);
var Current:TVideoRateSnapshot;Rates:TVideoRateStatistics;
  Feedback:TVideoReceiverFeedback;Stale,PresentationQueue,Replacements:QWord;
begin
  FNextFeedback:=NowTick+VIDEO_FEEDBACK_INTERVAL_MS;
  Current:=Default(TVideoRateSnapshot);Current.TimestampMilliseconds:=NowTick;
  Current.InputFrames:=Frames.FramesReceived;Current.OutputFrames:=Frames.FramesDisplayed;
  if Presenter.Active then Current.OutputFrames:=Presenter.FramesPresented;
  CalculateVideoRateStatistics(FRateSnapshot,Current,Rates);FRateSnapshot:=Current;
  Feedback:=Default(TVideoReceiverFeedback);
  if Presenter.Active then begin
    Feedback.DisplayQueueMilliseconds:=ClampToWord(Presenter.LastQueueAgeMilliseconds);
    Stale:=Presenter.FramesReplaced;
  end else begin
    Feedback.DisplayQueueMilliseconds:=ClampToWord(Frames.LastDisplayQueueLatencyMilliseconds);
    Stale:=Frames.FramesReplaced;
  end;
  PresentationQueue:=Feedback.DisplayQueueMilliseconds;
  { Preserve Windows' two-stage saturation before adding the decoder high-water. }
  Feedback.DisplayQueueMilliseconds:=ClampToWord(QWord(Feedback.DisplayQueueMilliseconds)+DecodeBacklog);
  Feedback.DecodedFramesPerSecondTenths:=ClampToWord(Rates.InputFramesPerSecondTenths);
  Feedback.DisplayedFramesPerSecondTenths:=ClampToWord(Rates.OutputFramesPerSecondTenths);
  if Stale>=FLastStaleFrames then
    Feedback.StaleFramesReplacedSinceLastReport:=ClampToWord(Stale-FLastStaleFrames);
  Replacements:=Feedback.StaleFramesReplacedSinceLastReport;
  FLastStaleFrames:=Stale;
  Feedback.StaleFramesReplacedSinceLastReport:=ClampToWord(
    QWord(Feedback.StaleFramesReplacedSinceLastReport)+LostPackets);
  Feedback.CpuPercentTenths:=Cpu;
  if FDeferFeedback then begin
    FDeferFeedback:=False;
    Log(llInfo,'Video receiver feedback deferred for one sample after the presentation target was recreated');
    Exit;
  end;
  Log(llDebug,Format('Video receiver sample: decoded/presented %d.%d/%d.%d FPS; '+
    'presenter active %s, queue last/decoder high-water %d/%d ms; '+
    'presenter replacements/decoder losses %d/%d',
    [Feedback.DecodedFramesPerSecondTenths div 10,Feedback.DecodedFramesPerSecondTenths mod 10,
     Feedback.DisplayedFramesPerSecondTenths div 10,Feedback.DisplayedFramesPerSecondTenths mod 10,
     BoolToStr(Presenter.Active,True),
     PresentationQueue,
     DecodeBacklog,Replacements,LostPackets]));
  try if Assigned(FSend) then FSend(Feedback);
  except on E:Exception do Log(llWarning,'Video receiver feedback was not sent: '+E.Message);end;
end;
procedure TSessionVideoReceiverControl.Poll(NowTick:QWord;const Frames:TLatestVideoFrameStatistics;
  Decoder:TAsyncVideoDecoder;const Presenter:TVideoPresentationFeedback;Cpu:Word;CanSendFeedback:Boolean);
var Stats:TAsyncVideoDecoderStatistics;Backlog,Lost:QWord;
begin
  Stats:=Default(TAsyncVideoDecoderStatistics);
  if Assigned(Decoder) then Stats:=Decoder.Statistics;
  Observe(NowTick,Frames,Stats);
  if not FeedbackDue(NowTick) then Exit;
  if CanSendFeedback then begin
    Backlog:=0;Lost:=0;
    if Assigned(Decoder) then begin
      Backlog:=Decoder.ConsumeQueueAgeHighWaterMilliseconds;Lost:=Decoder.ConsumeLostPacketCount;
    end;
    SendSample(NowTick,Frames,Presenter,Backlog,Lost,Cpu);
  end else FNextFeedback:=NowTick+VIDEO_FEEDBACK_INTERVAL_MS;
end;
end.
