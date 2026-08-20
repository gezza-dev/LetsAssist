unit LetsAssistAuthenticationThrottle;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  AUTHENTICATION_FAILURE_LIMIT = 5;

type
  EAuthenticationThrottled = class(Exception);

  TAuthenticationThrottle = class
  private
    FBlockedUntilMs: QWord;
    FFailureCount: Cardinal;
    FLock: TRTLCriticalSection;
    function DelayForFailureCount: QWord;
  public
    constructor Create;
    destructor Destroy; override;
    function CanAttempt(ANowMs: QWord): Boolean;
    function FailureCount: Cardinal;
    procedure RecordFailure(ANowMs: QWord);
    procedure RecordSuccess;
    function RemainingDelayMs(ANowMs: QWord): QWord;
  end;

implementation

const
  AUTHENTICATION_FAILURE_DELAYS_MS:
    array[1..AUTHENTICATION_FAILURE_LIMIT] of QWord =
      (2000, 5000, 15000, 30000, 60000);

constructor TAuthenticationThrottle.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TAuthenticationThrottle.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TAuthenticationThrottle.DelayForFailureCount: QWord;
begin
  if FFailureCount = 0 then
    Exit(0);
  Result := AUTHENTICATION_FAILURE_DELAYS_MS[FFailureCount];
end;

function TAuthenticationThrottle.CanAttempt(ANowMs: QWord): Boolean;
begin
  Result := RemainingDelayMs(ANowMs) = 0;
end;

function TAuthenticationThrottle.FailureCount: Cardinal;
begin
  EnterCriticalSection(FLock);
  try
    Result := FFailureCount;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAuthenticationThrottle.RecordFailure(ANowMs: QWord);
var
  DelayMs: QWord;
begin
  EnterCriticalSection(FLock);
  try
    if FFailureCount < AUTHENTICATION_FAILURE_LIMIT then
      Inc(FFailureCount);
    DelayMs := DelayForFailureCount;
    if ANowMs > High(QWord) - DelayMs then
      FBlockedUntilMs := High(QWord)
    else
      FBlockedUntilMs := ANowMs + DelayMs;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAuthenticationThrottle.RecordSuccess;
begin
  EnterCriticalSection(FLock);
  try
    FBlockedUntilMs := 0;
    FFailureCount := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAuthenticationThrottle.RemainingDelayMs(ANowMs: QWord): QWord;
begin
  EnterCriticalSection(FLock);
  try
    if ANowMs >= FBlockedUntilMs then
      Result := 0
    else
      Result := FBlockedUntilMs - ANowMs;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
