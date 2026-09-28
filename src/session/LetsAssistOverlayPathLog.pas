Unit LetsAssistOverlayPathLog;
{$mode objfpc}{$H+}

Interface

Uses Classes,SysUtils,LetsAssistOverlayNetwork;

Type
  TOverlayLogEvent = Procedure (Const Detail:String) Of object;
  TOverlayPathLog = Class
    Private
      FNetwork: TOverlayNetwork;
      FLog: TOverlayLogEvent;
      FOverlayPathReported,FOverlayPathSettled,FOverlayPathSettledAt: string;
      FOverlayPathSettleDeadlineTick: QWord;
      Procedure Emit(Const Detail:String);
      Procedure LogOverlayPath(Const AWhen,APaths:String);
      Procedure SampleOverlayPath;
      Procedure ReportOverlayPathAtEnd;
    Public
      constructor Create(Log:TOverlayLogEvent);
      Procedure Sample(Network:TOverlayNetwork);
      Procedure Finish(Network:TOverlayNetwork);
  End;

Implementation

Const OVERLAY_PATH_SETTLE_TIMEOUT_MS = 30000;
  constructor TOverlayPathLog.Create(Log:TOverlayLogEvent);
Begin
  inherited Create;
  FLog := Log;
End;
Procedure TOverlayPathLog.Emit(Const Detail:String);
Begin
  If Assigned(FLog) Then FLog(Detail);
End;
Procedure TOverlayPathLog.Sample(Network:TOverlayNetwork);
Begin
  FNetwork := Network;
  SampleOverlayPath;
End;
Procedure TOverlayPathLog.Finish(Network:TOverlayNetwork);

Var Carried: string;
Begin
  FNetwork := Network;
  If Not Assigned(FNetwork) Then Exit;
  ReportOverlayPathAtEnd;
  Carried := FNetwork.RelayStats;
  If Carried<>'' Then Emit('Loopback relay: '+Carried);
End;
Procedure TOverlayPathLog.LogOverlayPath(Const AWhen, APaths: String);

Var
  Line: string;
  Lines: TStringList;
Begin
  Lines := TStringList.Create;
  Try
    Lines.Text := APaths;
    For Line In Lines Do
      If Trim(Line) <> '' Then
        Emit( 'Private network path (' + AWhen + '): ' + Trim(Line));
  Finally
    Lines.Free;
End;
End;
Procedure TOverlayPathLog.SampleOverlayPath;

Var
  Description: string;
  NowTick: QWord;
  Paths: string;
  Taken: TDateTime;
Begin
  If Not Assigned(FNetwork) Then
    Exit;
  NowTick := GetTickCount64;
  If FOverlayPathSettleDeadlineTick = 0 Then
    FOverlayPathSettleDeadlineTick := NowTick + OVERLAY_PATH_SETTLE_TIMEOUT_MS;

{ Read on every tick, because reading is now free: the answer comes from
    the background sampler's last reading rather than from the bridge. The
    cadence that matters is the sampler's. }
  Paths := Trim(FNetwork.PeerPaths(Taken));
  If Paths = '' Then
    Exit;
  If OverlayPathsHaveSettled(Paths) Then
    Begin
      FOverlayPathSettled := Paths;
      FOverlayPathSettledAt := FormatDateTime('hh:nn:ss', Taken);

{ Compared by what describes the path, not by the whole line: the byte
      counters climb with every frame, so comparing the line reports a change
      every time it is looked at. }
      Description := OverlayPathsDescription(Paths);
      If Description <> FOverlayPathReported Then
        Begin
          If FOverlayPathReported = '' Then
            LogOverlayPath('session ready', Paths)
          Else
            LogOverlayPath('path changed', Paths);
          FOverlayPathReported := Description;
        End;
    End
  Else If (FOverlayPathReported = '') And
          (NowTick >= FOverlayPathSettleDeadlineTick) Then
         Begin

{ Half a minute of a session running over something ICE will not name.
      Written down once, said to be what it is, and not asked about again -
      the closing line will say the same thing more usefully. }
           FOverlayPathReported := OverlayPathsDescription(Paths);
           LogOverlayPath('session ready, path not settled', Paths);
         End;
End;
Procedure TOverlayPathLog.ReportOverlayPathAtEnd;

Var
  Paths: string;
  Taken: TDateTime;
Begin
  If Not Assigned(FNetwork) Then
    Exit;
  Paths := Trim(FNetwork.PeerPaths(Taken));
  If OverlayPathsHaveSettled(Paths) Then
    Begin
      LogOverlayPath('session end, read at ' +
                     FormatDateTime('hh:nn:ss', Taken), Paths);
      Exit;
    End;
  If FOverlayPathSettled <> '' Then
    Begin
      LogOverlayPath('session end, last settled at ' + FOverlayPathSettledAt,
                     FOverlayPathSettled);
      Exit;
    End;
  If Paths = '' Then
    Emit( 'Private network path (session end): no peer to report')
  Else
    LogOverlayPath('session end, path never settled', Paths);
End;
End.
