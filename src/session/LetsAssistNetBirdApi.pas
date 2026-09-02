unit LetsAssistNetBirdApi;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistHttpIntf,
  SysUtils;

{ What LetsAssist asks NetBird's REST API for, and nothing else.

  The point of all of it is one sentence: the technician's permanent setup
  key should never leave the technician's machine. A setup key is a way into
  a private network, it is long-lived, and it is reusable - handing one to
  somebody who telephoned for help is handing them the network. So when a
  personal access token is the chosen method, the token stays here and a key
  is minted for each session instead: one use, ephemeral, expiring in
  minutes, and belonging to a group that exists for assisted machines.

  The shapes below come from the OpenAPI description NetBird ships with its
  own client (shared/management/http/api/openapi.yml, v0.77.1): the default
  server is https://api.netbird.io, a personal access token travels as
  "Authorization: Token nbp_...", and a setup key is created by POST
  /api/setup-keys with type, expires_in, usage_limit, ephemeral and
  auto_groups.

  Nothing here changes anything that was already in the account. Groups and
  policies are created if they are missing and left alone if they are not,
  and the one setting that would really decide who can reach whom - an
  account-wide rule allowing everything to everything, which NetBird installs
  by default - is reported and not touched. Whether that rule stays on is the
  account owner's decision, not this application's. }

const
  NETBIRD_CLOUD_API = 'https://api.netbird.io';
  { The two groups LetsAssist works with. Named so that somebody looking at
    the NetBird dashboard can tell what made them. }
  LETSASSIST_TECHNICIAN_GROUP = 'letsassist-technicians';
  LETSASSIST_ASSISTED_GROUP = 'letsassist-assisted';
  { Long enough to survive a session that starts slowly, short enough that a
    key left behind by a crash is worth nothing an hour later. }
  SESSION_KEY_LIFETIME_SECONDS = 15 * 60;

type
  ENetBirdApi = class(Exception);

  { A rule allowing everything to reach everything, when one is enabled. }
  TOpenAccessFinding = record
    Found: Boolean;
    PolicyName: string;
  end;

  { What a token turned out to be good for. }
  TTokenStanding = record
    { It can see the setup keys, which is the resource a session is minted
      from. }
    Usable: Boolean;
    { And it can read the account, which in NetBird takes an administrator -
      the same standing that creating a setup key takes. }
    MayMint: Boolean;
    { The account's domain, so that a person can tell which account they have
      just proved a token against. }
    Account: string;
  end;

  TNetBirdApi = class
  private
    FBaseUrl: string;
    FHttp: IHttpClient;
    FLastError: string;
    FLastKeyId: string;
    FLastPolicyCorrected: Boolean;
    FToken: string;
    function Headers(AWithBody: Boolean): string;
    function Call(const AMethod, APath: string; const ABody: UTF8String;
      out AResponse: UTF8String): Integer;
    function FailedCall(const AWhat: string; AStatus: Integer;
      const AResponse: UTF8String): Boolean;
  public
    { ABaseUrl is what NetBirdApiBaseUrl made of the management server the
      technician configured. AToken never leaves this object. }
    constructor Create(AHttp: IHttpClient; const ABaseUrl, AToken: string);
    destructor Destroy; override;
    { What the token is good for, asked of the resource it will be used on.

      Not of the user it belongs to: NetBird refuses a personal access token
      at /api/users/current outright - "permission denied", with an
      administrator token - so asking who the token belongs to reports every
      token as broken. Asked here of the setup keys, which is what a session
      is minted from, and of the account, which in NetBird takes the same
      standing that minting does. }
    function CheckToken(out AStanding: TTokenStanding): Boolean;
    { A group's id, created if it was not there. }
    function EnsureGroup(const AName: string; out AGroupId: string): Boolean;
    { A one-way rule: machines in the source group may reach machines in the
      destination group, and not the other way about.

      An existing policy of this name is corrected if it points between these
      same two groups the wrong way, and left exactly as it is if it mentions
      anything else - somebody who has shaped a rule of their own around these
      groups meant it. LastPolicyCorrected says which happened. }
    function EnsurePolicy(const AName, ASourceGroupId,
      ADestinationGroupId: string): Boolean;
    { One use, ephemeral, and gone in a quarter of an hour. }
    function CreateSessionSetupKey(const AName, AGroupId: string;
      out AKey: string): Boolean;
    { Takes a key out of the account. A key that has done its work is of no
      further use to anyone, and one left behind is one more row in somebody's
      dashboard after every session. }
    function DeleteSetupKey(const AKeyId: string): Boolean;
    { Whether anything in this account still allows everything to reach
      everything. Reported, never changed. }
    function FindOpenAccess(out AFinding: TOpenAccessFinding): Boolean;
    property LastError: string read FLastError;
    { The identifier of the key made by the last successful mint, which is
      what it takes to remove it again. }
    property LastKeyId: string read FLastKeyId;
    { Whether the last EnsurePolicy had to turn an existing rule around. }
    property LastPolicyCorrected: Boolean read FLastPolicyCorrected;
  end;

{ The API lives beside the management server, and at NetBird's own address
  when no management server was configured. }
function NetBirdApiBaseUrl(const AManagementUrl: string): string;

implementation

uses
  fpjson,
  jsonparser;

function NetBirdApiBaseUrl(const AManagementUrl: string): string;
begin
  Result := Trim(AManagementUrl);
  if Result = '' then
  begin
    Result := NETBIRD_CLOUD_API;
    Exit;
  end;
  while (Result <> '') and (Result[Length(Result)] = '/') do
    SetLength(Result, Length(Result) - 1);
end;

{ A secret that arrived in an answer is cleared out of it, so that the only
  copy left is the one the caller was given. }
procedure ClearAnswer(var AValue: UTF8String);
begin
  if Length(AValue) > 0 then
  begin
    UniqueString(AValue);
    FillChar(AValue[1], Length(AValue), 0);
  end;
  AValue := '';
end;

constructor TNetBirdApi.Create(AHttp: IHttpClient; const ABaseUrl,
  AToken: string);
begin
  inherited Create;
  if AHttp = nil then
    raise ENetBirdApi.Create('The NetBird API was given no way to make a ' +
      'request');
  FHttp := AHttp;
  FBaseUrl := NetBirdApiBaseUrl(ABaseUrl);
  FToken := AToken;
end;

destructor TNetBirdApi.Destroy;
begin
  if Length(FToken) > 0 then
  begin
    UniqueString(FToken);
    FillChar(FToken[1], Length(FToken) * SizeOf(Char), 0);
  end;
  FToken := '';
  FHttp := nil;
  inherited Destroy;
end;

function TNetBirdApi.Headers(AWithBody: Boolean): string;
begin
  { The prefix is NetBird's own: "Enter the token with the Token prefix". }
  Result := 'Authorization: Token ' + FToken + #13#10 +
    'Accept: application/json';
  if AWithBody then
    Result := Result + #13#10 + 'Content-Type: application/json';
end;

function TNetBirdApi.Call(const AMethod, APath: string;
  const ABody: UTF8String; out AResponse: UTF8String): Integer;
begin
  Result := FHttp.Send(AMethod, FBaseUrl + APath,
    Headers(Length(ABody) > 0), ABody, AResponse);
end;

{ Every refusal is turned into one sentence a person can act on. }
function TNetBirdApi.FailedCall(const AWhat: string; AStatus: Integer;
  const AResponse: UTF8String): Boolean;
begin
  Result := False;
  case AStatus of
    0:
      FLastError := 'NetBird could not be reached: ' + FHttp.LastError;
    401:
      FLastError := 'NetBird refused the token: it is wrong, expired or ' +
        'revoked';
    403:
      FLastError := 'The token is valid but not allowed to ' + AWhat +
        '; an administrator token is needed';
    404:
      FLastError := 'NetBird has no such address for ' + AWhat +
        '; check the management server';
  else
    FLastError := Format('NetBird refused to %s: HTTP %d %s',
      [AWhat, AStatus, Copy(string(AResponse), 1, 200)]);
  end;
end;

function TNetBirdApi.CheckToken(out AStanding: TTokenStanding): Boolean;
var
  Document: TJSONData;
  First: TJSONObject;
  Response: UTF8String;
  Status: Integer;
begin
  AStanding := Default(TTokenStanding);
  Result := False;
  FLastError := '';
  Status := Call('GET', '/api/setup-keys', '', Response);
  if Status <> 200 then
    Exit(FailedCall('read the setup keys', Status, Response));
  AStanding.Usable := True;
  Result := True;

  { Whether it may also create one. A token that can list the keys and not
    read the account is a token that will fail at the moment it matters, and
    the technician should hear that now rather than with somebody waiting on
    the telephone. }
  Status := Call('GET', '/api/accounts', '', Response);
  if Status <> 200 then
    Exit;
  AStanding.MayMint := True;
  Document := nil;
  try
    try
      Document := GetJSON(string(Response));
    except
      on E: Exception do
        Exit;
    end;
    if (Document is TJSONArray) and (TJSONArray(Document).Count > 0) and
      (TJSONArray(Document).Items[0] is TJSONObject) then
    begin
      First := TJSONObject(TJSONArray(Document).Items[0]);
      AStanding.Account := First.Get('domain', '');
    end;
  finally
    Document.Free;
  end;
end;

function TNetBirdApi.EnsureGroup(const AName: string;
  out AGroupId: string): Boolean;
var
  Body: UTF8String;
  Document: TJSONData;
  Index: Integer;
  Item: TJSONObject;
  Request: TJSONObject;
  Response: UTF8String;
  Status: Integer;
begin
  Result := False;
  AGroupId := '';
  FLastError := '';
  Status := Call('GET', '/api/groups', '', Response);
  if Status <> 200 then
    Exit(FailedCall('list the groups', Status, Response));
  Document := nil;
  try
    try
      Document := GetJSON(string(Response));
    except
      on E: Exception do
      begin
        FLastError := 'NetBird answered with something that was not a list ' +
          'of groups';
        Exit;
      end;
    end;
    if Document is TJSONArray then
      for Index := 0 to TJSONArray(Document).Count - 1 do
        if TJSONArray(Document).Items[Index] is TJSONObject then
        begin
          Item := TJSONObject(TJSONArray(Document).Items[Index]);
          if Item.Get('name', '') = AName then
          begin
            AGroupId := Item.Get('id', '');
            Result := AGroupId <> '';
            if not Result then
              FLastError := 'NetBird named a group without an identifier';
            Exit;
          end;
        end;
  finally
    Document.Free;
  end;

  Request := TJSONObject.Create;
  try
    Request.Add('name', AName);
    Body := UTF8String(Request.AsJSON);
  finally
    Request.Free;
  end;
  Status := Call('POST', '/api/groups', Body, Response);
  if (Status <> 200) and (Status <> 201) then
    Exit(FailedCall('create the group ' + AName, Status, Response));
  Document := nil;
  try
    try
      Document := GetJSON(string(Response));
    except
      on E: Exception do
      begin
        FLastError := 'NetBird answered the new group with something that ' +
          'was not a group';
        Exit;
      end;
    end;
    if Document is TJSONObject then
      AGroupId := TJSONObject(Document).Get('id', '');
    Result := AGroupId <> '';
    if not Result then
      FLastError := 'NetBird created the group ' + AName +
        ' without giving it an identifier';
  finally
    Document.Free;
  end;
end;

{ The body of the rule, which is the same whether it is being created or put
  right. }
function BuildPolicyBody(const AName, ASourceGroupId,
  ADestinationGroupId: string): UTF8String;
var
  Destinations: TJSONArray;
  Request: TJSONObject;
  Rule: TJSONObject;
  Rules: TJSONArray;
  Sources: TJSONArray;
begin
  Rule := TJSONObject.Create;
  Sources := TJSONArray.Create;
  Sources.Add(ASourceGroupId);
  Destinations := TJSONArray.Create;
  Destinations.Add(ADestinationGroupId);
  Rule.Add('name', AName);
  Rule.Add('enabled', True);
  Rule.Add('action', 'accept');
  Rule.Add('protocol', 'all');
  { One way, and this way round: the technician calls the assisted machine,
    and the assisted machine may not call anything.

    NetBird's userspace filter keeps connection state - a UDP flow it has seen
    going out is let back in for thirty idle seconds - so the video coming
    back needs no rule of its own. A rule pointing the other way would let the
    assisted machine open connections to the technician's and would not let
    the technician open one at all. }
  Rule.Add('bidirectional', False);
  Rule.Add('sources', Sources);
  Rule.Add('destinations', Destinations);
  Rules := TJSONArray.Create;
  Rules.Add(Rule);
  Request := TJSONObject.Create;
  try
    Request.Add('name', AName);
    Request.Add('description', 'Created by LetsAssist');
    Request.Add('enabled', True);
    Request.Add('rules', Rules);
    Result := UTF8String(Request.AsJSON);
  finally
    Request.Free;
  end;
end;

{ The single group named by one end of a rule, as an answer writes it: an
  array of objects with an id. Empty unless there is exactly one. }
function LoneGroupId(APart: TJSONData): string;
begin
  Result := '';
  if not (APart is TJSONArray) or (TJSONArray(APart).Count <> 1) then
    Exit;
  if TJSONArray(APart).Items[0] is TJSONObject then
    Result := TJSONObject(TJSONArray(APart).Items[0]).Get('id', '');
end;

function TNetBirdApi.EnsurePolicy(const AName, ASourceGroupId,
  ADestinationGroupId: string): Boolean;
var
  Destination: string;
  Document: TJSONData;
  Existing: TJSONObject;
  Index: Integer;
  PolicyId: string;
  Response: UTF8String;
  Rule: TJSONObject;
  Rules: TJSONData;
  Source: string;
  Status: Integer;
begin
  Result := False;
  FLastError := '';
  FLastPolicyCorrected := False;
  PolicyId := '';
  Status := Call('GET', '/api/policies', '', Response);
  if Status <> 200 then
    Exit(FailedCall('list the policies', Status, Response));
  Document := nil;
  try
    try
      Document := GetJSON(string(Response));
    except
      on E: Exception do
      begin
        FLastError := 'NetBird answered with something that was not a list ' +
          'of policies';
        Exit;
      end;
    end;
    if Document is TJSONArray then
      for Index := 0 to TJSONArray(Document).Count - 1 do
      begin
        if not (TJSONArray(Document).Items[Index] is TJSONObject) then
          Continue;
        Existing := TJSONObject(TJSONArray(Document).Items[Index]);
        if Existing.Get('name', '') <> AName then
          Continue;
        PolicyId := Existing.Get('id', '');
        Rules := Existing.Find('rules');
        if not (Rules is TJSONArray) or (TJSONArray(Rules).Count <> 1) or
          not (TJSONArray(Rules).Items[0] is TJSONObject) then
        begin
          { More than one rule, or none: shaped by somebody who meant it. }
          Result := True;
          Exit;
        end;
        Rule := TJSONObject(TJSONArray(Rules).Items[0]);
        Source := LoneGroupId(Rule.Find('sources'));
        Destination := LoneGroupId(Rule.Find('destinations'));
        if (Source = ASourceGroupId) and
          (Destination = ADestinationGroupId) and
          not Rule.Get('bidirectional', False) and
          Rule.Get('enabled', False) then
        begin
          { Already right. }
          Result := True;
          Exit;
        end;
        if not (((Source = ADestinationGroupId) and
          (Destination = ASourceGroupId)) or
          ((Source = ASourceGroupId) and
          (Destination = ADestinationGroupId))) then
        begin
          { It runs between other groups than these two, so it is not this
            application's rule however it came to share the name. }
          Result := True;
          Exit;
        end;
        Break;
      end;
  finally
    Document.Free;
  end;

  if PolicyId <> '' then
  begin
    { Between these two groups and pointing the wrong way, or disabled, or
      both ways. Put right, because a rule that names the assisted group and
      does not restrain it is worse than no rule: it looks like a restriction
      and is not one. }
    Status := Call('PUT', '/api/policies/' + PolicyId,
      BuildPolicyBody(AName, ASourceGroupId, ADestinationGroupId), Response);
    if (Status <> 200) and (Status <> 201) then
      Exit(FailedCall('correct the policy ' + AName, Status, Response));
    FLastPolicyCorrected := True;
    Exit(True);
  end;

  Status := Call('POST', '/api/policies',
    BuildPolicyBody(AName, ASourceGroupId, ADestinationGroupId), Response);
  if (Status <> 200) and (Status <> 201) then
    Exit(FailedCall('create the policy ' + AName, Status, Response));
  Result := True;
end;

function TNetBirdApi.CreateSessionSetupKey(const AName, AGroupId: string;
  out AKey: string): Boolean;
var
  AutoGroups: TJSONArray;
  Body: UTF8String;
  Document: TJSONData;
  Request: TJSONObject;
  Response: UTF8String;
  Status: Integer;
begin
  Result := False;
  AKey := '';
  FLastError := '';
  FLastKeyId := '';
  AutoGroups := TJSONArray.Create;
  if AGroupId <> '' then
    AutoGroups.Add(AGroupId);
  Request := TJSONObject.Create;
  try
    Request.Add('name', AName);
    { one-off and a usage limit of one say the same thing twice, on purpose:
      the key is spent by the machine it was minted for and cannot be spent
      again by anyone who overhears it. }
    Request.Add('type', 'one-off');
    Request.Add('usage_limit', 1);
    Request.Add('expires_in', SESSION_KEY_LIFETIME_SECONDS);
    { The peer registered with it is removed by NetBird itself once it goes
      away, so a session leaves nothing behind in the account. }
    Request.Add('ephemeral', True);
    Request.Add('auto_groups', AutoGroups);
    Body := UTF8String(Request.AsJSON);
  finally
    Request.Free;
  end;
  Status := Call('POST', '/api/setup-keys', Body, Response);
  if (Status <> 200) and (Status <> 201) then
  begin
    FailedCall('create a setup key', Status, Response);
    ClearAnswer(Response);
    Exit;
  end;
  Document := nil;
  try
    try
      Document := GetJSON(string(Response));
    except
      on E: Exception do
      begin
        FLastError := 'NetBird answered the new key with something that was ' +
          'not a key';
        Exit;
      end;
    end;
    if Document is TJSONObject then
    begin
      AKey := TJSONObject(Document).Get('key', '');
      FLastKeyId := TJSONObject(Document).Get('id', '');
    end;
    Result := AKey <> '';
    if not Result then
      FLastError := 'NetBird created a setup key and did not return it';
  finally
    Document.Free;
    ClearAnswer(Response);
  end;
end;

function TNetBirdApi.DeleteSetupKey(const AKeyId: string): Boolean;
var
  Response: UTF8String;
  Status: Integer;
begin
  FLastError := '';
  if AKeyId = '' then
    Exit(True);
  Status := Call('DELETE', '/api/setup-keys/' + AKeyId, '', Response);
  { Gone already is the outcome that was wanted. }
  if (Status = 200) or (Status = 204) or (Status = 404) then
    Exit(True);
  Result := FailedCall('remove the setup key', Status, Response);
end;

function TNetBirdApi.FindOpenAccess(
  out AFinding: TOpenAccessFinding): Boolean;

  { In an answer, a rule's ends are objects with a name; in a request they are
    bare identifiers. This reads the answer form. }
  function MentionsEveryone(APart: TJSONData): Boolean;
  var
    Index: Integer;
    Member: TJSONObject;
  begin
    Result := False;
    if not (APart is TJSONArray) then
      Exit;
    for Index := 0 to TJSONArray(APart).Count - 1 do
      if TJSONArray(APart).Items[Index] is TJSONObject then
      begin
        Member := TJSONObject(TJSONArray(APart).Items[Index]);
        if LowerCase(Member.Get('name', '')) = 'all' then
          Exit(True);
      end;
  end;

var
  Document: TJSONData;
  Index: Integer;
  Policy: TJSONObject;
  Response: UTF8String;
  Rule: TJSONObject;
  RuleIndex: Integer;
  Rules: TJSONData;
  Status: Integer;
begin
  AFinding := Default(TOpenAccessFinding);
  Result := False;
  FLastError := '';
  Status := Call('GET', '/api/policies', '', Response);
  if Status <> 200 then
    Exit(FailedCall('list the policies', Status, Response));
  Document := nil;
  try
    try
      Document := GetJSON(string(Response));
    except
      on E: Exception do
      begin
        FLastError := 'NetBird answered with something that was not a list ' +
          'of policies';
        Exit;
      end;
    end;
    Result := True;
    if not (Document is TJSONArray) then
      Exit;
    for Index := 0 to TJSONArray(Document).Count - 1 do
    begin
      if not (TJSONArray(Document).Items[Index] is TJSONObject) then
        Continue;
      Policy := TJSONObject(TJSONArray(Document).Items[Index]);
      if not Policy.Get('enabled', False) then
        Continue;
      Rules := Policy.Find('rules');
      if not (Rules is TJSONArray) then
        Continue;
      for RuleIndex := 0 to TJSONArray(Rules).Count - 1 do
      begin
        if not (TJSONArray(Rules).Items[RuleIndex] is TJSONObject) then
          Continue;
        Rule := TJSONObject(TJSONArray(Rules).Items[RuleIndex]);
        if not Rule.Get('enabled', False) then
          Continue;
        if LowerCase(Rule.Get('action', '')) <> 'accept' then
          Continue;
        if MentionsEveryone(Rule.Find('sources')) and
          MentionsEveryone(Rule.Find('destinations')) then
        begin
          AFinding.Found := True;
          AFinding.PolicyName := Policy.Get('name', '');
          Exit;
        end;
      end;
    end;
  finally
    Document.Free;
  end;
end;

end.
