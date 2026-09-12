unit FileTransferChecks;
{$mode objfpc}{$H+}
interface
procedure RunFileTransferChecks;
implementation
uses Classes, SysUtils, Forms, Graphics, FileTransferForm, FileTransferDisk,
  LazFileUtils, fpjson, jsonparser, sha1, ComCtrls, Controls;
type
  TTestFileForm=class(TFileTransferForm)
  public
    AllowFiles, AllowReceive: Boolean;
    Destination: string;
    Peer: TTestFileForm;
    BlockTraffic, CorruptHash: Boolean;
    protected
      function ApproveAccess: Boolean; override;
      function ApproveIncoming(const AName:string; ASize:Int64; out APath:string):Boolean; override;
    public
      function Deliver(const Packet:UTF8String):Boolean;
  end;
function TTestFileForm.ApproveAccess:Boolean; begin Result:=AllowFiles; end;
function TTestFileForm.ApproveIncoming(const AName:string; ASize:Int64; out APath:string):Boolean;
begin APath:=Destination; Result:=AllowReceive; end;
function TTestFileForm.Deliver(const Packet:UTF8String):Boolean;
var O:TJSONObject;
begin
  Result:=not BlockTraffic;
  if Result then begin
    O:=GetJSON(Packet) as TJSONObject;
    try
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
  for I:=1 to Count do begin A.Poll(nil); B.Poll(nil); Application.ProcessMessages; Sleep(2); end;
end;
procedure WaitTransfer(A,B:TTestFileForm);
var Stop:QWord;
begin
  Stop:=GetTickCount64+15000;
  repeat
    Pump(A,B,1);
    if (A.FTransferID='') and (B.FTransferID='') and (A.FOutgoing.Count=0) and (B.FOutgoing.Count=0) then Exit;
  until GetTickCount64>Stop;
  raise Exception.Create('File transfer timeout in test: '+A.StatusLabel.Caption+' / '+B.StatusLabel.Caption);
end;
procedure RunFileTransferChecks;
var A,B:TTestFileForm; Base,Source,Dest,UnicodeFile:string; S:TFileStream;
  Bytes:array[0..10239]of Byte; I:Integer; G:TGUID; Shot:TBitmap; PNG:TPortableNetworkGraphic;
  J:TDiskJob; F:TTransferFile; Deadline:QWord; SourceHash:string; D:TFileNode; Node:TTreeNode; O:TJSONObject; OldPPI:Integer; Search:TSearchRec;
begin
  CreateGUID(G); Base:=IncludeTrailingPathDelimiter(GetEnvironmentVariable('LOCALAPPDATA'))+'file-tests-'+GUIDToString(G);
  ForceDirectoriesUTF8(Base); Source:=Base+'\source.bin'; Dest:=Base+'\received.bin';
  for I:=0 to High(Bytes) do Bytes[I]:=I mod 251;
  S:=TFileStream.Create(Source,fmCreate); try S.WriteBuffer(Bytes,SizeOf(Bytes)); finally S.Free; end;
  SourceHash:=SHA1Print(SHA1File(Source));
  A:=TTestFileForm.Create(nil); B:=TTestFileForm.Create(nil);
  try
    A.Peer:=B; B.Peer:=A; A.OnSendPacket:=@A.Deliver; B.OnSendPacket:=@B.Deliver;
    A.AllowFiles:=True; B.AllowFiles:=True; A.AllowReceive:=True; B.AllowReceive:=True; B.Destination:=Dest;
    A.SetConnection(True,'Remote test peer','Local test peer'); B.SetConnection(True,'Local test peer','Remote test peer');
    A.OpenBrowser; Pump(A,B,100);
    Check(A.FRemoteAllowed,'permission negotiation failed');
    Check(A.RemoteTree.Items.Count>0,'remote roots missing');
    Check(A.LocalTree.Items.Count>0,'local roots missing');
    Check(A.RemotePanel.Left<A.LocalPanel.Left,'remote/local order');
    Check(Abs(A.RemotePanel.Width-A.LocalPanel.Width)<=2,'halves differ');
    Shot:=A.GetFormImage; PNG:=TPortableNetworkGraphic.Create;
    try PNG.Assign(Shot); PNG.SaveToFile(ExtractFilePath(ParamStr(0))+'../file-transfer-layout.png'); finally PNG.Free; Shot.Free; end;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(FileExistsUTF8(Dest),'received file missing');
    Check(SHA1Print(SHA1File(Dest))=SourceHash,'received bytes differ');
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(Dest))=SourceHash,'existing file overwritten');
    B.Destination:=Base+'\rejected.bin'; B.AllowReceive:=False;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(not FileExistsUTF8(B.Destination),'rejected file created'); B.AllowReceive:=True;
    B.Destination:=Base+'\bad-hash.bin'; A.CorruptHash:=True;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(not FileExistsUTF8(B.Destination),'bad integrity file finalized'); A.CorruptHash:=False;
    A.Destination:=Base+'\reverse.bin';
    CreateGUID(G); B.StartSending(Source,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(A.Destination))=SourceHash,'reverse transfer differs');
    { Empty files, UTF-8 filesystem names and the real multi-selection queue. }
    UnicodeFile:=Base+'\caf'+#$C3#$A9+'-'+#$E6#$96#$87+'.bin';
    Check(RenameFileUTF8(Source,UnicodeFile),'Unicode rename failed');
    B.Destination:=Base+'\unicode-copy.bin';
    CreateGUID(G); A.StartSending(UnicodeFile,GUIDToString(G)); WaitTransfer(A,B);
    Check(SHA1Print(SHA1File(B.Destination))=SourceHash,'Unicode source differs');
    Check(RenameFileUTF8(UnicodeFile,Source),'Source rename back failed');
    S:=TFileStream.Create(Base+'\empty.bin',fmCreate); S.Free;
    B.Destination:=Base+'\empty-copy.bin';
    CreateGUID(G); A.StartSending(Base+'\empty.bin',GUIDToString(G)); WaitTransfer(A,B);
    Check(FileExistsUTF8(B.Destination),'Empty file missing');
    S:=TFileStream.Create(B.Destination,fmOpenRead); try Check(S.Size=0,'Empty file size'); finally S.Free; end;
    { Large directory listings remain below the protocol limit and continue. }
    for I:=1 to 45 do begin S:=TFileStream.Create(Base+'\entry-'+IntToStr(I)+StringOfChar('x',60),fmCreate); S.Free; end;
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
    D:=TFileNode.Create; D.Path:=Base+'\empty.bin'; Node:=A.LocalTree.Items.AddObject(nil,'empty',D); Node.MultiSelected:=True;
    A.SendClicked(nil); Check(A.FTransfers.Count=2,'Multi-selection not queued'); A.CancelClicked(nil);
    Check(A.FTransfers.Count=0,'Cancel did not clear pending queue');
    OldPPI:=A.PixelsPerInch;
    for I:=1 to 3 do begin
      A.AutoAdjustLayout(lapAutoAdjustForDPI,OldPPI,I*96,A.Width,A.Width*I*96 div OldPPI);
      OldPPI:=I*96; A.FormResize(nil); Application.ProcessMessages;
      Check(Abs(A.RemotePanel.Width-A.LocalPanel.Width)<=2,'DPI panel proportions');
      Check(A.PendingList.Top+A.PendingList.Height<=A.Footer.ClientHeight,'DPI queue clipped');
      Check(A.PendingList.Left+A.PendingList.Width<=A.Footer.ClientWidth,'DPI queue extends beyond right edge');
    end;
    B.Destination:=Base+'\canceled.bin'; A.BlockTraffic:=True;
    CreateGUID(G); A.StartSending(Source,GUIDToString(G)); Pump(A,B,25); A.CancelClicked(nil);
    A.BlockTraffic:=False; Pump(A,B,30); Check(not FileExistsUTF8(B.Destination),'canceled file created');
    B.Destination:=Base+'\partial.bin';
    CreateGUID(G); A.StartSending(Source,GUIDToString(G));
    Deadline:=GetTickCount64+5000;
    repeat Pump(A,B,1); until (Assigned(B.FFile) and (B.FFile.Position>0)) or (GetTickCount64>Deadline);
    Check(Assigned(B.FFile) and (B.FFile.Position>0),'Partial copy did not start');
    B.CancelClicked(nil); Pump(A,B,40);
    Check(not FileExistsUTF8(B.Destination),'Canceled partial copy finalized');
    Check(FindFirstUTF8(Base+'\*.letsassist-part',faAnyFile,Search)<>0,'Temporary copy not cleaned up');
    B.RevokeClicked(nil); Pump(A,B,10); Check(not A.FRemoteAllowed,'revocation ignored');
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
    WriteLn('PASS file transfer: two-peer consent, roots, byte integrity, reverse direction, overwrite refusal, rejected offer, corrupt digest, cancellation, revocation and disconnect.');
  finally A.Free; B.Free; end;
end;
end.
