unit LetsAssistTransportIntf;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  SysUtils;

type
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
    procedure StartListener(APort: Word; const ACertificateSha1: string);
    procedure Connect(const AHost: string; APort: Word;
      const AExpectedCertificateSha256: string);
    procedure Send(const AData: TBytes);
    procedure SendFinal(const AData: TBytes);
    procedure Disconnect;
    procedure Stop;
    function State: TTransportState;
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
    function PendingVideoBytes: QWord;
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
