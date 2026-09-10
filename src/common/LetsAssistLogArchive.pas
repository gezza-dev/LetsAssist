unit LetsAssistLogArchive;

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils;

const
  LOG_ARCHIVE_PREFIX = '@LA1|';
  LOG_ARCHIVE_CHUNK = 768;
  LOG_ARCHIVE_WINDOW = 8;
  LOG_ARCHIVE_MAX_BYTES = Int64(1024) * 1024 * 1024;

type
  TArchivePending = record
    Packet: UTF8String;
    EndOffset: Int64;
    LastSend: QWord;
  end;

  TArchiveHashJob = class(TThread)
  private
    FPath: string;
    FCount: Int64;
  protected
    procedure Execute; override;
  public
    Digest, Error: string;
    constructor Create(const Path: string; Count: Int64);
  end;

  { Called only on the UI thread. The network callback queues bounded packets.
    Files, not packets in memory, are the durable source of truth. }
  TLogArchive = class
  private
    FRoot, FSource, FSourceID, FCollector, FLocalCollector, FPeerID, FPeerPath: string;
    FHello, FResumePending: Boolean;
    FHashFailures: Integer;
    FSender, FActive, FBound, FClosing, FRemoteClosing: Boolean;
    FCompression: Boolean;
    FRawBytes, FPayloadBytes, FCompressedBlocks, FRawBlocks: QWord;
    FFinalAck, FPeerFinal: Boolean;
    FOffset, FSentEnd, FCloseSize, FVerifiedSize: Int64;
    FSnapshotSize: Int64;
    FConfirmedSize: Int64;
    FSnapshotHash, FVerifiedHash: string;
    FReply: UTF8String;
    FPending: array[0..LOG_ARCHIVE_WINDOW - 1] of TArchivePending;
    FPendingCount, FWindowSize: Integer;
    FLastSend, FLastSnapshot, FLastCloseSend: QWord;
    FHashJob: TArchiveHashJob;
    FVerifyPacket: UTF8String;
    FCompletingHash: Boolean;
    procedure ClearPending;
    function CompleteHash: UTF8String;
    function SourceSize: Int64;
    function OutstandingBytes: Int64;
    procedure PersistAck;
  public
    constructor Create(const ARoot, ASource: string);
    destructor Destroy; override;
    procedure Start(ASender: Boolean; AWindowSize: Integer = LOG_ARCHIVE_WINDOW;
      ACompression: Boolean = False);
    function TransferStatistics: string;
    procedure SelectSessionSource(const ASource: string);
    procedure Stop;
    procedure BeginClose(ASize: Int64);
    procedure Receive(const Packet: UTF8String);
    function NextPacket(ATick: QWord): UTF8String;
    procedure RetryPacket(const Packet: UTF8String);
    function CloseReady: Boolean;
    function DeliveredBytes: Int64;
    function SaveBundle(const ALocalSource, ADirectory: string;
      ALocalSize: Int64): string;
    property Active: Boolean read FActive;
    property Sender: Boolean read FSender;
    property RemoteClosing: Boolean read FRemoteClosing;
    property PeerFile: string read FPeerPath;
    property VerifiedSize: Int64 read FVerifiedSize;
    property PendingBytes: Int64 read OutstandingBytes;
  end;

function ArchiveFileSize(const Path: string): Int64;
function ArchiveHash(const Path: string; Count: Int64): string;
function IsArchivePacket(const Packet: UTF8String): Boolean;
function ArchiveDrainDeadline(NowTick, Started, LastProgress: QWord): QWord;

implementation

uses Windows, LetsAssistLogMerge, LetsAssistLogCompression;

function ArchiveDrainDeadline(NowTick, Started, LastProgress: QWord): QWord;
begin
  Result := LastProgress + 5000;
  { Allow a progressing mobile transfer to finish without keeping a stalled
    connection alive. CloseReady still ends the drain immediately. }
  if Result > Started + 120000 then Result := Started + 120000;
end;

const MOVEFILE_WRITE_THROUGH = $00000008;

function BCryptOpenAlgorithmProvider(out H: Pointer; Name, Impl: PWideChar;
  Flags: Cardinal): LongInt; stdcall; external 'bcrypt.dll';
function BCryptCloseAlgorithmProvider(H: Pointer; Flags: Cardinal): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptCreateHash(H: Pointer; out Hash: Pointer; Obj: Pointer;
  ObjSize: Cardinal; Secret: Pointer; SecretSize, Flags: Cardinal): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptHashData(H: Pointer; Data: Pointer; Size, Flags: Cardinal): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptFinishHash(H: Pointer; Data: Pointer; Size, Flags: Cardinal): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptDestroyHash(H: Pointer): LongInt; stdcall; external 'bcrypt.dll';

procedure Require(Value: Boolean; const Message: string);
begin
  if not Value then raise Exception.Create(Message);
end;

constructor TArchiveHashJob.Create(const Path: string; Count: Int64);
begin
  inherited Create(True);
  FPath := Path; FCount := Count; FreeOnTerminate := False;
  Start;
end;

procedure TArchiveHashJob.Execute;
begin
  try Digest := ArchiveHash(FPath, FCount);
  except on E: Exception do Error := E.Message; end;
end;

function Hex(const S: RawByteString): string;
var I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do Result := Result + IntToHex(Byte(S[I]), 2);
end;

function Unhex(const S: string): RawByteString;
var I, N: Integer;
begin
  Require((Length(S) mod 2 = 0) and (Length(S) <= 2 * LOG_ARCHIVE_CHUNK), 'Invalid log chunk');
  SetLength(Result, Length(S) div 2);
  for I := 1 to Length(Result) do
  begin
    Require(TryStrToInt('$' + Copy(S, 2 * I - 1, 2), N), 'Invalid log hex');
    Result[I] := AnsiChar(N);
  end;
end;

function SafeID(const S: string): Boolean;
var C: Char;
begin
  Result := Length(S) = 32;
  for C in S do if not (C in ['0'..'9', 'A'..'F']) then Exit(False);
end;

function NewID: string;
var G: TGUID;
begin
  CreateGUID(G);
  Result := UpperCase(GUIDToString(G));
  Result := StringReplace(Result, '-', '', [rfReplaceAll]);
  Result := StringReplace(Result, '{', '', []);
  Result := StringReplace(Result, '}', '', []);
end;

procedure SaveText(const Path, Value: string);
var S: TFileStream; Raw: UTF8String;
begin
  ForceDirectories(ExtractFileDir(Path));
  Raw := UTF8String(Value);
  S := TFileStream.Create(Path + '.tmp', fmCreate);
  try
    if Length(Raw) > 0 then S.WriteBuffer(Raw[1], Length(Raw));
    Require(FlushFileBuffers(S.Handle), 'Cannot flush log metadata');
  finally S.Free; end;
  Require(MoveFileEx(PChar(Path + '.tmp'), PChar(Path),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH), 'Cannot commit log metadata');
end;

function ReadText(const Path: string): string;
var L: TStringList;
begin
  Result := '';
  if not FileExists(Path) then Exit;
  L := TStringList.Create;
  try L.LoadFromFile(Path); Result := Trim(L.Text); finally L.Free; end;
end;

function ArchiveFileSize(const Path: string): Int64;
var S: TFileStream;
begin
  Result := 0;
  if not FileExists(Path) then Exit;
  S := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try Result := S.Size; finally S.Free; end;
end;

function ArchiveHash(const Path: string; Count: Int64): string;
var Alg, Hash: Pointer; S: TFileStream; Buffer: array[0..65535] of Byte;
  Digest: RawByteString; N: Integer;
begin
  Require((Count >= 0) and (Count <= LOG_ARCHIVE_MAX_BYTES), 'Log snapshot too large');
  Alg := nil; Hash := nil;
  Require(BCryptOpenAlgorithmProvider(Alg, 'SHA256', nil, 0) = 0, 'Cannot open SHA256');
  try
    Require(BCryptCreateHash(Alg, Hash, nil, 0, nil, 0, 0) = 0, 'Cannot create SHA256');
    try
      if Count > 0 then
      begin
        S := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
        try
          Require(S.Size >= Count, 'Log snapshot is shorter than expected');
          while Count > 0 do
          begin
            N := SizeOf(Buffer); if Count < N then N := Count;
            S.ReadBuffer(Buffer, N);
            Require(BCryptHashData(Hash, @Buffer, N, 0) = 0, 'Cannot hash log');
            Dec(Count, N);
          end;
        finally S.Free; end;
      end;
      SetLength(Digest, 32);
      Require(BCryptFinishHash(Hash, @Digest[1], 32, 0) = 0, 'Cannot finish SHA256');
      Result := Hex(Digest);
    finally BCryptDestroyHash(Hash); end;
  finally BCryptCloseAlgorithmProvider(Alg, 0); end;
end;

function IsArchivePacket(const Packet: UTF8String): Boolean;
begin Result := Copy(Packet, 1, Length(LOG_ARCHIVE_PREFIX)) = LOG_ARCHIVE_PREFIX; end;

constructor TLogArchive.Create(const ARoot, ASource: string);
begin
  FRoot := IncludeTrailingPathDelimiter(ARoot);
  FSource := ASource;
  ForceDirectories(FRoot);
  FCollector := ReadText(FRoot + 'collector.id');
  if not SafeID(FCollector) then
  begin FCollector := NewID; SaveText(FRoot + 'collector.id', FCollector); end;
  FLocalCollector := FCollector;
  FSourceID := ReadText(FRoot + 'source.id');
  if (not SafeID(FSourceID)) or
    (ArchiveFileSize(FSource) < StrToInt64Def(ReadText(FRoot + 'source.size'), 0)) then
  begin FSourceID := NewID; SaveText(FRoot + 'source.id', FSourceID); end;
end;

destructor TLogArchive.Destroy;
begin
  if Assigned(FHashJob) then begin FHashJob.WaitFor; FHashJob.Free; end;
  inherited Destroy;
end;

function TLogArchive.OutstandingBytes: Int64;
begin Result := FSentEnd - FOffset; end;

function TLogArchive.SourceSize: Int64;
begin
  Result := ArchiveFileSize(FSource);
  Require(Result <= LOG_ARCHIVE_MAX_BYTES, 'Log source exceeds 1 GiB; original retained');
  if FClosing and (Result > FCloseSize) then Result := FCloseSize;
end;

procedure TLogArchive.Start(ASender: Boolean; AWindowSize: Integer; ACompression: Boolean);
begin
  if Assigned(FHashJob) then begin FHashJob.WaitFor; FreeAndNil(FHashJob); end;
  FVerifyPacket := '';
  Require((AWindowSize >= 1) and (AWindowSize <= LOG_ARCHIVE_WINDOW), 'Invalid archive window');
  FWindowSize := AWindowSize;
  FCompression:=ACompression;FRawBytes:=0;FPayloadBytes:=0;FCompressedBlocks:=0;FRawBlocks:=0;
  FSender := ASender; FActive := True; FBound := False;
  FHello := False; FResumePending := False;
  FHashFailures := 0; FCollector := FLocalCollector;
  FClosing := False; FRemoteClosing := False; FFinalAck := False; FPeerFinal := False;
  FOffset := 0; FSentEnd := 0; FVerifiedSize := 0; FSnapshotSize := -1;
  FConfirmedSize := -1;
  FPeerID := ''; FPeerPath := ''; FReply := ''; ClearPending;
  FVerifiedHash := ''; FSnapshotHash := ''; FLastSend := 0; FLastSnapshot := 0;
  FLastCloseSend := 0;
end;

procedure TLogArchive.SelectSessionSource(const ASource: string);
begin
  Require(not FActive, 'Cannot replace active session log');
  FSource := ASource;
  FSourceID := NewID;
end;

procedure TLogArchive.ClearPending;
var I: Integer;
begin
  for I := 0 to High(FPending) do FPending[I].Packet := '';
  FPendingCount := 0;
end;

procedure TLogArchive.Stop;
begin FActive := False; ClearPending; FReply := ''; end;

procedure TLogArchive.BeginClose(ASize: Int64);
begin
  if FClosing then Exit;
  FClosing := True; FCloseSize := ASize; FLastSnapshot := 0;
end;

procedure TLogArchive.PersistAck;
begin
  SaveText(FRoot + 'acks' + DirectorySeparator + FCollector + '.txt',
    FSourceID + LineEnding + IntToStr(FOffset));
  SaveText(FRoot + 'source.size', IntToStr(ArchiveFileSize(FSource)));
end;

procedure TLogArchive.Receive(const Packet: UTF8String);
var P: TStringList; Kind, ID, Digest: string; Offset, Count, Have: Int64;
  Raw: RawByteString; S: TFileStream; I, AckCount: Integer;
  procedure Fields(N: Integer);
  begin Require(P.Count = N, 'Invalid log archive packet'); end;
begin
  if not FActive then Exit;
  Require(IsArchivePacket(Packet) and (Length(Packet) <= 1900), 'Invalid archive envelope');
  P := TStringList.Create;
  try
    P.StrictDelimiter := True; P.Delimiter := '|'; P.DelimitedText := string(Packet);
    Require(P.Count >= 2, 'Missing archive command'); Kind := P[1];
    if Kind = 'C' then
    begin
      Fields(2);
      if not FRemoteClosing then FReply := LOG_ARCHIVE_PREFIX + 'C';
      FRemoteClosing := True; Exit;
    end;
    if FSender then
    begin
      if Kind = 'H' then
      begin
        Fields(3); Require(SafeID(P[2]), 'Invalid collector ID');
        Require(not FHello or (FCollector = P[2]), 'Collector changed mid-session');
        FHello := True;
        FCollector := P[2];
        FReply := LOG_ARCHIVE_PREFIX + 'B|' + FSourceID;
        Exit;
      end;
      Require(P.Count >= 3, 'Missing source ID');
      Require(FHello, 'Archive resume before handshake');
      Require(P[2] = FSourceID, 'Archive source mismatch');
      if Kind = 'R' then
      begin
        Fields(4); Offset := StrToInt64(P[3]);
        Require((Offset >= 0) and (Offset <= SourceSize), 'Invalid resume offset');
        if FBound and (Offset = FOffset) then Exit;
        { A delayed resume cannot undo an already acknowledged in-flight window.
          Integrity repair requests arrive after the window has drained. }
        if (FPendingCount > 0) and (Offset < FOffset) then Exit;
        if Assigned(FHashJob) then begin FHashJob.WaitFor; FreeAndNil(FHashJob); end;
        FBound := True; FOffset := Offset; FSentEnd := Offset;
        ClearPending; FSnapshotSize := -1;
        FConfirmedSize := -1;
        FLastSnapshot := 0;
      end
      else if Kind = 'A' then
      begin
        Fields(4); Offset := StrToInt64(P[3]);
        AckCount := 0;
        for I := 0 to FPendingCount - 1 do
          if FPending[I].EndOffset = Offset then AckCount := I + 1;
        if AckCount > 0 then
        begin
          Have := FOffset;
          FOffset := Offset;
          for I := AckCount to FPendingCount - 1 do
            FPending[I - AckCount] := FPending[I];
          for I := FPendingCount - AckCount to FPendingCount - 1 do
            FPending[I].Packet := '';
          Dec(FPendingCount, AckCount);
          if FOffset div 65536 > Have div 65536 then PersistAck;
        end;
      end
      else if Kind = 'V' then
      begin
        Fields(5); Count := StrToInt64(P[3]);
        if (Count = FSnapshotSize) and (P[4] = FSnapshotHash) then
        begin
          FConfirmedSize := Count;
          FFinalAck := FClosing and (Count = FCloseSize);
          PersistAck;
        end;
      end
      else raise Exception.Create('Unexpected sender archive command');
    end
    else
    begin
      Require(P.Count >= 3, 'Missing peer archive ID'); ID := P[2];
      Require(SafeID(ID), 'Invalid peer archive ID');
      if Kind = 'B' then
      begin
        Fields(3);
        if (FPeerID <> '') and (FPeerID <> ID) then
          raise Exception.Create('Peer changed archive ID mid-session');
        FPeerID := ID;
        ForceDirectories(FRoot + 'received');
        FPeerPath := FRoot + 'received' + DirectorySeparator + ID + '.log';
        Have := ArchiveFileSize(FPeerPath);
        Require(Have <= LOG_ARCHIVE_MAX_BYTES, 'Received archive too large');
        FReply := LOG_ARCHIVE_PREFIX + 'R|' + ID + '|' + IntToStr(Have);
        FResumePending := True;
        FBound := True; Exit;
      end;
      Require(FBound and (ID = FPeerID), 'Unknown peer archive');
      if (Kind = 'D') or (Kind = 'Z') then
      begin
        if Kind='Z' then begin
          Require(FCompression,'Log compression was not negotiated');Fields(6);
          Count:=StrToInt64(P[4]);
          Require((Count>0) and (Count<=LOG_COMPRESSED_MAX_RAW),'Invalid expanded log size');
          Raw:=DecompressLogBlock(Unhex(P[5]),Count);
        end else begin Fields(5);Raw:=Unhex(P[4]);end;
        Offset := StrToInt64(P[3]);
        Require((Offset >= 0) and (Length(Raw) > 0) and
          (Offset <= LOG_ARCHIVE_MAX_BYTES - Length(Raw)), 'Invalid chunk range');
        Have := ArchiveFileSize(FPeerPath);
        if Offset = Have then
        begin
          FResumePending := False;
          if FileExists(FPeerPath) then
            S := TFileStream.Create(FPeerPath, fmOpenWrite or fmShareDenyNone)
          else S := TFileStream.Create(FPeerPath, fmCreate or fmShareDenyNone);
          try
            S.Position := Have; S.WriteBuffer(Raw[1], Length(Raw));
            Require(FlushFileBuffers(S.Handle), 'Cannot flush received log');
          finally S.Free; end;
          Inc(Have, Length(Raw));
          Inc(FRawBytes,Length(Raw));
          if Kind='Z' then begin Inc(FCompressedBlocks);Inc(FPayloadBytes,Length(P[5]) div 2);end
          else begin Inc(FRawBlocks);Inc(FPayloadBytes,Length(Raw));end;
        end;
        if Offset + Length(Raw) <= Have then
          FReply := LOG_ARCHIVE_PREFIX + 'A|' + ID + '|' + IntToStr(Have)
        else FReply := LOG_ARCHIVE_PREFIX + 'R|' + ID + '|' + IntToStr(Have);
      end
      else if Kind = 'S' then
      begin
        Fields(7); Count := StrToInt64(P[3]); Digest := P[4];
        { A snapshot already in flight can arrive after a corrupt prefix was
          discarded. Keep requesting the durable offset until data resumes. }
        if FResumePending and (Count > ArchiveFileSize(FPeerPath)) then Exit;
        Require((Count >= 0) and (Count <= ArchiveFileSize(FPeerPath)) and
          (Length(Digest) = 64) and ((P[5] = '0') or (P[5] = '1')),
          'Invalid snapshot declaration');
        FResumePending := False;
        if FVerifyPacket <> Packet then
        begin
          if Assigned(FHashJob) then Exit;
          FVerifyPacket := Packet;
          FHashJob := TArchiveHashJob.Create(FPeerPath, Count);
          Exit;
        end;
        if not FCompletingHash then Exit;
        Require(Assigned(FHashJob) and FHashJob.Finished, 'Checksum not ready');
        Require(FHashJob.Error = '', FHashJob.Error);
        if FHashJob.Digest <> Digest then
        begin
          Inc(FHashFailures);
          Require(FHashFailures <= 1, 'Repeated archive integrity failure');
          { Preserve damaged bytes for diagnosis, restart the verified copy. }
          Require(RenameFile(FPeerPath, FPeerPath + '.' + NewID + '.corrupt'),
            'Cannot preserve corrupt archive');
          FVerifiedSize := 0; FVerifiedHash := ''; FPeerFinal := False;
          FResumePending := True;
          FReply := LOG_ARCHIVE_PREFIX + 'R|' + ID + '|0'; Exit;
        end;
        FVerifiedSize := Count; FVerifiedHash := Digest; FPeerFinal := P[5] = '1';
        SaveText(FPeerPath + '.verified', IntToStr(Count) + LineEnding + Digest +
          LineEnding + 'sender snapshot ' + P[6]);
        FReply := LOG_ARCHIVE_PREFIX + 'V|' + ID + '|' + IntToStr(Count) + '|' + Digest;
      end
      else raise Exception.Create('Unexpected collector archive command');
    end;
  finally P.Free; end;
end;

function TLogArchive.NextPacket(ATick: QWord): UTF8String;
var S: TFileStream; Raw, OriginalRaw, PackedData: RawByteString; N: Integer; Limit: Int64;
begin
  Result := '';
  if not FActive then Exit;
  { A continuous window of data/ACKs must not starve the closing request. }
  if FClosing and not FRemoteClosing and (ATick - FLastCloseSend >= 500) then
  begin FLastCloseSend := ATick; Exit(LOG_ARCHIVE_PREFIX + 'C'); end;
  if Assigned(FHashJob) and FHashJob.Finished then
  begin
    Result := CompleteHash;
    if Result <> '' then Exit;
  end;
  if FReply <> '' then
  begin Result := FReply; FReply := ''; Exit; end;
  if not FSender then
  begin
    if not FBound and (ATick - FLastSend >= 500) then
    begin FLastSend := ATick; Result := LOG_ARCHIVE_PREFIX + 'H|' + FCollector; end;
    if FBound and FResumePending and (ATick - FLastSend >= 500) then
    begin
      FLastSend := ATick;
      Result := LOG_ARCHIVE_PREFIX + 'R|' + FPeerID + '|' +
        IntToStr(ArchiveFileSize(FPeerPath));
    end;
    Exit;
  end;
  if not FBound then Exit;
  { Retransmit the oldest unacknowledged block. The memory window is bounded;
    admission and packet pacing still belong to the existing control transport. }
  if (FPendingCount > 0) and (ATick - FPending[0].LastSend >= 500) then
  begin
    FPending[0].LastSend := ATick;
    Exit(FPending[0].Packet);
  end;
  Limit := SourceSize;
  if (FSentEnd < Limit) and (FPendingCount < FWindowSize) then
  begin
    N := LOG_ARCHIVE_CHUNK;
    if FCompression then begin if FClosing then N:=LOG_COMPRESSED_MAX_RAW else N:=4096;end;
    if Limit - FSentEnd < N then N := Limit - FSentEnd;
    S := TFileStream.Create(FSource, fmOpenRead or fmShareDenyNone);
    try S.Position := FSentEnd; SetLength(Raw, N); S.ReadBuffer(Raw[1], N);
    finally S.Free; end;
    OriginalRaw:=Raw;PackedData:='';
    if FCompression then repeat
      PackedData:=CompressLogBlock(Raw);
      if (Length(PackedData)<=LOG_ARCHIVE_CHUNK) or (N<=LOG_ARCHIVE_CHUNK) then Break;
      N:=N div 2;SetLength(Raw,N);
    until False;
    if FCompression and (Length(PackedData)<Length(Raw)) and
      (Length(PackedData)<=LOG_ARCHIVE_CHUNK) then begin
      Result:=LOG_ARCHIVE_PREFIX+'Z|'+FSourceID+'|'+IntToStr(FSentEnd)+'|'+IntToStr(N)+'|'+Hex(PackedData);
      Inc(FCompressedBlocks);Inc(FPayloadBytes,Length(PackedData));
    end else begin
      { Incompressible input retains the old packet size and wire command. }
      N:=LOG_ARCHIVE_CHUNK;if Limit-FSentEnd<N then N:=Limit-FSentEnd;
      Raw:=Copy(OriginalRaw,1,N);
      Result := LOG_ARCHIVE_PREFIX + 'D|' + FSourceID + '|' + IntToStr(FSentEnd) + '|' + Hex(Raw);
      Inc(FRawBlocks);Inc(FPayloadBytes,N);
    end;
    Inc(FRawBytes,N);
    Inc(FSentEnd, N);
    FPending[FPendingCount].Packet := Result;
    FPending[FPendingCount].EndOffset := FSentEnd;
    FPending[FPendingCount].LastSend := ATick;
    Inc(FPendingCount);
    FLastSend := ATick;
    Exit;
  end;
  if FPendingCount > 0 then Exit;
  if (ATick - FLastSnapshot < 10000) and
    not (FClosing and not FFinalAck and (ATick - FLastSnapshot >= 500)) then Exit;
  FLastSnapshot := ATick;
  if Assigned(FHashJob) then Exit;
  if not FClosing and (FConfirmedSize = FOffset) then Exit;
  FSnapshotSize := FOffset;
  FHashJob := TArchiveHashJob.Create(FSource, FSnapshotSize);
end;

function TLogArchive.CompleteHash: UTF8String;
var Packet: UTF8String;
begin
  Result := '';
  try
    Require(FHashJob.Error = '', FHashJob.Error);
    if FSender then
    begin
      FSnapshotHash := FHashJob.Digest;
      Result := LOG_ARCHIVE_PREFIX + 'S|' + FSourceID + '|' + IntToStr(FSnapshotSize) +
        '|' + FSnapshotHash + '|' + IntToStr(Ord(FClosing and (FSnapshotSize = FCloseSize))) +
        '|' + FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now);
    end
    else
    begin
      Packet := FVerifyPacket;
      FCompletingHash := True;
      try Receive(Packet); finally FCompletingHash := False; end;
    end;
  finally
    FreeAndNil(FHashJob); FVerifyPacket := '';
  end;
end;

function TLogArchive.TransferStatistics: string;
begin
  Result:=Format('compression %s, original/payload bytes %d/%d, compressed/raw blocks %d/%d, delivered %d, pending %d',
    [BoolToStr(FCompression,True),FRawBytes,FPayloadBytes,FCompressedBlocks,FRawBlocks,DeliveredBytes,PendingBytes]);
end;

function TLogArchive.CloseReady: Boolean;
begin
  if FSender then Result := FFinalAck else Result := FPeerFinal and (FReply = '');
end;

function TLogArchive.DeliveredBytes: Int64;
begin
  if FSender then Result := FOffset
  else if FPeerPath <> '' then Result := ArchiveFileSize(FPeerPath)
  else Result := 0;
end;

procedure TLogArchive.RetryPacket(const Packet: UTF8String);
begin FReply := Packet; end;

procedure CopyPrefix(const Source, Dest: string; Count: Int64);
var A, B: TFileStream;
begin
  B := TFileStream.Create(Dest + '.tmp', fmCreate);
  try
    if Count > 0 then
    begin
      A := TFileStream.Create(Source, fmOpenRead or fmShareDenyNone);
      try Require(A.Size >= Count, 'Snapshot source shortened'); B.CopyFrom(A, Count);
      finally A.Free; end;
    end;
    Require(FlushFileBuffers(B.Handle), 'Cannot flush original log copy');
  finally B.Free; end;
  Require(MoveFileEx(PChar(Dest + '.tmp'), PChar(Dest),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH), 'Cannot commit original log');
end;

procedure WriteStreamMerge(const LocalPath, RemotePath, Dest, Status: string;
  out LocalLines, PeerLines: Int64);
var A, B: TextFile; ABuf, BBuf: array[0..65535] of Byte;
  LA, LB, Prefix: RawByteString; TA, TB, T: TDateTime;
  HasA, HasB, OwnA, OwnB, UseA: Boolean; S: TFileStream;
  procedure Emit(const Raw: RawByteString);
  begin if Length(Raw) > 0 then S.WriteBuffer(Raw[1], Length(Raw)); end;
  procedure ReadNext(var F: TextFile; out Line: RawByteString;
    var Stamp: TDateTime; out HasLine, Own: Boolean);
  var D: TDateTime;
  begin
    HasLine := not EOF(F);
    if not HasLine then Exit;
    ReadLn(F, Line);
    Own := ParseLogTimestamp(string(Copy(Line, 1, LOG_TIMESTAMP_LENGTH)), D);
    if Own then Stamp := D;
  end;
begin
  LocalLines := 0; PeerLines := 0; TA := 0; TB := 0;
  AssignFile(A, LocalPath); SetTextBuf(A, ABuf); Reset(A);
  try
    AssignFile(B, RemotePath); SetTextBuf(B, BBuf); Reset(B);
    try
      S := TFileStream.Create(Dest + '.tmp', fmCreate);
      try
        Emit('# LetsAssist merged log archive' + LineEnding + '# ' + Status + LineEnding +
          '# Original timestamps; clock offset NOT measured. Use the manifest for counts and hashes.' + LineEnding);
        ReadNext(A, LA, TA, HasA, OwnA); ReadNext(B, LB, TB, HasB, OwnB);
        while HasA or HasB do
        begin
          UseA := HasA and (not HasB or (TA <= TB));
          if UseA then T := TA else T := TB;
          if T > 0 then Prefix := RawByteString(FormatDateTime(LOG_TIMESTAMP_FORMAT, T))
          else Prefix := StringOfChar(' ', LOG_TIMESTAMP_LENGTH);
          if UseA then
          begin
            Emit(Prefix + ' [ASSISTANT]');
            if OwnA then Emit(Copy(LA, LOG_TIMESTAMP_LENGTH + 1, Length(LA)))
            else begin Emit(' '); Emit(LA); end;
            Inc(LocalLines); ReadNext(A, LA, TA, HasA, OwnA);
          end
          else
          begin
            Emit(Prefix + ' [ASSISTED] ');
            if OwnB then Emit(Copy(LB, LOG_TIMESTAMP_LENGTH + 1, Length(LB)))
            else begin Emit(' '); Emit(LB); end;
            Inc(PeerLines); ReadNext(B, LB, TB, HasB, OwnB);
          end;
          Emit(LineEnding);
        end;
        Require(FlushFileBuffers(S.Handle), 'Cannot flush merged log');
      finally S.Free; end;
    finally CloseFile(B); end;
  finally CloseFile(A); end;
  Require(MoveFileEx(PChar(Dest + '.tmp'), PChar(Dest),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH), 'Cannot commit merged log');
end;

function TLogArchive.SaveBundle(const ALocalSource, ADirectory: string;
  ALocalSize: Int64): string;
var Base, LocalPath, RemotePath, Status, LocalDigest, RemoteDigest: string;
  LocalSize, PeerSize: Int64;
  LocalLines, PeerLines: Int64;
begin
  Result := '';
  if FSender then Exit;
  ForceDirectories(ADirectory);
  Base := IncludeTrailingPathDelimiter(ADirectory) + 'LetsAssist-merged-' +
    FormatDateTime('yyyymmdd-hhnnss-zzz', Now) + '-' + Copy(NewID, 1, 8);
  LocalPath := Base + '-assistant.log'; RemotePath := Base + '-assisted.log';
  LocalSize := ALocalSize; PeerSize := ArchiveFileSize(FPeerPath);
  Require((LocalSize >= 0) and (LocalSize <= LOG_ARCHIVE_MAX_BYTES),
    'Local archive exceeds safety limit; source retained');
  CopyPrefix(ALocalSource, LocalPath, LocalSize);
  CopyPrefix(FPeerPath, RemotePath, PeerSize);
  LocalDigest := ArchiveHash(LocalPath, LocalSize);
  RemoteDigest := ArchiveHash(RemotePath, PeerSize);
  Status := 'PARTIAL: final assisted snapshot not confirmed; original retained on assisted machine';
  if FPeerFinal and (FVerifiedSize = PeerSize) and (FVerifiedHash = RemoteDigest) then
    Status := 'COMPLETE THROUGH DECLARED SNAPSHOTS (later shutdown lines remain in the local session file)';
    Result := Base + '.log';
    WriteStreamMerge(LocalPath, RemotePath, Result, Status, LocalLines, PeerLines);
    SaveText(Base + '.manifest', 'status=' + Status + LineEnding +
      'assistant.file=' + ExtractFileName(LocalPath) + LineEnding +
      'assistant.bytes=' + IntToStr(LocalSize) + LineEnding +
      'assistant.lines=' + IntToStr(LocalLines) + LineEnding +
      'assistant.sha256=' + LocalDigest + LineEnding +
      'assisted.file=' + ExtractFileName(RemotePath) + LineEnding +
      'assisted.source=' + FPeerID + LineEnding +
      'assisted.bytes=' + IntToStr(PeerSize) + LineEnding +
      'assisted.lines=' + IntToStr(PeerLines) + LineEnding +
      'assisted.sha256=' + RemoteDigest + LineEnding +
      'assisted.verified_bytes=' + IntToStr(FVerifiedSize) + LineEnding +
      'assisted.verified_sha256=' + FVerifiedHash + LineEnding +
      'scope=current session files through the byte offsets above');
end;

end.
