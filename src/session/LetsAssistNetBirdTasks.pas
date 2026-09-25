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
    { What was found, and not what to say about it.

      The sentence a person reads is built where the other sentences a person
      reads are built, which is the window. This unit talks to NetBird; a
      string it composed would be the one string in the application that no
      resource file could ever reach. }
    function Outcome(out AStanding: TTokenStanding;
      out AOpenAccess: TOpenAccessFinding;
      out AFailure: string): TNetBirdTaskState;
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
    Both peers use the ephemeral keys configured by TNetBirdApi; their setup
    keys are also removed explicitly at the end.

    Neither key is reusable and neither outlives the quarter of an hour it is
    given, so the worst that a key overheard on its way across the relay can
    buy is the session it was already part of. }
  TNetBirdMintTask = class(TThread)
  private
    FBaseUrl: string;
    FFailure: string;
    FHttp: IHttpClient;
    FKeys: TSessionKeys;
    FLock: TRTLCriticalSection;
    FNotice: string;
    FSessionName: string;
    FState: TNetBirdTaskState;
    FToken: string;
    function Cancelled: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(AHttp: IHttpClient; const AManagementUrl, AToken,
      ASessionName: string);
    destructor Destroy; override;
    { Complete secrets only on ntDone; ntFailed can return partial key IDs
      which the caller must dispose of. ANotice carries what the technician
      should know but need not act on - today, whether the account still
      lets everything reach everything. }
    function Outcome(out AKeys: TSessionKeys; out AFailure,
      ANotice: string): TNetBirdTaskState;
  end;

type
  TNetBirdCancellation = function: Boolean of object;

{ Shared Windows provisioning sequence. Run on a worker, never the GUI thread.
  Partial key IDs are returned even on failure/cancellation for later cleanup;
  secret key values are returned only when the complete pair is ready. }
function MintSessionKeys(AHttp: IHttpClient; const AManagementUrl, AToken,
  ASessionName: string; out AKeys: TSessionKeys; out AFailure, ANotice: string;
  ACancelled: TNetBirdCancellation = nil): Boolean;

{ Takes the session's keys back out of the account. Called at the end of a
  session, when a few hundred milliseconds are already being spent stopping
  the network, and quiet about everything except what it did. }
function DisposeOfSessionKeys(AHttp: IHttpClient; const AManagementUrl,
  AToken: string; const AKeys: TSessionKeys; out ADetail: string): Boolean;

implementation

uses LetsAssistCrypto;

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

function TNetBirdCheckTask.Outcome(out AStanding: TTokenStanding;
  out AOpenAccess: TOpenAccessFinding;
  out AFailure: string): TNetBirdTaskState;
begin
  AStanding := Default(TTokenStanding);
  AOpenAccess := Default(TOpenAccessFinding);
  AFailure := '';
  EnterCriticalSection(FLock);
  try
    Result := FState;
    AFailure := FFailure;
    if FState = ntDone then
    begin
      AStanding := FStanding;
      AOpenAccess := FOpenAccess;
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
  SecureClearString(FToken);
  SecureClearString(FKeys.TechnicianKey);
  SecureClearString(FKeys.AssistedKey);
  DoneCriticalSection(FLock);
end;

function TNetBirdMintTask.Cancelled: Boolean;
begin Result := Terminated; end;

function MintSessionKeys(AHttp: IHttpClient; const AManagementUrl, AToken,
  ASessionName: string; out AKeys: TSessionKeys; out AFailure, ANotice: string;
  ACancelled: TNetBirdCancellation): Boolean;
var
  Api: TNetBirdApi;
  AssistedGroup, TechnicianGroup: string;
  Finding: TOpenAccessFinding;
  CorrectedPolicy, Created: Boolean;
  procedure CheckCancelled;
  begin
    if Assigned(ACancelled) and ACancelled() then
      raise EAbort.Create('Connection cancelled');
  end;
  function Require(Success: Boolean): Boolean;
  begin
    CheckCancelled;
    Result := Success;
    if not Success then AFailure := Api.LastError;
  end;
begin
  Result := False;
  AKeys := Default(TSessionKeys); AFailure := ''; ANotice := '';
  Api := nil;
  try
    try
      CheckCancelled;
      Api := TNetBirdApi.Create(AHttp, AManagementUrl, AToken);
      if not Require(Api.EnsureGroup(LETSASSIST_TECHNICIAN_GROUP, TechnicianGroup)) then Exit;
      if not Require(Api.EnsureGroup(LETSASSIST_ASSISTED_GROUP, AssistedGroup)) then Exit;
      { Preserve Windows ordering: the one-way policy is ready before any key. }
      if not Require(Api.EnsurePolicy('letsassist', TechnicianGroup, AssistedGroup)) then Exit;
      CorrectedPolicy := Api.LastPolicyCorrected;
      Created := Api.CreateSessionSetupKey(ASessionName + ' (tecnico)',
        TechnicianGroup, AKeys.TechnicianKey);
      AKeys.TechnicianKeyId := Api.LastKeyId;
      if not Require(Created) then Exit;
      Created := Api.CreateSessionSetupKey(ASessionName + ' (assistito)',
        AssistedGroup, AKeys.AssistedKey);
      AKeys.AssistedKeyId := Api.LastKeyId;
      if not Require(Created) then Exit;
      Finding := Default(TOpenAccessFinding);
      Api.FindOpenAccess(Finding);
      CheckCancelled;
      if CorrectedPolicy then
        ANotice := 'the letsassist rule ran the wrong way and was turned ' +
          'round: it now allows the technician to reach the assisted ' +
          'machine, which is the direction a session is opened in';
      if Finding.Found then
      begin
        if ANotice <> '' then
          ANotice := ANotice + '; ';
        ANotice := ANotice + 'the account rule "' + Finding.PolicyName +
          '" still lets every device reach every other, so the group this ' +
          'session was put in does not narrow anything until it is turned off';
      end;
      Result := True;
    except on E: Exception do AFailure := E.ClassName + ': ' + E.Message; end;
  finally
    Api.Free;
    if not Result then begin
      SecureClearString(AKeys.TechnicianKey);
      SecureClearString(AKeys.AssistedKey);
    end;
  end;
end;

procedure TNetBirdMintTask.Execute;
var Keys: TSessionKeys; Failure, Notice: string; Success: Boolean;
begin
  Success := MintSessionKeys(FHttp, FBaseUrl, FToken, FSessionName,
    Keys, Failure, Notice, @Cancelled);
  EnterCriticalSection(FLock);
  try
    FKeys := Keys; FFailure := Failure; FNotice := Notice;
    if Success then FState := ntDone else FState := ntFailed;
  finally LeaveCriticalSection(FLock); end;
  SecureClearString(Keys.TechnicianKey); SecureClearString(Keys.AssistedKey);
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
    if FState <> ntPending then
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
