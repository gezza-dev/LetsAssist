unit FileTransferChecks;
{$mode objfpc}{$H+}
{$ifdef darwin}{$modeswitch objectivec1}{$endif}
interface
procedure RunFileTransferChecks;
implementation
uses Classes, SysUtils, Forms, Graphics, FileTransferForm, FileTransferDisk, FileTransferPaths,
  {$ifdef darwin}CocoaAll, CocoaWSForms, BaseUnix,{$endif} LetsAssistTheme, LazFileUtils, fpjson, jsonparser, sha1, ComCtrls, Controls;
type
  TTreeGesture = class(TTreeView);
  TTestFileForm=class(TFileTransferForm)
  public
    AllowFiles, AllowReceive, UseSelectedDestination, LastPriority: Boolean;
    Destination: string;
    Peer: TTestFileForm;
    BlockTraffic, CorruptHash, CreateCollisionOnAccept, HoldEnd: Boolean;
    protected

      function ApproveIncoming(const AName:string; ASize:Int64; out APath:string):Boolean; override;
    public
      function Deliver(const Packet:UTF8String):Boolean;
      procedure PriorityChanged(Foreground:Boolean);
  end;

function TTestFileForm.ApproveIncoming(const AName:string; ASize:Int64; out APath:string):Boolean;
begin
  if UseSelectedDestination then Exit(inherited ApproveIncoming(AName,ASize,APath));
  APath:=Destination; Result:=AllowReceive;
end;
procedure TTestFileForm.PriorityChanged(Foreground:Boolean);
begin LastPriority:=Foreground; end;
function TTestFileForm.Deliver(const Packet:UTF8String):Boolean;
var O:TJSONObject; Collision:TFileStream; Marker:AnsiString;
begin
  Result:=not BlockTraffic;
  if Result then begin
    O:=GetJSON(Packet) as TJSONObject;
    try
      if HoldEnd and (O.Get('op','')='end') then begin Result:=False; Exit; end;
      if CreateCollisionOnAccept and (O.Get('op','')='accept') then begin
        CreateCollisionOnAccept:=False; Marker:='keep'; Collision:=TFileStream.Create(Destination,fmCreate);
        try Collision.WriteBuffer(Marker[1],Length(Marker)); finally Collision.Free; end;
      end;
      if CorruptHash and (O.Get('op','')='end') then O.Strings['hash']:='bad-hash';
      Peer.ReceivePacket(O.AsJSON);
    finally O.Free; end;
  end;
end;
procedure Check(B:Boolean; const S:string);
begin if not B then raise Exception.Create('File transfer: '+S); end;
procedure Pump(A,B:TTestFileForm; Count:Integer);
var I:Integer;
begin
  for I:=1 to Count do begin A.Poll(nil); B.Poll(nil); Application.Idle(False); Application.ProcessMessages; Sleep(2); end;
end;
procedure WaitTransfer(A,B:TTestFileForm);
var Stop:QWord;
begin
  Stop:=GetTickCount64+15000;
  repeat
    Pump(A,B,1);
    if (A.FTransferID='') and (B.FTransferID='') and (A.FDownloadID='') and (B.FDownloadID='') and (A.FTransfers.Count=0) and (B.FTransfers.Count=0) and (A.FOutgoing.Count=0) and (B.FOutgoing.Count=0) then Exit;
  until GetTickCount64>Stop;
  raise Exception.Create('File transfer timeout in test: '+A.StatusLabel.Caption+' / '+B.StatusLabel.Caption);
end;
procedure CheckRefreshed(A,B:TTestFileForm; Tree:TTreeView; const Path:string; ExpectedSize:Int64);
var Deadline:QWord; Node:TTreeNode; D:TFileNode;
begin
  Deadline:=GetTickCount64+5000;
  repeat
    Pump(A,B,1); Node:=Tree.Items.GetFirstNode;
    while Assigned(Node) do begin
      D:=TFileNode(Node.Data);
      if Assigned(D) and (D.Path=Path) then begin
        Check(D.Size=ExpectedSize,'File listing size mismatch'); Exit;
      end;
      Node:=Node.GetNext;
    end;
  until GetTickCount64>Deadline;
  raise Exception.Create('Destination did not refresh automatically: '+Path);
end;
procedure CheckMultipleSelection(Tree:TTreeView);
var FirstNode,LastNode:TTreeNode; R:TRect;
  procedure ClickNode(Node:TTreeNode; Shift:TShiftState);
  begin
    R:=Node.DisplayRect(True);
    TTreeGesture(Tree).MouseDown(mbLeft,Shift,R.Left+4,(R.Top+R.Bottom) div 2);
    TTreeGesture(Tree).MouseUp(mbLeft,Shift,R.Left+4,(R.Top+R.Bottom) div 2);
  end;
begin
  FirstNode:=Tree.Items.GetFirstNode; LastNode:=FirstNode.GetNextSibling;
  Tree.SetFocus; Application.ProcessMessages;
  ClickNode(FirstNode,[]); ClickNode(LastNode,[ssCtrl]);
  Check(Tree.SelectionCount=2,'Ctrl selection did not retain both files');
  ClickNode(FirstNode,[]); ClickNode(LastNode,[ssShift]);
  Check(Tree.SelectionCount=2,'Shift range selection failed');
end;
procedure RunFileTransferChecks;
var A,B:TTestFileForm; Base,Source,Dest,UnicodeFile:string; S:TFileStream;
  TargetDir,OtherDir:string;
  Bytes:array[0..10239]of Byte; I:Integer; G:TGUID; Shot:TBitmap; PNG:TPortableNetworkGraphic;
  J:TDiskJob; F:TTransferFile; Deadline:QWord; SourceHash:string; D:TFileNode; Node:TTreeNode; O:TJSONObject; OldPPI:Integer; Search:TSearchRec;
begin
  CreateGUID(G);
  {$ifdef windows}Base:=IncludeTrailingPathDelimiter(GetEnvironmentVariable('LOCALAPPDATA'));
  {$else}Base:='/private/tmp/';{$endif}
  Base:=Base+'file-tests-'+GUIDToString(G);
  ForceDirectoriesUTF8(Base); Source:=Base+PathDelim+'source.bin'; Dest:=Base+PathDelim+'received.bin';
  Check(TransferChildPath('C:\Users\Test','file.txt')='C:\Users\Test\file.txt','Windows peer child path');
  Check(TransferChildPath('/Users/Test','file.txt')='/Users/Test/file.txt','Mac peer child path');
  Check(TransferParentPath('C:\file.txt')='C:\','Windows peer root parent');
  Check(TransferParentPath('/file.txt')='/','Mac peer root parent');
  Check(TransferParentPath('C:\Users\Test\file.txt')='C:\Users\Test','Windows peer file parent');
  Check(TransferParentPath('/Users/Test/file.txt')='/Users/Test','Mac peer file parent');
  Check(SameTransferPath('C:\Users\Test','c:\users\test'),'Windows peer case comparison');
  Check(not SameTransferPath('/Users/Test','/Users/test'),'Mac peer distinct case');
  for I:=0 to High(Bytes) do Bytes[I]:=I mod 251;
  S:=TFileStream.Create(Source,fmCreate); try S.WriteBuffer(Bytes,SizeOf(Bytes)); finally S.Free; end;
  SourceHash:=SHA1Print(SHA1File(Source));
  {$ifdef darwin}
  Check(FilePathAllowed(Source),'Local Mac file denied');
  Check(not FilePathAllowed(Base+'/../escape'),'Mac parent traversal allowed');
  Check(fpSymlink(PChar(Source),PChar(Base+'/link'))=0,'Cannot create private symlink fixture');
  Check(not FilePathAllowed(Base+'/link'),'Mac symlink leaf allowed');
  Check(fpSymlink(PChar(Base),PChar(Base+'/directory-link'))=0,'Cannot create directory link fixture');
  Check(not FilePathAllowed(Base+'/directory-link/source.bin'),'Mac symlink parent allowed');
  Check(fpMkFifo(PChar(Base+'/fifo'),&600)=0,'Cannot create private FIFO fixture');
  Check(not FilePathAllowed(Base+'/fifo'),'Mac special file allowed');
  Check(not FilePathAllowed('/dev/null'),'Mac device file allowed');
  {$endif}
  A:=TTestFileForm.Create(nil); B:=TTestFileForm.Create(nil);
  try
    A.Peer:=B; B.Peer:=A; A.OnSendPacket:=@A.Deliver; B.OnSendPacket:=@B.Deliver;
    A.AllowFiles:=True; B.AllowFiles:=True; A.AllowReceive:=True; B.AllowReceive:=True; B.Destination:=Dest;
    A.SetConnection(True,'Technician test peer','Assisted test peer',True); B.SetConnection(True,'Local test peer','Remote test peer');
    A.FillTree(A.RemoteTree,nil,'{"items":[{"name":"C:\\Users\\Test","dir":true}]}');
    A.FillTree(A.RemoteTree,A.RemoteTree.Items.GetFirstNode,'{"items":[{"name":"file.txt","dir":false}]}');
    Node:=A.RemoteTree.Items.GetFirstNode.GetFirstChild; A.RemoteTree.Selected:=Node;
    Check(TFileNode(Node.Data).Path='C:\Users\Test\file.txt','Tree joined peer path using local OS');
    Check(A.SelectedDirectory(A.RemoteTree)='C:\Users\Test','Tree extracted wrong peer directory');
    A.RemoteTree.Items.Clear;
    B.OpenBrowser; Pump(A,B,100);
    Check(A.Visible and not B.Visible,'File browser must open only on the assisted peer');
    Check(A.FRemoteAllowed,'permission negotiation failed');
    Check(A.RemoteTree.Items.Count>0,'remote roots missing');
    Check(A.LocalTree.Items.Count>0,'local roots missing');
    Check((A.LocalTree.Font.Color=THEME_TEXT) and (A.RemoteTree.Font.Color=THEME_TEXT), 'File browser text ignores theme');
    Check(not(tvoThemedDraw in A.LocalTree.Options) and not(tvoThemedDraw in A.RemoteTree.Options), 'System theme overrides file tree text');
    Shot:=A.GetFormImage;try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../preview-052-file-browser.bmp');finally Shot.Free;end;
    Check(Assigned(A.LocalTree.Selected) and A.LocalTree.Selected.Expanded,'Local Home not expanded');
    Check(Assigned(A.RemoteTree.Selected) and A.RemoteTree.Selected.Expanded,'Remote Home not expanded');
    Check(A.SelectedDirectory(A.LocalTree)=ExcludeTrailingPathDelimiter(GetUserDir),'Local default not Home');
    Check(A.SelectedDirectory(A.RemoteTree)=ExcludeTrailingPathDelimiter(GetUserDir),'Remote default not peer Home');
    Check(A.FindComponent('SaveDialog')=nil,'Save dialog still exists');
    Check((A.LocalHeader.Sections.Count=2) and (A.RemoteHeader.Sections.Count=2),'Missing file columns');
    A.OnPriority:=@A.PriorityChanged; B.OnPriority:=@B.PriorityChanged;
    A.FForeground:=False; A.Show; A.BringToFront;
    {$ifdef darwin}NSApp.activateIgnoringOtherApps(True);
    TCocoaWSCustomForm.GetWindowFromHandle(A).makeKeyAndOrderFront(nil);{$endif}
    Pump(A,B,100);

    Check(A.LastPriority and B.LastPriority,'Foreground file priority not applied on both peers');
    A.Hide; Pump(A,B,10); Check(not A.LastPriority and not B.LastPriority,'Background file priority not restored'); A.OpenBrowser;
    Check(A.LocalPanel.Left<A.RemotePanel.Left,'remote/local order');
    Check(Abs(A.RemotePanel.Width-A.LocalPanel.Width)<=2,'halves differ');
    Shot:=A.GetFormImage; PNG:=TPortableNetworkGraphic.Create;
    try PNG.Assign(Shot); PNG.SaveToFile(ExtractFilePath(ParamStr(0))+'../file-transfer-layout.png'); finally PNG.Free; Shot.Free; end;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(FileExistsUTF8(Dest),'received file missing');
    Check(SHA1Print(SHA1File(Dest))=SourceHash,'received bytes differ');
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(Dest))=SourceHash,'existing file overwritten');
    Check(SHA1Print(SHA1File(Base+PathDelim+'received (1).bin'))=SourceHash,'First numbered copy missing');
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(Base+PathDelim+'received (2).bin'))=SourceHash,'Second numbered copy missing');
    ForceDirectoriesUTF8(Base+PathDelim+'received (3).bin');
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(Base+PathDelim+'received (4).bin'))=SourceHash,'Directory collision not skipped');
    B.Destination:=Base+PathDelim+'DOCET_v.3.26.03.57 (1).exe';
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(FileExistsUTF8(B.Destination),'Available numbered name changed');
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(Base+PathDelim+'DOCET_v.3.26.03.57 (2).exe'))=SourceHash,'Numbered suffix did not advance to 2');
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(Base+PathDelim+'DOCET_v.3.26.03.57 (3).exe'))=SourceHash,'Occupied next suffix not skipped');
    Check(not FileExistsUTF8(Base+PathDelim+'DOCET_v.3.26.03.57 (1) (1).exe'),'Nested suffix created');
    B.Destination:=Base+PathDelim+'LICENSE';
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(Base+PathDelim+'LICENSE (1)'))=SourceHash,'Extensionless duplicate name incorrect');
    B.Destination:=Base+PathDelim+'race.bin'; B.CreateCollisionOnAccept:=True;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(Base+PathDelim+'race (1).bin'))=SourceHash,'Late collision did not choose another name');
    S:=TFileStream.Create(B.Destination,fmOpenRead); try Check(S.Size=4,'Late collision original overwritten'); finally S.Free; end;
    B.Destination:=Base+PathDelim+'rejected.bin'; B.AllowReceive:=False;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(not FileExistsUTF8(B.Destination),'rejected file created'); B.AllowReceive:=True;
    B.Destination:=Base+PathDelim+'bad-hash.bin'; A.CorruptHash:=True;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(not FileExistsUTF8(B.Destination),'bad integrity file finalized'); A.CorruptHash:=False;
    A.Destination:=Base+PathDelim+'reverse.bin';
    CreateGUID(G); B.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(A.Destination))=SourceHash,'reverse transfer differs');
    { Empty files, UTF-8 filesystem names and the real multi-selection queue. }
    UnicodeFile:=Base+PathDelim+'caf'+#$C3#$A9+'-'+#$E6#$96#$87+'.bin';
    Check(RenameFileUTF8(Source,UnicodeFile),'Unicode rename failed');
    B.Destination:=Base+PathDelim+'unicode-copy.bin';
    CreateGUID(G); A.StartSending(UnicodeFile,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(B.Destination))=SourceHash,'Unicode source differs');
    Check(RenameFileUTF8(UnicodeFile,Source),'Source rename back failed');
    S:=TFileStream.Create(Base+PathDelim+'empty.bin',fmCreate); S.Free;
    B.Destination:=Base+PathDelim+'empty-copy.bin';
    CreateGUID(G); A.StartSending(Base+PathDelim+'empty.bin',GUIDToString(G)); WaitTransfer(A,B);
    Check(FileExistsUTF8(B.Destination),'Empty file missing');
    S:=TFileStream.Create(B.Destination,fmOpenRead); try Check(S.Size=0,'Empty file size'); finally S.Free; end;
    { Large directory listings remain below the protocol limit and continue. }
    for I:=1 to 45 do begin S:=TFileStream.Create(Base+PathDelim+'entry-'+IntToStr(I)+StringOfChar('x',60),fmCreate); S.Free; end;
    J:=TDiskJob.Create(doList); J.Path:=Base; J.Start;
    try
      Deadline:=GetTickCount64+5000; while not J.Done and (GetTickCount64<Deadline) do Sleep(1);
      Check(J.Done and (J.Error=''),'Directory listing failed');
      Check(Length(J.Output)<1800,'Unbounded listing');
      O:=GetJSON(J.Output) as TJSONObject;
      try Check(O.Get('next',-1)>0,'Large directory has no continuation'); finally O.Free; end;
    finally J.Release; end;
    A.LocalTree.Items.Clear;
    D:=TFileNode.Create; D.Path:=Source; Node:=A.LocalTree.Items.AddObject(nil,'source',D); Node.MultiSelected:=True;
    D:=TFileNode.Create; D.Path:=Base+PathDelim+'empty.bin'; Node:=A.LocalTree.Items.AddObject(nil,'empty',D); Node.MultiSelected:=True;
    Application.ProcessMessages; CheckMultipleSelection(A.LocalTree);
    A.ReceiveClicked(nil); Check(A.FTransfers.Count=2,'Multi-selection not queued'); A.CancelClicked(nil);
    Check(A.FTransfers.Count=0,'Cancel did not clear pending queue');
    OldPPI:=A.PixelsPerInch;
    for I:=1 to 3 do begin
      A.AutoAdjustLayout(lapAutoAdjustForDPI,OldPPI,I*96,A.Width,A.Width*I*96 div OldPPI);
      OldPPI:=I*96; A.FormResize(nil); Application.ProcessMessages;
      Check(Abs(A.RemotePanel.Width-A.LocalPanel.Width)<=2,'DPI panel proportions');
      Check(A.PendingList.Top+A.PendingList.Height<=A.Footer.ClientHeight,'DPI queue clipped');
      Check(A.PendingList.Left+A.PendingList.Width<=A.Footer.ClientWidth,'DPI queue extends beyond right edge');
    end;
    B.Destination:=Base+PathDelim+'canceled.bin'; A.BlockTraffic:=True;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); Pump(A,B,25); A.CancelClicked(nil);
    A.BlockTraffic:=False; Pump(A,B,30); Check(not FileExistsUTF8(B.Destination),'canceled file created');
    B.Destination:=Base+PathDelim+'partial.bin'; A.HoldEnd:=True; { Keep finalization pending for deterministic cancellation. }
    CreateGUID(G); A.StartSending(Source,GUIDToString(G));
    Deadline:=GetTickCount64+5000;
    repeat Pump(A,B,1); until (Assigned(B.FFile) and (B.FFile.Position>0)) or (GetTickCount64>Deadline);
    Check(Assigned(B.FFile) and (B.FFile.Position>0),'Partial copy did not start');
    B.CancelClicked(nil); Pump(A,B,10); A.HoldEnd:=False; Pump(A,B,40);
    Check(not FileExistsUTF8(B.Destination),'Canceled partial copy finalized');
    Check(FindFirstUTF8(Base+PathDelim+'*.letsassist-part',faAnyFile,Search)<>0,'Temporary copy not cleaned up');
    A.UseSelectedDestination:=True; B.UseSelectedDestination:=True;
    TargetDir:=Base+PathDelim+'selected'; OtherDir:=Base+PathDelim+'other'; ForceDirectoriesUTF8(TargetDir); ForceDirectoriesUTF8(OtherDir);
    A.LocalTree.Items.Clear; A.RemoteTree.Items.Clear;
    D:=TFileNode.Create; D.Path:=Source; Node:=A.LocalTree.Items.AddObject(nil,'source',D); Node.MultiSelected:=True;
    D:=TFileNode.Create; D.Path:=TargetDir; D.IsDirectory:=True; Node:=A.RemoteTree.Items.AddObject(nil,'destination',D); A.RemoteTree.Selected:=Node;
    A.ReceiveClicked(nil);
    D:=TFileNode.Create; D.Path:=OtherDir; D.IsDirectory:=True; Node:=A.RemoteTree.Items.AddObject(nil,'changed destination',D); A.RemoteTree.Selected:=Node;
    WaitTransfer(A,B);
    Check(FileExistsUTF8(TargetDir+PathDelim+'source.bin'),'Send ignored destination snapshot');
    Check(not FileExistsUTF8(OtherDir+PathDelim+'source.bin'),'Send followed changed destination');
    CheckRefreshed(A,B,A.RemoteTree,TargetDir+PathDelim+'source.bin',SizeOf(Bytes));
    Check(A.SelectedDirectory(A.RemoteTree)=OtherDir,'Refresh changed selection outside destination');
    A.LocalTree.Items.Clear; A.RemoteTree.Items.Clear;
    D:=TFileNode.Create; D.Path:=Source; Node:=A.RemoteTree.Items.AddObject(nil,'remote source',D); Node.MultiSelected:=True;
    D:=TFileNode.Create; D.Path:=OtherDir; D.IsDirectory:=True; Node:=A.LocalTree.Items.AddObject(nil,'download destination',D); A.LocalTree.Selected:=Node;
    A.FAllowed:=False; { A requested download needs no reverse browsing grant. }
    A.SendClicked(nil); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(OtherDir+PathDelim+'source.bin'))=SourceHash,'Receive ignored selected directory');
    CheckRefreshed(A,B,A.LocalTree,OtherDir+PathDelim+'source.bin',SizeOf(Bytes));
    ForceDirectoriesUTF8(OtherDir+PathDelim+'denied');
    CreateGUID(G); B.StartSending(Source,GUIDToString(G),OtherDir+PathDelim+'denied'); WaitTransfer(A,B);
    Check(not FileExistsUTF8(OtherDir+PathDelim+'denied'+PathDelim+'source.bin'),'Unsolicited write accepted without session permission');
    { More than two flow-control windows: catches ACK/deferred-write deadlocks. }
    S:=TFileStream.Create(Base+PathDelim+'large.bin',fmCreate);
    try for I:=1 to 2048 do S.WriteBuffer(Bytes,SizeOf(Bytes)); finally S.Free; end;
    Deadline:=GetTickCount64; CreateGUID(G); A.StartSending(Base+PathDelim+'large.bin',GUIDToString(G),TargetDir); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(TargetDir+PathDelim+'large.bin'))=SHA1Print(SHA1File(Base+PathDelim+'large.bin')),'Pipelined 20 MB transfer differs');
    WriteLn('PASS selected destinations, Home expansion, foreground priority, unauthorized write refusal; 20 MB pipeline ms=',GetTickCount64-Deadline);
    A.Hide; B.OpenBrowser; Pump(A,B,20);
    Check(A.Visible and not B.Visible,'Reopen created a second file window');
    Check(Pos('Assisted computer:',A.LocalLabel.Caption)=1,'Left peer label ambiguous');
    Check(Pos('Technician computer:',A.RemoteLabel.Caption)=1,'Right peer label ambiguous');
    Check(A.FindComponent('RevokeButton')=nil,'Revocation button still exists');
    A.SetConnection(False,'',''); B.SetConnection(False,'','');
    Check(not A.PollTimer.Enabled and not B.PollTimer.Enabled,'timers survive disconnect');
    Check(not B.FAllowed,'consent survives disconnect');
    Check(not FilePathAllowed('\\server\share\file'),'UNC accepted');
    Check(not FilePathAllowed('C:\file:stream'),'ADS accepted');
    Check(not FilePathAllowed('relative.txt'),'relative path accepted');
    Check(not FilePathAllowed('C:\CON'),'DOS device accepted');
    Check(not FilePathAllowed('C:\NUL.txt'),'DOS device extension accepted');
    Check(not FilePathAllowed('C:\folder\..\file'),'Parent path accepted');
    Deadline:=GetTickCount64+5000;
    while (FileJobsPending>0) and (GetTickCount64<Deadline) do Sleep(1);
    Check(FileJobsPending=0,'Disk jobs remain after disconnect');
    WriteLn('PASS file transfer: shared window, roots, size columns, destination refresh in both directions, byte integrity, numbered duplicates, concurrent destination creation, cancellation and disconnect.');
  finally A.Free; B.Free; end;
end;
end.
