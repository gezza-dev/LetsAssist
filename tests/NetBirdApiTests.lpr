program NetBirdApiTests;

{$mode objfpc}{$H+}

{ The NetBird API without NetBird.

  What matters here is not that a request can be sent - WinHTTP can do that -
  but that the right one is sent. A setup key minted without ephemeral, or
  with a usage limit above one, or without its group, is a key that works
  perfectly and leaves the technician's network open to whoever telephoned;
  nothing in a successful session would look any different. So the stand-in
  below keeps every request and the test reads them. }

uses
  fpjson,
  jsonparser,
  LetsAssistHttpIntf,
  LetsAssistNetBirdApi,
  SysUtils;

type
  TRecordedCall = record
    Method: string;
    Url: string;
    Headers: string;
    Body: UTF8String;
  end;

  { Answers from a script, in order, and remembers what it was asked. }
  TStandInHttp = class(TInterfacedObject, IHttpClient)
  private
    FCalls: array of TRecordedCall;
    FFailure: string;
    FReplies: array of UTF8String;
    FServed: Integer;
    FStatuses: array of Integer;
  public
    procedure Reply(AStatus: Integer; const ABody: UTF8String);
    function Send(const AMethod, AUrl, AHeaders: string;
      const ABody: UTF8String; out AResponse: UTF8String): Integer;
    function LastError: string;
    function CallCount: Integer;
    function Call(AIndex: Integer): TRecordedCall;
    property Failure: string read FFailure write FFailure;
  end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure Reply(AStandIn: TStandInHttp; AStatus: Integer;
  const ABody: UTF8String);
begin
  AStandIn.Reply(AStatus, ABody);
end;

procedure TStandInHttp.Reply(AStatus: Integer; const ABody: UTF8String);
begin
  SetLength(FStatuses, Length(FStatuses) + 1);
  FStatuses[High(FStatuses)] := AStatus;
  SetLength(FReplies, Length(FReplies) + 1);
  FReplies[High(FReplies)] := ABody;
end;

function TStandInHttp.Send(const AMethod, AUrl, AHeaders: string;
  const ABody: UTF8String; out AResponse: UTF8String): Integer;
begin
  SetLength(FCalls, Length(FCalls) + 1);
  FCalls[High(FCalls)].Method := AMethod;
  FCalls[High(FCalls)].Url := AUrl;
  FCalls[High(FCalls)].Headers := AHeaders;
  FCalls[High(FCalls)].Body := ABody;
  AResponse := '';
  if FServed > High(FStatuses) then
    raise Exception.Create('The stand-in was asked for more than it was ' +
      'given: ' + AMethod + ' ' + AUrl);
  Result := FStatuses[FServed];
  AResponse := FReplies[FServed];
  Inc(FServed);
end;

function TStandInHttp.LastError: string;
begin
  Result := FFailure;
end;

function TStandInHttp.CallCount: Integer;
begin
  Result := Length(FCalls);
end;

function TStandInHttp.Call(AIndex: Integer): TRecordedCall;
begin
  Result := FCalls[AIndex];
end;

{ A JSON body read back as the object it is, so a test says "usage_limit is
  one" rather than matching text. }
function BodyObject(const ABody: UTF8String): TJSONObject;
var
  Document: TJSONData;
begin
  Document := GetJSON(string(ABody));
  if not (Document is TJSONObject) then
  begin
    Document.Free;
    raise Exception.Create('The request body was not a JSON object: ' +
      string(ABody));
  end;
  Result := TJSONObject(Document);
end;

procedure RunBaseUrl;
begin
  Check(NetBirdApiBaseUrl('') = 'https://api.netbird.io',
    'An empty management server did not mean the NetBird cloud');
  Check(NetBirdApiBaseUrl('https://netbird.example.com') =
    'https://netbird.example.com', 'A management server was not kept');
  { A trailing slash and a path built from it would give //api/users. }
  Check(NetBirdApiBaseUrl('https://netbird.example.com/') =
    'https://netbird.example.com', 'A trailing slash was not trimmed');
  Check(NetBirdApiBaseUrl('  https://netbird.example.com  ') =
    'https://netbird.example.com', 'Surrounding spaces were not trimmed');
  WriteLn('API address: OK');
end;

procedure RunCheckToken;
var
  Api: TNetBirdApi;
  Http: TStandInHttp;
  Standing: TTokenStanding;
begin
  { An administrator token: it can see the keys and read the account. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[{"id":"k1","name":"old","valid":true}]');
  Http.Reply(200, '[{"id":"a1","domain":"letsassist.net",' +
    '"domain_category":"private"}]');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.CheckToken(Standing), 'A good token was not accepted: ' +
      Api.LastError);
    Check(Standing.Usable, 'A good token was not usable');
    Check(Standing.MayMint, 'An administrator token was not allowed to mint');
    Check(Standing.Account = 'letsassist.net', 'The account was read as ' +
      Standing.Account);
    { Asked of the resource a session is minted from. NetBird refuses a
      personal access token at /api/users/current outright, so asking who the
      token belongs to reports every token as broken - which is what the first
      version of this did, against a real administrator token. }
    Check(Http.Call(0).Url = 'https://api.netbird.io/api/setup-keys',
      'The token was checked at ' + Http.Call(0).Url);
    { NetBird's own description: "Enter the token with the Token prefix". }
    Check(Pos('Authorization: Token nbp_secret', Http.Call(0).Headers) > 0,
      'The token did not travel as NetBird asks: ' + Http.Call(0).Headers);
  finally
    Api.Free;
  end;

  { A token that can see the keys and not the account will fail at the moment
    it matters, and says so now instead. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[]');
  Http.Reply(403, '{"message":"permission denied","code":403}');
  Api := TNetBirdApi.Create(Http, '', 'nbp_limited');
  try
    Check(Api.CheckToken(Standing), 'A limited token was rejected outright');
    Check(Standing.Usable, 'A limited token was not usable at all');
    Check(not Standing.MayMint, 'A limited token was said to be able to mint');
  finally
    Api.Free;
  end;

  Http := TStandInHttp.Create;
  Http.Reply(401, '{"message":"token invalid"}');
  Api := TNetBirdApi.Create(Http, '', 'nbp_wrong');
  try
    Check(not Api.CheckToken(Standing), 'A refused token was accepted');
    Check(Pos('refused the token', Api.LastError) > 0,
      'A refused token was reported as: ' + Api.LastError);
  finally
    Api.Free;
  end;

  { Unreachable is not refused, and the difference is what a person needs to
    know: one is a wrong token, the other is a network. }
  Http := TStandInHttp.Create;
  Http.Failure := 'WinHTTP connect failed';
  Http.Reply(0, '');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(not Api.CheckToken(Standing), 'An unreachable NetBird was ' +
      'treated as an answer');
    Check(Pos('could not be reached', Api.LastError) > 0,
      'An unreachable NetBird was reported as: ' + Api.LastError);
  finally
    Api.Free;
  end;
  WriteLn('Token standing: OK');
end;

procedure RunGroups;
var
  Api: TNetBirdApi;
  Body: TJSONObject;
  GroupId: string;
  Http: TStandInHttp;
begin
  { Already there: found, and nothing created. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[{"id":"g1","name":"All"},' +
    '{"id":"g7","name":"letsassist-assisted"}]');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.EnsureGroup(LETSASSIST_ASSISTED_GROUP, GroupId),
      'An existing group was not found: ' + Api.LastError);
    Check(GroupId = 'g7', 'The existing group was read as ' + GroupId);
    Check(Http.CallCount = 1, 'An existing group was created again');
  finally
    Api.Free;
  end;

  { Missing: created, once, with its name. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[{"id":"g1","name":"All"}]');
  Http.Reply(200, '{"id":"g9","name":"letsassist-assisted","peers_count":0}');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.EnsureGroup(LETSASSIST_ASSISTED_GROUP, GroupId),
      'A missing group was not created: ' + Api.LastError);
    Check(GroupId = 'g9', 'The created group was read as ' + GroupId);
    Check(Http.CallCount = 2, 'Creating a group took ' +
      IntToStr(Http.CallCount) + ' calls');
    Check(Http.Call(1).Method = 'POST', 'A group was created with ' +
      Http.Call(1).Method);
    Body := BodyObject(Http.Call(1).Body);
    try
      Check(Body.Get('name', '') = LETSASSIST_ASSISTED_GROUP,
        'The group was created under another name');
    finally
      Body.Free;
    end;
  finally
    Api.Free;
  end;
  WriteLn('Groups: OK');
end;

procedure RunPolicy;
var
  Api: TNetBirdApi;
  Body: TJSONObject;
  Http: TStandInHttp;
  Rule: TJSONObject;
  Rules: TJSONData;
begin
  { Shaped by somebody who meant it - it runs between other groups - so it is
    left exactly as it is, whatever it shares with this one but the name. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[{"id":"p1","name":"letsassist","enabled":true,"rules":[' +
    '{"id":"r1","name":"letsassist","enabled":true,"action":"accept",' +
    '"bidirectional":false,"sources":[{"id":"other","name":"Servers"}],' +
    '"destinations":[{"id":"g8","name":"letsassist-assisted"}]}]}]');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.EnsurePolicy('letsassist', 'g7', 'g8'),
      'An existing policy was reported as a failure: ' + Api.LastError);
    Check(Http.CallCount = 1, 'Somebody else''s rule was written over');
    Check(not Api.LastPolicyCorrected, 'Somebody else''s rule was corrected');
  finally
    Api.Free;
  end;

  { Already right: read and left alone. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[{"id":"p1","name":"letsassist","enabled":true,"rules":[' +
    '{"id":"r1","name":"letsassist","enabled":true,"action":"accept",' +
    '"bidirectional":false,"sources":[{"id":"g7","name":"tech"}],' +
    '"destinations":[{"id":"g8","name":"assisted"}]}]}]');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.EnsurePolicy('letsassist', 'g7', 'g8'),
      'A correct policy was reported as a failure: ' + Api.LastError);
    Check(Http.CallCount = 1, 'A correct policy was written again');
    Check(not Api.LastPolicyCorrected, 'A correct policy was called wrong');
  finally
    Api.Free;
  end;

  { Between these same two groups and pointing the wrong way. This is what
    0.3.146 wrote into a real account: a rule that names the assisted group,
    looks like a restriction, and lets the assisted machine call the
    technician while forbidding the call the session actually makes. It is
    turned round rather than left, because it is this application's own. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[{"id":"p1","name":"letsassist","enabled":true,"rules":[' +
    '{"id":"r1","name":"letsassist","enabled":true,"action":"accept",' +
    '"bidirectional":false,"sources":[{"id":"g8","name":"assisted"}],' +
    '"destinations":[{"id":"g7","name":"tech"}]}]}]');
  Http.Reply(200, '{"id":"p1","name":"letsassist"}');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.EnsurePolicy('letsassist', 'g7', 'g8'),
      'A backwards policy was not corrected: ' + Api.LastError);
    Check(Api.LastPolicyCorrected, 'A backwards policy was left as it was');
    Check(Http.Call(1).Method = 'PUT', 'A policy was corrected with ' +
      Http.Call(1).Method);
    Check(Http.Call(1).Url = 'https://api.netbird.io/api/policies/p1',
      'A policy was corrected at ' + Http.Call(1).Url);
    Body := BodyObject(Http.Call(1).Body);
    try
      Rule := TJSONObject(TJSONArray(Body.Find('rules')).Items[0]);
      Check(TJSONArray(Rule.Find('sources')).Items[0].AsString = 'g7',
        'The corrected rule still does not come from the technician group');
      Check(TJSONArray(Rule.Find('destinations')).Items[0].AsString = 'g8',
        'The corrected rule still does not go to the assisted group');
    finally
      Body.Free;
    end;
  finally
    Api.Free;
  end;

  Http := TStandInHttp.Create;
  Http.Reply(200, '[]');
  Http.Reply(201, '{"id":"p2","name":"letsassist"}');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.EnsurePolicy('letsassist', 'g7', 'g8'),
      'A missing policy was not created: ' + Api.LastError);
    Body := BodyObject(Http.Call(1).Body);
    try
      Check(Body.Get('enabled', False), 'The policy was created disabled');
      Rules := Body.Find('rules');
      Check((Rules is TJSONArray) and (TJSONArray(Rules).Count = 1),
        'The policy was created without exactly one rule');
      Rule := TJSONObject(TJSONArray(Rules).Items[0]);
      Check(Rule.Get('action', '') = 'accept', 'The rule does not accept');
      { The whole point of the rule. Bidirectional would let the assisted
        machine open connections to the technician's, which is what this is
        meant to prevent; the video coming back needs no rule of its own,
        because NetBird's filter keeps connection state. }
      Check(not Rule.Get('bidirectional', True),
        'The rule was created in both directions');
      { And this way round. The technician dials the assisted machine: a rule
        the other way would forbid the only connection a session makes. }
      Check((Rule.Find('sources') is TJSONArray) and
        (TJSONArray(Rule.Find('sources')).Items[0].AsString = 'g7'),
        'The rule does not come from the technician group');
      Check((Rule.Find('destinations') is TJSONArray) and
        (TJSONArray(Rule.Find('destinations')).Items[0].AsString = 'g8'),
        'The rule does not go to the assisted group');
    finally
      Body.Free;
    end;
  finally
    Api.Free;
  end;
  WriteLn('Policy: OK');
end;

procedure RunSetupKey;
var
  Api: TNetBirdApi;
  Body: TJSONObject;
  Groups: TJSONData;
  Http: TStandInHttp;
  Key: string;
begin
  Http := TStandInHttp.Create;
  Http.Reply(201, '{"id":"k1","key":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",' +
    '"name":"letsassist session","type":"one-off","ephemeral":true,' +
    '"valid":true}');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.CreateSessionSetupKey('letsassist session', 'g7', Key),
      'A setup key was not created: ' + Api.LastError);
    Check(Key = 'AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE',
      'The minted key was read as ' + Key);
    Check(Http.Call(0).Url = 'https://api.netbird.io/api/setup-keys',
      'The key was asked for at ' + Http.Call(0).Url);
    Body := BodyObject(Http.Call(0).Body);
    try
      { Each of these on its own is what keeps a session's key from becoming
        a way into the network afterwards. }
      Check(Body.Get('type', '') = 'one-off',
        'The key was not minted for a single use');
      Check(Body.Get('usage_limit', 0) = 1,
        'The key was minted with a usage limit of ' +
        IntToStr(Body.Get('usage_limit', 0)));
      Check(Body.Get('ephemeral', False),
        'The key was not minted ephemeral, so its peer would outlive the ' +
        'session');
      Check(Body.Get('expires_in', 0) = SESSION_KEY_LIFETIME_SECONDS,
        'The key was minted with the wrong lifetime');
      Groups := Body.Find('auto_groups');
      Check((Groups is TJSONArray) and (TJSONArray(Groups).Count = 1) and
        (TJSONArray(Groups).Items[0].AsString = 'g7'),
        'The key does not put its peer in the assisted group');
    finally
      Body.Free;
    end;
  finally
    Api.Free;
  end;

  { The identifier comes back with the key, because removing it afterwards is
    the difference between a session that leaves nothing and one that leaves a
    row in the dashboard every time. }
  Http := TStandInHttp.Create;
  Http.Reply(201, '{"id":"k1","key":"AAAA","name":"x"}');
  Http.Reply(200, '');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.CreateSessionSetupKey('x', 'g7', Key), 'No key: ' +
      Api.LastError);
    Check(Api.LastKeyId = 'k1', 'The key identifier was read as ' +
      Api.LastKeyId);
    Check(Api.DeleteSetupKey(Api.LastKeyId), 'A key could not be removed: ' +
      Api.LastError);
    Check(Http.Call(1).Method = 'DELETE', 'A key was removed with ' +
      Http.Call(1).Method);
    Check(Http.Call(1).Url = 'https://api.netbird.io/api/setup-keys/k1',
      'A key was removed at ' + Http.Call(1).Url);
  finally
    Api.Free;
  end;

  { A key that is already gone is the outcome that was wanted, not a fault to
    report at the end of a session. }
  Http := TStandInHttp.Create;
  Http.Reply(404, '{"message":"not found"}');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.DeleteSetupKey('k404'),
      'Removing a key that was already gone was reported as a failure');
  finally
    Api.Free;
  end;

  { An ordinary user's token reaches here and is refused, and the reason has
    to name the cause rather than the status code. }
  Http := TStandInHttp.Create;
  Http.Reply(403, '{"message":"forbidden"}');
  Api := TNetBirdApi.Create(Http, '', 'nbp_reader');
  try
    Check(not Api.CreateSessionSetupKey('letsassist session', 'g7', Key),
      'A forbidden key was reported as minted');
    Check(Key = '', 'A refusal still produced a key');
    Check(Pos('administrator token', Api.LastError) > 0,
      'A forbidden mint was reported as: ' + Api.LastError);
  finally
    Api.Free;
  end;
  WriteLn('Session setup key: OK');
end;

procedure RunOpenAccess;
var
  Api: TNetBirdApi;
  Finding: TOpenAccessFinding;
  Http: TStandInHttp;
begin
  { NetBird installs this rule in every new account, and while it is on it is
    what decides who may reach whom - not anything LetsAssist adds. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[{"id":"p1","name":"Default","enabled":true,"rules":[' +
    '{"id":"r1","name":"Default","enabled":true,"action":"accept",' +
    '"bidirectional":true,"sources":[{"id":"g1","name":"All"}],' +
    '"destinations":[{"id":"g1","name":"All"}]}]}]');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.FindOpenAccess(Finding), 'The policies could not be read: ' +
      Api.LastError);
    Check(Finding.Found, 'An account-wide open rule was not noticed');
    Check(Finding.PolicyName = 'Default', 'The open rule was named ' +
      Finding.PolicyName);
  finally
    Api.Free;
  end;

  { Turned off, and a rule between two named groups: nothing to report. }
  Http := TStandInHttp.Create;
  Http.Reply(200, '[{"id":"p1","name":"Default","enabled":false,"rules":[' +
    '{"id":"r1","name":"Default","enabled":true,"action":"accept",' +
    '"sources":[{"id":"g1","name":"All"}],' +
    '"destinations":[{"id":"g1","name":"All"}]}]},' +
    '{"id":"p2","name":"letsassist","enabled":true,"rules":[' +
    '{"id":"r2","name":"letsassist","enabled":true,"action":"accept",' +
    '"sources":[{"id":"g7","name":"letsassist-assisted"}],' +
    '"destinations":[{"id":"g8","name":"letsassist-technicians"}]}]}]');
  Api := TNetBirdApi.Create(Http, '', 'nbp_secret');
  try
    Check(Api.FindOpenAccess(Finding), 'The policies could not be read: ' +
      Api.LastError);
    Check(not Finding.Found,
      'A disabled rule was reported as open access, through ' +
      Finding.PolicyName);
  finally
    Api.Free;
  end;
  WriteLn('Open access reporting: OK');
end;

begin
  try
    RunBaseUrl;
    RunCheckToken;
    RunGroups;
    RunPolicy;
    RunSetupKey;
    RunOpenAccess;
    WriteLn('LetsAssist NetBird API tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
