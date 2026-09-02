unit LetsAssistNetBirdTasks;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  LetsAssistHttpIntf,
  LetsAssistNetBirdApi,
  SysUtils;

{ Talking to NetBird's API without stopping the window.

  Both jobs here are several requests long and both happen at a moment when
  somebody is watching: one when the technician presses Verifica, the other
  between the password being proved and the session opening. A second of
  frozen window in either place is a second in which the application looks
  broken, so both run on a thread of their own and are collected from the
  timer, as the rendezvous identity and the overlay join already are. }

type
  TNetBirdTaskState = (
    ntPending,
    ntDone,
    ntFailed
  );

  { What the technician is told when they ask whether their token works. }
  TNetBirdCheckTask = class(TThread)
  private
    FBaseUrl: string;
    FFailure: string;
    FHttp: IHttpClient;
    FLock: TRTLCriticalSection;
    FOpenAccess: TOpenAccessFinding;
    FStanding: TTokenStanding;
    FState: TNetBirdTaskState;
    FToken: string;
  protected
    procedure Execute; override;
  public
    constructor Create(AHttp: IHttpClient; const AManagementUrl,
      AToken: string);
    destructor Destroy; override;
    { One sentence for the settings panel, ready to show. }
    function Outcome(out AMessage: string): TNetBirdTaskState;
  end;

  { The keys a session runs on, and what they cost to clean up afterwards. }
  TSessionKeys = record
    TechnicianKey: string;
    TechnicianKeyId: string;
    AssistedKey: string;
    AssistedKeyId: string;
  end;

  { Mints a pair of setup keys for one session and puts each end in its own
    group.

    Two keys and not one, because the two ends are not alike. The assisted
    machine's key is ephemeral: NetBird removes the peer it registers once it
    goes away, so a session leaves nothing behind on somebody else's account.
    The technician's is not, only because a peer that vanishes mid-session
    would take the session with it - it is removed here instead, at the end.

    Neither key is reusable and neither outlives the quarter of an hour it is
    given, so the worst that a key overheard on its way across the relay can
    buy is the session it was already part of. }
  TNetBirdMintTask = class(TThread)
  private
    FCorrectedPolicy: Boolean;
    FBaseUrl: string;
    FFailure: string;
    FHttp: IHttpClient;
    FKeys: TSessionKeys;
    FLock: TRTLCriticalSection;
    FNotice: string;
    FSessionName: string;
    FState: TNetBirdTaskState;
    FToken: string;
    procedure Conclude(AState: TNetBirdTaskState; const AFailure: string);
  protected
    procedure Execute; override;
  public
    constructor Create(AHttp: IHttpClient; const AManagementUrl, AToken,
      ASessionName: string);
    destructor Destroy; override;
    { The keys, when there are keys. ANotice carries what the technician
      should know but need not act on - today, whether the account still
      lets everything reach everything. }
    function Outcome(out AKeys: TSessionKeys; out AFailure,
      ANotice: string): TNetBirdTaskState;
  end;

{ Takes the session's keys back out of the account. Called at the end of a
  session, when a few hundred milliseconds are already being spent stopping
  the network, and quiet about everything except what it did. }
function DisposeOfSessionKeys(AHttp: IHttpClient; const AManagementUrl,
  AToken: string; const AKeys: TSessionKeys; out ADetail: string): Boolean;

implementation

constructor TNetBirdCheckTask.Create(AHttp: IHttpClient; const AManagementUrl,
  AToken: string);
begin
  InitCriticalSection(FLock);
  FHttp := AHttp;
  FBaseUrl := AManagementUrl;
  FToken := AToken;
  FState := ntPending;
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TNetBirdCheckTask.Destroy;
begin
  inherited Destroy;
  DoneCriticalSection(FLock);
end;

procedure TNetBirdCheckTask.Execute;
var
  Api: TNetBirdApi;
  Finding: TOpenAccessFinding;
  Standing: TTokenStanding;
begin
  Api := nil;
  try
    Api := TNetBirdApi.Create(FHttp, FBaseUrl, FToken);
    if not Api.CheckToken(Standing) then
    begin
      EnterCriticalSection(FLock);
      try
        FState := ntFailed;
        FFailure := Api.LastError;
      finally
        LeaveCriticalSection(FLock);
      end;
      Exit;
    end;
    Finding := Default(TOpenAccessFinding);
    { Not fatal if it cannot be read: the token works either way, and this is
      a remark rather than an answer. }
    Api.FindOpenAccess(Finding);
    EnterCriticalSection(FLock);
    try
      FState := ntDone;
      FStanding := Standing;
      FOpenAccess := Finding;
    finally
      LeaveCriticalSection(FLock);
    end;
  except
    on E: Exception do
    begin
      EnterCriticalSection(FLock);
      try
        FState := ntFailed;
        FFailure := E.ClassName + ': ' + E.Message;
      finally
        LeaveCriticalSection(FLock);
      end;
    end;
  end;
  Api.Free;
end;

function TNetBirdCheckTask.Outcome(out AMessage: string): TNetBirdTaskState;
begin
  AMessage := '';
  EnterCriticalSection(FLock);
  try
    Result := FState;
    case FState of
      ntFailed:
        AMessage := FFailure;
      ntDone:
        begin
          if FStanding.Account <> '' then
            AMessage := 'Token valido per l''account ' + FStanding.Account
          else
            AMessage := 'Token valido';
          if FStanding.MayMint then
            AMessage := AMessage + ': puo'' creare le chiavi di sessione.'
          else
            AMessage := AMessage + ', ma non puo'' leggere l''account: ' +
              'probabilmente non potra'' creare le chiavi di sessione. ' +
              'Serve un token di amministratore.';
          if FOpenAccess.Found then
            AMessage := AMessage + ' Attenzione: la regola "' +
              FOpenAccess.PolicyName + '" permette a tutti i dispositivi di ' +
              'raggiungere tutti gli altri.';
        end;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TNetBirdMintTask.Create(AHttp: IHttpClient; const AManagementUrl,
  AToken, ASessionName: string);
begin
  InitCriticalSection(FLock);
  FHttp := AHttp;
  FBaseUrl := AManagementUrl;
  FToken := AToken;
  FSessionName := ASessionName;
  FState := ntPending;
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TNetBirdMintTask.Destroy;
begin
  inherited Destroy;
  DoneCriticalSection(FLock);
end;

procedure TNetBirdMintTask.Conclude(AState: TNetBirdTaskState;
  const AFailure: string);
begin
  EnterCriticalSection(FLock);
  try
    FState := AState;
    FFailure := AFailure;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TNetBirdMintTask.Execute;
var
  Api: TNetBirdApi;
  AssistedGroup: string;
  Finding: TOpenAccessFinding;
  Keys: TSessionKeys;
  TechnicianGroup: string;
begin
  Api := nil;
  Keys := Default(TSessionKeys);
  try
    Api := TNetBirdApi.Create(FHttp, FBaseUrl, FToken);
    if not Api.EnsureGroup(LETSASSIST_TECHNICIAN_GROUP, TechnicianGroup) then
    begin
      Conclude(ntFailed, Api.LastError);
      Exit;
    end;
    if not Api.EnsureGroup(LETSASSIST_ASSISTED_GROUP, AssistedGroup) then
    begin
      Conclude(ntFailed, Api.LastError);
      Exit;
    end;
    { One way, from the technician's machine to the assisted one - the
      direction the session is actually opened in. Written before any key is
      minted, so that no peer is ever registered into a group the rules do not
      mention yet. }
    if not Api.EnsurePolicy('letsassist', TechnicianGroup,
      AssistedGroup) then
    begin
      Conclude(ntFailed, Api.LastError);
      Exit;
    end;
    FCorrectedPolicy := Api.LastPolicyCorrected;
    if not Api.CreateSessionSetupKey(FSessionName + ' (tecnico)',
      TechnicianGroup, Keys.TechnicianKey) then
    begin
      Conclude(ntFailed, Api.LastError);
      Exit;
    end;
    Keys.TechnicianKeyId := Api.LastKeyId;
    if not Api.CreateSessionSetupKey(FSessionName + ' (assistito)',
      AssistedGroup, Keys.AssistedKey) then
    begin
      Conclude(ntFailed, Api.LastError);
      Exit;
    end;
    Keys.AssistedKeyId := Api.LastKeyId;
    Finding := Default(TOpenAccessFinding);
    Api.FindOpenAccess(Finding);
    EnterCriticalSection(FLock);
    try
      FKeys := Keys;
      FState := ntDone;
      if FCorrectedPolicy then
        FNotice := 'the letsassist rule ran the wrong way and was turned ' +
          'round: it now allows the technician to reach the assisted ' +
          'machine, which is the direction a session is opened in';
      if Finding.Found then
      begin
        if FNotice <> '' then
          FNotice := FNotice + '; ';
        FNotice := FNotice + 'the account rule "' + Finding.PolicyName +
          '" still lets every device reach every other, so the group this ' +
          'session was put in does not narrow anything until it is turned off';
      end;
    finally
      LeaveCriticalSection(FLock);
    end;
  except
    on E: Exception do
      Conclude(ntFailed, E.ClassName + ': ' + E.Message);
  end;
  Api.Free;
end;

function TNetBirdMintTask.Outcome(out AKeys: TSessionKeys; out AFailure,
  ANotice: string): TNetBirdTaskState;
begin
  AKeys := Default(TSessionKeys);
  AFailure := '';
  ANotice := '';
  EnterCriticalSection(FLock);
  try
    Result := FState;
    AFailure := FFailure;
    ANotice := FNotice;
    if FState = ntDone then
      AKeys := FKeys;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function DisposeOfSessionKeys(AHttp: IHttpClient; const AManagementUrl,
  AToken: string; const AKeys: TSessionKeys; out ADetail: string): Boolean;
var
  Api: TNetBirdApi;
  Removed: Integer;
begin
  Result := True;
  ADetail := '';
  Removed := 0;
  if (AKeys.TechnicianKeyId = '') and (AKeys.AssistedKeyId = '') then
    Exit;
  Api := TNetBirdApi.Create(AHttp, AManagementUrl, AToken);
  try
    if AKeys.AssistedKeyId <> '' then
    begin
      if Api.DeleteSetupKey(AKeys.AssistedKeyId) then
        Inc(Removed)
      else
      begin
        Result := False;
        ADetail := Api.LastError;
      end;
    end;
    if AKeys.TechnicianKeyId <> '' then
    begin
      if Api.DeleteSetupKey(AKeys.TechnicianKeyId) then
        Inc(Removed)
      else
      begin
        Result := False;
        ADetail := Api.LastError;
      end;
    end;
  finally
    Api.Free;
  end;
  if Result then
    ADetail := Format('%d session key(s) removed from the account',
      [Removed]);
end;

end.
