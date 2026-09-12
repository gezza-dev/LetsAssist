unit FileTransferForm;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Dialogs,
  fpjson, jsonparser, base64, FileTransferDisk;
type
  TSendFilePacket = function(const Packet: UTF8String): Boolean of object;
  TFileActivity = procedure(const AText: UTF8String) of object;
  TFileNode = class
    Path: string;
    IsDirectory, Loaded: Boolean;
    Offset: Integer;
  end;
  TFileTransferForm = class(TForm)
    RemotePanel, LocalPanel, ActionPanel, Footer: TPanel;
    RemoteLabel, LocalLabel, StatusLabel: TLabel;
    RemotePathLabel, LocalPathLabel: TLabel;
    RemoteTree, LocalTree: TTreeView;
    SendButton, ReceiveButton, CancelButton, RefreshButton, RevokeButton: TButton;
    Progress: TProgressBar;
    PendingList: TListBox;
    SaveDialog: TSaveDialog;
    PollTimer: TTimer;
    procedure FormResize(Sender: TObject);
    procedure TreeExpanding(Sender: TObject; Node: TTreeNode; var AllowExpansion: Boolean);
    procedure TreeDeletion(Sender: TObject; Node: TTreeNode);
    procedure TreeChanged(Sender: TObject; Node: TTreeNode);
    procedure SendClicked(Sender: TObject);
    procedure ReceiveClicked(Sender: TObject);
    procedure CancelClicked(Sender: TObject);
    procedure RefreshClicked(Sender: TObject);
    procedure RevokeClicked(Sender: TObject);
    procedure Poll(Sender: TObject);
  {$ifdef LETSASSIST_TEST_ACCESS}public{$else}private{$endif}
    FConnected, FAllowed, FRemoteAllowed, FPrompted, FDialog: Boolean;
    FGeneration: Integer;
    FSend: TSendFilePacket;
    FActivity: TFileActivity;
    FQueueViewText: string;
    FOutgoing: TStringList;
    FIncoming: TStringList;
    FTransfers: TStringList;
    FJob, FLocalJob, FListJob: TDiskJob;
    FFile: TTransferFile;
    FTransferID, FMode, FPhase, FDownloadID: string;
    FRemoteListID, FServiceListID: string;
    FRemoteNode, FLocalNode: TTreeNode;
    FLastActivity, FStarted: QWord;
    FRemoteListTick: QWord;
    FSentPosition: Int64;
    procedure Queue(O: TJSONObject);
    procedure StartJob(Op: TDiskOperation; const Path: string = ''; const Data: string = '');
    procedure ResetTransfer(const AText: string);
    procedure Browse(Node: TTreeNode; Remote: Boolean);
    procedure FillTree(Tree: TTreeView; Node: TTreeNode; const AText: string);
    procedure StartSending(const Path, ID: string);
    procedure JobComplete;
    function SelectedFile(Tree: TTreeView): string;
    procedure SetStatus(const AText: string);
    procedure QueueSelection(Tree: TTreeView; const Direction: string);
  protected
    function ApproveAccess: Boolean; virtual;
    function ApproveIncoming(const AName: string; ASize: Int64; out APath: string): Boolean; virtual;
  public
    constructor Create(AOwner:TComponent); override;
    destructor Destroy; override;
    procedure SetConnection(AActive: Boolean; const PeerName, LocalName: string);
    procedure OpenBrowser;
    procedure ReceivePacket(const Packet: UTF8String);
    property OnSendPacket: TSendFilePacket read FSend write FSend;
    property OnActivity: TFileActivity read FActivity write FActivity;
  end;
implementation
uses LazFileUtils, LetsAssistTheme, Math;
{$R *.lfm}
function ParseObject(const Data:string):TJSONObject;
var Value:TJSONData;
begin
  Value:=GetJSON(Data);
  if not (Value is TJSONObject) then begin Value.Free; raise Exception.Create('Invalid file message.'); end;
  Result:=TJSONObject(Value);
end;
function Token: string;
var G:TGUID;
begin CreateGUID(G); Result:=GUIDToString(G); end;
function ValidToken(const S:string):Boolean;
var G:TGUID;
begin Result:=False; if Length(S)<>38 then Exit; try G:=StringToGUID(S); Result:=GUIDToString(G)=S; except end; end;
constructor TFileTransferForm.Create(AOwner:TComponent);
begin inherited Create(AOwner); FOutgoing:=TStringList.Create; FIncoming:=TStringList.Create;
  FTransfers:=TStringList.Create; ApplyTheme(Self); end;
destructor TFileTransferForm.Destroy;
begin
  PollTimer.Enabled:=False; FSend:=nil; ResetTransfer('');
  if Assigned(FLocalJob) then FLocalJob.Release;
  if Assigned(FListJob) then FListJob.Release;
  FTransfers.Free; FIncoming.Free; FOutgoing.Free; inherited Destroy;
end;
procedure TFileTransferForm.SetStatus(const AText:string);
begin StatusLabel.Caption:=AText; end;
procedure TFileTransferForm.SetConnection(AActive:Boolean; const PeerName, LocalName:string);
begin
  if FConnected=AActive then Exit;
  Inc(FGeneration); FConnected:=AActive;
  FAllowed:=False; FRemoteAllowed:=False; FPrompted:=False;
  FOutgoing.Clear; FIncoming.Clear; FTransfers.Clear; ResetTransfer('No file transfer in progress.');
  if Assigned(FListJob) then begin FListJob.Cancel; FListJob.Release; FListJob:=nil; end;
  if Assigned(FLocalJob) then begin FLocalJob.Cancel; FLocalJob.Release; FLocalJob:=nil; end;
  FRemoteListID:=''; FDownloadID:=''; FRemoteNode:=nil; FLocalNode:=nil;
  RemoteTree.Items.Clear; LocalTree.Items.Clear;
  RemoteLabel.Caption:='Remote computer: '+PeerName;
  LocalLabel.Caption:='This computer: '+LocalName;
  PollTimer.Enabled:=AActive;
  if not AActive then begin SetStatus('Session ended. Incomplete files were discarded.'); Hide; end;
end;
procedure TFileTransferForm.FormResize(Sender:TObject);
var R:TRect;
begin
  RemotePanel.Width:=Max(1,(ClientWidth-ActionPanel.Width) div 2);
end;
procedure TFileTransferForm.OpenBrowser;
var R:TRect;
begin
  if not FConnected then Exit;
  R:=Screen.MonitorFromWindow(Handle).WorkareaRect;
  if Width>R.Right-R.Left then Width:=R.Right-R.Left;
  if Height>R.Bottom-R.Top then Height:=R.Bottom-R.Top;
  if Left<R.Left then Left:=R.Left;
  if Top<R.Top then Top:=R.Top;
  if Left+Width>R.Right then Left:=R.Right-Width;
  if Top+Height>R.Bottom then Top:=R.Bottom-Height;
  Show; BringToFront;
  if LocalTree.Items.Count=0 then Browse(nil,False);
  if not FRemoteAllowed then begin Queue(TJSONObject.Create(['op','access'])); SetStatus('Waiting for permission to browse remote files...'); end
  else if RemoteTree.Items.Count=0 then Browse(nil,True);
end;
procedure TFileTransferForm.Queue(O:TJSONObject);
var S:string;
begin
  try
    S:=O.AsJSON;
    if Length(S)>1900 then raise Exception.Create('Path or message is too long.');
    if FOutgoing.Count>=32 then raise Exception.Create('File message queue is full.');
    FOutgoing.Add(S);
  finally O.Free; end;
end;
procedure TFileTransferForm.StartJob(Op:TDiskOperation; const Path:string; const Data:string);
begin
  if Assigned(FJob) then raise Exception.Create('A disk operation is already in progress.');
  FJob:=TDiskJob.Create(Op,FFile); FJob.Path:=Path; FJob.Data:=Data; FJob.Start;
end;
procedure TFileTransferForm.ResetTransfer(const AText:string);
begin
  if (FTransferID<>'') and Assigned(FActivity) then
    if Assigned(FFile) then
      FActivity(Format('id=%s mode=%s bytes=%d/%d elapsedMs=%d result=%s',
        [FTransferID,FMode,FFile.Position,FFile.Size,GetTickCount64-FStarted,AText]))
    else FActivity('id='+FTransferID+' result='+AText);
  if Assigned(FJob) then begin FJob.Cancel; FJob.Release; FJob:=nil; end;
  if Assigned(FFile) then begin FFile.Release; FFile:=nil; end;
  FTransferID:=''; FMode:=''; FPhase:=''; FDownloadID:='';
  Progress.Position:=0; SetStatus(AText);
end;
procedure TFileTransferForm.TreeDeletion(Sender:TObject; Node:TTreeNode);
begin TObject(Node.Data).Free; Node.Data:=nil; end;
procedure TFileTransferForm.TreeChanged(Sender:TObject; Node:TTreeNode);
var P:string;
begin
  P:=''; if Assigned(Node) and Assigned(Node.Data) then P:=TFileNode(Node.Data).Path;
  if Sender=RemoteTree then RemotePathLabel.Caption:=P else LocalPathLabel.Caption:=P;
end;
procedure TFileTransferForm.FillTree(Tree:TTreeView; Node:TTreeNode; const AText:string);
var O:TJSONObject; A:TJSONArray; E:TJSONObject; I,N:Integer; D,AParent:TFileNode; Child:TTreeNode; Root:string;
begin
  O:=ParseObject(AText);
  try
    A:=O.Arrays['items']; Root:='';
    if Assigned(Node) then begin AParent:=TFileNode(Node.Data); Root:=AParent.Path; AParent.Loaded:=True; end;
    for I:=0 to A.Count-1 do begin
      E:=A.Objects[I];
      D:=TFileNode.Create; D.IsDirectory:=E.Get('dir',False); D.Offset:=0;
      if Root='' then D.Path:=E.Get('name','') else begin
        if (E.Get('name','')='') or (Pos('/',E.Get('name',''))>0) or
          (Pos('\',E.Get('name',''))>0) or (E.Get('name','')='..') then begin D.Free; Continue; end;
        D.Path:=IncludeTrailingPathDelimiter(Root)+E.Get('name','');
      end;
      Child:=Tree.Items.AddChildObject(Node,E.Get('name',''),D);
      Child.HasChildren:=D.IsDirectory;
    end;
    N:=O.Get('next',-1);
    if (N>=0) and Assigned(Node) then begin
      D:=TFileNode.Create; D.Path:=Root; D.IsDirectory:=True; D.Offset:=N;
      Child:=Tree.Items.AddChildObject(Node,'Load more...',D); Child.HasChildren:=True;
    end;
    if Assigned(Node) then Node.Expanded:=True;
  finally O.Free; end;
end;
procedure TFileTransferForm.Browse(Node:TTreeNode; Remote:Boolean);
var Path:string; Offset:Integer; D:TFileNode;
begin
  Path:=''; Offset:=0;
  if Assigned(Node) then begin
    D:=TFileNode(Node.Data); if not Assigned(D) or not D.IsDirectory then Exit;
    Path:=D.Path; Offset:=D.Offset;
    if D.Loaded then Exit;
  end;
  if Remote then begin
    if not FRemoteAllowed or (FRemoteListID<>'') then Exit;
    FRemoteNode:=Node; FRemoteListID:=Token;
    FRemoteListTick:=GetTickCount64;
    Queue(TJSONObject.Create(['op','list','id',FRemoteListID,'path',Path,'offset',Offset]));
  end else begin
    if Assigned(FLocalJob) then Exit;
    FLocalNode:=Node; FLocalJob:=TDiskJob.Create(doList);
    FLocalJob.Path:=Path; FLocalJob.Offset:=Offset; FLocalJob.Start;
  end;
end;
procedure TFileTransferForm.TreeExpanding(Sender:TObject; Node:TTreeNode; var AllowExpansion:Boolean);
begin
  try Browse(Node,Sender=RemoteTree); except on E:Exception do SetStatus(E.Message); end;
end;
function TFileTransferForm.SelectedFile(Tree:TTreeView):string;
var D:TFileNode;
begin
  Result:=''; if Tree.Selected=nil then Exit;
  D:=TFileNode(Tree.Selected.Data); if Assigned(D) and not D.IsDirectory then Result:=D.Path;
end;
procedure TFileTransferForm.StartSending(const Path,ID:string);
begin
  if FTransferID<>'' then begin Queue(TJSONObject.Create(['op','error','id',ID,'text','Another file transfer is in progress.'])); Exit; end;
  FFile:=TTransferFile.Create; FTransferID:=ID; FMode:='send'; FPhase:='opening';
  FStarted:=GetTickCount64; FLastActivity:=FStarted; FSentPosition:=0;
  StartJob(doOpenRead,Path); SetStatus('Opening file...');
end;
procedure TFileTransferForm.QueueSelection(Tree:TTreeView; const Direction:string);
var I,Added:Integer; D:TFileNode;
begin
  if not FConnected then Exit;
  Added:=0;
  for I:=0 to Integer(Tree.SelectionCount)-1 do begin
    D:=TFileNode(Tree.Selections[I].Data);
    if Assigned(D) and not D.IsDirectory and (FTransfers.Count<100) then begin
      FTransfers.Add(Direction+D.Path); Inc(Added);
    end;
  end;
  if Added=0 then SetStatus('Select one or more files. Folder transfers are not supported yet.')
  else SetStatus(IntToStr(Added)+' file(s) queued.');
end;
procedure TFileTransferForm.SendClicked(Sender:TObject);
begin QueueSelection(LocalTree,'S'); end;
procedure TFileTransferForm.ReceiveClicked(Sender:TObject);
begin if FRemoteAllowed then QueueSelection(RemoteTree,'R'); end;
procedure TFileTransferForm.CancelClicked(Sender:TObject);
var ID:string;
begin
  FTransfers.Clear;
  ID:=FTransferID; if ID='' then ID:=FDownloadID;
  if ID<>'' then begin FOutgoing.Clear; Queue(TJSONObject.Create(['op','cancel','id',ID])); end;
  ResetTransfer('File transfer canceled.');
end;
procedure TFileTransferForm.RefreshClicked(Sender:TObject);
begin
  if Assigned(FLocalJob) or (FRemoteListID<>'') then Exit;
  RemoteTree.Items.Clear; LocalTree.Items.Clear;
  Browse(nil,False); if FRemoteAllowed then Browse(nil,True);
end;
procedure TFileTransferForm.RevokeClicked(Sender:TObject);
begin
  FAllowed:=False;
  if Assigned(FListJob) then begin FListJob.Cancel; FListJob.Release; FListJob:=nil; end;
  CancelClicked(nil); Queue(TJSONObject.Create(['op','revoked']));
  SetStatus('Remote access to local files has been revoked for this session.');
end;
function TFileTransferForm.ApproveAccess: Boolean;
begin
  Show; BringToFront;
  Result:=MessageDlg('File access',
    RemoteLabel.Caption+LineEnding+'Allow this computer to browse and read your local files for this session?'+LineEnding+
    'Incoming files always require your approval. You can revoke access in this window.',mtConfirmation,[mbYes,mbNo],0)=mrYes;
end;
function TFileTransferForm.ApproveIncoming(const AName:string; ASize:Int64; out APath:string):Boolean;
var D:TFileNode;
begin
  Show; BringToFront;
  SaveDialog.Title:='Receive '+AName+' ('+IntToStr(ASize)+' bytes)'; SaveDialog.FileName:=AName;
  if Assigned(LocalTree.Selected) then begin D:=TFileNode(LocalTree.Selected.Data);
    if Assigned(D) and D.IsDirectory then SaveDialog.InitialDir:=D.Path; end;
  Result:=SaveDialog.Execute; APath:=SaveDialog.FileName;
end;
procedure TFileTransferForm.ReceivePacket(const Packet:UTF8String);
var O:TJSONObject; Op,ID,AName,P,Data:string; N:Int64; Generation:Integer; Accepted:Boolean; D:TFileNode;
begin
  if not FConnected then Exit;
  if FDialog then begin
    if (Length(Packet)<=1900) and (FIncoming.Count<32) then FIncoming.Add(Packet);
    Exit;
  end;
  O:=nil;
  try try
    if Length(Packet)>1900 then Exit;
    O:=ParseObject(Packet); Op:=O.Get('op',''); ID:=O.Get('id','');
    if (ID<>'') and not ValidToken(ID) then Exit;
    if Op='access' then begin
      if not FPrompted then begin
        FPrompted:=True; FDialog:=True; Generation:=FGeneration;
        try
          Accepted:=ApproveAccess;
        finally FDialog:=False; end;
        if not FConnected or (Generation<>FGeneration) then Exit;
        FAllowed:=Accepted;
      end;
      Queue(TJSONObject.Create(['op','access-result','allowed',FAllowed])); Exit;
    end;
    if Op='access-result' then begin FRemoteAllowed:=O.Get('allowed',False);
      if FRemoteAllowed then begin Browse(nil,True); SetStatus('Remote file access granted.'); end
      else SetStatus('Remote file access was not granted.'); Exit;
    end;
    if Op='revoked' then begin FRemoteAllowed:=False; FRemoteListID:=''; RemoteTree.Items.Clear;
      if (FMode='receive') or (FDownloadID<>'') then CancelClicked(nil); Exit; end;
    if Op='list' then begin
      if not FAllowed or (ID='') then Exit;
      if Assigned(FListJob) then begin Queue(TJSONObject.Create(['op','error','id',ID,'text','Folder listing is busy.'])); Exit; end;
      N:=O.Get('offset',Int64(0)); if (N<0) or (N>1000000) then Exit;
      FServiceListID:=ID; FListJob:=TDiskJob.Create(doList);
      FListJob.Path:=O.Get('path',''); FListJob.Offset:=N; FListJob.Start; Exit;
    end;
    if Op='listed' then begin
      if (ID='') or (ID<>FRemoteListID) or not FRemoteAllowed then Exit;
      FillTree(RemoteTree,FRemoteNode,O.AsJSON); FRemoteListID:=''; Exit;
    end;
    if Op='get' then begin if FAllowed and (ID<>'') then StartSending(O.Get('path',''),ID); Exit; end;
    if Op='offer' then begin
      if ID='' then Exit;
      if FTransferID<>'' then begin Queue(TJSONObject.Create(['op','error','id',ID,'text','Another transfer is in progress.'])); Exit; end;
      AName:=O.Get('name',''); N:=O.Get('size',Int64(-1));
      if (N<0) or (N>Int64(1099511627776)) or (AName='') or (Length(AName)>1024) or
        (Pos('/',AName)>0) or (Pos('\',AName)>0) or (Pos(':',AName)>0) or (Pos(#0,AName)>0) then Exit;
      FDialog:=True; Generation:=FGeneration;
      try
        Accepted:=ApproveIncoming(AName,N,P);
      finally FDialog:=False; end;
      if not FConnected or (Generation<>FGeneration) then Exit;
      FDownloadID:='';
      if not Accepted then begin Queue(TJSONObject.Create(['op','cancel','id',ID])); Exit; end;
      FTransferID:=ID; FMode:='receive'; FPhase:='opening'; FFile:=TTransferFile.Create;
      FFile.Size:=N; FStarted:=GetTickCount64; FLastActivity:=FStarted;
      StartJob(doOpenWrite,P); Exit;
    end;
    if Op='error' then begin
      if ID=FRemoteListID then begin FRemoteListID:=''; SetStatus('Remote folder is unavailable.'); end;
      if (ID<>'') and ((ID=FTransferID) or (ID=FDownloadID)) then ResetTransfer('Remote file operation failed: '+Copy(O.Get('text',''),1,200));
      Exit;
    end;
    if (Op='cancel') and (ID<>'') and (ID=FDownloadID) then
    begin FDownloadID:=''; SetStatus('Remote file request canceled.'); Exit; end;
    if (ID='') or (ID<>FTransferID) then Exit;
    FLastActivity:=GetTickCount64;
    if Op='cancel' then begin ResetTransfer('File transfer canceled by the other computer.'); Exit; end;
    if (Op='accept') and (FMode='send') and (FPhase='offer') then begin FPhase:='reading'; StartJob(doRead); Exit; end;
    if (Op='ack') and (FMode='send') and (FPhase='ack') then begin
      if O.Get('offset',Int64(-1))<>FSentPosition then raise Exception.Create('Invalid acknowledgment.');
      FPhase:='reading'; StartJob(doRead); Exit;
    end;
    if (Op='chunk') and (FMode='receive') and (FPhase='receiving') then begin
      if Assigned(FJob) or (O.Get('offset',Int64(-1))<>FFile.Position) then raise Exception.Create('Unexpected file offset.');
      Data:=DecodeStringBase64(O.Get('data',''),True);
      if (Length(Data)=0) or (Length(Data)>FILE_BLOCK) then raise Exception.Create('Invalid file block.');
      StartJob(doWrite,'',Data); Exit;
    end;
    if (Op='end') and (FMode='receive') and (FPhase='receiving') and not Assigned(FJob) then begin
      FPhase:='finishing'; StartJob(doFinish,'',O.Get('hash','')); Exit;
    end;
    if (Op='done') and (FMode='send') and (FPhase='done') then ResetTransfer('File sent successfully.');
  except on E:Exception do begin
    if FTransferID<>'' then begin
      if FOutgoing.Count<32 then Queue(TJSONObject.Create(['op','error','id',FTransferID,'text','File transfer failed.']));
      ResetTransfer('File operation failed: '+E.Message);
    end else SetStatus('File operation failed: '+E.Message);
  end; end;
  finally O.Free; end;
end;
procedure TFileTransferForm.JobComplete;
var J:TDiskJob; Op:TDiskOperation;
begin
  J:=FJob; FJob:=nil;
  try
    if J.Error<>'' then begin
      Queue(TJSONObject.Create(['op','error','id',FTransferID,'text',Copy(J.Error,1,200)]));
      ResetTransfer(J.Error); Exit;
    end;
    Op:=J.Operation;
    case Op of
      doOpenRead: begin
        if FFile.Size>Int64(1099511627776) then raise Exception.Create('File exceeds the 1 TB limit.');
        FPhase:='offer'; Queue(TJSONObject.Create(['op','offer','id',FTransferID,'name',ExtractFileName(FFile.Path),'size',FFile.Size]));
        SetStatus('Waiting for the recipient to choose a destination...'); end;
      doOpenWrite: begin FPhase:='receiving'; Queue(TJSONObject.Create(['op','accept','id',FTransferID])); end;
      doRead: begin
        if J.Output='' then begin
          if FFile.Position<>FFile.Size then raise Exception.Create('Source file changed during transfer.');
          FPhase:='done'; Queue(TJSONObject.Create(['op','end','id',FTransferID,'hash',J.Data]));
        end else begin
          FPhase:='ack'; FSentPosition:=FFile.Position;
          Queue(TJSONObject.Create(['op','chunk','id',FTransferID,'offset',FFile.Position-Length(J.Output),'data',EncodeStringBase64(J.Output)]));
        end;
      end;
      doWrite: Queue(TJSONObject.Create(['op','ack','id',FTransferID,'offset',FFile.Position]));
      doFinish: begin Queue(TJSONObject.Create(['op','done','id',FTransferID])); ResetTransfer('File received and integrity verified.'); end;
      else ;
    end;
    if Assigned(FFile) and (FPhase<>'offer') then begin
      if FFile.Size>0 then Progress.Position:=Round(FFile.Position/FFile.Size*100);
      SetStatus(Format('%d / %d bytes | %.1f KB/s',[FFile.Position,FFile.Size,
        FFile.Position/Max(1,(GetTickCount64-FStarted))/1.024]));
    end;
    FLastActivity:=GetTickCount64;
  finally J.Release; end;
end;
procedure TFileTransferForm.Poll(Sender:TObject);
var O:TJSONObject; Packet:string; I:Integer;
begin
  if not FConnected or FDialog then Exit;
  try
    if FIncoming.Count>0 then begin
      Packet:=FIncoming[0]; FIncoming.Delete(0); ReceivePacket(Packet);
    end;
    if (FRemoteListID<>'') and (GetTickCount64-FRemoteListTick>30000) then
    begin FRemoteListID:=''; SetStatus('Folder listing timed out. Refresh to retry.'); end;
    if Assigned(FLocalJob) and FLocalJob.Done then begin
      try if FLocalJob.Error='' then FillTree(LocalTree,FLocalNode,FLocalJob.Output)
        else SetStatus(FLocalJob.Error);
      finally FLocalJob.Cancel; FLocalJob.Release; FLocalJob:=nil; end;
    end;
    if Assigned(FListJob) and FListJob.Done then begin
      try
        if FListJob.Error<>'' then O:=TJSONObject.Create(['op','error','id',FServiceListID,'text','Folder is unavailable.'])
        else begin O:=ParseObject(FListJob.Output); O.Add('op','listed'); O.Add('id',FServiceListID); end;
        Queue(O);
      finally FListJob.Cancel; FListJob.Release; FListJob:=nil; end;
    end;
    if Assigned(FJob) and FJob.Done then JobComplete;
    if (FTransferID='') and (FDownloadID='') and (FTransfers.Count>0) then begin
      Packet:=FTransfers[0]; FTransfers.Delete(0);
      if Packet[1]='S' then StartSending(Copy(Packet,2,MaxInt),Token)
      else if FRemoteAllowed then begin
        FDownloadID:=Token; FLastActivity:=GetTickCount64;
        Queue(TJSONObject.Create(['op','get','id',FDownloadID,'path',Copy(Packet,2,MaxInt)]));
      end;
    end;
    if FQueueViewText<>FTransfers.Text then begin
      FQueueViewText:=FTransfers.Text;
      PendingList.Items.BeginUpdate;
      try
        PendingList.Items.Clear;
        for I:=0 to FTransfers.Count-1 do begin
          Packet:=FTransfers[I];
          if Packet[1]='S' then PendingList.Items.Add('Send: '+Copy(Packet,2,MaxInt))
          else PendingList.Items.Add('Receive: '+Copy(Packet,2,MaxInt));
        end;
      finally PendingList.Items.EndUpdate; end;
    end;
    if (FOutgoing.Count>0) and Assigned(FSend) and FSend(FOutgoing[0]) then FOutgoing.Delete(0);
    if ((FTransferID<>'') or (FDownloadID<>'')) and (GetTickCount64-FLastActivity>180000) then begin
      CancelClicked(nil); SetStatus('File transfer timed out.');
    end;
  except on E:Exception do begin CancelClicked(nil); SetStatus(E.Message); end; end;
end;
end.
