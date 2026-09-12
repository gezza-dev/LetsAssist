unit LetsAssistTransportIntf;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  SysUtils;

const
  MAX_DIAGNOSTIC_FRAME_BYTES = 2048;
  DIAGNOSTIC_VIDEO_PENDING_LIMIT = 16384;

type
  TFilePacketHandler = procedure(const Packet: UTF8String) of object;
  ILetsAssistFileTransport = interface
    function TrySendFile(const Data: TBytes): Boolean;
    procedure SetFileHandler(Handler: TFilePacketHandler);
    procedure SetFileForeground(Foreground: Boolean);
  end;
  TControlTransportStatistics = record
    PendingBytes, PendingSends, SubmittedBytes, CompletedBytes: QWord;
    CanceledSends, FailedSends, MaximumPendingBytes: QWord;
    BusySinceTick, LastCompletionTick, MaximumSendAgeMilliseconds: QWord;
    DiagnosticDeferrals: QWord;
    PriorityApplied: Boolean;
  end;

  { Optional: diagnostics must yield to essential traffic, including after
    shutdown. Admission and reservation are atomic inside the transport. }
  ILetsAssistDiagnosticTransport = interface
    function CanSendDiagnostic: Boolean;
    function TrySendDiagnostic(const AData: TBytes): Boolean;
    function ControlSendStatistics: TControlTransportStatistics;
  end;

  { Raised where a send was refused because the stream is no longer there.

    Named for what happened rather than for who said so, and declared here
    rather than beside MsQuic, so that the layers above can tell an ending
    apart from a fault without knowing which transport is underneath.

    It exists because the state could not be asked fast enough. The send path
    used to decide this by looking at the session - can it still send, is the
    video stream closed - and when a peer disconnects, the QUIC stream is torn
    down on one thread while the session is still `Ready` on another, because
    the DISCONNECT message has not been read yet. The state said healthy, the
    send said aborted, and the application recorded `Screen video failed` as
    the reason for an ordinary disconnection - twenty-two milliseconds before
    the true reason arrived. No state lookup can be fresher than the status
    the transport just returned, which is why this carries it instead. }
  ETransportStreamGone = class(Exception);

  TVideoTransportSendStatistics = record
    TimestampMilliseconds: QWord;
    PendingBytes: QWord;
    PendingSends: QWord;
    SubmittedBytes: QWord;
    SubmittedSends: QWord;
    CompletedBytes: QWord;
    CompletedSends: QWord;
    CanceledSends: QWord;
    IdealSendBufferBytes: QWord;
    MaximumPendingBytes: QWord;
    MaximumPendingSends: QWord;
  end;

  TTransportState = (
    tsIdle,
    tsListening,
    tsConnecting,
    tsConnected,
    tsDisconnecting,
    tsFailed
  );

  ILetsAssistTransportObserver = interface
    procedure TransportStateChanged(AState: TTransportState;
      const ADetail: string);
    procedure TransportDataReceived(const AData: TBytes);
  end;

  ILetsAssistTransport = interface
    procedure SetObserver(AObserver: ILetsAssistTransportObserver);
    procedure StartListener(APort: Word);
    procedure Connect(const AHost: string; APort: Word);
    procedure Send(const AData: TBytes);
    { Publish Disconnecting before sending the final frame. Ignore repeated
      or late requests after shutdown; never resurrect an Idle connection. }
    procedure SendFinal(const AData: TBytes);
    procedure Disconnect;
    procedure Stop;
    function State: TTransportState;
    function AuthenticationChannelBinding: TBytes;
  end;

  ILetsAssistVideoTransportObserver = interface
    procedure VideoTransportDataReceived(const AData: TBytes);
    procedure VideoTransportClosed;
  end;

  ILetsAssistVideoTransport = interface
    procedure SetVideoObserver(AObserver: ILetsAssistVideoTransportObserver);
    procedure OpenVideoSend;
    procedure SendVideo(const AData: TBytes);
    procedure FinishVideoSend;
    procedure ResetVideo;
    { True once the video send stream has been opened and has since closed.
      The QUIC stream and the session's own view of the peer are torn down by
      different threads and in either order, so a sender needs to distinguish
      "the stream went away underneath me" from a genuine send failure. }
    function VideoSendClosed: Boolean;
    function PendingVideoBytes: QWord;
    function VideoSendStatistics: TVideoTransportSendStatistics;
  end;

function TransportStateName(AState: TTransportState): string;

implementation

function TransportStateName(AState: TTransportState): string;
begin
  case AState of
    tsIdle:
      Result := 'Idle';
    tsListening:
      Result := 'Listening';
    tsConnecting:
      Result := 'Connecting';
    tsConnected:
      Result := 'Connected';
    tsDisconnecting:
      Result := 'Disconnecting';
    tsFailed:
      Result := 'Failed';
  end;
end;

end.
