unit LetsAssistRendezvousIntf;

{$mode objfpc}{$H+}

interface

{ What the rendezvous needs from the platform underneath it.

  The protocol - identities, introductions, envelopes - is the same everywhere,
  and none of it should have to know how a WebSocket is opened. Windows can
  hand that job to WinHTTP, which brings TLS, proxy discovery and RFC 6455
  framing with it; a later platform will bring its own, and the protocol will
  not notice. }

type
  TRendezvousReceive = (
    { A complete text message is in the output parameter. }
    rrMessage,
    { Nothing arrived before the deadline. The socket is still good: an
      assisted machine waits like this for hours. }
    rrTimeout,
    { The other end closed, or the connection failed. Nothing more will
      arrive. }
    rrClosed
  );

  IRendezvousSocket = interface
    ['{6E5F0F3A-2B47-4B31-9E2C-0B1E0F53A9D1}']
    procedure SendText(const AText: UTF8String);
    function ReceiveText(ATimeoutMilliseconds: Cardinal;
      out AText: UTF8String): TRendezvousReceive;
    { Ends the connection politely, waiting for the other end to agree. Called
      by whoever owns the socket, on its own thread. }
    procedure Close;
    { Ends it at once, without waiting for anyone.

      Meant to be called from another thread, to get a peer out of a read that
      has no deadline of its own - a machine that is merely reachable sits in
      one for hours. Close cannot do that job: it waits for the closing
      handshake, so the thread asking for the stop is the one that pays for
      it. }
    procedure Abort;
    function LastError: string;
  end;

  IRendezvousTransport = interface
    ['{1C0A8D64-9E77-4A2E-9F6B-3D5C71A2E840}']
    { A single request, used to ask for an identity. Returns the HTTP status,
      or zero when the request could not be made at all. }
    function Post(const AUrl: string; out AResponse: UTF8String): Integer;
    { Opens the session socket, or nil. }
    function OpenSocket(const AUrl: string): IRendezvousSocket;
    { Permanent cooperative cancellation. A synchronous platform call already
      in progress may finish at its timeout; no new operation may follow it. }
    procedure Cancel;
    function LastError: string;
  end;

implementation

end.
