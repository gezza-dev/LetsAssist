unit FileTransferChecks;
{$mode objfpc}{$H+}
{$ifdef darwin}{$modeswitch objectivec1}{$endif}
interface
procedure RunFileTransferChecks;
implementation
uses Classes, SysUtils, Forms, Graphics, Buttons, IntfGraphics, FPImage, FileTransferIcons, FileTransferForm, FileTransferDisk, FileTransferPaths,
  {$ifdef darwin}CocoaAll, CocoaWSForms, BaseUnix,{$endif}{$ifdef linux}BaseUnix,{$endif} LetsAssistTheme, LazFileUtils, fpjson, jsonparser, sha1, ComCtrls, Controls;
type
  TTestFileForm=class(TFileTransferForm)
  public
    AllowFiles, AllowReceive, UseSelectedDestination, LastPriority: Boolean;
    Destination: string;
    Peer: TTestFileForm;
    BlockTraffic, CorruptHash, CreateCollisionOnAccept, HoldEnd, ConfirmDelete: Boolean;
    protected

      function ConfirmDeletion(Count:Integer;const Path:string):Boolean;override;
      function ApproveIncoming(const AName:string; ASize:Int64; out APath:string):Boolean; override;
    public
      function Deliver(const Packet:UTF8String):Boolean;
      procedure PriorityChanged(Foreground:Boolean);
  end;

function TTestFileForm.ConfirmDeletion(Count:Integer;const Path:string):Boolean;
begin Result:=ConfirmDelete;end;
function AddItem(Tree:TListView;const Caption:string;Data:TFileNode):TListItem;
begin Result:=Tree.Items.Add;Result.Caption:=Caption;Result.Data:=Data;end;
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
procedure CheckRefreshed(A,B:TTestFileForm;Tree:TListView;const Path:string;ExpectedSize:Int64);
var Deadline:QWord;I:Integer;D:TFileNode;
begin
  Deadline:=GetTickCount64+5000;
  repeat
    Pump(A,B,1);
    for I:=0 to Tree.Items.Count-1 do begin
      D:=TFileNode(Tree.Items[I].Data);
      if Assigned(D) and (D.Path=Path) then begin
        Check(D.Size=ExpectedSize,'File listing size mismatch');Exit;
      end;
    end;
  until GetTickCount64>Deadline;
  raise Exception.Create('Destination did not refresh automatically: '+Path);
end;
procedure CheckMultipleSelection(Tree:TListView);
begin
  Tree.Items[0].Selected:=True;Tree.Items[1].Selected:=True;
  Check(Tree.SelCount=2,'Multiple file selection failed');
end;
procedure WaitAction(A,B:TTestFileForm);
var Stop:QWord;
begin
  Stop:=GetTickCount64+10000;
  repeat
    Pump(A,B,1);
    if not Assigned(A.FMutationJob) and not Assigned(B.FMutationJob) and
      (A.FRemoteMutationID='') and (A.FOutgoing.Count=0) and (B.FOutgoing.Count=0) then Exit;
  until GetTickCount64>Stop;
  raise Exception.Create('Folder action timeout: '+A.StatusLabel.Caption);
end;
procedure CheckFileActionColors;
const Kinds:array[0..3]of string=('home','up','new','delete');
var Button:TSpeedButton;Pixels:TLazIntfImage;Color:TFPColor;I,X,Y,PPI,Ink,Soft:Integer;
begin
  Button:=TSpeedButton.Create(nil);
  try
    for PPI in [96,192] do for I:=0 to High(Kinds) do begin
      Button.Font.PixelsPerInch:=PPI;SetFileActionGlyph(Button,Kinds[I]);
      Pixels:=Button.Glyph.CreateIntfImage;
      try
        Ink:=0;Soft:=0;
        Check(Pixels.Colors[0,0].Alpha=0,'Action icon lost its transparent background');
        for Y:=0 to Pixels.Height-1 do for X:=0 to Pixels.Width-1 do begin
          Color:=Pixels.Colors[X,Y];
          if Color.Alpha=0 then Continue;
          Inc(Ink);if Color.Alpha<65535 then Inc(Soft);
          Check((Color.Blue>Color.Green) and (Color.Green>Color.Red),
            'Magenta or wrong color in action icon '+Kinds[I]);
        end;
        Check((Ink>10) and (Soft>0),'Action stroke or alpha antialiasing missing');
      finally Pixels.Free;end;
    end;
    WriteLn('PASS toolbar icons: RGBA strokes, transparent background and no magenta fringe at 96/192 DPI.');
  finally Button.Free;end;
end;
{$ifdef darwin}
procedure CheckMacHomeNames(A,B:TTestFileForm);
const Names:array[0..5]of string=('Documents','Downloads','Music','Movies','Pictures','Public');
var I,J:Integer;Path,Expected:string;Tree:TListView;Node:TListItem;
begin
  Check(Assigned(NSBundle.mainBundle.objectForInfoDictionaryKey(NSSTR('CFBundleAllowMixedLocalizations'))),
    'File browser test must declare system framework localization like the app');
  for I:=0 to High(Names) do begin
    Path:=IncludeTrailingPathDelimiter(GetUserDir)+Names[I];
    if not DirectoryExistsUTF8(Path) then Continue;
    Expected:=string(NSFileManager.defaultManager.displayNameAtPath(NSSTR(PChar(Path))).UTF8String);
    for J:=0 to 1 do begin
      if J=0 then Tree:=A.LocalTree else Tree:=A.RemoteTree;
      Node:=Tree.FindCaption(0,Expected,False,True,False);
      Check(Assigned(Node),'Finder name missing from local/remote Home: '+Expected);
      Check((TFileNode(Node.Data).RealName=Names[I]) and (TFileNode(Node.Data).Path=Path),
        'Localized name changed the native filesystem path');
    end;
  end;
  WriteLn('PASS Finder system names on both peers with unchanged native paths.');
end;
{$endif}
procedure RunFileTransferChecks;
var A,B:TTestFileForm; Base,Source,Dest,UnicodeFile:string; S:TFileStream;
  TargetDir,OtherDir,VisibilityDir,NativeFolder,FixtureText:string;
  Bytes:array[0..10239]of Byte; I:Integer; G:TGUID; Shot:TBitmap; PNG:TPortableNetworkGraphic;
  J:TDiskJob; F:TTransferFile; Deadline:QWord; SourceHash:string; D:TFileNode;
  Node:TListItem;Place:TFileNode; O:TJSONObject; OldPPI:Integer; Search:TSearchRec;
begin
  CheckFileActionColors;
  CreateGUID(G);
  {$if defined(windows)}Base:=IncludeTrailingPathDelimiter(GetEnvironmentVariable('LOCALAPPDATA'));
  {$elseif defined(linux)}Base:=IncludeTrailingPathDelimiter(GetTempDir);{$else}Base:='/private/tmp/';{$endif}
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
  {$if defined(darwin) or defined(linux)}
  Check(FilePathAllowed(Source),'Local POSIX file denied');
  Check(not FilePathAllowed(Base+'/../escape'),'Mac parent traversal allowed');
  Check(fpSymlink(PChar(Source),PChar(Base+'/link'))=0,'Cannot create private symlink fixture');
  Check(not FilePathAllowed(Base+'/link'),'Mac symlink leaf allowed');
  Check(fpSymlink(PChar(Base),PChar(Base+'/directory-link'))=0,'Cannot create directory link fixture');
  Check(not FilePathAllowed(Base+'/directory-link/source.bin'),'Mac symlink parent allowed');
  Check(fpMkFifo(PChar(Base+'/fifo'),&600)=0,'Cannot create private FIFO fixture');
  Check(not FilePathAllowed(Base+'/fifo'),'Mac special file allowed');
  Check(not FilePathAllowed('/dev/null'),'POSIX device file allowed');
  {$ifdef linux}Check(not FilePathAllowed('/proc/self/status'),'Pseudo filesystem allowed');{$endif}
  {$endif}
  A:=TTestFileForm.Create(nil); B:=TTestFileForm.Create(nil);
  try
    A.Peer:=B; B.Peer:=A; A.OnSendPacket:=@A.Deliver; B.OnSendPacket:=@B.Deliver;
    A.AllowFiles:=True; B.AllowFiles:=True; A.AllowReceive:=True; B.AllowReceive:=True; B.Destination:=Dest;
    A.SetConnection(True,'Technician test peer','Assisted test peer',True); B.SetConnection(True,'Local test peer','Remote test peer');
    A.FillTree(A.RemoteTree,'','{"items":[{"name":"C:\\Users\\Test","dir":true,"home":true},{"name":"C:\\","dir":true,"drive":true}]}');
    A.FRemoteNavigate:='';
    A.FillTree(A.RemoteTree,'C:\Users\Test','{"items":[{"name":"file.txt","dir":false},{"name":"Desktop","dir":true}],"next":2}');
    Check(A.RemotePlaces.Items.Count=3,'Home/folder/drive shortcuts missing');
    A.FillTree(A.RemoteTree,'C:\Users\Test','{"items":[{"name":"Documents","display":"Documenti","dir":true},{"name":"browser.lnk","dir":false}],"next":-1}',2);
    Check(A.RemotePlaces.Items.Count=4,'Paged Home folder missing from shortcuts');
    Check(A.RemoteTree.Items.Count=5,'Pages did not append to flat directory');
    Check((A.RemoteTree.Items[0].Caption='Up one folder') and
      TFileNode(A.RemoteTree.Items[0].Data).IsParent,'Parent entry is missing');
    Check(A.RemoteTree.Items[0].ImageIndex<>A.RemoteTree.Items[2].ImageIndex,
      'Parent entry still uses a folder icon');
    Check(A.RemoteTree.Items[3].Caption='Documenti','Peer localized name ignored');
    Check((TFileNode(A.RemoteTree.Items[3].Data).Path='C:\Users\Test\Documents') and
      (TFileNode(A.RemoteTree.Items[3].Data).RealName='Documents'),'Localized name replaced actual filesystem name');
    Check(A.RemotePlaces.Items.IndexOf('Documenti')>=0,'Localized Home shortcut missing');
    Check(TFileNode(A.FRemoteLocations.Objects[0]).ImageIndex<>TFileNode(A.FRemoteLocations.Objects[1]).ImageIndex,'Folder and drive icons are identical');
    Check(A.RemoteTree.Items[1].ImageIndex<>A.RemoteTree.Items[4].ImageIndex,'File and shortcut icons are identical');
    Node:=A.RemoteTree.Items[1];Node.Selected:=True;
    Check(TFileNode(Node.Data).Path='C:\Users\Test\file.txt','List joined peer path using local OS');
    Check(A.SelectedDirectory(A.RemoteTree)='C:\Users\Test','Wrong current peer directory');
    Node.Selected:=False;A.RemoteTree.Selected:=A.RemoteTree.Items[0];
    A.OpenFolder(A.RemoteTree);
    Check(A.FRemoteNavigate='C:\Users','Parent entry did not navigate up');
    A.FRemoteNavigate:='';A.ConfirmDelete:=True;
    A.DeleteClicked(A.RemoteDelete);
    Check(A.FRemoteMutationID='','Parent entry was sent for deletion');
    A.SendClicked(nil);Check(A.FTransfers.Count=0,'Parent entry was queued for copying');
    A.FillTree(A.RemoteTree,'C:\','{"items":[]}');
    Check(A.RemoteTree.Items.Count=0,'Drive root must not contain a parent entry');
    A.FillTree(A.RemoteTree,'/','{"items":[]}');
    Check(A.RemoteTree.Items.Count=0,'POSIX root must not contain a parent entry');
    A.RemoteTree.Items.Clear;A.FRemotePath:='';A.FRemoteNext:=-1;A.FRemoteHome:='';
    A.ClearLocations(A.FRemoteLocations);
    Check(not A.LocalShowHidden.Checked and not A.RemoteShowHidden.Checked,'Hidden files must default off');
    Check((A.LocalHiddenLabel.Font.Color=THEME_TEXT) and (A.RemoteHiddenLabel.Font.Color=THEME_TEXT),'Hidden file labels ignore theme');
    B.BlockTraffic:=True;B.OpenBrowser;Pump(A,B,10);
    A.RemoteShowHidden.Checked:=True;B.BlockTraffic:=False;Pump(A,B,100);
    Check(A.FRemoteHome<>'','Changing filter during root discovery discarded Home metadata');
    A.RemoteShowHidden.Checked:=False;Pump(A,B,100);
    Check(A.Visible and not B.Visible,'File browser must open only on the assisted peer');
    Check(A.FRemoteAllowed,'permission negotiation failed');
    Check(A.RemoteTree.Items.Count>0,'remote roots missing');
    Check(A.LocalTree.Items.Count>0,'local roots missing');
    {$ifdef darwin}
    for I:=0 to 7 do begin
      A.FActionHints[I].NativeOwner.mouseEntered(nil);
      case I of
        0:Check(A.LocalHomeButton.MouseInClient,'Local Home has no hover');
        1:Check(A.LocalUpButton.MouseInClient,'Local Up has no hover');
        2:Check(A.LocalNewFolder.MouseInClient,'Local create folder has no hover');
        3:Check(A.LocalDelete.MouseInClient,'Local delete has no hover');
        4:Check(A.RemoteHomeButton.MouseInClient,'Remote Home has no hover');
        5:Check(A.RemoteUpButton.MouseInClient,'Remote Up has no hover');
        6:Check(A.RemoteNewFolder.MouseInClient,'Remote create folder has no hover');
        7:Check(A.RemoteDelete.MouseInClient,'Remote delete has no hover');
      end;
      A.FActionHints[I].NativeOwner.mouseExited(nil);
    end;
    {$endif}
    Check((A.LocalTree.Font.Color=THEME_TEXT) and (A.RemoteTree.Font.Color=THEME_TEXT), 'File browser text ignores theme');
    Check((A.LocalTree.ViewStyle=vsReport) and (A.RemoteTree.ViewStyle=vsReport),'File lists must integrate report headers');
    Shot:=A.GetFormImage;try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../preview-052-file-browser.bmp');finally Shot.Free;end;
    Check(A.LocalTree.FindCaption(0,ExcludeTrailingPathDelimiter(GetUserDir),False,True,False)=nil,'Home itself must not appear in its contents');
    Check(A.SelectedDirectory(A.LocalTree)=ExcludeTrailingPathDelimiter(GetUserDir),'Local default not Home');
    Check(A.SelectedDirectory(A.RemoteTree)=ExcludeTrailingPathDelimiter(GetUserDir),'Remote default not peer Home');
    {$ifdef darwin}CheckMacHomeNames(A,B);{$endif}
    Check(A.FindComponent('SaveDialog')=nil,'Save dialog still exists');
    Check((A.LocalTree.Columns.Count=2) and (A.RemoteTree.Columns.Count=2),'Missing file columns');
    Check((A.LocalPlaces.Items.Count>1) and (A.RemotePlaces.Items.Count>1),'Peer location dropdowns are empty');
    Check(not A.LocalShowHidden.Checked and not A.RemoteShowHidden.Checked,'Hidden files must default off');
    Check((A.LocalNavigation.Top>=A.LocalLabel.Top+A.LocalLabel.Height) and
      (A.LocalTree.Top>=A.LocalActions.Top+A.LocalActions.Height),'Navigation/actions overlap file list');
    Check(A.FindComponent('LocalHeader')=nil,'External column header remains');
    for I:=0 to A.LocalPlaces.Items.Count-1 do begin
      Place:=TFileNode(A.LocalPlaces.Items.Objects[I]);if Assigned(Place) and Place.IsDrive then Break;
    end;
    Check(Assigned(Place) and Place.IsDrive,'Local drive shortcut missing');
    TargetDir:=Place.Path;A.LocalPlaces.ItemIndex:=I;A.PlaceChanged(A.LocalPlaces);
    Pump(A,B,100);Check(A.FLocalPath=TargetDir,'Local drive dropdown did not navigate');
    for I:=0 to A.RemotePlaces.Items.Count-1 do begin
      Place:=TFileNode(A.RemotePlaces.Items.Objects[I]);if Assigned(Place) and Place.IsDrive then Break;
    end;
    Check(Assigned(Place) and Place.IsDrive,'Remote drive shortcut missing');
    TargetDir:=Place.Path;A.RemotePlaces.ItemIndex:=I;A.PlaceChanged(A.RemotePlaces);
    Pump(A,B,100);Check(A.FRemotePath=TargetDir,'Remote drive dropdown did not navigate');
    A.HomeClicked(A.LocalHomeButton);A.HomeClicked(A.RemoteHomeButton);Pump(A,B,100);
    Check((A.FLocalPath=A.FLocalHome) and (A.FRemotePath=A.FRemoteHome),'Home buttons did not return Home');
    A.RefreshClicked(nil);Pump(A,B,100);
    Check(A.LocalPlaces.ItemIndex>=0,'Refresh lost local current location');
    Check(A.RemotePlaces.ItemIndex>=0,'Refresh lost remote current location');
    WriteLn('PASS peer locations: Home, paged folders, drives, flat lists, integrated headers and type icons.');
    VisibilityDir:=Base+PathDelim+'visibility';ForceDirectoriesUTF8(VisibilityDir);
    S:=TFileStream.Create(VisibilityDir+PathDelim+'visible.txt',fmCreate);S.Free;
    S:=TFileStream.Create(VisibilityDir+PathDelim+'.hidden.txt',fmCreate);S.Free;
    ForceDirectoriesUTF8(VisibilityDir+PathDelim+'.hidden-folder');
    {$ifdef windows}
    Check(FileSetAttrUTF8(VisibilityDir+PathDelim+'.hidden.txt',faHidden)=0,'Cannot mark hidden fixture file');
    Check(FileSetAttrUTF8(VisibilityDir+PathDelim+'.hidden-folder',faHidden or faDirectory)=0,'Cannot mark hidden fixture directory');
    {$else}
    Check(fpSymlink(PChar(VisibilityDir),PChar(VisibilityDir+PathDelim+'unsupported-link'))=0,'Cannot create link fixture');
    {$endif}
    NativeFolder:=VisibilityDir+PathDelim+'native-folder';ForceDirectoriesUTF8(NativeFolder);
    {$ifdef windows}
    FixtureText:='[.ShellClassInfo]'+#13#10+'LocalizedResourceName=LetsAssist localized folder'+#13#10;
    S:=TFileStream.Create(NativeFolder+PathDelim+'desktop.ini',fmCreate);
    try S.WriteBuffer(FixtureText[1],Length(FixtureText));finally S.Free;end;
    Check(FileSetAttrUTF8(NativeFolder,faDirectory or faReadOnly)=0,'Cannot enable shell folder localization');
    {$endif}
    A.Navigate(VisibilityDir,False);A.Navigate(VisibilityDir,True);Pump(A,B,150);
    for I:=0 to 1 do begin
      if I=0 then Node:=A.LocalTree.Items[0] else Node:=A.RemoteTree.Items[0];
      Check((Node.Caption='Up one folder') and TFileNode(Node.Data).IsParent,'Missing parent in live directory');
      Check(TFileNode(Node.Data).Path=Base,'Parent path uses the wrong peer separator');
    end;
    A.LocalTree.Selected:=A.LocalTree.Items[0];A.OpenFolder(A.LocalTree);
    A.RemoteTree.Selected:=A.RemoteTree.Items[0];A.OpenFolder(A.RemoteTree);Pump(A,B,150);
    Check((A.FLocalPath=Base) and (A.FRemotePath=Base),'Parent navigation failed on either pane');
    { Alternate the row and toolbar before the queued listing can update either pane. }
    A.Navigate(VisibilityDir,False);A.Navigate(VisibilityDir,True);Pump(A,B,150);
    A.LocalTree.Selected:=A.LocalTree.Items[0];A.RemoteTree.Selected:=A.RemoteTree.Items[0];
    A.OpenFolder(A.LocalTree);A.UpClicked(A.LocalUpButton);
    A.OpenFolder(A.RemoteTree);A.UpClicked(A.RemoteUpButton);
    Check((A.FLocalNavigate=TransferParentPath(Base)) and
      (A.FRemoteNavigate=TransferParentPath(Base)),
      'Toolbar did not follow pending parent-row navigation');
    Pump(A,B,150);
    Check((A.FLocalPath=TransferParentPath(Base)) and (A.FRemotePath=TransferParentPath(Base)),
      'Mixed row/toolbar navigation did not update both panes');
    A.Navigate(VisibilityDir,False);A.Navigate(VisibilityDir,True);Pump(A,B,150);
    A.LocalTree.Selected:=A.LocalTree.Items[0];A.RemoteTree.Selected:=A.RemoteTree.Items[0];
    A.UpClicked(A.LocalUpButton);A.OpenFolder(A.LocalTree);
    A.UpClicked(A.RemoteUpButton);A.OpenFolder(A.RemoteTree);
    Check((A.FLocalNavigate=TransferParentPath(Base)) and
      (A.FRemoteNavigate=TransferParentPath(Base)),
      'Parent row did not follow pending toolbar navigation');
    Pump(A,B,150);
    Check((A.FLocalPath=TransferParentPath(Base)) and (A.FRemotePath=TransferParentPath(Base)),
      'Mixed toolbar/row navigation did not update both panes');
    WriteLn('PASS parent up arrow and shared row/toolbar navigation in both orders on both peers.');
    A.Navigate(VisibilityDir,False);A.Navigate(VisibilityDir,True);Pump(A,B,150);
    Check(A.LocalTree.FindCaption(0,'.hidden.txt',False,True,False)=nil,'Default local list leaks hidden file');
    Check(A.RemoteTree.FindCaption(0,'.hidden-folder',False,True,False)=nil,'Default remote list leaks hidden folder');
    Check(A.LocalTree.FindCaption(0,'unsupported-link',False,True,False)=nil,'Nonfunctional link still listed');
    {$ifdef windows}
    Node:=A.LocalTree.FindCaption(0,'LetsAssist localized folder',False,True,False);
    Check(Assigned(Node),'Windows shell display name not used');
    Check(TFileNode(Node.Data).RealName='native-folder','Shell name changed filesystem basename');
    Check(Assigned(A.RemoteTree.FindCaption(0,'LetsAssist localized folder',False,True,False)),'Remote shell display name not transmitted');
    {$endif}
    A.HiddenLabelClicked(A.LocalHiddenLabel);Pump(A,B,100);
    Check(Assigned(A.LocalTree.FindCaption(0,'.hidden.txt',False,True,False)),'Local hidden checkbox did not show file');
    Check(Assigned(A.LocalTree.FindCaption(0,'.hidden-folder',False,True,False)),'Local hidden checkbox did not show directory');
    Check(A.RemoteTree.FindCaption(0,'.hidden.txt',False,True,False)=nil,'Local hidden checkbox changed remote filter');
    B.BlockTraffic:=True;A.RefreshClicked(nil);Pump(A,B,10);
    Check(A.FRemoteListID<>'','Remote list fixture was not held');
    A.RemoteShowHidden.Checked:=True;B.BlockTraffic:=False;Pump(A,B,150);
    Check(Assigned(A.RemoteTree.FindCaption(0,'.hidden.txt',False,True,False)),'Remote filter did not supersede in-flight listing');
    A.LocalShowHidden.Checked:=False;A.RemoteShowHidden.Checked:=False;Pump(A,B,150);
    Check((A.LocalTree.FindCaption(0,'.hidden.txt',False,True,False)=nil) and
      (A.RemoteTree.FindCaption(0,'.hidden-folder',False,True,False)=nil),'Hidden files not removed after unchecking');
    {$ifdef windows}
    Check(FileSetAttrUTF8(NativeFolder,faDirectory)=0,'Cannot clear folder readonly fixture attribute');
    {$endif}
    Node:=A.RemoteTree.Items[0];
    for I:=0 to A.RemoteTree.Items.Count-1 do
      if TFileNode(A.RemoteTree.Items[I].Data).RealName='native-folder' then Node:=A.RemoteTree.Items[I];
    A.RemoteTree.Selected:=Node;A.ConfirmDelete:=True;A.DeleteClicked(A.RemoteDelete);WaitAction(A,B);Pump(A,B,100);
    Check(not DirectoryExistsUTF8(NativeFolder),'Delete used localized caption instead of actual basename');
    A.HomeClicked(A.LocalHomeButton);A.HomeClicked(A.RemoteHomeButton);Pump(A,B,100);
    WriteLn('PASS native folder names, real-path deletion, independent hidden files/folders and in-flight filter changes.');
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
    D:=TFileNode.Create; D.Path:=Source; Node:=AddItem(A.LocalTree,'source',D); Node.Selected:=True;
    D:=TFileNode.Create; D.Path:=Base+PathDelim+'empty.bin'; Node:=AddItem(A.LocalTree,'empty',D); Node.Selected:=True;
    Application.ProcessMessages; CheckMultipleSelection(A.LocalTree);
    A.ReceiveClicked(nil); Check(A.FTransfers.Count=2,'Multi-selection not queued'); A.CancelClicked(nil);
    Check(A.FTransfers.Count=0,'Cancel did not clear pending queue');
    OldPPI:=A.PixelsPerInch;
    for I:=1 to 3 do begin
      A.AutoAdjustLayout(lapAutoAdjustForDPI,OldPPI,I*96,A.Width,A.Width*I*96 div OldPPI);
      OldPPI:=I*96; A.FormResize(nil); Application.ProcessMessages;
      Check(Abs(A.RemotePanel.Width-A.LocalPanel.Width)<=2,'DPI panel proportions');
      Check(A.LocalTree.Top>=A.LocalActions.Top+A.LocalActions.Height,'DPI actions overlap file list');
      Check(A.LocalPlaces.ItemHeight>=A.FileImages.Height,'DPI location icons clipped');
      Check((A.LocalShowHidden.Left>=A.LocalDelete.Left+A.LocalDelete.Width) and
        (A.LocalShowHidden.Left+A.LocalShowHidden.Width<=A.LocalActions.ClientWidth),'DPI hidden checkbox misplaced');
      Check((A.LocalHiddenLabel.Left+A.LocalHiddenLabel.Width=A.LocalActions.ClientWidth) and
        (A.RemoteHiddenLabel.Left+A.RemoteHiddenLabel.Width=A.RemoteActions.ClientWidth),
        'DPI hidden file labels are not aligned to the right edge');
      Check((A.LocalShowHidden.Left+A.LocalShowHidden.Width<=A.LocalHiddenLabel.Left) and
        (A.RemoteShowHidden.Left+A.RemoteShowHidden.Width<=A.RemoteHiddenLabel.Left),
        'DPI hidden file checkboxes overlap labels');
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
    A.FLocalPath:=Base;A.FRemotePath:=TargetDir;
    D:=TFileNode.Create; D.Path:=Source; Node:=AddItem(A.LocalTree,'source',D); Node.Selected:=True;
    D:=TFileNode.Create; D.Path:=TargetDir; D.IsDirectory:=True; Node:=AddItem(A.RemoteTree,'destination',D); A.RemoteTree.Selected:=Node;
    A.ReceiveClicked(nil);
    A.Navigate(OtherDir,True);
    WaitTransfer(A,B);
    Check(FileExistsUTF8(TargetDir+PathDelim+'source.bin'),'Send ignored destination snapshot');
    Check(not FileExistsUTF8(OtherDir+PathDelim+'source.bin'),'Send followed changed destination');
    Pump(A,B,100);Check(A.SelectedDirectory(A.RemoteTree)=OtherDir,'Refresh changed current folder outside destination');
    A.Navigate(TargetDir,True);CheckRefreshed(A,B,A.RemoteTree,TargetDir+PathDelim+'source.bin',SizeOf(Bytes));
    A.LocalTree.Items.Clear; A.RemoteTree.Items.Clear;
    D:=TFileNode.Create; D.Path:=Source; Node:=AddItem(A.RemoteTree,'remote source',D); Node.Selected:=True;
    A.FLocalPath:=OtherDir;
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
    A.FAllowed:=True;A.FRemoteAllowed:=True;
    A.Navigate(Base,False);A.Navigate(Base,True);Pump(A,B,150);
    A.StartMutation(False,doCreateDirectory,Base,'local-new');WaitAction(A,B);Pump(A,B,100);
    Check(DirectoryExistsUTF8(Base+PathDelim+'local-new'),'Local create failed');
    A.StartMutation(True,doCreateDirectory,Base,'remote-new');WaitAction(A,B);Pump(A,B,100);
    Check(DirectoryExistsUTF8(Base+PathDelim+'remote-new'),'Remote create failed');
    Node:=A.RemoteTree.FindCaption(0,'remote-new',False,True,False);
    Check(Assigned(Node),'New remote folder not refreshed');A.RemoteTree.Selected:=Node;A.OpenFolder(A.RemoteTree);Pump(A,B,100);
    Check((A.FRemotePath=Base+PathDelim+'remote-new') and
      (A.RemoteTree.Items.Count=1) and TFileNode(A.RemoteTree.Items[0].Data).IsParent,
      'Double-click did not display only the child folder and its parent entry');
    A.Hide;A.OpenBrowser;Pump(A,B,25);
    Check(A.FRemotePath=Base+PathDelim+'remote-new','Reopening empty folder reset navigation to Home');
    A.UpClicked(A.RemoteUpButton);Pump(A,B,150);Check(A.FRemotePath=Base,'Up did not return parent');
    S:=TFileStream.Create(Base+PathDelim+'remote-new'+PathDelim+'nested.txt',fmCreate);S.Free;
    A.RemoteTree.Selected:=A.RemoteTree.FindCaption(0,'remote-new',False,True,False);
    A.ConfirmDelete:=False;A.DeleteClicked(A.RemoteDelete);Pump(A,B,10);
    Check(DirectoryExistsUTF8(Base+PathDelim+'remote-new'),'Cancel delete modified filesystem');
    A.ConfirmDelete:=True;A.DeleteClicked(A.RemoteDelete);WaitAction(A,B);Pump(A,B,150);
    Check(not DirectoryExistsUTF8(Base+PathDelim+'remote-new'),'Remote recursive delete failed');
    Check(A.RemoteTree.FindCaption(0,'remote-new',False,True,False)=nil,'Remote delete not refreshed');
    A.LocalTree.Selected:=A.LocalTree.FindCaption(0,'local-new',False,True,False);
    A.DeleteClicked(A.LocalDelete);WaitAction(A,B);Pump(A,B,150);
    Check(not DirectoryExistsUTF8(Base+PathDelim+'local-new'),'Local delete failed');
    S:=TFileStream.Create(Base+PathDelim+'delete-one.txt',fmCreate);S.Free;
    S:=TFileStream.Create(Base+PathDelim+'delete-two.txt',fmCreate);S.Free;
    A.RefreshClicked(nil);Pump(A,B,150);
    Node:=A.LocalTree.FindCaption(0,'delete-one.txt',False,True,False);Check(Assigned(Node),'First delete selection missing');Node.Selected:=True;
    Node:=A.LocalTree.FindCaption(0,'delete-two.txt',False,True,False);Check(Assigned(Node),'Second delete selection missing');Node.Selected:=True;
    Check(A.LocalTree.SelCount=2,'Delete multi-selection failed');
    A.DeleteClicked(A.LocalDelete);WaitAction(A,B);Pump(A,B,150);
    Check(not FileExistsUTF8(Base+PathDelim+'delete-one.txt') and not FileExistsUTF8(Base+PathDelim+'delete-two.txt'),'Multiple delete failed');
    CreateGUID(G);A.FRemoteMutationID:=GUIDToString(G);A.FRemoteMutationPath:=Base;A.FRemoteMutationTick:=GetTickCount64;
    O:=TJSONObject.Create(['op','mkdir','id',A.FRemoteMutationID,'path',Base,'data','../escape']);
    try B.ReceivePacket(O.AsJSON);finally O.Free;end;
    WaitAction(A,B);Check(Pos('failed',A.StatusLabel.Caption)>0,'Remote invalid-name error missing');
    A.StartMutation(False,doDelete,Base,'["source.bin","../escape"]');WaitAction(A,B);
    Check(FileExistsUTF8(Source),'Invalid delete batch removed first file before validation');
    A.FAllowed:=False;CreateGUID(G);
    O:=TJSONObject.Create(['op','mkdir','id',GUIDToString(G),'path',Base,'data','unauthorized']);
    try A.ReceivePacket(O.AsJSON);finally O.Free;end;
    Pump(A,B,20);Check(not DirectoryExistsUTF8(Base+PathDelim+'unauthorized'),'Unauthorized folder create accepted');A.FAllowed:=True;
    A.Navigate(A.FLocalHome,False);Pump(A,B,100);
    A.UpClicked(A.LocalUpButton);Pump(A,B,100);Check(A.FLocalPath=TransferParentPath(A.FLocalHome),'Local Up button failed');
    A.HomeClicked(A.LocalHomeButton);Pump(A,B,100);Check(A.FLocalPath=A.FLocalHome,'Local Home button failed');
    WriteLn('PASS folder navigation/actions: local and remote create, recursive delete, canceled confirmation, refresh, invalid names/batches and session permission.');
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
