unit LetsAssistAdmissionSession;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, LetsAssistCrypto, LetsAssistAdmission;

const
  PUBLIC_DIAL_ANSWER_TIMEOUT_MS = 45000;
  DIAL_ANSWER_TIMEOUT_MS = 20000;

type
  TEndpointEnvelopeResult=(eerOther,eerUnsealed,eerUnauthenticated,eerAccepted);
  { Admission lifetime extracted from MainForm's public dial, OpenAdmission,
    HandleAdmissionEnvelope and AbandonAdmission. The UI or worker owns this
    object on one thread; the existing exchange still owns the protocol.

    Releasing a completed exchange deliberately retains its session key:
    Windows releases it before the network credential/overlay offer arrives.
    Reset is the boundary between attempts and destroys both. }
  TAdmissionSession = class
  private
    FExchange: TAdmissionExchange;
    FKey: TBytes;
    FBinding:string;
    FAnswerDeadline, FAuthenticationDeadline: QWord;
    FAuthenticationTimeout: Cardinal;
  public
    destructor Destroy; override;
    procedure BeginAssistant(Crypto: TOpaqueCryptoLibrary;
      const LocalName: UTF8String; NowTick: QWord;
      AnswerTimeout: Cardinal = PUBLIC_DIAL_ANSWER_TIMEOUT_MS;
      AuthenticationTimeout: Cardinal = 0);
    function OpenReceiver(Crypto: TOpaqueCryptoLibrary;
      const LocalName: UTF8String; const Binding, Password: string;
      out Envelope: UTF8String): Boolean;
    function Accept(const Envelope: UTF8String; const Binding: string;
      out Reply: UTF8String): TAdmissionStep;
    function SupplyPassword(const Password: string; NowTick: QWord;
      out Envelope: UTF8String): Boolean;
    function AnswerExpired(NowTick: QWord): Boolean;
    function AuthenticationExpired(NowTick: QWord): Boolean;
    function OpenEndpoint(Crypto:TOpaqueCryptoLibrary;const Envelope:UTF8String;
      const Binding:string;out Payload:UTF8String):TEndpointEnvelopeResult;
    procedure StopWaiting;
    procedure ReleaseExchange;
    procedure ClearKey;
    procedure Reset;
    property Binding:string read FBinding;
    property Exchange: TAdmissionExchange read FExchange;
    property SessionKey: TBytes read FKey;
    property AnswerDeadline: QWord read FAnswerDeadline;
  end;

implementation
uses LetsAssistPublicRendezvousCodec;

destructor TAdmissionSession.Destroy;
begin
  Reset;
  inherited Destroy;
end;

procedure TAdmissionSession.BeginAssistant(Crypto: TOpaqueCryptoLibrary;
  const LocalName: UTF8String; NowTick: QWord; AnswerTimeout: Cardinal;
  AuthenticationTimeout: Cardinal);
begin
  Reset;
  if AnswerTimeout = 0 then
    raise EAdmission.Create('An admission needs an answer timeout');
  FExchange := TAdmissionExchange.Create(Crypto, adAssistant, LocalName);
  FAnswerDeadline := NowTick + AnswerTimeout;
  FAuthenticationTimeout := AuthenticationTimeout;
end;

function TAdmissionSession.OpenReceiver(Crypto: TOpaqueCryptoLibrary;
  const LocalName: UTF8String; const Binding, Password: string;
  out Envelope: UTF8String): Boolean;
begin
  Reset;
  FExchange := TAdmissionExchange.Create(Crypto, adReceiver, LocalName);
  FExchange.BindTransport(Binding);FBinding:=Binding;
  Result := FExchange.Open(Password, Envelope);
end;

function TAdmissionSession.Accept(const Envelope: UTF8String;
  const Binding: string; out Reply: UTF8String): TAdmissionStep;
begin
  Reply := '';
  if not Assigned(FExchange) then
    raise EAdmission.Create('There is no admission exchange');
  FExchange.BindTransport(Binding);FBinding:=Binding;
  Result := FExchange.Accept(Envelope, Reply);
  case Result of
    adsAwaitingPassword:
      { The peer answered. Time spent typing is not an unanswered dial. }
      StopWaiting;
    adsGranted:
      begin
        StopWaiting;
        ClearKey;
        FKey := FExchange.SessionKey;
      end;
    adsRefused, adsFailed:
      begin
        StopWaiting;
        ClearKey;
      end;
  end;
end;

function TAdmissionSession.SupplyPassword(const Password: string;
  NowTick: QWord; out Envelope: UTF8String): Boolean;
begin
  Envelope := '';
  if not Assigned(FExchange) then
    Exit(False);
  Result := FExchange.SupplyPassword(Password, Envelope);
  if Result and (FAuthenticationTimeout > 0) then
    FAuthenticationDeadline := NowTick + FAuthenticationTimeout;
end;

function TAdmissionSession.AnswerExpired(NowTick: QWord): Boolean;
begin
  Result := (FAnswerDeadline <> 0) and (NowTick >= FAnswerDeadline);
end;

function TAdmissionSession.AuthenticationExpired(NowTick: QWord): Boolean;
begin
  Result := (FAuthenticationDeadline <> 0) and
    (NowTick >= FAuthenticationDeadline);
end;

function TAdmissionSession.OpenEndpoint(Crypto:TOpaqueCryptoLibrary;
  const Envelope:UTF8String;const Binding:string;out Payload:UTF8String):TEndpointEnvelopeResult;
begin
  Payload:='';
  if (Copy(Envelope,1,8)='address ') or (Copy(Envelope,1,8)='overlay ') then Exit(eerUnsealed);
  if Copy(Envelope,1,7)<>'sealed ' then Exit(eerOther);
  Result:=eerUnauthenticated;
  if (Length(FKey)=0) or (Binding='') or (Binding<>FBinding) then Exit;
  try Payload:=OpenPublicPayload(Crypto,FKey,Envelope);except Exit;end;
  if (Copy(Payload,1,8)<>'address ') and (Copy(Payload,1,8)<>'overlay ') then begin
    Payload:='';Exit;
  end;
  Result:=eerAccepted;
end;

procedure TAdmissionSession.StopWaiting;
begin
  FAnswerDeadline := 0;
  FAuthenticationDeadline := 0;
end;

procedure TAdmissionSession.ReleaseExchange;
begin
  StopWaiting;
  FreeAndNil(FExchange);
end;

procedure TAdmissionSession.ClearKey;
begin
  SecureClearBytes(FKey);
end;

procedure TAdmissionSession.Reset;
begin
  ReleaseExchange;
  ClearKey;
  FAuthenticationTimeout := 0;FBinding:='';
end;

end.
