unit LetsAssistDecodedVideoFrameFanout;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistVideoDecoderIntf,
  SysUtils;

type
  TDecodedVideoFrameFanout = class(TInterfacedObject,
    IDecodedVideoFrameSink)
  private
    FLock: TRTLCriticalSection;
    FPrimary: IDecodedVideoFrameSink;
    FSecondary: IDecodedVideoFrameSink;
  public
    constructor Create(const APrimary: IDecodedVideoFrameSink);
    destructor Destroy; override;
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
    function HasSecondary: Boolean;
    procedure SetSecondary(const ASecondary: IDecodedVideoFrameSink);
  end;

implementation

constructor TDecodedVideoFrameFanout.Create(
  const APrimary: IDecodedVideoFrameSink);
begin
  inherited Create;
  if not Assigned(APrimary) then
    raise EArgumentNilException.Create('Primary decoded-frame sink is required');
  InitCriticalSection(FLock);
  FPrimary := APrimary;
end;

destructor TDecodedVideoFrameFanout.Destroy;
begin
  EnterCriticalSection(FLock);
  try
    FSecondary := nil;
    FPrimary := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TDecodedVideoFrameFanout.ConsumeDecodedFrame(
  const AFrame: TDecodedVideoFrame);
var
  Primary: IDecodedVideoFrameSink;
  Secondary: IDecodedVideoFrameSink;
begin
  EnterCriticalSection(FLock);
  try
    Primary := FPrimary;
    Secondary := FSecondary;
  finally
    LeaveCriticalSection(FLock);
  end;
  { The presenter mailbox is deliberately fed first. It only retains the
    newest work and returns immediately, so this bypasses GUI timer jitter. }
  if Assigned(Secondary) then
    Secondary.ConsumeDecodedFrame(AFrame);
  Primary.ConsumeDecodedFrame(AFrame);
end;

function TDecodedVideoFrameFanout.HasSecondary: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := Assigned(FSecondary);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TDecodedVideoFrameFanout.SetSecondary(
  const ASecondary: IDecodedVideoFrameSink);
begin
  EnterCriticalSection(FLock);
  try
    FSecondary := ASecondary;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
