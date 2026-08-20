unit LetsAssistSecurityAudit;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils;

type
  ELetsAssistSecurityAudit = class(Exception);

  TSecurityAuditEvent = (
    saeApplicationStarted,
    saeApplicationStopped,
    saePasswordCopied,
    saePasswordRotated,
    saeReceiverListening,
    saeReceiverAuthenticationIncomplete,
    saeReceiverAuthenticated,
    saeAssistantAuthenticated,
    saeReceiverSessionReady,
    saeAssistantSessionReady,
    saeSessionClosed
  );

  TFileSecurityAuditLog = class
  private
    FFileName: string;
    FLock: TRTLCriticalSection;
    FMaximumBytes: Int64;
    procedure RotateCurrentFile;
  public
    constructor Create(const AFileName: string; AMaximumBytes: Int64);
    destructor Destroy; override;
    procedure RecordEvent(AEvent: TSecurityAuditEvent);
  end;

function SecurityAuditEventName(AEvent: TSecurityAuditEvent): string;

implementation

const
  AUDIT_FILE_HEADER = 'LETSASSIST-SECURITY-AUDIT-1';
  MINIMUM_AUDIT_FILE_BYTES = 256;

function SecurityAuditEventName(AEvent: TSecurityAuditEvent): string;
begin
  case AEvent of
    saeApplicationStarted:
      Result := 'application_started';
    saeApplicationStopped:
      Result := 'application_stopped';
    saePasswordCopied:
      Result := 'temporary_password_copied';
    saePasswordRotated:
      Result := 'temporary_password_rotated';
    saeReceiverListening:
      Result := 'receiver_listening';
    saeReceiverAuthenticationIncomplete:
      Result := 'receiver_authentication_incomplete';
    saeReceiverAuthenticated:
      Result := 'receiver_authenticated';
    saeAssistantAuthenticated:
      Result := 'assistant_authenticated';
    saeReceiverSessionReady:
      Result := 'receiver_session_ready';
    saeAssistantSessionReady:
      Result := 'assistant_session_ready';
    saeSessionClosed:
      Result := 'session_closed';
  end;
end;

constructor TFileSecurityAuditLog.Create(const AFileName: string;
  AMaximumBytes: Int64);
begin
  inherited Create;
  if Trim(AFileName) = '' then
    raise ELetsAssistSecurityAudit.Create('Security audit file name is empty');
  if AMaximumBytes < MINIMUM_AUDIT_FILE_BYTES then
    raise ELetsAssistSecurityAudit.CreateFmt(
      'Security audit maximum size must be at least %d bytes',
      [MINIMUM_AUDIT_FILE_BYTES]);
  FFileName := AFileName;
  FMaximumBytes := AMaximumBytes;
  InitCriticalSection(FLock);
end;

destructor TFileSecurityAuditLog.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TFileSecurityAuditLog.RotateCurrentFile;
var
  PreviousFileName: string;
begin
  PreviousFileName := FFileName + '.previous';
  if FileExists(PreviousFileName) and not DeleteFile(PreviousFileName) then
    raise ELetsAssistSecurityAudit.Create(
      'Unable to replace the previous security audit log');
  if FileExists(FFileName) and
    not RenameFile(FFileName, PreviousFileName) then
    raise ELetsAssistSecurityAudit.Create(
      'Unable to rotate the current security audit log');
end;

procedure TFileSecurityAuditLog.RecordEvent(AEvent: TSecurityAuditEvent);
var
  CurrentFileWasOversized: Boolean;
  DirectoryName: string;
  Entry: UTF8String;
  Header: UTF8String;
  Stream: TFileStream;
begin
  Entry := UTF8String(FormatDateTime('yyyy-mm-dd"T"hh:nn:ss.zzz', Now) +
    '|' + SecurityAuditEventName(AEvent) + LineEnding);
  Header := UTF8String(AUDIT_FILE_HEADER + LineEnding);
  EnterCriticalSection(FLock);
  try
    try
      DirectoryName := ExtractFileDir(FFileName);
      if (DirectoryName <> '') and not ForceDirectories(DirectoryName) then
        raise ELetsAssistSecurityAudit.Create(
          'Unable to create the security audit directory');
      if FileExists(FFileName) then
        Stream := TFileStream.Create(FFileName,
          fmOpenReadWrite or fmShareDenyWrite)
      else
        Stream := TFileStream.Create(FFileName,
          fmCreate or fmShareDenyWrite);
      try
        if Stream.Size = 0 then
          Stream.WriteBuffer(Header[1], Length(Header));
        if Stream.Size + Length(Entry) > FMaximumBytes then
        begin
          CurrentFileWasOversized := Stream.Size > FMaximumBytes;
          FreeAndNil(Stream);
          if CurrentFileWasOversized then
          begin
            if not DeleteFile(FFileName) then
              raise ELetsAssistSecurityAudit.Create(
                'Unable to reset the oversized security audit log');
          end
          else
            RotateCurrentFile;
          Stream := TFileStream.Create(FFileName,
            fmCreate or fmShareDenyWrite);
          Stream.WriteBuffer(Header[1], Length(Header));
        end;
        Stream.Seek(0, soEnd);
        Stream.WriteBuffer(Entry[1], Length(Entry));
      finally
        Stream.Free;
      end;
    except
      on E: ELetsAssistSecurityAudit do
        raise;
      on E: Exception do
        raise ELetsAssistSecurityAudit.Create(
          'Unable to write the local security audit log: ' + E.Message);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
