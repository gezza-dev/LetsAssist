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
    'LetsAssistNetBird.dll';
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
    Check(Bridge.Version = 'letsassist-netbird-bridge/0.1',
      'The bridge reported an unexpected identity: ' + Bridge.Version);
    WriteLn('Go and FPC runtimes coexist: OK (', Bridge.Version, ')');

    { A refusal has to arrive as a value with a readable reason, not as a
      crash: this is the path every real failure will take. }
    Outcome := Bridge.Open('', '', '', '');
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
    Outcome := Bridge.Open('LetsAssistSpike', '', '', StatePath);
    WriteLn('Open without credentials: ', NetBirdResultName(Outcome),
      ' (', Bridge.LastError, ')');
    Check(Outcome in [nbrOk, nbrOpenFailed],
      'Opening a client produced neither success nor a stated failure: ' +
      NetBirdResultName(Outcome));

    { Start is where an account becomes necessary. Calling it without one has
      to fail in a way the caller can report, and above all has to return. }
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

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
