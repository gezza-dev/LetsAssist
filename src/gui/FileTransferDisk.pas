unit FileTransferDisk;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, LazFileUtils, LazUTF8, fpjson, sha1;
const FILE_BLOCK = 32768;
  FILE_IO_BATCH = 1024*1024;
  FILE_WINDOW = 8*1024*1024;
type
  { Reference counted disk state: a detached job may finish safely after the
    window/session closes. Workers never access forms or the transport. }
  TTransferFile = class
  private
    FRefs: LongInt;
  public
    Stream: THandleStream;
    Path, Temporary: string;
    Size, Position: Int64;
    Hash: TSHA1Context;
    constructor Create;
    procedure Retain;
    procedure Release;
    destructor Destroy; override;
  end;
  TDiskOperation = (doList, doOpenRead, doOpenWrite, doRead, doWrite, doFinish);
  TDiskJob = class
  private
    FRefs, FDone, FCancelled: LongInt;
  public
    Operation: TDiskOperation;
    FileState: TTransferFile;
    Path, Data, Output, Error: string;
    Offset: Integer;
    constructor Create(AOperation: TDiskOperation; AFile: TTransferFile = nil);
    procedure Start;
    procedure Cancel;
    procedure Release;
    function Done: Boolean;
    destructor Destroy; override;
  end;
function FilePathAllowed(const Path: string): Boolean;
function FileJobsPending: LongInt;
implementation
uses {$ifdef windows}Windows,{$else}BaseUnix, Unix,{$endif} {$ifdef darwin}MacFileTransferPaths,{$endif} jsonparser;
var ActiveJobs: LongInt = 0;
type
  TOwnedStream = class(THandleStream)
    destructor Destroy; override;
  end;
  TDiskWorker = class(TThread)
  private FJob: TDiskJob;
  protected procedure Execute; override;
  public constructor Create(AJob: TDiskJob);
  end;
destructor TOwnedStream.Destroy;
begin FileClose(Handle); inherited Destroy; end;
function FileJobsPending: LongInt;
begin Result:=InterlockedCompareExchange(ActiveJobs,0,0); end;
function OpenStream(const Path:string; Mode:Integer):THandleStream;
var H:THandle;
  {$ifdef darwin}Info:Stat;{$endif}
begin
  {$ifdef darwin}
  H:=fpOpen(PChar(Path),O_RDONLY or $100 { Darwin O_NOFOLLOW } or O_NONBLOCK);
  {$else}H:=FileOpenUTF8(Path,Mode);{$endif}
  if H=THandle(-1) then raise Exception.Create('Cannot open file. Check permissions and whether it is in use.');
  {$ifdef darwin}
  if (fpFStat(H,Info)<>0) or not fpS_ISREG(Info.st_mode) then begin
    FileClose(H); raise Exception.Create('Only local filesystem paths are supported.');
  end;
  {$endif}
  Result:=TOwnedStream.Create(H);
end;
function FilePathAllowed(const Path: string): Boolean;
var I, K: Integer; Part, BaseName, Prefix: string;
begin
  Result := False;
  if (Path = '') or (Length(Path) > 1400) then Exit;
  for I := 1 to Length(Path) do if Ord(Path[I]) < 32 then Exit;
  {$ifdef windows}
  if (Length(Path) < 3) or not (UpCase(Path[1]) in ['A'..'Z']) or
    (Copy(Path,2,2) <> ':\') or (Pos(':', Copy(Path,3,MaxInt)) > 0) then Exit;
  if GetDriveTypeW(PWideChar(UTF8Decode(Copy(Path,1,3)))) = DRIVE_REMOTE then Exit;
  Prefix:=Copy(Path,1,3); Part:='';
  for I:=4 to Length(Path)+1 do begin
    if (I>Length(Path)) or (Path[I]='\') then begin
      if Part<>'' then begin
        if (Part[Length(Part)] in [' ','.']) then Exit;
        BaseName:=UpperCase(Part); K:=Pos('.',BaseName);
        if K>0 then BaseName:=Copy(BaseName,1,K-1);
        if (BaseName='CON') or (BaseName='PRN') or (BaseName='AUX') or
          (BaseName='NUL') or (BaseName='CONIN$') or (BaseName='CONOUT$') then Exit;
        if (Length(BaseName)=4) and ((Copy(BaseName,1,3)='COM') or (Copy(BaseName,1,3)='LPT')) and
          (BaseName[4] in ['1'..'9']) then Exit;
        Prefix:=IncludeTrailingPathDelimiter(Prefix)+Part;
        K:=GetFileAttributesW(PWideChar(UTF8Decode(Prefix)));
        if (K<>-1) and ((K and FILE_ATTRIBUTE_REPARSE_POINT)<>0) then Exit;
      end;
      Part:='';
    end else begin
      if Path[I] in ['*','?','"','<','>','|','/'] then Exit;
      Part:=Part+Path[I];
    end;
  end;
  {$else}
  if Path[1] <> '/' then Exit;
  {$ifdef darwin}if not MacTransferPathAllowed(Path) then Exit;{$endif}
  {$endif}
  Result := True;
end;
constructor TTransferFile.Create;
begin inherited Create; FRefs := 1; SHA1Init(Hash); end;
procedure TTransferFile.Retain; begin InterlockedIncrement(FRefs); end;
procedure TTransferFile.Release; begin if InterlockedDecrement(FRefs)=0 then Free; end;
destructor TTransferFile.Destroy;
begin Stream.Free; if Temporary<>'' then DeleteFileUTF8(Temporary); inherited Destroy; end;
constructor TDiskJob.Create(AOperation: TDiskOperation; AFile: TTransferFile);
begin
  inherited Create; FRefs:=1; Operation:=AOperation; FileState:=AFile;
  if Assigned(FileState) then FileState.Retain;
end;
procedure TDiskJob.Release; begin if InterlockedDecrement(FRefs)=0 then Free; end;
procedure TDiskJob.Cancel; begin InterlockedExchange(FCancelled,1); end;
function TDiskJob.Done: Boolean; begin Result:=InterlockedCompareExchange(FDone,0,0)<>0; end;
destructor TDiskJob.Destroy;
begin if Assigned(FileState) then FileState.Release; inherited Destroy; end;
procedure TDiskJob.Start;
begin
  InterlockedIncrement(FRefs); InterlockedIncrement(ActiveJobs);
  try TDiskWorker.Create(Self);
  except InterlockedDecrement(ActiveJobs); Release; raise; end;
end;
constructor TDiskWorker.Create(AJob: TDiskJob);
begin inherited Create(True); FreeOnTerminate:=True; FJob:=AJob; Start; end;
procedure TDiskWorker.Execute;
var J: TDiskJob; F: TTransferFile; S: TSearchRec; A: TJSONArray;
  O, Entry: TJSONObject; Index, N, Code, SuffixAt, SuffixValue, FirstSuffix, DigitIndex: Integer; More: Boolean;
  C: Char; Root, TempName, OriginalPath, Stem, Extension, Candidate, SuffixText: string; Digest: TSHA1Digest; G: TGUID;
  {$ifdef windows}H: THandle;{$else}H: cint;{$endif}
begin
  J:=FJob; F:=J.FileState;
  try
    try
      if InterlockedCompareExchange(J.FCancelled,0,0)<>0 then Exit;
      case J.Operation of
        doList:
          begin
            A:=TJSONArray.Create; O:=TJSONObject.Create;
            try
              O.Add('items',A); Index:=0; More:=False;
              if J.Path='' then begin
                Root:=ExcludeTrailingPathDelimiter(GetUserDir);
                if FilePathAllowed(Root) then A.Add(TJSONObject.Create(['name',Root,'dir',True,'home',True]));
                {$ifdef windows}
                for C:='A' to 'Z' do begin
                  Root:=C+':\';
                  if GetDriveTypeW(PWideChar(UTF8Decode(Root))) in [DRIVE_FIXED,DRIVE_REMOVABLE,DRIVE_CDROM] then
                    A.Add(TJSONObject.Create(['name',Root,'dir',True]));
                end;
                {$else}A.Add(TJSONObject.Create(['name','/','dir',True]));{$endif}
              end else begin
                if not FilePathAllowed(J.Path) then raise Exception.Create('Only local filesystem paths are supported.');
                Code:=FindFirstUTF8(IncludeTrailingPathDelimiter(J.Path)+'*', faAnyFile, S);
                if Code<>0 then begin
                  if not DirectoryExistsUTF8(J.Path) then raise Exception.Create('Folder is unavailable.');
                end else try
                  repeat
                    if InterlockedCompareExchange(J.FCancelled,0,0)<>0 then Exit;
                    if (S.Name='.') or (S.Name='..') then Continue;
                    if Index<J.Offset then begin Inc(Index); Continue; end;
                    Entry:=TJSONObject.Create(['name',S.Name,'dir',(S.Attr and faDirectory)<>0]);
                    if (S.Attr and faDirectory)=0 then Entry.Add('size',S.Size);
                    if (Length(O.AsJSON)+Length(Entry.AsJSON)>1600) then begin Entry.Free; More:=True; Break; end;
                    A.Add(Entry); Inc(Index);
                  until FindNextUTF8(S)<>0;
                finally FindCloseUTF8(S); end;
              end;
              if More then O.Add('next',Index) else O.Add('next',-1);
              J.Output:=O.AsJSON;
            finally O.Free; end;
          end;
        doOpenRead:
          begin
            if not FilePathAllowed(J.Path) then raise Exception.Create('Only local filesystem paths are supported.');
            F.Path:=J.Path; F.Stream:=OpenStream(J.Path,fmOpenRead or fmShareDenyWrite);
            F.Size:=F.Stream.Size;
          end;
        doOpenWrite:
          begin
            if not FilePathAllowed(J.Path) then raise Exception.Create('Only local filesystem paths are supported.');
            F.Path:=J.Path; CreateGUID(G);
            TempName:=J.Path+'.'+Copy(GUIDToString(G),2,36)+'.letsassist-part';
            {$ifdef windows}
            H:=CreateFileW(PWideChar(UTF8Decode(TempName)),GENERIC_WRITE,0,nil,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,0);
            if H=INVALID_HANDLE_VALUE then raise Exception.Create('Cannot create temporary file.');
            {$else}
            H:=fpOpen(PChar(TempName),O_CREAT or O_EXCL or O_WRONLY,&600);
            if H<0 then raise Exception.Create('Cannot create temporary file.');
            {$endif}
            F.Temporary:=TempName;
            F.Stream:=TOwnedStream.Create(H);
          end;
        doRead:
          begin
            SetLength(J.Output,FILE_IO_BATCH); N:=F.Stream.Read(J.Output[1],FILE_IO_BATCH);
            SetLength(J.Output,N);
            if N>0 then SHA1Update(F.Hash,J.Output[1],N);
            Inc(F.Position,N);
            if N=0 then begin SHA1Final(F.Hash,Digest); J.Data:=SHA1Print(Digest); end;
          end;
        doWrite:
          begin
            if (Length(J.Data)=0) or (Length(J.Data)>FILE_IO_BATCH) or
              (F.Position+Length(J.Data)>F.Size) then raise Exception.Create('Invalid file block.');
            F.Stream.WriteBuffer(J.Data[1],Length(J.Data));
            SHA1Update(F.Hash,J.Data[1],Length(J.Data)); Inc(F.Position,Length(J.Data));
          end;
        doFinish:
          begin
            if F.Position<>F.Size then raise Exception.Create('Incomplete file.');
            SHA1Final(F.Hash,Digest);
            if SHA1Print(Digest)<>J.Data then raise Exception.Create('File integrity check failed.');
            {$ifdef windows}
            if not FlushFileBuffers(F.Stream.Handle) then raise Exception.Create('Cannot flush received file.');
            {$else}if fpFsync(F.Stream.Handle)<>0 then raise Exception.Create('Cannot flush received file.');{$endif}
            FreeAndNil(F.Stream);
            if InterlockedCompareExchange(J.FCancelled,0,0)<>0 then Exit;
            OriginalPath:=F.Path; Extension:=ExtractFileExt(ExtractFileName(OriginalPath));
            if Extension=ExtractFileName(OriginalPath) then Extension:='';
            Stem:=Copy(OriginalPath,1,Length(OriginalPath)-Length(Extension)); Index:=0; FirstSuffix:=1;
            { Keep the requested name if available. On collision, continue an
              existing numeric suffix rather than nesting another suffix. }
            SuffixAt:=LastDelimiter('(',Stem);
            if (SuffixAt>Length(ExtractFilePath(OriginalPath))+2) and
              (Stem[SuffixAt-1]=' ') and (Stem[Length(Stem)]=')') then begin
              SuffixText:=Copy(Stem,SuffixAt+1,Length(Stem)-SuffixAt-1);
              for DigitIndex:=1 to Length(SuffixText) do
                if not (SuffixText[DigitIndex] in ['0'..'9']) then begin SuffixText:=''; Break; end;
              if TryStrToInt(SuffixText,SuffixValue) and (SuffixValue>0) and (SuffixValue<High(Integer)) then begin
                FirstSuffix:=SuffixValue+1; Stem:=Copy(Stem,1,SuffixAt-2);
              end;
            end;
            repeat
              if InterlockedCompareExchange(J.FCancelled,0,0)<>0 then Exit;
              if Index=0 then Candidate:=OriginalPath
              else Candidate:=Stem+' ('+IntToStr(Index)+')'+Extension;
              if not FilePathAllowed(Candidate) then raise Exception.Create('Destination filename is not supported.');
              { Claim the final name atomically. A concurrent copy or local file
                creation may win any candidate; never replace its contents. }
              {$ifdef windows}
              if MoveFileW(PWideChar(UTF8Decode(F.Temporary)),PWideChar(UTF8Decode(Candidate))) then Break;
              Code:=GetLastError;
              if not (Code in [ERROR_FILE_EXISTS,ERROR_ALREADY_EXISTS]) and
                not FileExistsUTF8(Candidate) and not DirectoryExistsUTF8(Candidate) then
                raise Exception.Create('Cannot finalize received file.');
              {$else}
              if fpLink(PChar(F.Temporary),PChar(Candidate))=0 then begin DeleteFileUTF8(F.Temporary); Break; end;
              if fpGetErrno<>ESysEEXIST then raise Exception.Create('Cannot finalize received file.');
              {$endif}
              if Index=High(Integer) then raise Exception.Create('No available destination filename.');
              if Index=0 then Index:=FirstSuffix else Inc(Index);
            until False;
            F.Path:=Candidate;
            F.Temporary:='';
          end;
      end;
    except on E:Exception do J.Error:=E.Message; end;
    InterlockedExchange(J.FDone,1);
  finally J.Release; InterlockedDecrement(ActiveJobs); end;
end;
end.
