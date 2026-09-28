unit FileTransferForm;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Dialogs,
  fpjson, jsonparser, base64, FileTransferDisk;
type
  TSendFilePacket = function(const Packet: UTF8String): Boolean of object;
  TFilePriority = procedure(Foreground:Boolean) of object;
  TFileActivity = procedure(const AText: UTF8String) of object;
  TFileNode = class
    Path: string;
    IsDirectory, Loaded: Boolean;
    Offset: Integer;
    Size: Int64;
  end;
  TFileTransferForm = class(TForm)
    RemotePanel, LocalPanel, ActionPanel, Footer: TPanel;
    RemoteLabel, LocalLabel, StatusLabel: TLabel;
    RemotePathLabel, LocalPathLabel: TLabel;
    RemoteTree, LocalTree: TTreeView;
    SendButton, ReceiveButton, CancelButton, RefreshButton: TButton;
    LocalHeader, RemoteHeader: THeaderControl;
    Progress: TProgressBar;
    PendingList: TListBox;
    PollTimer: TTimer;
    procedure HeaderResized(HeaderControl:TCustomHeaderControl; Section:THeaderSection);
    procedure FocusChanged(Sender:TObject);
    procedure FormResize(Sender: TObject);
    procedure TreeExpanding(Sender: TObject; Node: TTreeNode; var AllowExpansion: Boolean);
    procedure TreeDeletion(Sender: TObject; Node: TTreeNode);
    procedure TreeChanged(Sender: TObject; Node: TTreeNode);
    procedure SendClicked(Sender: TObject);
    procedure ReceiveClicked(Sender: TObject);
    procedure CancelClicked(Sender: TObject);
    procedure RefreshClicked(Sender: TObject);
    procedure DrawFileColumns(Sender:TCustomTreeView; Node:TTreeNode; State:TCustomDrawState; Stage:TCustomDrawStage; var PaintImages,DefaultDraw:Boolean);
    procedure Poll(Sender: TObject);
  {$ifdef LETSASSIST_TEST_ACCESS}public{$else}private{$endif}
    FConnected, FAllowed, FRemoteAllowed, FAssisted, FDialog: Boolean;
    FGeneration: Integer;
    FOpenedByUser, FForeground: Boolean;
    FPriority:TFilePriority;
    FDestination, FDownloadDirectory, FWriteBuffer, FEndHash:string;
    FAcknowledged, FReceivePosition:Int64;
    FLocalHome, FRemoteHome:TTreeNode;
    FSend: TSendFilePacket;
    FActivity: TFileActivity;
    FQueueViewText: string;
    FRefreshLocal,FRefreshRemote:TStringList;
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
    procedure StartSending(const Path, ID: string; const Destination:string = '');
    procedure JobComplete;
    procedure PumpDisk;
    procedure RefreshDestination(Tree:TTreeView; Paths:TStringList; Remote:Boolean);
    procedure ScheduleRefresh(const Path:string; Remote:Boolean);
    function SelectedDirectory(Tree:TTreeView):string;
    function SelectedFile(Tree: TTreeView): string;
    procedure SetStatus(const AText: string);
    procedure QueueSelection(Tree: TTreeView; const Direction: string);
  protected

    function ApproveIncoming(const AName: string; ASize: Int64; out APath: string): Boolean; virtual;
  public
    constructor Create(AOwner:TComponent); override;
    destructor Destroy; override;
    procedure SetConnection(AActive: Boolean; const PeerName, LocalName: string; AAssisted:Boolean=False);
    procedure OpenBrowser;
    procedure ReceivePacket(const Packet: UTF8String);
    property OnSendPacket: TSendFilePacket read FSend write FSend;
    property OnPriority:TFilePriority read FPriority write FPriority;
    property OnActivity: TFileActivity read FActivity write FActivity;
  end;
implementation
uses LazFileUtils, FileTransferPaths, LetsAssistTheme, Math, Graphics, Types
  {$ifdef darwin}, MacConnectButtonStyle{$endif};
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
  FTransfers:=TStringList.Create; FRefreshLocal:=TStringList.Create; FRefreshRemote:=TStringList.Create; ApplyTheme(Self);
  {$ifdef darwin}StyleMacSettingsButtons(Self);{$endif}
end;
destructor TFileTransferForm.Destroy;
begin
  FConnected:=False; FPriority:=nil; PollTimer.Enabled:=False; FSend:=nil; ResetTransfer('');
  if Assigned(FLocalJob) then FLocalJob.Release;
  if Assigned(FListJob) then FListJob.Release;
  FRefreshLocal.Free; FRefreshRemote.Free; FTransfers.Free; FIncoming.Free; FOutgoing.Free; inherited Destroy;
end;
procedure TFileTransferForm.SetStatus(const AText:string);
begin StatusLabel.Caption:=AText; end;
procedure TFileTransferForm.SetConnection(AActive:Boolean; const PeerName, LocalName:string; AAssisted:Boolean);
begin
  if FConnected=AActive then Exit;
  Inc(FGeneration); FConnected:=AActive;
  FOpenedByUser:=False; FForeground:=False; if Assigned(FPriority) then FPriority(False);
  FLocalHome:=nil; FRemoteHome:=nil; FRefreshLocal.Clear; FRefreshRemote.Clear;
  FAssisted:=AAssisted; FAllowed:=AActive; FRemoteAllowed:=AActive;
  FOutgoing.Clear; FIncoming.Clear; FTransfers.Clear; ResetTransfer('No file transfer in progress.');
  if Assigned(FListJob) then begin FListJob.Cancel; FListJob.Release; FListJob:=nil; end;
  if Assigned(FLocalJob) then begin FLocalJob.Cancel; FLocalJob.Release; FLocalJob:=nil; end;
  FRemoteListID:=''; FDownloadID:=''; FRemoteNode:=nil; FLocalNode:=nil;
  RemoteTree.Items.Clear; LocalTree.Items.Clear;
  RemoteLabel.Caption:='Technician computer: '+PeerName;
  LocalLabel.Caption:='Assisted computer: '+LocalName;
  PollTimer.Enabled:=AActive;
  if not AActive then begin SetStatus('Session ended. Incomplete files were discarded.'); Hide; end;
end;
procedure TFileTransferForm.FormResize(Sender:TObject);
var ColumnWidth:Integer;
begin
  LocalPanel.Width:=Max(1,(ClientWidth-ActionPanel.Width) div 2);
  if not Assigned(LocalHeader) or not Assigned(RemoteHeader) then Exit;
  ColumnWidth:=110*PixelsPerInch div 96;
  LocalHeader.Sections[1].Width:=ColumnWidth; RemoteHeader.Sections[1].Width:=ColumnWidth;
  LocalHeader.Sections[0].Width:=Max(20,LocalTree.ClientWidth-ColumnWidth);
  RemoteHeader.Sections[0].Width:=Max(20,RemoteTree.ClientWidth-ColumnWidth);
  {$ifdef darwin}StyleMacSettingsButtons(Self);{$endif}
  LocalTree.Invalidate; RemoteTree.Invalidate;
end;
procedure TFileTransferForm.OpenBrowser;
var R:TRect;
begin
  if not FConnected then Exit;
  if not FAssisted then begin Queue(TJSONObject.Create(['op','open-browser'])); Exit; end;
  R:=Screen.MonitorFromWindow(Handle).WorkareaRect;
  if Width>R.Right-R.Left then Width:=R.Right-R.Left;
  if Height>R.Bottom-R.Top then Height:=R.Bottom-R.Top;
  if Left<R.Left then Left:=R.Left;
  if Top<R.Top then Top:=R.Top;
  if Left+Width>R.Right then Left:=R.Right-Width;
  if Top+Height>R.Bottom then Top:=R.Bottom-Height;
  Show; BringToFront;
  FOpenedByUser:=True; FocusChanged(nil);
  if LocalTree.Items.Count=0 then Browse(nil,False);
  if FRemoteAllowed and (RemoteTree.Items.Count=0) then Browse(nil,True);
end;
procedure TFileTransferForm.Queue(O:TJSONObject);
var S:string;
begin
  try
    S:=O.AsJSON;
    if Length(S)>60000 then raise Exception.Create('Path or message is too long.');
    if FOutgoing.Count>=320 then raise Exception.Create('File message queue is full.');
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
  FDestination:=''; FDownloadDirectory:=''; FWriteBuffer:=''; FEndHash:='';
  FSentPosition:=0; FAcknowledged:=0; FReceivePosition:=0;
  Progress.Position:=0; SetStatus(AText);
end;
procedure TFileTransferForm.TreeDeletion(Sender:TObject; Node:TTreeNode);
begin
  if Node=FLocalHome then FLocalHome:=nil; if Node=FRemoteHome then FRemoteHome:=nil;
  TObject(Node.Data).Free; Node.Data:=nil;
end;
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
      D:=TFileNode.Create; D.IsDirectory:=E.Get('dir',False); D.Offset:=0; D.Size:=E.Get('size',Int64(-1));
      if Root='' then D.Path:=E.Get('name','') else begin
        if (E.Get('name','')='') or (Pos('/',E.Get('name',''))>0) or
          (Pos('\',E.Get('name',''))>0) or (E.Get('name','')='..') then begin D.Free; Continue; end;
        D.Path:=TransferChildPath(Root,E.Get('name',''));
      end;
      Child:=Tree.Items.AddChildObject(Node,E.Get('name',''),D);
      Child.HasChildren:=D.IsDirectory;
      if (Root='') and E.Get('home',False) then begin
        Tree.Selected:=Child;
        if Tree=LocalTree then FLocalHome:=Child else FRemoteHome:=Child;
      end;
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
procedure TFileTransferForm.StartSending(const Path,ID:string; const Destination:string);
begin
  if FTransferID<>'' then begin Queue(TJSONObject.Create(['op','error','id',ID,'text','Another file transfer is in progress.'])); Exit; end;
  FFile:=TTransferFile.Create; FTransferID:=ID; FMode:='send'; FPhase:='opening';
  FStarted:=GetTickCount64; FLastActivity:=FStarted; FSentPosition:=0; FAcknowledged:=0;
  FDestination:=Destination;
  StartJob(doOpenRead,Path); SetStatus('Opening file...');
end;
procedure TFileTransferForm.QueueSelection(Tree:TTreeView; const Direction:string);
var I,Added:Integer; D:TFileNode; Destination:string; O:TJSONObject;
begin
  if not FConnected then Exit;
  if Direction='S' then begin
    if not FRemoteAllowed then Exit; Destination:=SelectedDirectory(RemoteTree);
  end else Destination:=SelectedDirectory(LocalTree);
  if Destination='' then begin SetStatus('Select a destination folder in the other pane.'); Exit; end;
  Added:=0;
  for I:=0 to Integer(Tree.SelectionCount)-1 do begin
    D:=TFileNode(Tree.Selections[I].Data);
    if Assigned(D) and not D.IsDirectory and (FTransfers.Count<100) then begin
      O:=TJSONObject.Create(['direction',Direction,'source',D.Path,'destination',Destination]);
      try FTransfers.Add(O.AsJSON); finally O.Free; end; Inc(Added);
    end;
  end;
  if Added=0 then SetStatus('Select one or more files. Folder transfers are not supported yet.')
  else SetStatus(IntToStr(Added)+' file(s) queued.');
end;
procedure TFileTransferForm.SendClicked(Sender:TObject);
begin if FRemoteAllowed then QueueSelection(RemoteTree,'R'); end;
procedure TFileTransferForm.ReceiveClicked(Sender:TObject);
begin QueueSelection(LocalTree,'S'); end;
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
  FLocalHome:=nil; FRemoteHome:=nil; FRefreshLocal.Clear; FRefreshRemote.Clear; Browse(nil,False); if FRemoteAllowed then Browse(nil,True);
end;
procedure TFileTransferForm.HeaderResized(HeaderControl:TCustomHeaderControl; Section:THeaderSection);
begin LocalTree.Invalidate; RemoteTree.Invalidate; end;
procedure TFileTransferForm.DrawFileColumns(Sender:TCustomTreeView; Node:TTreeNode;
  State:TCustomDrawState; Stage:TCustomDrawStage; var PaintImages,DefaultDraw:Boolean);
var H:THeaderControl; D:TFileNode; R:TRect; SizeText:string; TextStyle:TTextStyle;
begin
  if Stage<>cdPostPaint then Exit;
  if Sender=LocalTree then H:=LocalHeader else H:=RemoteHeader;
  R:=Node.DisplayRect(False); R.Left:=H.ClientToScreen(Point(H.Sections[0].Width,0)).X-Sender.ClientToScreen(Point(0,0)).X; R.Right:=Sender.ClientWidth;
  if (cdsSelected in State) or (cdsMarked in State) then Sender.Canvas.Brush.Color:=Sender.SelectionColor
  else Sender.Canvas.Brush.Color:=Sender.Color; Sender.Canvas.FillRect(R);
  Sender.Canvas.Pen.Color:=clSilver; Sender.Canvas.Line(R.Left,R.Top,R.Left,R.Bottom);
  D:=TFileNode(Node.Data); if not Assigned(D) or D.IsDirectory or (D.Size<0) then Exit;
  if D.Size<1024 then SizeText:=IntToStr(D.Size)+' B'
  else if D.Size<1024*1024 then SizeText:=FormatFloat('0.##',D.Size/1024)+' KB'
  else if D.Size<Int64(1024)*1024*1024 then SizeText:=FormatFloat('0.##',D.Size/(1024*1024))+' MB'
  else SizeText:=FormatFloat('0.##',D.Size/(Int64(1024)*1024*1024))+' GB';
  Sender.Canvas.Font:=Sender.Font; Sender.Canvas.Font.Color:=Sender.Font.Color;
  if (cdsSelected in State) or (cdsMarked in State) then Sender.Canvas.Font.Color:=clHighlightText; Inc(R.Left,4); Dec(R.Right,6);
  TextStyle:=Sender.Canvas.TextStyle; TextStyle.Alignment:=taRightJustify;
  TextStyle.Layout:=tlCenter; TextStyle.SingleLine:=True; TextStyle.Clipping:=True;
  Sender.Canvas.TextRect(R,R.Left,R.Top,SizeText,TextStyle);
end;
procedure TFileTransferForm.ScheduleRefresh(const Path:string; Remote:Boolean);
var Paths:TStringList;
begin
  if Path='' then Exit;
  if Remote then Paths:=FRefreshRemote else Paths:=FRefreshLocal;
  if Paths.IndexOf(Path)<0 then Paths.Add(Path);
end;
procedure TFileTransferForm.RefreshDestination(Tree:TTreeView; Paths:TStringList; Remote:Boolean);
var Node:TTreeNode; D:TFileNode; Path:string;
begin
  if Paths.Count=0 then Exit;
  if (Remote and (FRemoteListID<>'')) or (not Remote and Assigned(FLocalJob)) then Exit;
  Path:=Paths[0]; Paths.Delete(0); Node:=Tree.Items.GetFirstNode;
  while Assigned(Node) do begin
    D:=TFileNode(Node.Data);
    if Assigned(D) and D.IsDirectory and (D.Offset=0) and SameTransferPath(D.Path,Path) then begin
      if Assigned(Tree.Selected) and Tree.Selected.HasAsParent(Node) then Tree.Selected:=Node;
      Node.DeleteChildren; D.Loaded:=False; Browse(Node,Remote); Exit;
    end;
    Node:=Node.GetNext;
  end;
end;
function TFileTransferForm.SelectedDirectory(Tree:TTreeView):string;
var D:TFileNode;
begin
  Result:=''; if not Assigned(Tree.Selected) then Exit;
  D:=TFileNode(Tree.Selected.Data); if not Assigned(D) then Exit;
  if D.IsDirectory then Result:=D.Path else Result:=TransferParentPath(D.Path);
end;
function TFileTransferForm.ApproveIncoming(const AName:string; ASize:Int64; out APath:string):Boolean;
begin
  { A requested download uses the local snapshot, never a peer-supplied path. }
  Result:=(FDownloadID<>'') or FAllowed;
  APath:=IncludeTrailingPathDelimiter(FDestination)+AName;
  Result:=Result and (FDestination<>'') and FilePathAllowed(APath);
end;
procedure TFileTransferForm.FocusChanged(Sender:TObject);
var ActiveNow:Boolean;
begin
  if not FConnected or not FOpenedByUser then Exit;
  ActiveNow:=Visible and Active;
  if ActiveNow=FForeground then Exit;
  FForeground:=ActiveNow;
  if Assigned(FPriority) then FPriority(ActiveNow);
  Queue(TJSONObject.Create(['op','priority','foreground',ActiveNow]));
end;
procedure TFileTransferForm.PumpDisk;
var Data:string;
begin
  if Assigned(FJob) or not Assigned(FFile) then Exit;
  if (FMode='send') and (FPhase='reading') and
    (FSentPosition-FAcknowledged+FILE_IO_BATCH<=FILE_WINDOW) and (FOutgoing.Count<256) then StartJob(doRead);
  if (FMode='receive') and (FPhase='receiving') then begin
    if FWriteBuffer<>'' then begin
      Data:=Copy(FWriteBuffer,1,FILE_IO_BATCH); Delete(FWriteBuffer,1,Length(Data)); StartJob(doWrite,'',Data);
    end else if FEndHash<>'' then begin FPhase:='finishing'; StartJob(doFinish,'',FEndHash); end;
  end;
end;
procedure TFileTransferForm.ReceivePacket(const Packet:UTF8String);
var O:TJSONObject; Op,ID,AName,P,Data:string; N:Int64; Generation:Integer; Accepted:Boolean; D:TFileNode;
begin
  if not FConnected then Exit;
  if FDialog then begin
    if (Length(Packet)<=60000) and (FIncoming.Count<512) then FIncoming.Add(Packet);
    Exit;
  end;
  O:=nil;
  try try
    if Length(Packet)>60000 then Exit;
    O:=ParseObject(Packet); Op:=O.Get('op',''); ID:=O.Get('id','');
    if (ID<>'') and not ValidToken(ID) then Exit;
    if Op='priority' then begin
      if Assigned(FPriority) then FPriority(O.Get('foreground',False)); Exit;
    end;
    if Op='open-browser' then begin if FAssisted then OpenBrowser; Exit; end;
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
      if (N<0) or (N>Int64(1099511627776)) or (AName='') or (AName='.') or (AName='..') or (Length(AName)>1024) or
        (Pos('/',AName)>0) or (Pos('\',AName)>0) or (Pos(':',AName)>0) or (Pos(#0,AName)>0) then Exit;
      if (FDownloadID<>'') and (FDownloadID<>ID) then Exit;
      if FDownloadID=ID then FDestination:=FDownloadDirectory else FDestination:=O.Get('destination','');
      FDialog:=True; Generation:=FGeneration;
      try
        Accepted:=ApproveIncoming(AName,N,P);
      finally FDialog:=False; end;
      if not FConnected or (Generation<>FGeneration) then Exit;
      FDownloadID:='';
      if not Accepted then begin Queue(TJSONObject.Create(['op','cancel','id',ID])); Exit; end;
      FTransferID:=ID; FMode:='receive'; FPhase:='opening'; FFile:=TTransferFile.Create;
      FFile.Size:=N; FStarted:=GetTickCount64; FLastActivity:=FStarted; FReceivePosition:=0; FWriteBuffer:=''; FEndHash:='';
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
    if (Op='ack') and (FMode='send') then begin
      N:=O.Get('offset',Int64(-1));
      if (N<FAcknowledged) or (N>FSentPosition) then raise Exception.Create('Invalid acknowledgment.');
      FAcknowledged:=N; PumpDisk; Exit;
    end;
    if (Op='chunk') and (FMode='receive') and (FPhase='receiving') then begin
      if (FEndHash<>'') or (O.Get('offset',Int64(-1))<>FReceivePosition) then raise Exception.Create('Unexpected file offset.');
      Data:=DecodeStringBase64(O.Get('data',''),True);
      if (Length(Data)=0) or (Length(Data)>FILE_BLOCK) then raise Exception.Create('Invalid file block.');
      if (FReceivePosition+Length(Data)>FFile.Size) or (Length(FWriteBuffer)+Length(Data)>FILE_WINDOW) then raise Exception.Create('File receive window exceeded.');
      Inc(FReceivePosition,Length(Data)); FWriteBuffer:=FWriteBuffer+Data; PumpDisk; Exit;
    end;
    if (Op='end') and (FMode='receive') and (FPhase='receiving') then begin
      if (FReceivePosition<>FFile.Size) or (FEndHash<>'') then raise Exception.Create('Incomplete file.');
      FEndHash:=O.Get('hash',''); if FEndHash='' then raise Exception.Create('Missing checksum.'); PumpDisk; Exit;
    end;
    if (Op='done') and (FMode='send') and (FPhase='done') then begin ScheduleRefresh(FDestination,True); ResetTransfer('File sent successfully: '+Copy(O.Get('name',''),1,255)); end;
  except on E:Exception do begin
    if FTransferID<>'' then begin
      if FOutgoing.Count<320 then Queue(TJSONObject.Create(['op','error','id',FTransferID,'text','File transfer failed.']));
      ResetTransfer('File operation failed: '+E.Message);
    end else SetStatus('File operation failed: '+E.Message);
  end; end;
  finally O.Free; end;
end;
procedure TFileTransferForm.JobComplete;
var J:TDiskJob; Op:TDiskOperation; Offset,Count:Integer;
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
        FPhase:='offer'; Queue(TJSONObject.Create(['op','offer','id',FTransferID,'name',ExtractFileName(FFile.Path),'size',FFile.Size,'destination',FDestination]));
        SetStatus('Opening the selected destination folder...'); end;
      doOpenWrite: begin FPhase:='receiving'; Queue(TJSONObject.Create(['op','accept','id',FTransferID])); end;
      doRead: begin
        if J.Output='' then begin
          if FFile.Position<>FFile.Size then raise Exception.Create('Source file changed during transfer.');
          FPhase:='done'; Queue(TJSONObject.Create(['op','end','id',FTransferID,'hash',J.Data]));
        end else begin
          FPhase:='reading'; FSentPosition:=FFile.Position; Offset:=0;
          while Offset<Length(J.Output) do begin
            Count:=Min(FILE_BLOCK,Length(J.Output)-Offset);
            Queue(TJSONObject.Create(['op','chunk','id',FTransferID,'offset',FFile.Position-Length(J.Output)+Offset,'data',EncodeStringBase64(Copy(J.Output,Offset+1,Count))]));
            Inc(Offset,Count);
          end;
        end;
      end;
      doWrite: Queue(TJSONObject.Create(['op','ack','id',FTransferID,'offset',FFile.Position]));
      doFinish: begin ScheduleRefresh(ExtractFileDir(FFile.Path),False); Queue(TJSONObject.Create(['op','done','id',FTransferID,'name',ExtractFileName(FFile.Path)])); ResetTransfer('File received and verified: '+ExtractFileName(FFile.Path)); end;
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
var O:TJSONObject; Packet:string; I:Integer; UntilTick:QWord;
begin
  if not FConnected or FDialog then Exit;
  FocusChanged(nil);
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
    if Assigned(FLocalHome) and not Assigned(FLocalJob) then begin Browse(FLocalHome,False); FLocalHome:=nil; end;
    if Assigned(FRemoteHome) and (FRemoteListID='') then begin Browse(FRemoteHome,True); FRemoteHome:=nil; end;
    if Assigned(FJob) and FJob.Done then JobComplete;
    PumpDisk;
    RefreshDestination(LocalTree,FRefreshLocal,False); RefreshDestination(RemoteTree,FRefreshRemote,True);
    if (FTransferID='') and (FDownloadID='') and (FTransfers.Count>0) then begin
      Packet:=FTransfers[0]; FTransfers.Delete(0);
      O:=ParseObject(Packet);
      try
        if O.Get('direction','')='S' then StartSending(O.Get('source',''),Token,O.Get('destination',''))
        else if FRemoteAllowed then begin
          FDownloadID:=Token; FDownloadDirectory:=O.Get('destination',''); FLastActivity:=GetTickCount64;
          Queue(TJSONObject.Create(['op','get','id',FDownloadID,'path',O.Get('source','')]));
        end;
      finally O.Free; end;
    end;
    if FQueueViewText<>FTransfers.Text then begin
      FQueueViewText:=FTransfers.Text;
      PendingList.Items.BeginUpdate;
      try
        PendingList.Items.Clear;
        for I:=0 to FTransfers.Count-1 do begin
          Packet:=FTransfers[I];
          O:=ParseObject(Packet);
          try PendingList.Items.Add(O.Get('source','')+' -> '+O.Get('destination','')); finally O.Free; end;
        end;
      finally PendingList.Items.EndUpdate; end;
    end;
    UntilTick:=GetTickCount64+8;
    while (FOutgoing.Count>0) and Assigned(FSend) do begin
      Packet:=FOutgoing[0];
      if not FSend(Packet) then Break; FOutgoing.Delete(0);
      if GetTickCount64>=UntilTick then Break;
    end;
    if ((FTransferID<>'') or (FDownloadID<>'')) and (GetTickCount64-FLastActivity>180000) then begin
      CancelClicked(nil); SetStatus('File transfer timed out.');
    end;
  except on E:Exception do begin CancelClicked(nil); SetStatus(E.Message); end; end;
end;
end.
