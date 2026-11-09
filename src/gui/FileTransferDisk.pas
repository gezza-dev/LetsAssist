unit FileTransferDisk;
{$mode objfpc}{$H+}
{$ifdef darwin}{$modeswitch objectivec1}{$endif}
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
  TDiskOperation = (doList, doOpenRead, doOpenWrite, doRead, doWrite, doFinish,
    doCreateDirectory, doDelete);
  TDiskJob = class
  private
    FRefs, FDone, FCancelled: LongInt;
  public
    Operation: TDiskOperation;
    FileState: TTransferFile;
    Path, Data, Output, Error: string;
    Offset: Integer;
    ShowHidden:Boolean;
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
uses {$IFDEF LINUX}LetsAssistLinuxFileFlags,{$ENDIF}
  {$ifdef windows}Windows, ShellApi, ActiveX,{$else}BaseUnix, Unix,{$endif}
  {$ifdef linux}Linux,LinuxFileTransferPaths,{$endif}
  {$ifdef darwin}MacFileTransferPaths, CocoaAll,{$endif} jsonparser, FileTransferPaths;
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
function FileDisplayName(const Path,Name:string):string;
{$ifdef windows}var Info:TSHFileInfoW;{$endif}
{$ifdef darwin}var DisplayName:NSString;{$endif}
begin
  Result:=Name;
  {$ifdef windows}
  Info:=Default(TSHFileInfoW);
  if SHGetFileInfoW(PWideChar(UTF8Decode(Path)),0,Info,SizeOf(Info),SHGFI_DISPLAYNAME)<>0 then
    Result:=UTF8Encode(UnicodeString(PWideChar(@Info.szDisplayName[0])));
  {$endif}
  {$ifdef darwin}
  { The bundle allows mixed localizations so Finder resources follow the
    peer system language, independently of our English application strings. }
  DisplayName:=NSFileManager.defaultManager.displayNameAtPath(NSSTR(PChar(Path)));
  if Assigned(DisplayName) then Result:=string(DisplayName.UTF8String);
  {$endif}
  if (Result='') or (Result=Path) then Result:=Name;
end;
function FileEntryHidden(const Path:string;const Search:TSearchRec):Boolean;
{$ifdef darwin}var Value:id;URL:NSURL;{$endif}
begin
  {$ifdef windows}Result:=(Search.Attr and FILE_ATTRIBUTE_HIDDEN)<>0;
  {$else}Result:=(Search.Name<>'') and (Search.Name[1]='.');{$endif}
  {$ifdef darwin}
  Value:=nil;URL:=NSURL.fileURLWithPath(NSSTR(PChar(Path)));
  if Assigned(URL) and URL.getResourceValue_forKey_error(@Value,NSURLIsHiddenKey,nil) and Assigned(Value) then
    Result:=Result or NSNumber(Value).boolValue;
  {$endif}
end;
function OpenStream(const Path:string; Mode:Integer):THandleStream;
var H:THandle;
  {$if defined(darwin) or defined(linux)}Info:Stat;{$endif}
begin
  {$if defined(darwin)}
  H:=fpOpen(PChar(Path),O_RDONLY or $100 { Darwin O_NOFOLLOW } or O_NONBLOCK);
  {$elseif defined(linux)}
  H:=fpOpen(PChar(Path),O_RDONLY or LINUX_OPEN_NOFOLLOW or O_NONBLOCK or O_CLOEXEC);
  {$else}H:=FileOpenUTF8(Path,Mode);{$endif}
  if H=THandle(-1) then raise Exception.Create('Cannot open file. Check permissions and whether it is in use.');
  {$if defined(darwin) or defined(linux)}
  if (fpFStat(H,Info)<>0) or not fpS_ISREG(Info.st_mode) then begin
    FileClose(H); raise Exception.Create('Only local filesystem paths are supported.');
  end;
  {$endif}
  {$ifdef linux}
  if not LinuxTransferHandleAllowed(H) then begin
    FileClose(H);raise Exception.Create('Only local filesystem paths are supported.');
  end;
  {$endif}
  Result:=TOwnedStream.Create(H);
end;
function FilePathAllowed(const Path: string): Boolean;
var I, K: Integer; Part, BaseName, Prefix: string;
  {$if not defined(windows) and not defined(darwin) and not defined(linux)}Info:Stat;{$endif}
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
  {$ifdef linux}if not LinuxTransferPathAllowed(Path) then Exit;{$endif}
  {$if not defined(darwin) and not defined(linux)}
  Prefix:='';Part:='';
  for I:=2 to Length(Path)+1 do begin
    if (I>Length(Path)) or (Path[I]='/') then begin
      if (Part='.') or (Part='..') then Exit;
      if Part<>'' then begin
        Prefix:=Prefix+'/'+Part;
        if (fpLStat(PChar(Prefix),Info)=0) and
          not (fpS_ISREG(Info.st_mode) or fpS_ISDIR(Info.st_mode)) then Exit;
      end;
      Part:='';
    end else Part:=Part+Path[I];
  end;
  {$endif}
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
  Values:TJSONData;ChildPath,DisplayName:string;Hidden:Boolean;
  {$ifdef windows}ComInitialized:Boolean;{$endif}
  {$ifdef darwin}Pool:NSAutoreleasePool;{$endif}
  {$ifdef windows}H: THandle;{$else}H: cint;{$endif}
  procedure CheckCancelled;
  begin
    if InterlockedCompareExchange(J.FCancelled,0,0)<>0 then raise Exception.Create('File operation canceled.');
  end;
  procedure DeleteEntry(const Path:string;Depth:Integer);
  var Search:TSearchRec;ResultCode:Integer;
    {$ifdef windows}Attributes:DWORD;{$else}Info,ParentInfo:Stat;{$endif}
  begin
    CheckCancelled;
    if (Depth>128) or not FilePathAllowed(Path) or
      SameTransferPath(ExcludeTrailingPathDelimiter(Path),ExcludeTrailingPathDelimiter(GetUserDir)) or
      SameTransferPath(Path,TransferParentPath(Path)) then
      raise Exception.Create('This location cannot be deleted.');
    {$ifdef windows}
    Attributes:=GetFileAttributesW(PWideChar(UTF8Decode(Path)));
    if (Attributes=INVALID_FILE_ATTRIBUTES) or ((Attributes and FILE_ATTRIBUTE_REPARSE_POINT)<>0) then
      raise Exception.Create('Item is unavailable or is a symbolic link/reparse point.');
    {$else}
    if (fpLStat(PChar(Path),Info)<>0) or
      not (fpS_ISREG(Info.st_mode) or fpS_ISDIR(Info.st_mode)) then
      raise Exception.Create('Only regular local files and folders can be deleted.');
    { Do not descend into mounted drive roots, including /Volumes on macOS. }
    if fpS_ISDIR(Info.st_mode) and
      (fpLStat(PChar(TransferParentPath(Path)),ParentInfo)=0) and
      (Info.st_dev<>ParentInfo.st_dev) then raise Exception.Create('Drive roots cannot be deleted.');
    {$endif}
    if DirectoryExistsUTF8(Path) then begin
      ResultCode:=FindFirstUTF8(IncludeTrailingPathDelimiter(Path)+'*',faAnyFile,Search);
      if ResultCode=0 then try
        repeat
          if (Search.Name='.') or (Search.Name='..') then Continue;
          DeleteEntry(TransferChildPath(Path,Search.Name),Depth+1);
        until FindNextUTF8(Search)<>0;
      finally FindCloseUTF8(Search);end;
      CheckCancelled;
      if not RemoveDirUTF8(Path) then raise Exception.Create('Cannot delete folder: '+Path);
    end else if not DeleteFileUTF8(Path) then raise Exception.Create('Cannot delete file: '+Path);
  end;
begin
  J:=FJob; F:=J.FileState;
  {$ifdef windows}ComInitialized:=False;{$endif}
  {$ifdef darwin}Pool:=nil;{$endif}
  try
    try
      if InterlockedCompareExchange(J.FCancelled,0,0)<>0 then Exit;
      if J.Operation=doList then begin
        {$ifdef windows}ComInitialized:=CoInitializeEx(nil,COINIT_APARTMENTTHREADED)>=0;{$endif}
        {$ifdef darwin}Pool:=NSAutoreleasePool.alloc.init;{$endif}
      end;
      case J.Operation of
        doCreateDirectory:
          begin
            if not FilePathAllowed(J.Path) or not DirectoryExistsUTF8(J.Path) or
              not TransferNameAllowed(J.Data) then raise Exception.Create('Invalid folder name or parent folder.');
            Candidate:=TransferChildPath(J.Path,J.Data);
            if not FilePathAllowed(Candidate) then raise Exception.Create('Folder name or location is not supported.');
            CheckCancelled;
            if not CreateDirUTF8(Candidate) then raise Exception.Create('Cannot create folder. It may already exist, or access is denied.');
          end;
        doDelete:
          begin
            if not FilePathAllowed(J.Path) or not DirectoryExistsUTF8(J.Path) then raise Exception.Create('Folder is unavailable.');
            Values:=GetJSON(J.Data);
            try
              if not (Values is TJSONArray) or (Values.Count=0) or (Values.Count>256) then
                raise Exception.Create('Select between 1 and 256 items to delete.');
              { Validate the entire batch before deleting its first entry. }
              for Index:=0 to Values.Count-1 do
                if (Values.Items[Index].JSONType<>jtString) or not TransferNameAllowed(Values.Items[Index].AsString) then
                  raise Exception.Create('Invalid item name.');
              for Index:=0 to Values.Count-1 do DeleteEntry(TransferChildPath(J.Path,Values.Items[Index].AsString),0);
            finally Values.Free;end;
          end;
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
                    A.Add(TJSONObject.Create(['name',Root,'dir',True,'drive',True]));
                end;
                {$else}
                A.Add(TJSONObject.Create(['name','/','dir',True,'drive',True]));
                {$ifdef darwin}
                { Mounted local volumes, including removable drives. Keep the
                  same no-network/no-symlink policy as file operations. }
                Code:=FindFirstUTF8('/Volumes/*',faDirectory,S);
                if Code=0 then try
                  repeat
                    if (S.Name='.') or (S.Name='..') or ((S.Attr and faDirectory)=0) then Continue;
                    Root:='/Volumes/'+S.Name;
                    if FilePathAllowed(Root) then
                      A.Add(TJSONObject.Create(['name',Root,'dir',True,'drive',True]));
                  until FindNextUTF8(S)<>0;
                finally FindCloseUTF8(S);end;
                {$endif}
                {$endif}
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
                    ChildPath:=TransferChildPath(J.Path,S.Name);
                    { Never advertise compatibility junctions or other entries
                      rejected by the existing local-files-only policy. }
                    if not FilePathAllowed(ChildPath) then begin Inc(Index);Continue;end;
                    Hidden:=FileEntryHidden(ChildPath,S);
                    if Hidden and not J.ShowHidden then begin Inc(Index);Continue;end;
                    Entry:=TJSONObject.Create(['name',S.Name,'dir',(S.Attr and faDirectory)<>0]);
                    if (S.Attr and faDirectory)<>0 then begin
                      DisplayName:=FileDisplayName(ChildPath,S.Name);
                      if DisplayName<>S.Name then Entry.Add('display',DisplayName);
                    end;
                    if Hidden then Entry.Add('hidden',True);
                    if (S.Attr and faDirectory)=0 then Entry.Add('size',S.Size);
                    { A localized label can make one item exceed the usual
                      page budget. Always make progress with that single item. }
                    if (A.Count>0) and (Length(O.AsJSON)+Length(Entry.AsJSON)>1600) then begin Entry.Free; More:=True; Break; end;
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
  finally
    {$ifdef windows}if ComInitialized then CoUninitialize;{$endif}
    {$ifdef darwin}if Assigned(Pool) then Pool.drain;{$endif}
    J.Release; InterlockedDecrement(ActiveJobs);
  end;
end;
end.
