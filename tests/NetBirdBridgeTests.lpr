program NetBirdBridgeTests;

{$mode objfpc}{$H+}

{ Phase 0a. Two questions, and neither needs a NetBird account:

  - do the Go and Free Pascal runtimes coexist in one process? The Go runtime
    starts its own scheduler and threads when the library loads, inside a
    process whose main thread belongs to the FPC runtime. If that does not
    hold, the whole embedded design has to become a separate helper process,
    and it is better to find out now than after the protocol depends on it;

  - how large is the library once it links client/embed?

  Start is deliberately not called: it is the first entry point that needs a
  real setup key. Everything up to it can be proved for free. }

uses
  {$ifdef unix}cthreads,{$endif}
  LetsAssistNetBirdBridge,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

{ SysUtils has no plain file-size call, and the size is the second thing this
  spike exists to report. }
function FileSizeInBytes(const APath: string): Int64;
var
  Found: TSearchRec;
begin
  Result := 0;
  if FindFirst(APath, faAnyFile, Found) = 0 then
  begin
    Result := Found.Size;
    FindClose(Found);
  end;
end;

function LibraryPath: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    {$ifdef darwin}'libLetsAssistNetBird.dylib'{$else}'LetsAssistNetBird.dll'{$endif};
end;

procedure Run;
var
  Bridge: TLetsAssistNetBirdBridge;
  Failure: string;
  Outcome: TNetBirdResult;
  Size: Int64;
  StatePath: string;
begin
  Check(FileExists(LibraryPath),
    'The NetBird bridge library was not built: ' + LibraryPath);
  Size := FileSizeInBytes(LibraryPath);
  WriteLn(Format('NetBird bridge library: %.1f MB', [Size / 1048576]));

  Bridge := TLetsAssistNetBirdBridge.Create(LibraryPath);
  try
    { Loading the library starts the Go runtime. If the two runtimes were
      going to collide, the first call across the boundary is where it would
      show. }
    Check(Bridge.Version = 'letsassist-netbird-bridge/0.4-proxy-types',
      'The bridge reported an unexpected identity: ' + Bridge.Version);
    WriteLn('Go and FPC runtimes coexist: OK (', Bridge.Version, ')');

    { A refusal has to arrive as a value with a readable reason, not as a
      crash: this is the path every real failure will take. }
    Outcome := Bridge.Open('', '', '', '', '');
    Check(Outcome = nbrInvalidArguments,
      'A nameless device was not refused: ' + NetBirdResultName(Outcome));
    Failure := Bridge.LastError;
    Check(Failure <> '', 'A refusal carried no reason');
    WriteLn('Refusal crosses the boundary: OK (', Failure, ')');

    { And the same string handed back twice must not be the same allocation
      returned twice - the Go side frees it, so a second read has to be safe. }
    Check(Bridge.LastError = Failure,
      'Reading the failure twice did not give the same text');

    StatePath := IncludeTrailingPathDelimiter(GetTempDir) +
      'letsassist-netbird-spike';
    Outcome := Bridge.Open('LetsAssistSpike', '', '', '', StatePath);
    WriteLn('Open without credentials: ', NetBirdResultName(Outcome),
      ' (', Bridge.LastError, ')');
    Check(Outcome in [nbrOk, nbrOpenFailed],
      'Opening a client produced neither success nor a stated failure: ' +
      NetBirdResultName(Outcome));

    { Start is where an account becomes necessary. Without one it has to fail
      in a way the caller can report, and above all has to return. }
    if Outcome = nbrOk then
    begin
      Outcome := Bridge.Start(5);
      WriteLn('Start without a setup key: ', NetBirdResultName(Outcome),
        ' (', Bridge.LastError, ')');
      Check(Outcome <> nbrOk,
        'Joining an overlay succeeded without any credential');
    end;
  finally
    Bridge.Free;
  end;
  WriteLn('LetsAssist NetBird bridge tests: OK');
end;

{ Phase 0b, which needs a real setup key and therefore runs only when one is
  given on the command line. Joins the overlay, reports the address it was
  assigned, and opens a UDP socket on it - the three things the embedded
  design rests on. With a peer address as the third argument it also sends a
  datagram and waits for the reply, which is the whole point: datagrams have
  to cross the overlay for any of this to be worth building on. }
procedure RunEnrolment(const ASetupKey, ARole, APeerAddress: string);
const
  LISTEN_PORT = '0.0.0.0:51830';
var
  Bridge: TLetsAssistNetBirdBridge;
  Attempt: Integer;
  Outcome: TNetBirdResult;
  ConfigPath: string;
  Received: string;
  Sender: string;
  StatePath: string;
begin
  { Kept beside the executable rather than in the temporary directory, so the
    enrolment survives a reboot and a second run costs no further use of the
    setup key. }
  ConfigPath := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    'netbird-' + ARole + '.json';
  StatePath := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    'netbird-' + ARole + '-state.json';
  Bridge := TLetsAssistNetBirdBridge.Create(LibraryPath);
  try
    Outcome := Bridge.Open('LetsAssist-' + ARole, ASetupKey, '', ConfigPath,
      StatePath);
    Check(Outcome = nbrOk, 'Open failed: ' + NetBirdResultName(Outcome) +
      ' (' + Bridge.LastError + ')');
    WriteLn('Open: OK (config in ', ConfigPath, ')');

    Outcome := Bridge.Start(60);
    Check(Outcome = nbrOk, 'Start failed: ' + NetBirdResultName(Outcome) +
      ' (' + Bridge.LastError + ')');
    WriteLn('Start: OK - joined the overlay in userspace, no TUN, no admin');

    { The address does not appear the instant Start returns. }
    for Attempt := 1 to 20 do
    begin
      Received := Bridge.Status;
      if Pos('ip=1', Received) > 0 then
        Break;
      Sleep(500);
    end;
    WriteLn('Status: ', Received);
    Check(Pos('ip=', Received) > 0, 'The peer was given no overlay address');

    Outcome := Bridge.Listen(LISTEN_PORT);
    Check(Outcome = nbrOk, 'ListenUDP failed: ' + NetBirdResultName(Outcome) +
      ' (' + Bridge.LastError + ')');
    WriteLn('ListenUDP on ', LISTEN_PORT, ': OK');

    Received := '';
    if APeerAddress <> '' then
    begin
      { Retried rather than sent once. UDP drops what arrives before the other
        end is listening, and expecting two people to start two programs
        within the same second is a way to fail a test for no reason. }
      WriteLn('Sending to ', APeerAddress, ' until it answers...');
      for Attempt := 1 to 60 do
      begin
        Outcome := Bridge.Send(APeerAddress, 'letsassist-ping-' + ARole);
        Check(Outcome = nbrOk, 'Send failed: ' + NetBirdResultName(Outcome) +
          ' (' + Bridge.LastError + ')');
        Received := Bridge.Receive(3);
        if Received <> '' then
          Break;
        if Attempt mod 10 = 0 then
          WriteLn('  still waiting (', Attempt * 3, ' s)');
      end;
    end
    else
    begin
      { Ten minutes, because the side that only listens is being waited on by
        a person walking to another machine. }
      WriteLn('Waiting for a datagram from the other peer...');
      Received := Bridge.Receive(600);
    end;
    Check(Received <> '', 'No datagram arrived over the overlay (' +
      Bridge.LastError + ')');
    WriteLn('Received over the overlay: ', Received);

    { Answered so both ends prove it, not just the one that listened. The
      sender is everything before the separator. }
    Sender := Copy(Received, 1, Pos('|', Received) - 1);
    if (Sender <> '') and (APeerAddress = '') then
    begin
      Outcome := Bridge.Send(Sender, 'letsassist-pong-' + ARole);
      WriteLn('Replied to ', Sender, ': ', NetBirdResultName(Outcome));
    end;

    Bridge.Stop(15);
    WriteLn('Stop: OK');
  finally
    Bridge.Free;
  end;
  WriteLn('LetsAssist NetBird overlay datagram test: OK');
end;

procedure RunSpike;
begin
  Check(FileExists(LibraryPath),
    'The NetBird bridge library was not built: ' + LibraryPath);
  if ParamStr(1) <> '' then
  begin
    RunEnrolment(ParamStr(1), ParamStr(2), ParamStr(3));
    Exit;
  end;
  Run;
end;

begin
  try
    RunSpike;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
