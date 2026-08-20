program SecurityAuditTests;

{$mode objfpc}{$H+}

uses
  Classes,
  LetsAssistSecurityAudit,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function EndsWith(const AValue, ASuffix: string): Boolean;
begin
  Result := (Length(AValue) >= Length(ASuffix)) and
    (Copy(AValue, Length(AValue) - Length(ASuffix) + 1,
    Length(ASuffix)) = ASuffix);
end;

function GetFileSize(const AFileName: string): Int64;
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
  try
    Result := Stream.Size;
  finally
    Stream.Free;
  end;
end;

procedure DeleteTestDirectory(const ADirectoryName: string);
var
  FileName: string;
begin
  FileName := IncludeTrailingPathDelimiter(ADirectoryName) +
    'security-events-v1.log';
  DeleteFile(FileName);
  DeleteFile(FileName + '.previous');
  RemoveDir(ADirectoryName);
end;

var
  Audit: TFileSecurityAuditLog;
  DirectoryName: string;
  FileName: string;
  Index: Integer;
  InvalidSizeRejected: Boolean;
  Lines: TStringList;
  PreviousFileName: string;
  Stream: TFileStream;
begin
  DirectoryName := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    'LetsAssistSecurityAuditTests-' + IntToStr(GetTickCount64);
  FileName := IncludeTrailingPathDelimiter(DirectoryName) +
    'security-events-v1.log';
  PreviousFileName := FileName + '.previous';
  try
    InvalidSizeRejected := False;
    try
      Audit := TFileSecurityAuditLog.Create(FileName, 255);
      Audit.Free;
    except
      on ELetsAssistSecurityAudit do
        InvalidSizeRejected := True;
    end;
    Check(InvalidSizeRejected,
      'An unsafe security audit maximum size was accepted');

    Audit := TFileSecurityAuditLog.Create(FileName, 256);
    try
      Audit.RecordEvent(saeApplicationStarted);
      Audit.RecordEvent(saePasswordCopied);
      Audit.RecordEvent(saePasswordRotated);
      Audit.RecordEvent(saeReceiverListening);
    finally
      Audit.Free;
    end;
    Lines := TStringList.Create;
    try
      Lines.LoadFromFile(FileName);
      Check((Lines.Count = 5) and
        (Lines[0] = 'LETSASSIST-SECURITY-AUDIT-1'),
        'Security audit header is invalid');
      Check(EndsWith(Lines[1], '|application_started'),
        'Application start was not recorded');
      Check(EndsWith(Lines[2], '|temporary_password_copied'),
        'Password copy was not recorded');
      Check(EndsWith(Lines[3], '|temporary_password_rotated'),
        'Password rotation was not recorded');
      Check(EndsWith(Lines[4], '|receiver_listening'),
        'Listener start was not recorded');
    finally
      Lines.Free;
    end;
    WriteLn('Fixed-vocabulary local security audit: OK');

    Audit := TFileSecurityAuditLog.Create(FileName, 256);
    try
      for Index := 1 to 20 do
        Audit.RecordEvent(saeReceiverSessionReady);
    finally
      Audit.Free;
    end;
    Check(FileExists(PreviousFileName),
      'Bounded security audit did not rotate');
    Check(GetFileSize(FileName) <= 256,
      'Current security audit exceeded its maximum size');
    Check(GetFileSize(PreviousFileName) <= 256,
      'Previous security audit exceeded its maximum size');
    WriteLn('Bounded local security audit rotation: OK');

    Stream := TFileStream.Create(FileName, fmCreate);
    try
      Stream.Size := 1024;
    finally
      Stream.Free;
    end;
    Audit := TFileSecurityAuditLog.Create(FileName, 256);
    try
      Audit.RecordEvent(saeApplicationStarted);
    finally
      Audit.Free;
    end;
    Check(GetFileSize(FileName) <= 256,
      'Externally enlarged security audit was retained');
    Check(GetFileSize(PreviousFileName) <= 256,
      'Externally enlarged security audit replaced the bounded history');
    WriteLn('Oversized local security audit recovery: OK');
  finally
    DeleteTestDirectory(DirectoryName);
  end;
end.
