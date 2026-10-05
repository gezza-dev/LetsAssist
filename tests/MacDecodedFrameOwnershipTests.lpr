program MacDecodedFrameOwnershipTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads,SysUtils,MacVideoDecoder,LetsAssistVideoDecoderIntf,LetsAssistLatestVideoFrame;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
var Source:TBytes;F,View,Saved,Taken:TDecodedVideoFrame;
  Sink:TLatestDecodedVideoFrame;Ref:IDecodedVideoFrameSink;
  I,Mode:Integer;T,Generation:QWord;Clone:TBytes;Stride:Cardinal;
begin
 try
  SetLength(Source,2560*1440*4);FillChar(Source[0],Length(Source),255);Source[0]:=37;
  for Mode:=0 to 1 do begin
   Sink:=TLatestDecodedVideoFrame.Create;Ref:=Sink;T:=GetTickCount64;
   for I:=1 to 100 do begin
    F:=Default(TDecodedVideoFrame);F.Width:=2560;F.Height:=1440;F.Stride:=2560*4;
    F.TimestampMilliseconds:=I;
    SetLength(F.Pixels,Length(Source));Move(Source[0],F.Pixels[0],Length(Source));
    if Mode=1 then begin
     OwnMacDecodedFrame(F);
     Check(Assigned(F.Surface) and (Length(F.Pixels)=0),'Owner transfer');
     ValidateDecodedVideoFrame(F);
    end;
    Sink.ConsumeDecodedFrame(F);
    if (Mode=1) and (I=1) then Saved:=F;
    ClearDecodedVideoFrame(F);
   end;
   WriteLn('Mode ',Mode,' native BGRA copy + latest storage: ',(GetTickCount64-T)/100:0:2,' ms/frame');
   Check(Sink.Statistics.FramesReplaced=99,'Latest frame replacement');
   Check(Sink.TryTakeLatest(Taken,Generation) and (Taken.TimestampMilliseconds=100),'Latest frame delivery');
   if Mode=1 then begin
    Check(TryMacDecodedFrameView(Saved,View),'Native pixels access');
    Check((View.TimestampMilliseconds=1) and (View.Pixels[0]=37),'Retained frame survives producer release and 99 replacements');
    View:=Default(TDecodedVideoFrame); { Borrowed view is read-only; do not wipe. }
    Saved.Surface.Materialize(Clone,Stride);
    Check((Stride=2560*4) and (Length(Clone)=Length(Source)),'Independent compatibility copy');
    FillChar(Clone[0],Length(Clone),0);Clone:=nil;
    Check(TryMacDecodedFrameView(Saved,View) and (View.Pixels[0]=37),'Materialize must not alias owned pixels');
    View:=Default(TDecodedVideoFrame);ClearDecodedVideoFrame(Saved);
    Check(TryMacDecodedFrameView(Taken,View) and (View.Pixels[0]=37),'Consumer owns lease after mailbox take');
    ClearDecodedVideoFrame(Taken);
    Check(View.Pixels[0]=0,'Last surface owner must wipe its buffer');
    View:=Default(TDecodedVideoFrame);
   end else Check(Taken.Pixels[0]=37,'Legacy copy');
   ClearDecodedVideoFrame(Taken);Ref:=nil;
  end;
  WriteLn('PASS: shared mailbox ownership, replacement, immutable borrowed view, independent materialization, retained frame lifetime and cleanup');
 except on E:Exception do begin WriteLn(StdErr,E.Message);DumpExceptionBackTrace(StdErr);Halt(1);end;end;
end.
