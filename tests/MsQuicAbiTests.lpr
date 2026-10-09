program MsQuicAbiTests;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif}
  MsQuicApi,
  MsQuicTypes,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure Run(const ALibraryName: string);
var
  Event: TQuicStreamEvent;
  LibraryInstance: TMsQuicLibrary;
  Registration: HQUIC;
begin
  Check(SizeOf(Pointer) = 8, 'These ABI checks require a 64-bit process');
  Check(SizeOf(TQuicStatus) = 4, 'TQuicStatus size mismatch');
  Check(SizeOf(TQuicRegistrationConfig) = 16,
    'TQuicRegistrationConfig size mismatch');
  Check(SizeOf(TQuicBuffer) = 16, 'TQuicBuffer size mismatch');
  Check(SizeOf(TQuicCertificateHash) = 20,
    'TQuicCertificateHash size mismatch');
  Check(SizeOf(TQuicCredentialConfig) = 56,
    'TQuicCredentialConfig size mismatch');
  Check(SizeOf(TQuicSettings) = 144, 'TQuicSettings size mismatch');
  Check(SizeOf(TQuicStreamEvent) = 40, 'TQuicStreamEvent size mismatch');
  Check(PtrUInt(@Event.SendComplete.ClientContext) - PtrUInt(@Event) = 16,
    'SEND_COMPLETE client context offset mismatch');
  Check(QUIC_SETTINGS_IS_SET_SEND_BUFFERING_ENABLED = QWord(1) shl 24,
    'SendBufferingEnabled settings bit mismatch');
  Check(QUIC_SETTINGS_IS_SET_KEEP_ALIVE_INTERVAL = QWord(1) shl 16,
    'KeepAliveIntervalMs settings bit mismatch');
  Check(SizeOf(TMsQuicApiTable) = 256, 'TMsQuicApiTable size mismatch');
  { ERROR_QUIC_INTERNAL_ERROR from msquic_winuser.h. An event handler that
    refuses an event returns this, so a wrong value would tell MsQuic
    something other than what happened. }
  {$ifdef windows}
  Check(QUIC_STATUS_INTERNAL_ERROR = $80410003,
    'QUIC_STATUS_INTERNAL_ERROR does not match the MsQuic Windows header');
  {$endif}
  Check(QuicSucceeded(QUIC_STATUS_PENDING), 'PENDING must be successful');
  Check(QuicFailed(QUIC_STATUS_INTERNAL_ERROR), 'Internal error must fail');
  Check(QuicStatusMeansStreamIsGone(QUIC_STATUS_ABORTED), 'ABORTED must indicate a closed stream');
  Check(QUIC_SEND_FLAG_FIN = $0004, 'QUIC_SEND_FLAG_FIN value mismatch');

  LibraryInstance := TMsQuicLibrary.Create;
  Registration := nil;
  try
    LibraryInstance.Load(ALibraryName);
    Check(Assigned(LibraryInstance.ApiTable), 'MsQuic API table is nil');
    Registration := LibraryInstance.OpenRegistration('LetsAssistAbiTest');
    Check(Assigned(Registration), 'MsQuic registration is nil');
    LibraryInstance.CloseRegistration(Registration);
  finally
    if Assigned(Registration) then
      LibraryInstance.CloseRegistration(Registration);
    LibraryInstance.Free;
  end;

  WriteLn('Pointer size: ', SizeOf(Pointer));
  WriteLn('API table size: ', SizeOf(TMsQuicApiTable));
  WriteLn('MsQuic API v2: OK');
  WriteLn('Registration open/close: OK');
  WriteLn('LetsAssist MsQuic Pascal ABI checks: OK');
end;

begin
  if ParamCount <> 1 then
  begin
    WriteLn(StdErr, 'Usage: MsQuicAbiTests <msquic-library>');
    Halt(2);
  end;
  try
    Run(ParamStr(1));
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
