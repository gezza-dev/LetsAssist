unit FileTransferForm;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Dialogs,
  fpjson, jsonparser, base64, FileTransferDisk, ImgList, Types, Buttons
  {$ifdef darwin}, MacGraphicControlHint{$endif};
type
  TSendFilePacket = function(const Packet: UTF8String): Boolean of object;
  TFilePriority = procedure(Foreground:Boolean) of object;
  TFileActivity = procedure(const AText: UTF8String) of object;
  TFileNode = class
    Path, RealName:string;
    IsDirectory, IsHome, IsDrive, IsLink, IsHidden, IsParent:Boolean;
    ImageIndex: Integer;
    Size: Int64;
  end;
  TFileTransferForm = class(TForm)
    RemotePanel, LocalPanel, ActionPanel, Footer: TPanel;
    RemoteLabel, LocalLabel, StatusLabel: TLabel;
    RemotePathLabel, LocalPathLabel: TLabel;
    RemoteTree, LocalTree: TListView;
    SendButton, ReceiveButton, CancelButton, RefreshButton: TButton;
    LocalNavigation, RemoteNavigation, LocalActions, RemoteActions:TPanel;
    LocalHomeButton, RemoteHomeButton, LocalUpButton, RemoteUpButton:TSpeedButton;
    LocalNewFolder, RemoteNewFolder, LocalDelete, RemoteDelete:TSpeedButton;
    LocalShowHidden,RemoteShowHidden:TCheckBox;
    LocalHiddenLabel,RemoteHiddenLabel:TLabel;
    LocalPlaces, RemotePlaces: TComboBox;
    FileImages: TImageList;
    Progress: TProgressBar;
    PendingList: TListBox;
    PollTimer: TTimer;
    procedure DrawFileItem(Sender:TCustomListView;Item:TListItem;
      State:TCustomDrawState;var DefaultDraw:Boolean);
    procedure DrawFileSubItem(Sender:TCustomListView;Item:TListItem;
      SubItem:Integer;State:TCustomDrawState;var DefaultDraw:Boolean);
    procedure FocusChanged(Sender:TObject);
    procedure FormResize(Sender: TObject);
    procedure TreeDeletion(Sender:TObject; Item:TListItem);
    procedure OpenFolder(Sender:TObject);
    procedure HomeClicked(Sender:TObject);
    procedure UpClicked(Sender:TObject);
    procedure NewFolderClicked(Sender:TObject);
    procedure DeleteClicked(Sender:TObject);
    procedure HiddenFilesChanged(Sender:TObject);
    procedure HiddenLabelClicked(Sender:TObject);
    procedure SendClicked(Sender: TObject);
    procedure ReceiveClicked(Sender: TObject);
    procedure CancelClicked(Sender: TObject);
    procedure RefreshClicked(Sender: TObject);
    procedure Poll(Sender: TObject);
    procedure PlaceChanged(Sender:TObject);
    procedure DrawPlace(Control:TWinControl;Index:Integer;ARect:TRect;State:TOwnerDrawState);
  {$ifdef LETSASSIST_TEST_ACCESS}public{$else}private{$endif}
    FConnected, FAllowed, FRemoteAllowed, FAssisted, FDialog: Boolean;
    FGeneration: Integer;
    FOpenedByUser, FForeground: Boolean;
    FPriority:TFilePriority;
    FDestination, FDownloadDirectory, FWriteBuffer, FEndHash:string;
    FAcknowledged, FReceivePosition:Int64;
    FLocalHome, FRemoteHome, FLocalPath, FRemotePath:string;
    FLocalNavigate, FRemoteNavigate:string;
    FLocalNext, FRemoteNext:Integer;
    FUpdatingPlaces:Boolean;
    FIconCache:TStringList;
    {$ifdef darwin}
    FActionHints:array[0..7]of TMacGraphicControlHint;
    {$endif}
    FLocalLocations, FRemoteLocations:TStringList;
    FMutationJob:TDiskJob;
    FMutationReplyID, FRemoteMutationID, FRemoteMutationPath:string;
    FRemoteMutationTick:QWord;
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
    FRemoteListPath:string;
    FRemoteListOffset:Integer;
    FRemoteListHidden:Boolean;
    FLastActivity, FStarted: QWord;
    FRemoteListTick: QWord;
    FSentPosition: Int64;
    {$ifdef darwin}procedure RefreshActionHints;{$endif}
    procedure Queue(O: TJSONObject);
    procedure StartJob(Op: TDiskOperation; const Path: string = ''; const Data: string = '');
    procedure ResetTransfer(const AText: string);
    procedure Browse(const Path:string; Remote:Boolean; Offset:Integer=0);
    procedure FillTree(Tree:TListView; const Path,AText:string; Offset:Integer=0);
    procedure RebuildPlaces(Tree:TListView);
    function IconIndex(Data:TFileNode):Integer;
    procedure UpdateFileIcons;
    procedure Navigate(const Path:string; Remote:Boolean);
    procedure ClearLocations(Locations:TStringList);
    procedure StartMutation(Remote:Boolean; Op:TDiskOperation; const Path,Data:string);
    procedure StartSending(const Path, ID: string; const Destination:string = '');
    procedure JobComplete;
    procedure PumpDisk;
    procedure RefreshDestination(Tree:TListView; Paths:TStringList; Remote:Boolean);
    procedure ScheduleRefresh(const Path:string; Remote:Boolean);
    function SelectedDirectory(Tree:TListView):string;
    procedure SetStatus(const AText: string);
    procedure QueueSelection(Tree:TListView; const Direction:string);
  protected
    {$ifdef darwin}procedure DoShow; override;{$endif}
    function ApproveIncoming(const AName: string; ASize: Int64; out APath: string): Boolean; virtual;
    function ConfirmDeletion(Count:Integer;const Path:string):Boolean;virtual;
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
uses LazFileUtils, FileTransferPaths, FileTransferIcons, LetsAssistTheme, Math, Graphics
  {$ifdef darwin}, MacConnectButtonStyle{$endif}
  {$ifdef linux}, LinuxControlStyle{$endif};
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
  FTransfers:=TStringList.Create; FRefreshLocal:=TStringList.Create; FRefreshRemote:=TStringList.Create;
  FIconCache:=TStringList.Create;FLocalLocations:=TStringList.Create;FRemoteLocations:=TStringList.Create;
  LocalShowHidden.AccessibleName:=LocalHiddenLabel.Caption;RemoteShowHidden.AccessibleName:=RemoteHiddenLabel.Caption;
  LocalTree.OnCustomDrawItem:=@DrawFileItem;RemoteTree.OnCustomDrawItem:=@DrawFileItem;
  LocalTree.OnCustomDrawSubItem:=@DrawFileSubItem;RemoteTree.OnCustomDrawSubItem:=@DrawFileSubItem;
  FLocalNext:=-1;FRemoteNext:=-1;ApplyTheme(Self);FormResize(nil);
  {$ifdef darwin}
  StyleMacSettingsButtons(Self);
  FActionHints[0]:=TMacGraphicControlHint.CreateBound(Self,LocalHomeButton);
  FActionHints[1]:=TMacGraphicControlHint.CreateBound(Self,LocalUpButton);
  FActionHints[2]:=TMacGraphicControlHint.CreateBound(Self,LocalNewFolder);
  FActionHints[3]:=TMacGraphicControlHint.CreateBound(Self,LocalDelete);
  FActionHints[4]:=TMacGraphicControlHint.CreateBound(Self,RemoteHomeButton);
  FActionHints[5]:=TMacGraphicControlHint.CreateBound(Self,RemoteUpButton);
  FActionHints[6]:=TMacGraphicControlHint.CreateBound(Self,RemoteNewFolder);
  FActionHints[7]:=TMacGraphicControlHint.CreateBound(Self,RemoteDelete);
  {$endif}
end;
{$ifdef darwin}
procedure TFileTransferForm.RefreshActionHints;
var I:Integer;
begin
  for I:=Low(FActionHints) to High(FActionHints) do
    if Assigned(FActionHints[I]) then FActionHints[I].Refresh;
end;
procedure TFileTransferForm.DoShow;
begin
  inherited DoShow;RefreshActionHints;
end;
{$endif}
procedure TFileTransferForm.DrawFileItem(Sender:TCustomListView;Item:TListItem;
  State:TCustomDrawState;var DefaultDraw:Boolean);
begin
  DefaultDraw:=True;
  if cdsSelected in State then Sender.Canvas.Font.Color:=clWhite
  else Sender.Canvas.Font.Color:=THEME_TEXT;
  { Keep the native selection background in both themes. Cocoa also uses
    this brush for the table background, so it must retain the base colour. }
  Sender.Canvas.Brush.Color:=Sender.Color;
end;
procedure TFileTransferForm.DrawFileSubItem(Sender:TCustomListView;Item:TListItem;
  SubItem:Integer;State:TCustomDrawState;var DefaultDraw:Boolean);
begin DrawFileItem(Sender,Item,State,DefaultDraw);end;
destructor TFileTransferForm.Destroy;
{$ifdef darwin}var I:Integer;{$endif}
begin
  {$ifdef darwin}
  for I:=Low(FActionHints) to High(FActionHints) do FreeAndNil(FActionHints[I]);
  {$endif}
  FConnected:=False; FPriority:=nil; PollTimer.Enabled:=False; FSend:=nil; ResetTransfer('');
  if Assigned(FLocalJob) then FLocalJob.Release;
  if Assigned(FListJob) then FListJob.Release;
  if Assigned(FMutationJob) then begin FMutationJob.Cancel;FMutationJob.Release;end;
  ClearLocations(FLocalLocations);ClearLocations(FRemoteLocations);
  FLocalLocations.Free;FRemoteLocations.Free;
  FRefreshLocal.Free; FRefreshRemote.Free; FTransfers.Free; FIncoming.Free; FOutgoing.Free;
  FreeAndNil(FIconCache);inherited Destroy;
end;
procedure TFileTransferForm.SetStatus(const AText:string);
begin StatusLabel.Caption:=AText; end;
procedure TFileTransferForm.SetConnection(AActive:Boolean; const PeerName, LocalName:string; AAssisted:Boolean);
begin
  if FConnected=AActive then Exit;
  Inc(FGeneration); FConnected:=AActive;
  FOpenedByUser:=False; FForeground:=False; if Assigned(FPriority) then FPriority(False);
  FLocalHome:=''; FRemoteHome:=''; FRefreshLocal.Clear; FRefreshRemote.Clear;
  FLocalNavigate:='';FRemoteNavigate:='';
  FLocalPath:='';FRemotePath:='';FLocalNext:=-1;FRemoteNext:=-1;
  FRemoteMutationID:='';FMutationReplyID:='';
  if Assigned(FMutationJob) then begin FMutationJob.Cancel;FMutationJob.Release;FMutationJob:=nil;end;
  ClearLocations(FLocalLocations);ClearLocations(FRemoteLocations);
  FAssisted:=AAssisted; FAllowed:=AActive; FRemoteAllowed:=AActive;
  FOutgoing.Clear; FIncoming.Clear; FTransfers.Clear; ResetTransfer('No file transfer in progress.');
  if Assigned(FListJob) then begin FListJob.Cancel; FListJob.Release; FListJob:=nil; end;
  if Assigned(FLocalJob) then begin FLocalJob.Cancel; FLocalJob.Release; FLocalJob:=nil; end;
  FRemoteListID:=''; FDownloadID:='';
  RemoteTree.Items.Clear; LocalTree.Items.Clear;
  LocalPlaces.Enabled:=AActive;RemotePlaces.Enabled:=AActive;
  RemoteLabel.Caption:='Technician computer: '+PeerName;
  LocalLabel.Caption:='Assisted computer: '+LocalName;
  PollTimer.Enabled:=AActive;
  if not AActive then begin SetStatus('Session ended. Incomplete files were discarded.'); Hide; end;
end;
procedure TFileTransferForm.FormResize(Sender:TObject);
var ColumnWidth,H:Integer;
begin
  LocalPanel.Width:=Max(1,(ClientWidth-ActionPanel.Width) div 2);
  if not Assigned(LocalPlaces) or not Assigned(FileImages) then Exit;
  UpdateFileIcons;
  LocalPlaces.ItemHeight:=Max(LocalPlaces.Canvas.TextHeight('Ag'),FileImages.Height)+8*PixelsPerInch div 96;
  RemotePlaces.ItemHeight:=LocalPlaces.ItemHeight;
  H:=LocalPlaces.ItemHeight+8*PixelsPerInch div 96;
  LocalNavigation.Height:=H;RemoteNavigation.Height:=H;
  LocalHomeButton.Width:=H;RemoteHomeButton.Width:=H;
  LocalUpButton.Width:=H;RemoteUpButton.Width:=H;
  LocalPlaces.Height:=H;RemotePlaces.Height:=H;
  ColumnWidth:=110*PixelsPerInch div 96;
  LocalTree.Columns[1].Width:=ColumnWidth;RemoteTree.Columns[1].Width:=ColumnWidth;
  LocalTree.Columns[0].Width:=Max(20,LocalTree.ClientWidth-ColumnWidth-24*PixelsPerInch div 96);
  RemoteTree.Columns[0].Width:=Max(20,RemoteTree.ClientWidth-ColumnWidth-24*PixelsPerInch div 96);
  SetFileActionGlyph(LocalHomeButton,'home');SetFileActionGlyph(RemoteHomeButton,'home');
  SetFileActionGlyph(LocalUpButton,'up');SetFileActionGlyph(RemoteUpButton,'up');
  SetFileActionGlyph(LocalNewFolder,'new');SetFileActionGlyph(RemoteNewFolder,'new');
  SetFileActionGlyph(LocalDelete,'delete');SetFileActionGlyph(RemoteDelete,'delete');
  {$ifdef darwin}StyleMacSettingsButtons(Self);RefreshActionHints;{$endif}
  {$ifdef linux}StyleLinuxButtons(Self);{$endif}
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
  if FLocalHome='' then Browse('',False);
  if FRemoteAllowed and (FRemoteHome='') then Browse('',True);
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
procedure TFileTransferForm.TreeDeletion(Sender:TObject;Item:TListItem);
begin TObject(Item.Data).Free;Item.Data:=nil;end;
procedure TFileTransferForm.ClearLocations(Locations:TStringList);
var I:Integer;
begin
  if not Assigned(Locations) then Exit;
  FUpdatingPlaces:=True;
  try
    if Locations=FLocalLocations then LocalPlaces.Items.Clear else RemotePlaces.Items.Clear;
  finally FUpdatingPlaces:=False;end;
  for I:=0 to Locations.Count-1 do Locations.Objects[I].Free;
  Locations.Clear;
end;
function TFileTransferForm.IconIndex(Data:TFileNode):Integer;
var Key:string;I:Integer;
begin
  if Data.IsParent then Key:='@parent'
  else Key:=FileIconKey(Data.Path,Data.IsDirectory,Data.IsDrive,Data.IsLink);
  I:=FIconCache.IndexOf(Key);
  if I<0 then I:=FIconCache.AddObject(Key,TObject(PtrInt(AddFileIcon(FileImages,Key))));
  Result:=PtrInt(FIconCache.Objects[I]);Data.ImageIndex:=Result;
end;
procedure TFileTransferForm.UpdateFileIcons;
var S,I,J:Integer;Tree:TListView;
begin
  if not Assigned(FIconCache) or not Assigned(FileImages) then Exit;
  S:=Max(16,16*PixelsPerInch div 96);
  if FileImages.Width=S then Exit;
  FileImages.Clear;FileImages.Width:=S;FileImages.Height:=S;FIconCache.Clear;
  for J:=0 to 1 do begin
    if J=0 then Tree:=LocalTree else Tree:=RemoteTree;
    for I:=0 to Tree.Items.Count-1 do Tree.Items[I].ImageIndex:=IconIndex(TFileNode(Tree.Items[I].Data));
    RebuildPlaces(Tree);
  end;
end;
procedure TFileTransferForm.RebuildPlaces(Tree:TListView);
var Combo:TComboBox;Locations:TStringList;Path:string;D:TFileNode;I,Selected:Integer;ShowHidden:Boolean;
begin
  if Tree=LocalTree then begin Combo:=LocalPlaces;Locations:=FLocalLocations;Path:=FLocalPath;end
  else begin Combo:=RemotePlaces;Locations:=FRemoteLocations;Path:=FRemotePath;end;
  if Tree=LocalTree then ShowHidden:=LocalShowHidden.Checked else ShowHidden:=RemoteShowHidden.Checked;
  FUpdatingPlaces:=True;Combo.Items.BeginUpdate;
  try
    Combo.Items.Clear;Selected:=-1;
    for I:=0 to Locations.Count-1 do begin
      D:=TFileNode(Locations.Objects[I]);IconIndex(D);
      if D.IsHidden and not ShowHidden then Continue;
      Combo.Items.AddObject(Locations[I],D);
      if SameTransferPath(D.Path,Path) then Selected:=Combo.Items.Count-1;
    end;
    if (Path<>'') and (Selected<0) then Selected:=Combo.Items.Add(Path);
    Combo.ItemIndex:=Selected;
  finally Combo.Items.EndUpdate;FUpdatingPlaces:=False;end;
end;
procedure TFileTransferForm.Navigate(const Path:string;Remote:Boolean);
begin
  if not FConnected or (Path='') then Exit;
  if Remote then FRemoteNavigate:=Path else FLocalNavigate:=Path;
end;
procedure TFileTransferForm.PlaceChanged(Sender:TObject);
var Combo:TComboBox;D:TFileNode;
begin
  if FUpdatingPlaces or not FConnected then Exit;
  Combo:=TComboBox(Sender);
  if (Combo.ItemIndex<0) or (Combo.ItemIndex>=Combo.Items.Count) then Exit;
  D:=TFileNode(Combo.Items.Objects[Combo.ItemIndex]);
  if Assigned(D) then Navigate(D.Path,Combo=RemotePlaces);
end;
procedure TFileTransferForm.DrawPlace(Control:TWinControl;Index:Integer;ARect:TRect;State:TOwnerDrawState);
var Combo:TComboBox;D:TFileNode;Style:TTextStyle;Padding,GlyphIndex:Integer;Temp:TFileNode;
begin
  Combo:=TComboBox(Control);Combo.Canvas.FillRect(ARect);
  if (Index<0) or (Index>=Combo.Items.Count) then Exit;
  D:=TFileNode(Combo.Items.Objects[Index]);Padding:=Max(4,4*PixelsPerInch div 96);
  if Assigned(D) then GlyphIndex:=D.ImageIndex else begin
    Temp:=TFileNode.Create;
    try Temp.IsDirectory:=True;GlyphIndex:=IconIndex(Temp);finally Temp.Free;end;
  end;
  FileImages.Draw(Combo.Canvas,ARect.Left+Padding,ARect.Top+(ARect.Height-FileImages.Height) div 2,GlyphIndex);
  Inc(ARect.Left,FileImages.Width+2*Padding);
  Style:=Combo.Canvas.TextStyle;Style.Layout:=tlCenter;Style.SingleLine:=True;
  Style.Clipping:=True;Style.EndEllipsis:=True;
  Combo.Canvas.TextRect(ARect,ARect.Left,ARect.Top,Combo.Items[Index],Style);
end;
function FileSizeText(D:TFileNode):string;
begin
  if D.IsDirectory or (D.Size<0) then Exit('');
  if D.Size<1024 then Result:=IntToStr(D.Size)+' B'
  else if D.Size<1024*1024 then Result:=FormatFloat('0.##',D.Size/1024)+' KB'
  else if D.Size<Int64(1024)*1024*1024 then Result:=FormatFloat('0.##',D.Size/(1024*1024))+' MB'
  else Result:=FormatFloat('0.##',D.Size/(Int64(1024)*1024*1024))+' GB';
end;
procedure TFileTransferForm.FillTree(Tree:TListView;const Path,AText:string;Offset:Integer);
var O,E:TJSONObject;A:TJSONArray;I,NextOffset:Integer;D,Place:TFileNode;Item:TListItem;
  Locations:TStringList;Home,EntryName,DisplayName,ParentPath:string;
begin
  if Tree=LocalTree then begin Locations:=FLocalLocations;Home:=FLocalHome;end
  else begin Locations:=FRemoteLocations;Home:=FRemoteHome;end;
  O:=ParseObject(AText);
  try
    A:=O.Arrays['items'];
    if Path='' then begin
      ClearLocations(Locations);Home:='';
      for I:=0 to A.Count-1 do begin
        E:=A.Objects[I];D:=TFileNode.Create;D.Path:=E.Get('name','');
        D.IsDirectory:=True;D.IsHome:=E.Get('home',False);D.IsDrive:=E.Get('drive',not D.IsHome);
        if D.IsHome then begin Home:=D.Path;EntryName:='Home ('+D.Path+')';end else EntryName:=D.Path;
        Locations.AddObject(EntryName,D);
      end;
      if Tree=LocalTree then FLocalHome:=Home else FRemoteHome:=Home;
      RebuildPlaces(Tree);Navigate(Home,Tree=RemoteTree);Exit;
    end;
    if Offset=0 then begin
      Tree.Items.Clear;
      if SameTransferPath(Path,Home) then
        for I:=Locations.Count-1 downto 0 do begin
          D:=TFileNode(Locations.Objects[I]);
          if not D.IsHome and not D.IsDrive then begin D.Free;Locations.Delete(I);end;
        end;
    end;
    Tree.Items.BeginUpdate;
    try
      if Offset=0 then begin
        ParentPath:=TransferParentPath(Path);
        if (ParentPath<>'') and not SameTransferPath(Path,ParentPath) then begin
          D:=TFileNode.Create;D.Path:=ParentPath;D.IsDirectory:=True;D.IsParent:=True;
          Item:=Tree.Items.Add;Item.Caption:='Up one folder';Item.Data:=D;
          Item.ImageIndex:=IconIndex(D);Item.SubItems.Add('');
        end;
      end;
      for I:=0 to A.Count-1 do begin
        E:=A.Objects[I];EntryName:=E.Get('name','');
        if (EntryName='') or (EntryName='.') or (EntryName='..') or (Pos('/',EntryName)>0) or
          (Pos('\',EntryName)>0) or (Pos(#0,EntryName)>0) then Continue;
        D:=TFileNode.Create;D.Path:=TransferChildPath(Path,EntryName);D.RealName:=EntryName;
        D.IsDirectory:=E.Get('dir',False);D.IsLink:=E.Get('link',False);D.Size:=E.Get('size',Int64(-1));
        D.IsHidden:=E.Get('hidden',False);DisplayName:=E.Get('display',EntryName);
        if (DisplayName='') or (Length(DisplayName)>4096) or (Pos(#0,DisplayName)>0) then DisplayName:=EntryName;
        Item:=Tree.Items.Add;Item.Caption:=DisplayName;Item.Data:=D;
        Item.ImageIndex:=IconIndex(D);Item.SubItems.Add(FileSizeText(D));
        if D.IsDirectory and SameTransferPath(Path,Home) then begin
          Place:=TFileNode.Create;Place.Path:=D.Path;Place.IsDirectory:=True;Place.IsLink:=D.IsLink;Place.IsHidden:=D.IsHidden;
          Locations.AddObject(DisplayName,Place);
        end;
      end;
    finally Tree.Items.EndUpdate;end;
    NextOffset:=O.Get('next',-1);if NextOffset<=Offset then NextOffset:=-1;
    if Tree=LocalTree then begin FLocalPath:=Path;FLocalNext:=NextOffset;LocalPathLabel.Caption:=Path;end
    else begin FRemotePath:=Path;FRemoteNext:=NextOffset;RemotePathLabel.Caption:=Path;end;
    RebuildPlaces(Tree);
  finally O.Free;end;
end;
procedure TFileTransferForm.Browse(const Path:string;Remote:Boolean;Offset:Integer);
var Tree:TListView;
begin
  if (Remote and (not FRemoteAllowed or (FRemoteListID<>''))) or
    (not Remote and Assigned(FLocalJob)) then Exit;
  if Offset=0 then begin
    if Remote then begin Tree:=RemoteTree;FRemotePath:=Path;RemotePathLabel.Caption:=Path;end
    else begin Tree:=LocalTree;FLocalPath:=Path;LocalPathLabel.Caption:=Path;end;
    Tree.Items.Clear;RebuildPlaces(Tree);
  end;
  if Remote then begin
    FRemoteListPath:=Path;FRemoteListOffset:=Offset;FRemoteListID:=Token;
    FRemoteListHidden:=RemoteShowHidden.Checked;
    FRemoteListTick:=GetTickCount64;FRemoteNext:=-1;
    Queue(TJSONObject.Create(['op','list','id',FRemoteListID,'path',Path,'offset',Offset,'showHidden',FRemoteListHidden]));
  end else begin
    FLocalNext:=-1;FLocalJob:=TDiskJob.Create(doList);
    FLocalJob.Path:=Path;FLocalJob.Offset:=Offset;FLocalJob.ShowHidden:=LocalShowHidden.Checked;FLocalJob.Start;
  end;
end;
procedure TFileTransferForm.HiddenFilesChanged(Sender:TObject);
begin
  if not FConnected then Exit;
  if Sender=RemoteShowHidden then begin
    RebuildPlaces(RemoteTree);
    if FRemoteNavigate='' then Navigate(FRemotePath,True);
  end else begin
    RebuildPlaces(LocalTree);
    if FLocalNavigate='' then Navigate(FLocalPath,False);
  end;
end;
procedure TFileTransferForm.HiddenLabelClicked(Sender:TObject);
var Check:TCheckBox;
begin
  Check:=TLabel(Sender).FocusControl as TCheckBox;
  if Check.Enabled then Check.Checked:=not Check.Checked;
end;
procedure TFileTransferForm.OpenFolder(Sender:TObject);
var Tree:TListView;D:TFileNode;
begin
  Tree:=TListView(Sender);if not Assigned(Tree.Selected) then Exit;
  D:=TFileNode(Tree.Selected.Data);
  if not Assigned(D) or not D.IsDirectory then Exit;
  if D.IsParent then begin
    if Tree=RemoteTree then UpClicked(RemoteUpButton) else UpClicked(LocalUpButton);
  end else Navigate(D.Path,Tree=RemoteTree);
end;
procedure TFileTransferForm.HomeClicked(Sender:TObject);
begin
  if Sender=RemoteHomeButton then Navigate(FRemoteHome,True) else Navigate(FLocalHome,False);
end;
procedure TFileTransferForm.UpClicked(Sender:TObject);
var Path,ParentPath:string;Remote:Boolean;
begin
  Remote:=Sender=RemoteUpButton;
  if Remote then begin Path:=FRemoteNavigate;if Path='' then Path:=FRemotePath;end
  else begin Path:=FLocalNavigate;if Path='' then Path:=FLocalPath;end;
  ParentPath:=TransferParentPath(Path);
  if (ParentPath<>'') and not SameTransferPath(Path,ParentPath) then Navigate(ParentPath,Remote);
end;
procedure TFileTransferForm.StartMutation(Remote:Boolean;Op:TDiskOperation;const Path,Data:string);
var Operation:string;
begin
  if not FConnected or not FAllowed or (FTransferID<>'') or (FTransfers.Count>0) or
    (FDownloadID<>'') or Assigned(FMutationJob) or (FRemoteMutationID<>'') then
    raise Exception.Create('Wait for the current file operation to finish.');
  if (Path='') or ((Op=doCreateDirectory) and not TransferNameAllowed(Data)) then
    raise Exception.Create('Invalid folder name or parent folder.');
  if Remote then begin
    if not FRemoteAllowed then Exit;
    if Op=doCreateDirectory then Operation:='mkdir' else Operation:='delete';
    FRemoteMutationID:=Token;FRemoteMutationPath:=Path;FRemoteMutationTick:=GetTickCount64;
    try Queue(TJSONObject.Create(['op',Operation,'id',FRemoteMutationID,'path',Path,'data',Data]));
    except FRemoteMutationID:='';raise;end;
  end else begin
    FMutationReplyID:='';FMutationJob:=TDiskJob.Create(Op);
    FMutationJob.Path:=Path;FMutationJob.Data:=Data;
    try FMutationJob.Start;
    except FMutationJob.Release;FMutationJob:=nil;raise;end;
  end;
  SetStatus('Updating the selected folder...');
end;
procedure TFileTransferForm.NewFolderClicked(Sender:TObject);
var Remote:Boolean;EntryName,Path:string;Generation:Integer;
begin
  Remote:=Sender=RemoteNewFolder;
  if Remote then Path:=FRemotePath else Path:=FLocalPath;
  if not FConnected or (Path='') then Exit;
  Generation:=FGeneration;EntryName:='';FDialog:=True;
  try if not InputQuery('New folder','Folder name:',EntryName) then Exit;
  finally FDialog:=False;end;
  if not FConnected or (Generation<>FGeneration) then Exit;
  try StartMutation(Remote,doCreateDirectory,Path,EntryName);
  except on E:Exception do SetStatus(E.Message);end;
end;
function TFileTransferForm.ConfirmDeletion(Count:Integer;const Path:string):Boolean;
begin
  Result:=MessageDlg('Delete selected items',Format('Permanently delete %d selected item(s) from %s? Folders and their contents will be deleted. This cannot be undone.',[Count,Path]),mtConfirmation,[mbYes,mbNo],0)=mrYes;
end;
procedure TFileTransferForm.DeleteClicked(Sender:TObject);
var Remote:Boolean;Tree:TListView;Path:string;Names:TJSONArray;I,Generation:Integer;D:TFileNode;Accepted:Boolean;
begin
  Remote:=Sender=RemoteDelete;
  if Remote then begin Tree:=RemoteTree;Path:=FRemotePath;end
  else begin Tree:=LocalTree;Path:=FLocalPath;end;
  if not FConnected or (Path='') or (Tree.SelCount=0) then Exit;
  Names:=TJSONArray.Create;
  try try
    for I:=0 to Tree.Items.Count-1 do if Tree.Items[I].Selected then begin
      D:=TFileNode(Tree.Items[I].Data);
      if Assigned(D) and not D.IsParent then Names.Add(D.RealName);
    end;
    if (Names.Count=0) or (Names.Count>256) then raise Exception.Create('Select between 1 and 256 items to delete.');
    Generation:=FGeneration;FDialog:=True;
    try Accepted:=ConfirmDeletion(Names.Count,Path);
    finally FDialog:=False;end;
    if not Accepted or not FConnected or (Generation<>FGeneration) then Exit;
    StartMutation(Remote,doDelete,Path,Names.AsJSON);
  finally Names.Free;end;
  except on E:Exception do SetStatus(E.Message);end;
end;
procedure TFileTransferForm.StartSending(const Path,ID:string; const Destination:string);
begin
  if (FTransferID<>'') or Assigned(FMutationJob) then begin Queue(TJSONObject.Create(['op','error','id',ID,'text','Another file operation is in progress.'])); Exit; end;
  FFile:=TTransferFile.Create; FTransferID:=ID; FMode:='send'; FPhase:='opening';
  FStarted:=GetTickCount64; FLastActivity:=FStarted; FSentPosition:=0; FAcknowledged:=0;
  FDestination:=Destination;
  StartJob(doOpenRead,Path); SetStatus('Opening file...');
end;
procedure TFileTransferForm.QueueSelection(Tree:TListView; const Direction:string);
var I,Added:Integer; D:TFileNode; Destination:string; O:TJSONObject;
begin
  if not FConnected then Exit;
  if Assigned(FMutationJob) or (FRemoteMutationID<>'') then begin SetStatus('Wait for the current file operation to finish.');Exit;end;
  if Direction='S' then begin
    if not FRemoteAllowed then Exit; Destination:=SelectedDirectory(RemoteTree);
  end else Destination:=SelectedDirectory(LocalTree);
  if Destination='' then begin SetStatus('Select a destination folder in the other pane.'); Exit; end;
  Added:=0;
  for I:=0 to Tree.Items.Count-1 do begin
    if not Tree.Items[I].Selected then Continue;
    D:=TFileNode(Tree.Items[I].Data);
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
  Navigate(FLocalPath,False);if FRemoteAllowed then Navigate(FRemotePath,True);
end;
procedure TFileTransferForm.ScheduleRefresh(const Path:string; Remote:Boolean);
var Paths:TStringList;
begin
  if Path='' then Exit;
  if Remote then Paths:=FRefreshRemote else Paths:=FRefreshLocal;
  if Paths.IndexOf(Path)<0 then Paths.Add(Path);
end;
procedure TFileTransferForm.RefreshDestination(Tree:TListView;Paths:TStringList;Remote:Boolean);
var Path:string;
begin
  if Paths.Count=0 then Exit;
  if (Remote and (FRemoteListID<>'')) or (not Remote and Assigned(FLocalJob)) then Exit;
  Path:=Paths[0];Paths.Delete(0);
  if SameTransferPath(Path,SelectedDirectory(Tree)) then Navigate(Path,Remote);
end;
function TFileTransferForm.SelectedDirectory(Tree:TListView):string;
begin
  if Tree=LocalTree then Result:=FLocalPath else Result:=FRemotePath;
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
  var O:TJSONObject; Op,ID,AName,P,Data:string; N:Int64; Generation:Integer; Accepted:Boolean;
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
    if (Op='mkdir') or (Op='delete') then begin
      if not FAllowed or (ID='') then Exit;
      if Assigned(FMutationJob) or (FTransferID<>'') or (FDownloadID<>'') or (FTransfers.Count>0) then begin
        Queue(TJSONObject.Create(['op','error','id',ID,'text','Another file operation is in progress.']));Exit;
      end;
      FMutationReplyID:=ID;
      if Op='mkdir' then FMutationJob:=TDiskJob.Create(doCreateDirectory)
      else FMutationJob:=TDiskJob.Create(doDelete);
      FMutationJob.Path:=O.Get('path','');FMutationJob.Data:=O.Get('data','');
      try FMutationJob.Start;
      except FMutationJob.Release;FMutationJob:=nil;raise;end;
      Exit;
    end;
    if (Op='changed') and (ID<>'') and (ID=FRemoteMutationID) then begin
      FRemoteMutationID:='';ScheduleRefresh(FRemoteMutationPath,True);
      SetStatus('Folder updated successfully.');Exit;
    end;
    if Op='list' then begin
      if not FAllowed or (ID='') then Exit;
      if Assigned(FListJob) then begin Queue(TJSONObject.Create(['op','error','id',ID,'text','Folder listing is busy.'])); Exit; end;
      N:=O.Get('offset',Int64(0)); if (N<0) or (N>1000000) then Exit;
      FServiceListID:=ID; FListJob:=TDiskJob.Create(doList);
      FListJob.Path:=O.Get('path',''); FListJob.Offset:=N;FListJob.ShowHidden:=O.Get('showHidden',False); FListJob.Start; Exit;
    end;
    if Op='listed' then begin
      if (ID='') or (ID<>FRemoteListID) or not FRemoteAllowed then Exit;
      if (FRemoteListPath='') or (FRemoteListHidden=RemoteShowHidden.Checked) then
        FillTree(RemoteTree,FRemoteListPath,O.AsJSON,FRemoteListOffset);
      FRemoteListID:=''; Exit;
    end;
    if Op='get' then begin if FAllowed and (ID<>'') then StartSending(O.Get('path',''),ID); Exit; end;
    if Op='offer' then begin
      if ID='' then Exit;
      if (FTransferID<>'') or Assigned(FMutationJob) then begin Queue(TJSONObject.Create(['op','error','id',ID,'text','Another file operation is in progress.'])); Exit; end;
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
      if (ID<>'') and (ID=FRemoteMutationID) then begin
        FRemoteMutationID:='';ScheduleRefresh(FRemoteMutationPath,True);
        SetStatus('Remote file operation failed: '+Copy(O.Get('text',''),1,200));Exit;
      end;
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
var O:TJSONObject; Packet:string; I:Integer; UntilTick:QWord;J:TDiskJob;
begin
  if not FConnected or FDialog then Exit;
  FocusChanged(nil);
  try
    if FIncoming.Count>0 then begin
      Packet:=FIncoming[0]; FIncoming.Delete(0); ReceivePacket(Packet);
    end;
    if Assigned(FMutationJob) and FMutationJob.Done then begin
      J:=FMutationJob;FMutationJob:=nil;
      try
        if FMutationReplyID<>'' then begin
          if J.Error='' then Queue(TJSONObject.Create(['op','changed','id',FMutationReplyID]))
          else Queue(TJSONObject.Create(['op','error','id',FMutationReplyID,'text',Copy(J.Error,1,200)]));
        end else begin
          ScheduleRefresh(J.Path,False);
          if J.Error='' then SetStatus('Folder updated successfully.')
          else SetStatus('File operation failed: '+J.Error);
        end;
        if Assigned(FActivity) then FActivity('operation='+IntToStr(Ord(J.Operation))+' result='+J.Error);
        FMutationReplyID:='';
      finally J.Release;end;
    end;
    if (FRemoteMutationID<>'') and (GetTickCount64-FRemoteMutationTick>180000) then begin
      FRemoteMutationID:='';ScheduleRefresh(FRemoteMutationPath,True);
      SetStatus('Remote file operation timed out. Refresh to check the result.');
    end;
    if (FRemoteListID<>'') and (GetTickCount64-FRemoteListTick>30000) then
    begin FRemoteListID:=''; SetStatus('Folder listing timed out. Refresh to retry.'); end;
    if Assigned(FLocalJob) and FLocalJob.Done then begin
      try
        if FLocalJob.Error<>'' then SetStatus(FLocalJob.Error)
        else if (FLocalJob.Path='') or (FLocalJob.ShowHidden=LocalShowHidden.Checked) then
          FillTree(LocalTree,FLocalJob.Path,FLocalJob.Output,FLocalJob.Offset);
      finally FLocalJob.Cancel; FLocalJob.Release; FLocalJob:=nil; end;
    end;
    if Assigned(FListJob) and FListJob.Done then begin
      try
        if FListJob.Error<>'' then O:=TJSONObject.Create(['op','error','id',FServiceListID,'text','Folder is unavailable.'])
        else begin O:=ParseObject(FListJob.Output); O.Add('op','listed'); O.Add('id',FServiceListID); end;
        Queue(O);
      finally FListJob.Cancel; FListJob.Release; FListJob:=nil; end;
    end;
    if not Assigned(FLocalJob) then begin
      if FLocalNavigate<>'' then begin
        Packet:=FLocalNavigate;FLocalNavigate:='';Browse(Packet,False);
      end else if FLocalNext>=0 then Browse(FLocalPath,False,FLocalNext);
    end;
    if FRemoteListID='' then begin
      if FRemoteNavigate<>'' then begin
        Packet:=FRemoteNavigate;FRemoteNavigate:='';Browse(Packet,True);
      end else if FRemoteNext>=0 then Browse(FRemotePath,True,FRemoteNext);
    end;
    if Assigned(FJob) and FJob.Done then JobComplete;
    PumpDisk;
    RefreshDestination(LocalTree,FRefreshLocal,False); RefreshDestination(RemoteTree,FRefreshRemote,True);
    if (FTransferID='') and (FDownloadID='') and not Assigned(FMutationJob) and (FRemoteMutationID='') and (FTransfers.Count>0) then begin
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
