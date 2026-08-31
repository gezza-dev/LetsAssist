program RendezvousTransportTests;

{$mode objfpc}{$H+}

{ Phase 2a: does the Pascal side actually speak to the rendezvous?

  Run against a local `wrangler dev`, whose address is given as the first
  argument. There is no mock here on purpose: what is being tested is the
  WinHTTP binding - the upgrade handshake, the framing, the read deadline -
  and a mock of WinHTTP would only prove that the mock works.

  Nothing here needs a Cloudflare account, and nothing here needs a signing
  key yet: the rendezvous refusals are as good a proof that the messages
  arrived and came back as its acceptances would be. }

uses
  LetsAssistRendezvousIntf,
  SysUtils,
  WindowsWinHttpTransport;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure Run(const ABase: string);
var
  Received: UTF8String;
  Response: UTF8String;
  Socket: IRendezvousSocket;
  Status: Integer;
  Transport: IRendezvousTransport;
  Outcome: TRendezvousReceive;
begin
  Transport := TWindowsWinHttpTransport.Create('LetsAssist/0.3 rendezvous');

  { A plain request first. The rendezvous refuses it - there is no signature
    on it - and that refusal travelling back intact is what proves the
    request went out and the body came home. }
  Status := Transport.Post(ABase + '/identity', Response);
  WriteLn('POST /identity -> ', Status, ' ', Response);
  Check(Status = 403, 'The rendezvous did not refuse an unsigned request: ' +
    IntToStr(Status) + ' ' + Transport.LastError);
  Check(Pos('no identity available', Response) > 0,
    'The refusal did not carry its reason: ' + Response);

  { A well-formed identity that nobody has claimed. Opening the socket is
    allowed for anyone - the digits are meant to be told to people - so this
    reaches the object without a key. }
  Socket := Transport.OpenSocket(ABase + '/session?id=123456789');
  Check(Socket <> nil, 'The session socket did not open: ' +
    Transport.LastError);
  WriteLn('WebSocket upgrade: OK');

  Socket.SendText('not json');
  Outcome := Socket.ReceiveText(5000, Received);
  WriteLn('Received: ', Received);
  Check(Outcome = rrMessage, 'No answer came back over the socket: ' +
    Socket.LastError);
  Check(Pos('malformed message', Received) > 0,
    'The rendezvous did not answer a malformed message: ' + Received);

  { A read that finds nothing must come back as a deadline rather than as a
    broken socket: an assisted machine spends nearly all its life here. }
  Outcome := Socket.ReceiveText(1200, Received);
  WriteLn('Idle read: ', Ord(Outcome));
  Check(Outcome = rrTimeout,
    'An idle socket was reported closed instead of quiet: ' +
    Socket.LastError);

  Socket.Close;
  Socket := nil;
  WriteLn('LetsAssist rendezvous transport tests: OK');
end;

begin
  if ParamStr(1) = '' then
  begin
    WriteLn(StdErr,
      'Usage: RendezvousTransportTests http://127.0.0.1:8787');
    Halt(2);
  end;
  try
    Run(ParamStr(1));
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
