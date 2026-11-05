unit MacVideoDecoder;
{$mode objfpc}{$H+}
interface
uses LetsAssistNativeFFmpegDecoder, LetsAssistVideoDecoderIntf;
type TMacVideoDecoder = TNativeFFmpegDecoder;
function MacDecodedPixelBuffer(const Frame:TDecodedVideoFrame):Pointer;
procedure OwnMacDecodedFrame(var Frame:TDecodedVideoFrame);
function TryMacDecodedFrameView(const Frame:TDecodedVideoFrame;out View:TDecodedVideoFrame):Boolean;
implementation
function MacDecodedPixelBuffer(const Frame:TDecodedVideoFrame):Pointer;
begin Result:=NativeDecodedPixelBuffer(Frame); end;
procedure OwnMacDecodedFrame(var Frame:TDecodedVideoFrame);
begin OwnNativeDecodedFrame(Frame); end;
function TryMacDecodedFrameView(const Frame:TDecodedVideoFrame;out View:TDecodedVideoFrame):Boolean;
begin Result:=TryNativeDecodedFrameView(Frame,View); end;
end.
