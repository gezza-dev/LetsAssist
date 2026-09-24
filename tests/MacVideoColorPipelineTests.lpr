program MacVideoColorPipelineTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, CocoaAll, CocoaGDIObjects, Classes, Interfaces, Forms, Controls,
  SysUtils, Types, MacVideoForm, LetsAssistVideoDecoderIntf;
var Viewer:TMacRemoteVideoForm; Frame:TDecodedVideoFrame; Input:TFileStream;
    OutputDir:string; Native:TCocoaBitmap; View:NSView; Rep:NSBitmapImageRep;
    R:TRect; I:Integer; Scale:Double;

procedure SaveRep(const Name:string; Bitmap:NSBitmapImageRep);
var Data:NSData;
begin
  Data:=Bitmap.representationUsingType_properties(NSPNGFileType,nil);
  if (Data=nil) or not Data.writeToFile_atomically(
    NSString.stringWithUTF8String(PChar(OutputDir+'/'+Name+'.png')),True) then
    raise Exception.Create('Cannot save '+Name);
end;

procedure Capture(const Name:string);
begin
  Viewer.FormResize(nil); Viewer.Invalidate;
  for I:=1 to 3 do Application.ProcessMessages;
  View:=NSView(Pointer(Viewer.PanelVideo.Handle));
  View.displayIfNeeded;
  Rep:=View.bitmapImageRepForCachingDisplayInRect(View.bounds);
  if Rep=nil then raise Exception.Create('No Cocoa backing bitmap');
  View.cacheDisplayInRect_toBitmapImageRep(View.bounds,Rep);
  SaveRep(Name,Rep);
  R:=Viewer.ImageRemoteVideo.DestRect;
  WriteLn(Name,' view=',Viewer.PanelVideo.ClientWidth,'x',Viewer.PanelVideo.ClientHeight,
    ' backing=',Rep.pixelsWide,'x',Rep.pixelsHigh,' scale=',View.window.backingScaleFactor:0:3,
    ' dest=',R.Left,',',R.Top,',',R.Right,',',R.Bottom,
    ' profile=',String(Rep.colorSpace.localizedName.UTF8String));
end;

begin
  try
    if ParamCount<>4 then raise Exception.Create('input.bgra width height output-dir');
    OutputDir:=ExpandFileName(ParamStr(4)); ForceDirectories(OutputDir);
    Frame:=Default(TDecodedVideoFrame);
    Frame.Width:=StrToInt(ParamStr(2)); Frame.Height:=StrToInt(ParamStr(3));
    Frame.Stride:=Frame.Width*4; Frame.PixelFormat:=vpfBgra32;
    Input:=TFileStream.Create(ParamStr(1),fmOpenRead);
    try
      if Input.Size<>Int64(Frame.Stride)*Frame.Height then raise Exception.Create('BGRA size');
      SetLength(Frame.Pixels,Input.Size); Input.ReadBuffer(Frame.Pixels[0],Input.Size);
    finally Input.Free; end;
    Application.Initialize; Viewer:=TMacRemoteVideoForm.Create(nil);
    try
      Viewer.Show; Application.ProcessMessages; Viewer.DisplayFrame(Frame);
      Viewer.SetControlState(False); Application.ProcessMessages;
      Native:=TCocoaBitmap(Viewer.ImageRemoteVideo.Picture.Bitmap.Handle);
      SaveRep('native-bitmap',Native.ImageRep);
      View:=NSView(Pointer(Viewer.PanelVideo.Handle)); Scale:=View.window.backingScaleFactor;
      Viewer.ClientWidth:=Round(Frame.Width/Scale);
      Viewer.ClientHeight:=Round(Frame.Height/Scale)+Viewer.ViewerStatusPanel.Height;
      Capture('physical-1to1');
      Viewer.ClientWidth:=Frame.Width;
      Viewer.ClientHeight:=Frame.Height+Viewer.ViewerStatusPanel.Height;
      Capture('logical-1to1');
      Viewer.ClientWidth:=960;Viewer.ClientHeight:=570;
      Capture('window-fit');
      Viewer.ButtonFullScreenClick(nil); Capture('fullscreen-fit');
      Viewer.ButtonFullScreenClick(nil); Viewer.Hide;
    finally Viewer.Free; end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
