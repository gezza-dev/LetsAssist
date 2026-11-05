program LinuxFormResourcesTests;
{$mode objfpc}{$H+}
{ Designer-resource fixture only: load the ORIGINAL .lfm files, with application
  event handlers deliberately disconnected. This is not the LetsAssist GUI port. }
uses cthreads,Interfaces,Forms,Classes,SysUtils,Controls,StdCtrls,ExtCtrls,
  Buttons,ComCtrls,Menus,ImgList,Graphics,fpjson;
type TFixture=class
  procedure FindMethod(Reader:TReader;const AMethodName:string;var Address:CodePointer;var Error:Boolean);
end;
procedure TFixture.FindMethod(Reader:TReader;const AMethodName:string;var Address:CodePointer;var Error:Boolean);
begin Address:=nil;Error:=False;end;
procedure Run(const Name,OutputDirectory:string);
var Text:TFileStream;Binary:TMemoryStream;Reader:TReader;Form:TForm;
  Fixture:TFixture;Image:TBitmap;PNG:TPortableNetworkGraphic;I:Integer;
  Metrics:TJSONObject;Items:TJSONArray;Item:TJSONObject;C:TControl;File_:TStringList;
begin
  Text:=TFileStream.Create('src/gui/'+Name+'.lfm',fmOpenRead or fmShareDenyWrite);
  Binary:=TMemoryStream.Create;Fixture:=TFixture.Create;Form:=TForm.CreateNew(nil);
  try
    ObjectTextToBinary(Text,Binary);Binary.Position:=0;
    Reader:=TReader.Create(Binary,4096);
    try Reader.OnFindMethod:=@Fixture.FindMethod;Reader.ReadRootComponent(Form);
    finally Reader.Free;end;
    Form.Show;
    for I:=1 to 20 do begin Application.ProcessMessages;Sleep(10);end;
    CheckSynchronize;
    if (Form.ComponentCount=0) or (Form.ClientWidth<1) or (Form.ClientHeight<1) then
      raise Exception.Create('Original form resource did not load');
    Metrics:=TJSONObject.Create(['form',Name,'ppi',Form.PixelsPerInch,
      'clientWidth',Form.ClientWidth,'clientHeight',Form.ClientHeight]);
    Items:=TJSONArray.Create;Metrics.Add('controls',Items);
    try
      for I:=0 to Form.ComponentCount-1 do if Form.Components[I] is TControl then begin
        C:=TControl(Form.Components[I]);
        Item:=TJSONObject.Create(['name',C.Name,'class',C.ClassName,'left',C.Left,'top',C.Top,
          'width',C.Width,'height',C.Height,'visible',C.Visible]);Items.Add(Item);
      end;
      File_:=TStringList.Create;
      try File_.Text:=Metrics.FormatJSON;File_.SaveToFile(OutputDirectory+'/'+Name+'-metrics.json');
      finally File_.Free;end;
    finally Metrics.Free;end;
    Image:=Form.GetFormImage;PNG:=TPortableNetworkGraphic.Create;
    try PNG.Assign(Image);PNG.SaveToFile(OutputDirectory+'/'+Name+'.png');finally PNG.Free;Image.Free;end;
    WriteLn('PASS original .lfm ',Name,': ',Form.ComponentCount,' components, ',Form.ClientWidth,'x',Form.ClientHeight,' PPI=',Form.PixelsPerInch);
  finally Form.Free;Fixture.Free;Binary.Free;Text.Free;end;
end;
const Names:array[0..4] of string=('MainForm','RemoteSessionForm','PasswordPromptForm','DiagnosticsForm','FileTransferForm');
var OutputDirectory,Name:string;
begin
  RegisterClasses([TButton,TCheckBox,TComboBox,TEdit,TImage,TImageList,TLabel,TListBox,TListView,
    TMemo,TMenuItem,TNotebook,TPage,TPaintBox,TPanel,TPopupMenu,TProgressBar,TRadioButton,
    TScrollBox,TShape,TSpeedButton,TTimer,TToolBar,TToolButton]);
  Application.Scaled:=True;Application.Initialize;
  OutputDirectory:=ParamStr(1);if OutputDirectory='' then Halt(2);ForceDirectories(OutputDirectory);
  for Name in Names do Run(Name,OutputDirectory);
end.
