Unit GuiInternetController;
{$mode objfpc}{$H+}

Interface

Uses SysUtils,LetsAssistSession,LetsAssistInternetSession,LetsAssistPublicReceiver;

Type
  TInternetUiText = Procedure (Const Text:String) Of object;
  TInternetUiStatus = Procedure (Const Text:String;Hold:Boolean) Of object;
  TInternetUiNotify = Procedure  Of object;
  TInternetUiConnect = Procedure (Const Host:String;Port:Word;Overlay:Boolean) Of object;
  TInternetUiEnded = Procedure (Dialed:Boolean) Of object;

{ Owner-thread bridge. Workers own networking; the same driver owns handoff,
    one-shot QUIC launch, cancellation, deferred dialing and cleanup on both OSes. }
  TInternetController = Class
    Private
      FAssistant: TInternetSession;
      FReceiver: TPublicReceiverSession;
      FDialed,FPolling: Boolean;
      FTarget,FAdmittedPassword,FLastDetail,FReceiverDetail,FPendingTarget: string;
      FNextReceiver: QWord;
      Procedure PollAssistant(State:TSessionState);
      Procedure PollReceiver(State:TSessionState;Const Shell:String;Closing:Boolean);
    Public
      OnLog,OnRetryTarget: TInternetUiText;
      OnStatus: TInternetUiStatus;
      OnPassword,OnIdentityLost: TInternetUiNotify;
      OnConnect: TInternetUiConnect;
      OnEnded: TInternetUiEnded;
      destructor Destroy;
      override;
      Procedure Start(Worker:TInternetSession;Const Target:String);
      Procedure Listen(Worker:TPublicReceiverSession);
      Function SuspendReceiver(Const Target:String=''): Boolean;
      Procedure Cancel(Const Failure:String='');
      Procedure CancelReceiver;
      Procedure Poll(State:TSessionState;Const Shell:String;Closing:Boolean);
      Procedure SessionChanged(State:TSessionState;AssistantRole:Boolean;Const Detail:String);
      Procedure MarkActive;
      Function SupplyPassword(Const Password:String): Boolean;
      Function TakeAdmittedPassword: string;
      Function PasswordRequested: Boolean;
      Function ReceiverBusy: Boolean;
      Function RendezvousReady: Boolean;
      Function CurrentStatus(State:TSessionState;Const Shell:String): string;
      Function CanListen(ANow:QWord): Boolean;
      Function Pending: Boolean;
      Function CleanupPending: Boolean;
      property Assistant: TInternetSession read FAssistant;
      property Receiver: TPublicReceiverSession read FReceiver;
      property Dialed: Boolean read FDialed;
      property PendingTarget: string read FPendingTarget;
  End;

Implementation

Uses LetsAssistCrypto,LetsAssistStrings,GuiConnectionStart;
destructor TInternetController.Destroy;
Begin
  Cancel;
  FreeAndNil(FAssistant);
  FreeAndNil(FReceiver);
  SecureClearString(FAdmittedPassword);
  inherited Destroy;
End;
Procedure TInternetController.Start(Worker:TInternetSession;Const Target:String);
Begin
  If Assigned(FAssistant) Then
    Begin
      Worker.Free;
      raise Exception.Create(StrSessionAlreadyRunning);
    End;
  FAssistant := Worker;
  FTarget := Target;
  FDialed := False;
  FLastDetail := '';
  SecureClearString(FAdmittedPassword);
End;
Procedure TInternetController.Listen(Worker:TPublicReceiverSession);
Begin
  If Assigned(FReceiver) Then
    Begin
      Worker.Free;
      raise Exception.Create(StrSessionAlreadyRunning);
    End;
  FReceiver := Worker;
  FReceiverDetail := '';
End;
Function TInternetController.SuspendReceiver(Const Target:String): Boolean;
Begin
  Result := Not Assigned(FReceiver);
  If Result Then Exit;
  If Not FReceiver.TryCancelIdle Then raise EConnectionStartRejected.Create(StrSessionAlreadyRunning
    );
  FPendingTarget := Target;
End;
Procedure TInternetController.CancelReceiver;
Begin
  FPendingTarget := '';
  If Assigned(FReceiver) Then FReceiver.Cancel;
End;
Procedure TInternetController.Cancel(Const Failure:String);
Begin
  If Assigned(FAssistant) Then FAssistant.Cancel(Failure);
  CancelReceiver;
  SecureClearString(FAdmittedPassword);
End;
Procedure TInternetController.SessionChanged(State:TSessionState;AssistantRole:Boolean;Const Detail:
                                             String);
Begin
  If Assigned(FReceiver) Then
    Begin
      If Not AssistantRole And (State In [ssConnecting,ssNegotiating,ssAwaitingPassword,
         ssAuthenticating,ssAwaitingConsent,ssReady]) Then FReceiver.MarkSessionUnderway;
      If State In [ssIdle,ssFailed,ssDisconnecting] Then FReceiver.Cancel;
    End;
  If (State In [ssIdle,ssFailed]) And Assigned(FAssistant) And FDialed Then FAssistant.Cancel(Detail
    );
End;
Procedure TInternetController.MarkActive;
Begin
  If Assigned(FAssistant) Then FAssistant.MarkSessionActive;
End;
Function TInternetController.SupplyPassword(Const Password:String): Boolean;
Begin
  Result := Assigned(FAssistant) And Not FDialed And FAssistant.SupplyPassword(Password);
  If Result Then
    Begin
      SecureClearString(FAdmittedPassword);
      FAdmittedPassword := Password;
    End;
End;
Function TInternetController.TakeAdmittedPassword: string;
Begin
  Result := FAdmittedPassword;
  FAdmittedPassword := '';
End;
Function TInternetController.PasswordRequested: Boolean;

Var Detail,Path: string;
  Port: Word;
Begin
  Result := Assigned(FAssistant) And Not FDialed And
            (FAssistant.Snapshot(Detail,Path,Port)=misPassword);
End;
Function TInternetController.ReceiverBusy: Boolean;
Begin
  Result := Assigned(FReceiver) And FReceiver.Busy;
End;
Function TInternetController.RendezvousReady: Boolean;
Begin
  Result := (Assigned(FAssistant) And FAssistant.RendezvousReady) Or
            (Assigned(FReceiver) And FReceiver.RendezvousReady);
End;
Function TInternetController.CanListen(ANow:QWord): Boolean;
Begin
  Result := Not Assigned(FReceiver) And Not Assigned(FAssistant) And
            (FPendingTarget='') And (ANow>=FNextReceiver);
End;
Function TInternetController.CleanupPending: Boolean;
Begin
  Result := Assigned(FAssistant) Or ReceiverBusy;
End;
Function TInternetController.Pending: Boolean;
Begin
  Result := Assigned(FAssistant) Or Assigned(FReceiver);
End;
Function TInternetController.CurrentStatus(State:TSessionState;Const Shell:String): string;

Var S: TInternetState;
  R: TPublicReceiverState;
  Detail,Path,Host: string;
  Port: Word;
  Overlay: Boolean;
Begin
  Result := Shell;
  If State=ssReady Then Exit;
  If Assigned(FAssistant) Then
    Begin
      S := FAssistant.Snapshot(Detail,Path,Port);
      Case S Of
        misLookingUp: Result := Format(StrLookingForComputer,[FTarget]);
        misPassword: Result := StrPasswordPromptForRemote;
        misAuthenticating: Result := StrCheckingPassword;
        misPreparing: Result := StrPreparingPrivateNetwork;
        misPreparingProxy: Result := StrPreparingProxyConnection;
        misReady:
                  Begin
                    FAssistant.ConnectionTarget(Host,Port,Overlay);
                    If Overlay Then Result := StrConnectingOverPrivateNetwork
                    Else Result := Format(StrConnectingTo,[Host]);
                  End;
        misStopping,misStopped: Result := StrConnectionCancelled;
        misFailed: Result := Format(StrConnectionFailed,[Detail]);
      End;
      Exit;
    End;
  If Not Assigned(FReceiver) Or Not (State In [ssIdle,ssListening]) Then Exit;
  R := FReceiver.Snapshot(Detail);
  Case R Of
    prsPassword: Result := StrTechnicianAskingPassword;
    prsCredential: Result := StrPasswordVerified;
    prsJoining: Result := StrPreparingPrivateNetwork;
    prsWaiting: Result := StrWaitingForTechnician;
    prsRefused: Result := StrConnectionAttemptRefused;
    prsFailed: Result := StrNoTechnicianConnected;
  End;
End;
Procedure TInternetController.PollAssistant(State:TSessionState);

Var S: TInternetState;
  Detail,Path,Display,Notice,Host: string;
  Port: Word;
  Overlay,WasDialed: Boolean;
Begin
  If Not Assigned(FAssistant) Then Exit;
  Notice := FAssistant.TakeLog;
  If (Notice<>'') And Assigned(OnLog) Then OnLog(TrimRight(Notice));
  Notice := FAssistant.TakeNotice;
  If (Notice<>'') And Assigned(OnLog) Then OnLog(
                                            'The private network is wider than this session needs: '
                                                 +Notice);
  S := FAssistant.Snapshot(Detail,Path,Port);
  If FAssistant.Finished Then
    Begin
      S := FAssistant.Snapshot(Detail,Path,Port);
      Display := CurrentStatus(ssIdle,'');
      Notice := FAssistant.TakeLog;
      If (Notice<>'') And Assigned(OnLog) Then OnLog(TrimRight(Notice));
      Notice := FAssistant.TakeCleanupFailure;
      If (Notice<>'') And Assigned(OnLog) Then OnLog(Notice);
      FreeAndNil(FAssistant);
      SecureClearString(FAdmittedPassword);
      WasDialed := FDialed;
      FDialed := False;
      If Assigned(OnLog) Then OnLog(Detail);
      If Assigned(OnEnded) Then OnEnded(WasDialed);
      If Assigned(OnStatus) Then OnStatus(Display,True);
      Exit;
    End;
  Display := CurrentStatus(State,'');
  If Detail<>FLastDetail Then
    Begin
      FLastDetail := Detail;
      If (State<>ssReady) And Assigned(OnStatus) Then OnStatus(Display,False);
      If Assigned(OnLog) Then OnLog(Detail);
      If (S=misPassword) And Assigned(OnPassword) Then OnPassword;
    End;
  If (S=misReady) And Not FDialed And FAssistant.ConnectionTarget(Host,Port,Overlay) Then
    Begin
      FDialed := True;
      // commit before a synchronous callback can pump another timer
      Try
        If Assigned(OnConnect) Then OnConnect(Host,Port,Overlay);
      Except
        on E: Exception Do FAssistant.Cancel(E.Message);
    End;
End;
End;
Procedure TInternetController.PollReceiver(State:TSessionState;Const Shell:String;Closing:Boolean);

Var S: TPublicReceiverState;
  Detail,Display,Target,Lines: string;
  Lost: Boolean;
Begin
  If Not Assigned(FReceiver) Then Exit;
  Lines := FReceiver.TakeLog;
  If (Lines<>'') And Assigned(OnLog) Then OnLog(TrimRight(Lines));
  S := FReceiver.Snapshot(Detail);
  If Detail<>FReceiverDetail Then
    Begin
      FReceiverDetail := Detail;
      If (Detail<>'') And Assigned(OnLog) Then OnLog(Detail);
      Display := CurrentStatus(State,Shell);
      If (Display<>'') And (State In [ssIdle,ssListening]) And Assigned(OnStatus) Then OnStatus(
                                                                                             Display
                                                                                                ,
                                                                                               False
        );
    End;
  If Not FReceiver.Finished Then Exit;
  S := FReceiver.Snapshot(Detail);
  Lines := FReceiver.TakeLog;
  If (Lines<>'') And Assigned(OnLog) Then OnLog(TrimRight(Lines));
  Lost := FReceiver.IdentityLost;
  FreeAndNil(FReceiver);
  If Lost And Assigned(OnIdentityLost) Then OnIdentityLost;
  FNextReceiver := GetTickCount64+1000;
  If S=prsFailed Then FNextReceiver := GetTickCount64+5000;
  Target := FPendingTarget;
  FPendingTarget := '';
  If Not Closing And (Target<>'') And Assigned(OnRetryTarget) Then OnRetryTarget(Target);
End;
Procedure TInternetController.Poll(State:TSessionState;Const Shell:String;Closing:Boolean);
Begin
  If FPolling Then Exit;
  FPolling := True;
  Try
    If Closing Then Cancel;
    PollReceiver(State,Shell,Closing);
    PollAssistant(State);
  Finally
    FPolling := False;
End;
End;
End.
