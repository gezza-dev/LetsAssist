program DecoderLifetimeTests;

{$mode objfpc}{$H+}

{ A decoded frame can outlive the decoder that made it.

  The assistant keeps the last decoded frame to redraw from, and a session ends
  without asking it to let go. The frame's surface holds Media Foundation and
  Direct3D interfaces, and the decoder's Reset calls MFShutdown, after which
  touching any of them is undefined - which the assistant did at the end of
  most sessions, logged as an access violation in mfplat.dll followed by one in
  the readback itself.

  What stands between those two now is this object. Two things have to hold: a
  retired decoder turns every later readback away, and retiring waits for one
  that is already running rather than pulling the platform out from under it.
  The second is the one worth a test with a thread in it, because it is a race
  and races are not found by reading. }

uses
  Classes,
  SysUtils,
  WindowsMediaFoundationH264Decoder;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

type
  { Holds a readback open, the way a window redrawing from a stale frame
    does. }
  TReaderThread = class(TThread)
  private
    FEntered: Boolean;
    FHoldMilliseconds: Integer;
    FLifetime: IDecoderLifetime;
    FLeft: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const ALifetime: IDecoderLifetime;
      AHoldMilliseconds: Integer);
    property Entered: Boolean read FEntered;
    property Left: Boolean read FLeft;
  end;

constructor TReaderThread.Create(const ALifetime: IDecoderLifetime;
  AHoldMilliseconds: Integer);
begin
  FLifetime := ALifetime;
  FHoldMilliseconds := AHoldMilliseconds;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TReaderThread.Execute;
begin
  if not FLifetime.Enter then
    Exit;
  FEntered := True;
  Sleep(FHoldMilliseconds);
  FLeft := True;
  FLifetime.Leave;
end;

procedure CheckRetiredRefusesEveryone;
var
  Lifetime: IDecoderLifetime;
begin
  Lifetime := TDecoderLifetime.Create;
  Check(Lifetime.Enter, 'A live decoder refused a readback');
  Lifetime.Leave;
  Lifetime.Retire;
  Check(not Lifetime.Enter, 'A retired decoder allowed a readback');
  { And it stays refused. Nothing brings a shut-down platform back. }
  Check(not Lifetime.Enter, 'A retired decoder allowed a second readback');
end;

procedure CheckRetiringWaitsForAReadbackInFlight;
const
  HOLD_MS = 400;
var
  Elapsed: QWord;
  Lifetime: IDecoderLifetime;
  Reader: TReaderThread;
  Started: QWord;
begin
  Lifetime := TDecoderLifetime.Create;
  Reader := TReaderThread.Create(Lifetime, HOLD_MS);
  try
    { Waited for rather than slept past, so the test does not depend on how
      quickly a thread gets going. }
    Started := GetTickCount64;
    while (not Reader.Entered) and (GetTickCount64 - Started < 5000) do
      Sleep(1);
    Check(Reader.Entered, 'The reader never started its readback');

    Started := GetTickCount64;
    Lifetime.Retire;
    Elapsed := GetTickCount64 - Started;
    Check(Reader.Left,
      'Retiring the decoder did not wait for the readback in flight');
    Check(Elapsed >= HOLD_MS div 2, Format(
      'Retiring returned after %d ms, which is too fast to have waited for ' +
      'a readback holding for %d ms', [Elapsed, HOLD_MS]));
    Reader.WaitFor;
  finally
    Reader.Free;
  end;
end;

begin
  try
    CheckRetiredRefusesEveryone;
    WriteLn('Readback after the decoder has gone: refused');
    CheckRetiringWaitsForAReadbackInFlight;
    WriteLn('Shutdown while a readback is running: waits for it');
    WriteLn('LetsAssist decoder lifetime tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
