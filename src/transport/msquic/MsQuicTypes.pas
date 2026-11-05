unit MsQuicTypes;

{$mode objfpc}{$H+}
{$packrecords c}

interface

uses
  {$ifdef unix}BaseUnix, Sockets,{$endif}
  ctypes;

const
  QUIC_API_VERSION_2 = 2;
  QUIC_STATUS_SUCCESS = 0;
  {$ifdef windows}
  QUIC_STATUS_PENDING = $000703E5;
  { ERROR_QUIC_INTERNAL_ERROR, taken from msquic_winuser.h in the 2.5.8
    sources rather than from memory. Returned when an event handler could not
    complete, which is the honest answer to give MsQuic when the application
    is in an unknown state. }
  QUIC_STATUS_INTERNAL_ERROR = $80410003;
  { E_ABORT, which is what MsQuic returns on Windows for
    QUIC_STATUS_ABORTED - the stream or the connection it belongs to is
    already going away. Taken from msquic_winuser.h in the 2.5.8 sources
    rather than from memory. }
  QUIC_STATUS_ABORTED = $80004004;
  { ERROR_QUIC_CONNECTION_IDLE and ERROR_QUIC_CONNECTION_TIMEOUT, the two
    other ways a send can be told that there is no longer a connection
    underneath it. }
  QUIC_STATUS_CONNECTION_IDLE = $80410004;
  QUIC_STATUS_CONNECTION_TIMEOUT = $80410006;
  { ERROR_QUIC_HANDSHAKE_FAILURE is deliberately not in that family: a
    handshake that failed is a session that never started, which is a
    different thing to report and a different thing to do about. }

  {$else}
  { The unsigned POSIX status is interpreted as signed by QUIC_SUCCEEDED. }
  QUIC_STATUS_PENDING = cuint32($FFFFFFFE);
  QUIC_STATUS_INTERNAL_ERROR = ESysEIO;
  QUIC_STATUS_ABORTED = ESysECANCELED;
  QUIC_STATUS_CONNECTION_IDLE = ESysETIME;
  QUIC_STATUS_CONNECTION_TIMEOUT = ESysETIMEDOUT;
  {$endif}

  QUIC_EXECUTION_PROFILE_LOW_LATENCY = 0;

  QUIC_ADDRESS_FAMILY_UNSPEC = 0;
  QUIC_ADDRESS_FAMILY_INET = 2;
  {$ifdef windows}
  QUIC_ADDRESS_FAMILY_INET6 = 23;
  {$else}
  QUIC_ADDRESS_FAMILY_INET6 = AF_INET6;
  {$endif}

  QUIC_CREDENTIAL_TYPE_NONE = 0;
  QUIC_CREDENTIAL_TYPE_CERTIFICATE_HASH = 1;
  QUIC_CREDENTIAL_TYPE_CERTIFICATE_CONTEXT = 3;
  QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE = 4;
  QUIC_CREDENTIAL_TYPE_CERTIFICATE_PKCS12 = 6;
  QUIC_CREDENTIAL_FLAG_NONE = $00000000;
  QUIC_CREDENTIAL_FLAG_CLIENT = $00000001;
  QUIC_CREDENTIAL_FLAG_INDICATE_CERTIFICATE_RECEIVED = $00000010;
  QUIC_CREDENTIAL_FLAG_DEFER_CERTIFICATE_VALIDATION = $00000020;
  QUIC_CREDENTIAL_FLAG_USE_PORTABLE_CERTIFICATES = $00004000;

  QUIC_SETTINGS_IS_SET_HANDSHAKE_IDLE_TIMEOUT = QWord(1) shl 1;
  QUIC_SETTINGS_IS_SET_IDLE_TIMEOUT = QWord(1) shl 2;
  QUIC_SETTINGS_IS_SET_KEEP_ALIVE_INTERVAL = QWord(1) shl 16;
  QUIC_SETTINGS_IS_SET_PEER_BIDI_STREAM_COUNT = QWord(1) shl 18;
  QUIC_SETTINGS_IS_SET_SEND_BUFFERING_ENABLED = QWord(1) shl 24;

  QUIC_PARAM_LISTENER_LOCAL_ADDRESS = $04000000;
  QUIC_PARAM_STREAM_PRIORITY = $08000003;

  QUIC_LISTENER_EVENT_NEW_CONNECTION = 0;
  QUIC_LISTENER_EVENT_STOP_COMPLETE = 1;

  QUIC_CONNECTION_EVENT_CONNECTED = 0;
  QUIC_CONNECTION_EVENT_SHUTDOWN_INITIATED_BY_TRANSPORT = 1;
  QUIC_CONNECTION_EVENT_SHUTDOWN_INITIATED_BY_PEER = 2;
  QUIC_CONNECTION_EVENT_SHUTDOWN_COMPLETE = 3;
  QUIC_CONNECTION_EVENT_PEER_STREAM_STARTED = 6;
  QUIC_CONNECTION_EVENT_PEER_CERTIFICATE_RECEIVED = 15;

  QUIC_STREAM_EVENT_START_COMPLETE = 0;
  QUIC_STREAM_EVENT_RECEIVE = 1;
  QUIC_STREAM_EVENT_SEND_COMPLETE = 2;
  QUIC_STREAM_EVENT_PEER_SEND_SHUTDOWN = 3;
  QUIC_STREAM_EVENT_PEER_SEND_ABORTED = 4;
  QUIC_STREAM_EVENT_PEER_RECEIVE_ABORTED = 5;
  QUIC_STREAM_EVENT_SEND_SHUTDOWN_COMPLETE = 6;
  QUIC_STREAM_EVENT_SHUTDOWN_COMPLETE = 7;
  QUIC_STREAM_EVENT_IDEAL_SEND_BUFFER_SIZE = 8;

  QUIC_STREAM_OPEN_FLAG_NONE = $0000;
  QUIC_STREAM_SHUTDOWN_FLAG_GRACEFUL = $0001;
  QUIC_STREAM_SHUTDOWN_FLAG_ABORT_SEND = $0002;
  QUIC_STREAM_SHUTDOWN_FLAG_ABORT_RECEIVE = $0004;
  QUIC_SEND_FLAG_NONE = $0000;
  QUIC_SEND_FLAG_FIN = $0004;
  QUIC_SEND_FLAG_START = $0002;

  QUIC_CONNECTION_SHUTDOWN_FLAG_NONE = $0000;
  QUIC_TLS_ALERT_CODE_SUCCESS = $FFFF;
  QUIC_TLS_ALERT_CODE_BAD_CERTIFICATE = 42;

type
  TQuicStatus = cuint32;
  {$ifdef darwin}
  TQuicAddressFamily = cuint8;
  {$else}
  TQuicAddressFamily = cuint16;
  {$endif}
  PQuicStatus = ^TQuicStatus;
  TQuicExecutionProfile = cint32;
  HQUIC = Pointer;
  PHQUIC = ^HQUIC;

  PQuicRegistrationConfig = ^TQuicRegistrationConfig;
  TQuicRegistrationConfig = record
    AppName: PAnsiChar;
    ExecutionProfile: TQuicExecutionProfile;
  end;

  PQuicBuffer = ^TQuicBuffer;
  TQuicBuffer = record
    Length: cuint32;
    Buffer: Pcuint8;
  end;

  PQuicAddr = ^TQuicAddr;
  TQuicAddr = record
    {$ifdef darwin}
    { Darwin sockaddr starts with a length byte, then sa_family_t.
      The C union's sockaddr_in member also imposes four-byte alignment. }
    case Byte of
      0: (Alignment: cuint32);
      1: (AddressLength: cuint8; Family: TQuicAddressFamily;
          Data: array[0..25] of Byte);
    {$else}
    {$ifdef linux}
    { sockaddr_in contributes four-byte alignment to the native QUIC_ADDR
      union, although sa_family_t itself is only two bytes on Linux. }
    case Byte of
      0: (Alignment: cuint32);
      1: (Family: TQuicAddressFamily; Data: array[0..25] of Byte);
    {$else}
    Family: TQuicAddressFamily;
    Data: array[0..25] of Byte;
    {$endif}
    {$endif}
  end;

  PQuicCertificateHash = ^TQuicCertificateHash;
  TQuicCertificateHash = record
    ShaHash: array[0..19] of Byte;
  end;

  TQuicCertificateFile = record
    PrivateKeyFile: PAnsiChar;
    CertificateFile: PAnsiChar;
  end;

  PQuicCertificatePkcs12 = ^TQuicCertificatePkcs12;
  TQuicCertificatePkcs12 = record
    Asn1Blob: Pcuint8;
    Asn1BlobLength: cuint32;
    PrivateKeyPassword: PAnsiChar;
  end;

  PQuicCredentialConfig = ^TQuicCredentialConfig;
  TQuicCredentialConfig = record
    CredentialType: cint32;
    Flags: cuint32;
    Certificate: Pointer;
    Principal: PAnsiChar;
    Reserved: Pointer;
    AsyncHandler: Pointer;
    AllowedCipherSuites: cuint32;
    CaCertificateFile: PAnsiChar;
  end;

  PQuicSettings = ^TQuicSettings;
  TQuicSettings = record
    IsSetFlags: QWord;
    MaxBytesPerKey: QWord;
    HandshakeIdleTimeoutMs: QWord;
    IdleTimeoutMs: QWord;
    MtuDiscoverySearchCompleteTimeoutUs: QWord;
    TlsClientMaxSendBuffer: cuint32;
    TlsServerMaxSendBuffer: cuint32;
    StreamRecvWindowDefault: cuint32;
    StreamRecvBufferDefault: cuint32;
    ConnFlowControlWindow: cuint32;
    MaxWorkerQueueDelayUs: cuint32;
    MaxStatelessOperations: cuint32;
    InitialWindowPackets: cuint32;
    SendIdleTimeoutMs: cuint32;
    InitialRttMs: cuint32;
    MaxAckDelayMs: cuint32;
    DisconnectTimeoutMs: cuint32;
    KeepAliveIntervalMs: cuint32;
    CongestionControlAlgorithm: cuint16;
    PeerBidiStreamCount: cuint16;
    PeerUnidiStreamCount: cuint16;
    MaxBindingStatelessOperations: cuint16;
    StatelessOperationExpirationMs: cuint16;
    MinimumMtu: cuint16;
    MaximumMtu: cuint16;
    BooleanFlags: Byte;
    MaxOperationsPerDrain: Byte;
    MtuDiscoveryMissingProbeCount: Byte;
    DestCidUpdateIdleTimeoutMs: cuint32;
    ExtendedFlags: QWord;
    StreamRecvWindowBidiLocalDefault: cuint32;
    StreamRecvWindowBidiRemoteDefault: cuint32;
    StreamRecvWindowUnidiDefault: cuint32;
  end;

  PQuicListenerEvent = ^TQuicListenerEvent;
  TQuicListenerEvent = record
    EventType: cint32;
    Padding: cuint32;
    Info: Pointer;
    Connection: HQUIC;
  end;

  PQuicConnectionEvent = ^TQuicConnectionEvent;
  TQuicConnectionEvent = record
    EventType: cint32;
    Padding: cuint32;
    case Integer of
      0: (
        Data: array[0..47] of Byte
      );
      1: (
        EventPointer: Pointer;
        EventFlags: cuint32
      );
  end;

  PQuicStreamReceiveData = ^TQuicStreamReceiveData;
  TQuicStreamReceiveData = record
    AbsoluteOffset: QWord;
    TotalBufferLength: QWord;
    Buffers: PQuicBuffer;
    BufferCount: cuint32;
    Flags: cuint32;
  end;

  TQuicStreamSendCompleteData = record
    Canceled: Byte;
    Padding: array[0..6] of Byte;
    ClientContext: Pointer;
  end;

  TQuicStreamIdealSendBufferSizeData = record
    ByteCount: QWord;
  end;

  PQuicStreamEvent = ^TQuicStreamEvent;
  TQuicStreamEvent = record
    EventType: cint32;
    Padding: cuint32;
    case Integer of
      0: (
        Data: array[0..31] of Byte
      );
      1: (
        ReceiveData: TQuicStreamReceiveData
      );
      2: (
        SendComplete: TQuicStreamSendCompleteData
      );
      3: (
        IdealSendBufferSize: TQuicStreamIdealSendBufferSizeData
      );
  end;

function QuicAddrGetPort(const AAddress: TQuicAddr): Word;
procedure QuicAddrSetPort(var AAddress: TQuicAddr; APort: Word);
function QuicSucceeded(AStatus: TQuicStatus): Boolean;
function QuicFailed(AStatus: TQuicStatus): Boolean;

{ Whether a failed status means the stream is simply no longer there, rather
  than that something went wrong.

  The distinction is not pedantic and its absence cost three wrong diagnoses.
  When a session ends, the peer's shutdown and this machine's next video send
  race each other; when the shutdown wins, the send returns ABORTED and the
  application had been treating that as a video fault. It then recorded
  `Screen video failed` as the reason for the disconnection - twenty-two
  milliseconds before `Peer initiated shutdown` arrived and said what had
  really happened. Two ERROR lines and a false cause, on an ordinary
  disconnection, in a log written to be believed.

  A send that is refused because the stream is gone has nothing to recover:
  the session is ending by the same event that refused it. What matters is
  only that it is not reported as a fault of the video. }
function QuicStatusMeansStreamIsGone(AStatus: TQuicStatus): Boolean;

implementation

function QuicAddrGetPort(const AAddress: TQuicAddr): Word;
begin
  Result := (Word(AAddress.Data[0]) shl 8) or AAddress.Data[1];
end;

procedure QuicAddrSetPort(var AAddress: TQuicAddr; APort: Word);
begin
  AAddress.Data[0] := Byte(APort shr 8);
  AAddress.Data[1] := Byte(APort);
end;

function QuicSucceeded(AStatus: TQuicStatus): Boolean;
begin
  {$ifdef windows}
  Result := cint32(AStatus) >= 0;
  {$else}
  Result := cint32(AStatus) <= 0;
  {$endif}
end;

function QuicFailed(AStatus: TQuicStatus): Boolean;
begin
  Result := not QuicSucceeded(AStatus);
end;

function QuicStatusMeansStreamIsGone(AStatus: TQuicStatus): Boolean;
begin
  { A status that did not fail is not this, whatever its value. Asked first,
    because SUCCESS and PENDING must never be read as an ending. }
  Result := QuicFailed(AStatus) and
    ((AStatus = QUIC_STATUS_ABORTED) or
     (AStatus = QUIC_STATUS_CONNECTION_IDLE) or
     (AStatus = QUIC_STATUS_CONNECTION_TIMEOUT));
end;

end.
