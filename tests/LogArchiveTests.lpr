program LogArchiveTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes, SysUtils, LetsAssistLogArchive;

procedure Check(B: Boolean; const S: string);
begin if not B then raise Exception.Create(S); end;

procedure WriteRaw(const Path: string; const Data: RawByteString; Append: Boolean = False);
var S: TFileStream;
begin
  if Append then S := TFileStream.Create(Path, fmOpenWrite or fmShareDenyNone)
  else S := TFileStream.Create(Path, fmCreate);
  try
    S.Position := S.Size;
    if Length(Data) > 0 then S.WriteBuffer(Data[1], Length(Data));
  finally S.Free; end;
end;

function ReadRaw(const Path: string): RawByteString;
var S: TFileStream;
begin
  S := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try SetLength(Result, S.Size); if S.Size > 0 then S.ReadBuffer(Result[1], S.Size);
  finally S.Free; end;
end;

function SameBytes(const A, B: RawByteString): Boolean;
begin
  Result := Length(A) = Length(B);
  if Result and (Length(A) > 0) then Result := CompareByte(A[1], B[1], Length(A)) = 0;
end;

var Sender, Collector: TLogArchive; Root, Source, Local, Bundle: string;
  Data, P, Duplicate: RawByteString; Tick: QWord; I: Integer; G: TGUID;
  DropResume: Boolean;

procedure Step(Lose: Boolean);
begin
  Inc(Tick, 100);
  Sleep(1);
  if Sender.RemoteClosing then Sender.BeginClose(ArchiveFileSize(Source));
  if Collector.RemoteClosing then Collector.BeginClose(ArchiveFileSize(Local));
  P := Collector.NextPacket(Tick);
  Check(Length(P) <= 1900, 'Oversized collector packet');
  if DropResume and (Copy(P, 1, 7) = '@LA1|R|') then DropResume := False
  else if (P <> '') and not Lose then Sender.Receive(P);
  P := Sender.NextPacket(Tick);
  Check(Length(P) <= 1900, 'Oversized sender packet');
  if (P <> '') and not Lose then
  begin
    Collector.Receive(P);
    if (Copy(P,1,7)='@LA1|D|') or (Copy(P,1,7)='@LA1|Z|') then Collector.Receive(P);
  end;
end;

procedure Finish;
var N: Integer;
begin
  for N := 1 to 12000 do
  begin
    Step(N mod 17 = 0);
    if Sender.CloseReady and Collector.CloseReady then Exit;
  end;
  raise Exception.Create('Archive transfer did not complete');
end;

procedure TestNames;
const ID = '0123456789ABCDEF0123456789ABCDEF';
var C: TLogArchive; Name: string; Rejected: Boolean; Search: TSearchRec;
  Count: Integer;
begin
  C := TLogArchive.Create(Root + 'names', Local);
  try
    C.Start(False);
    for Name in ['../outside.log', 'C:outside.log', 'a\b.log',
      'a/b.log', '.log', 'a.log.exe', 'a|b.log', 'a b.log'] do
    begin
      Rejected := False;
      try C.Receive('@LA1|B|' + ID + '|' + Name);
      except on E: Exception do Rejected := True; end;
      Check(Rejected, 'Unsafe original filename accepted');
    end;
    C.Receive('@LA1|B|' + ID + '|valid.log');
    C.Receive('@LA1|B|' + ID + '|valid.log');
    Rejected := False;
    try C.Receive('@LA1|B|' + ID + '|changed.log');
    except on E: Exception do Rejected := True; end;
    Check(Rejected, 'Original filename changed mid-session');
  finally C.Free; end;
  Count := 0;
  if FindFirst(Root + 'bundles' + DirectorySeparator + '*', faAnyFile, Search) = 0 then
  try
    repeat
      if (Search.Attr and faDirectory) = 0 then
      begin
        Inc(Count);
        Check((Search.Name = 'source-assisted.log') or
          (Search.Name = 'source-assisted.manifest'), 'Unexpected merged or duplicate log');
      end;
    until FindNext(Search) <> 0;
  finally FindClose(Search); end;
  Check(Count = 2, 'Expected only the original assisted log and manifest');
end;

begin
  try
    CreateGUID(G); Root := IncludeTrailingPathDelimiter(GetTempDir) + 'LetsAssistArchive-' + GUIDToString(G);
    ForceDirectories(Root); Root := IncludeTrailingPathDelimiter(Root);
    Source := Root + 'source.log'; Local := Root + 'local.log';
    Data := '2026-09-07 12:00:00.000 [DEBUG] ' + StringOfChar('x', 300000) + #13#10 +
      '2026-09-07 12:00:01.000 [ERROR] UTF-8: ' + #$C3#$A8 + #13#10 + 'stack continuation' + #13#10;
    WriteRaw(Source, Data); WriteRaw(Local, '2026-09-07 12:00:00.000 [INFO] assistant' + #13#10);
    Check(ArchiveHash(Local, 0) = 'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855',
      'SHA256 empty known vector failed');
    Sender := TLogArchive.Create(Root + 'sender', Source);
    Collector := TLogArchive.Create(Root + 'collector', Local);
    Sender.Start(True,LOG_ARCHIVE_WINDOW,ParamStr(1)='--compressed'); Collector.Start(False,LOG_ARCHIVE_WINDOW,ParamStr(1)='--compressed'); Tick := 10000;
    DropResume := True;
    for I := 1 to 50 do Step(False);
    Check((ArchiveFileSize(Collector.PeerFile) > 0) and
      (ArchiveFileSize(Collector.PeerFile) < Length(Data)), 'Did not create a resumable prefix');
    Bundle := Collector.SaveReceivedLog(Root + 'bundles');
    Check(Pos('PARTIAL', ReadRaw(ChangeFileExt(Bundle, '.manifest'))) > 0, 'Interrupted transfer claimed completeness');
    Sender.Free; Collector.Free;
    Data := Data + '2026-09-07 12:00:02.000 [ERROR] crash tail recovered after restart' + #13#10;
    WriteRaw(Source, '2026-09-07 12:00:02.000 [ERROR] crash tail recovered after restart' + #13#10, True);
    Sender := TLogArchive.Create(Root + 'sender', Source);
    Collector := TLogArchive.Create(Root + 'collector', Local);
    Sender.Start(True,LOG_ARCHIVE_WINDOW,ParamStr(1)='--compressed'); Collector.Start(False,LOG_ARCHIVE_WINDOW,ParamStr(1)='--compressed');
    DropResume := True;
    Collector.BeginClose(ArchiveFileSize(Local)); Finish;
    Check(SameBytes(ReadRaw(Collector.PeerFile), ReadRaw(Source)), 'Restart/loss/duplicates changed original bytes');
    Check(Collector.VerifiedSize = Length(Data), 'Final checksum did not cover entire log');
    Bundle := Collector.SaveReceivedLog(Root + 'bundles');
    Check(Pos('COMPLETE THROUGH DECLARED SNAPSHOTS', ReadRaw(ChangeFileExt(Bundle, '.manifest'))) > 0, 'Final snapshot not complete');
    Check(ExtractFileName(Bundle) = 'source-assisted.log', 'Original name was not retained');
    Check(FileExists(ChangeFileExt(Bundle, '.manifest')), 'Missing completeness manifest');
    Check(SameBytes(ReadRaw(Bundle), ReadRaw(Source)), 'Original assisted copy is not exact');
    Check(ArchiveFileSize(Source) > 300000, 'Source log was deleted or changed');
    TestNames;
    Sender.Free; Collector.Free;
    { Corrupt a persisted prefix: final verification must preserve it and retry. }
    Sender := TLogArchive.Create(Root + 'sender', Source);
    Collector := TLogArchive.Create(Root + 'collector', Local);
    Sender.Start(True,LOG_ARCHIVE_WINDOW,ParamStr(1)='--compressed'); Collector.Start(False,LOG_ARCHIVE_WINDOW,ParamStr(1)='--compressed');
    for I := 1 to 10 do Step(False);
    Duplicate := Data; Duplicate[1] := 'X'; WriteRaw(Collector.PeerFile, Duplicate);
    DropResume := True;
    Collector.BeginClose(ArchiveFileSize(Local)); Finish;
    Check(SameBytes(ReadRaw(Collector.PeerFile), ReadRaw(Source)), 'Corrupt prefix was not repaired');
    try
      Collector.Receive('@LA1|B|../../outside');
      raise Exception.Create('Unsafe archive ID accepted');
    except
      on E: Exception do Check(Pos('Unsafe archive ID accepted', E.Message) = 0, E.Message);
    end;
    Sender.Free; Collector.Free;
    WriteLn('Durable log archive: complete DEBUG/long/UTF-8 lines, restart, loss, duplicates, hashes, corruption, originals, partial status, safe paths: OK');
    { A new session must not resume the historical source's prefix. }
    Source := Root + 'next-session.log';
    WriteRaw(Source, '2026-09-07 12:10:00.000 [DEBUG] only the new session' + #13#10);
    Sender := TLogArchive.Create(Root + 'sender', Source);
    Collector := TLogArchive.Create(Root + 'collector', Local);
    Sender.SelectSessionSource(Source);
    Sender.Start(True,LOG_ARCHIVE_WINDOW,ParamStr(1)='--compressed'); Collector.Start(False,LOG_ARCHIVE_WINDOW,ParamStr(1)='--compressed');
    Collector.BeginClose(ArchiveFileSize(Local)); Finish;
    Check(SameBytes(ReadRaw(Collector.PeerFile), ReadRaw(Source)), 'New session received historical backlog');
    Sender.Free; Collector.Free;
    WriteLn('New session transfers only its own original file: OK');
  except
    on E: Exception do begin WriteLn(StdErr, E.ClassName, ': ', E.Message); Halt(1); end;
  end;
end.
