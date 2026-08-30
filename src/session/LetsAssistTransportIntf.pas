unit LetsAssistTransportIntf;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  SysUtils;

type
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
