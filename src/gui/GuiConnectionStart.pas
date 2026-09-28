Unit GuiConnectionStart;
{$mode objfpc}{$H+}

Interface

Uses SysUtils, LetsAssistSession, LetsAssistEndpoint, LetsAssistIdentityDial,
LetsAssistStrings;

Type
  EConnectionStartRejected = Class(Exception);
    TConnectionAvailability = Record
      HasSession, ProxyBlocked, LookupPending, OperationPending, Closing: Boolean;
      State: TSessionState;
    End;
    TConnectionPlan = Record
      Target: string;
      Kind: TRemoteTargetKind;
      Endpoint: TRemoteEndpoint;
    End;
    TConnectionStartAction = (csaSuspendReceiver,csaPrepare,csaRemember,csaAddress,csaIdentity);
    TConnectionStartEvent = Function (Action:TConnectionStartAction;
                                      Const Plan:TConnectionPlan): Boolean Of object;
    Function ConnectionAvailable(Const A:TConnectionAvailability): Boolean;
    Function PrepareConnection(Const Text,LocalID:String;Const A:TConnectionAvailability;
                               out Plan:TConnectionPlan;out Problem:String): Boolean;
    Function LanLookupAllowed(Const A:TConnectionAvailability;ProxySelected:Boolean): Boolean;
    Function LanAdvertisementAllowed(Const A:TConnectionAvailability;ProxySelected,AssistantRole:
                                     Boolean): Boolean;
    Procedure StartConnection(Const Plan:TConnectionPlan;Action:TConnectionStartEvent);

    Implementation

    Uses LetsAssistRendezvousClient, LetsAssistListeningPort;
    Function ConnectionAvailable(Const A:TConnectionAvailability): Boolean;
    Begin
      Result := A.HasSession And Not (A.ProxyBlocked Or A.LookupPending Or
                A.OperationPending Or A.Closing) And (A.State In [ssIdle,ssListening,ssFailed]);
    End;
    Function LanLookupAllowed(Const A:TConnectionAvailability;ProxySelected:Boolean): Boolean;
    Begin
      Result := A.HasSession And Not (A.Closing Or A.ProxyBlocked Or ProxySelected Or
                A.OperationPending) And (A.State In [ssIdle,ssListening,ssFailed]);
    End;
    Function LanAdvertisementAllowed(Const A:TConnectionAvailability;ProxySelected,AssistantRole:
                                     Boolean): Boolean;
    Begin
      Result := LanLookupAllowed(A,ProxySelected) And Not A.LookupPending And
                Not AssistantRole And (A.State=ssListening);
    End;
    Function PrepareConnection(Const Text,LocalID:String;Const A:TConnectionAvailability;
                               out Plan:TConnectionPlan;out Problem:String): Boolean;
    Begin
      Result := False;
      Plan := Default(TConnectionPlan);
      Problem := '';
      If A.ProxyBlocked Then Problem := StrApplyProxyBeforeConnect
      Else If A.LookupPending Then Problem := StrLanLookupInProgress
      Else If A.Closing Or A.OperationPending Or Not (A.State In [ssIdle,ssListening,ssFailed]) Then
             Problem := StrSessionAlreadyRunning
      Else If Not A.HasSession Then Problem := 'MsQuic transport is not available';
      If Problem<>'' Then Exit;
      Plan.Target := Trim(Text);
      Plan.Kind := ClassifyRemoteTarget(Plan.Target);
      Case Plan.Kind Of
        rtkEmpty: Problem := StrEnterRemoteId;
        rtkLegacyIdentity: Problem := StrLegacyRemoteId;
        rtkIdentity: If DigitsOnly(Plan.Target)=DigitsOnly(LocalID) Then Problem :=
                                                                                 StrOwnNumberDialled
        ;
        rtkAddress:
                    Try
                      Plan.Endpoint := ParseRemoteEndpoint(Plan.Target,DEFAULT_LETSASSIST_PORT);
                    Except
                      on E: EEndpointError Do Problem := E.Message;
      End;
    End;
    Result := Problem='';
  End;
Procedure StartConnection(Const Plan:TConnectionPlan;Action:TConnectionStartEvent);
Begin
  { Validation precedes every mutation, including suspension of the listener. }
  If Not Action(csaSuspendReceiver,Plan) Then Exit;
  If Not Action(csaPrepare,Plan) Then Exit;
  If Not Action(csaRemember,Plan) Then Exit;
  If Plan.Kind=rtkAddress Then Action(csaAddress,Plan)
  Else Action(csaIdentity,Plan);
End;
End.
