unit MacCaptureSurface;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses SysUtils, LetsAssistCaptureIntf;
type
  { Platform detail used only by the Darwin encoder. The common capture frame
    still describes its materialized BGRA view, not the native planar stride. }
  IMacCaptureSurface = interface(ICaptureFrameSurface)
    ['{0923846E-678A-4B9A-A7D5-34595646DF81}']
    function NativePixelBuffer: Pointer;
  end;
  TMacSurfaceRelease = procedure(Buffer: Pointer); cdecl;
  TMacSurfaceBgra = function(Buffer, Pixels: Pointer; Bytes: QWord;
    Stride: Cardinal; Error: PChar; Capacity: Cardinal): LongInt; cdecl;
  TMacCaptureSurface = class(TInterfacedObject, ICaptureFrameSurface, IMacCaptureSurface)
  private
    FBuffer: Pointer;
    FWidth, FHeight: Cardinal;
    FRelease: TMacSurfaceRelease;
    FBgra: TMacSurfaceBgra;
  public
    constructor Create(Buffer: Pointer; Width, Height: Cardinal;
      ReleaseBuffer: TMacSurfaceRelease; CopyBgra: TMacSurfaceBgra);
    destructor Destroy; override;
    function BackendName: string;
    function NativePixelBuffer: Pointer;
    procedure Materialize(out Pixels: TBytes; out Stride: Cardinal);
  end;
implementation
constructor TMacCaptureSurface.Create(Buffer: Pointer; Width, Height: Cardinal;
  ReleaseBuffer: TMacSurfaceRelease; CopyBgra: TMacSurfaceBgra);
begin
  inherited Create;
  FBuffer:=Buffer;FWidth:=Width;FHeight:=Height;FRelease:=ReleaseBuffer;FBgra:=CopyBgra;
end;
destructor TMacCaptureSurface.Destroy;
begin
  if FBuffer<>nil then FRelease(FBuffer);
  inherited Destroy;
end;
function TMacCaptureSurface.BackendName: string;
begin Result:='ScreenCaptureKit NV12 CVPixelBuffer';end;
function TMacCaptureSurface.NativePixelBuffer: Pointer;
begin Result:=FBuffer;end;
procedure TMacCaptureSurface.Materialize(out Pixels: TBytes; out Stride: Cardinal);
var Error: array[0..511] of Char; Bytes: QWord;
begin
  Stride:=FWidth*4;Bytes:=QWord(Stride)*FHeight;
  if (Bytes=0) or (Bytes>256*1024*1024) then
    raise Exception.Create('Invalid native capture surface dimensions');
  SetLength(Pixels,Bytes);FillChar(Error,SizeOf(Error),0);
  if FBgra(FBuffer,@Pixels[0],Bytes,Stride,@Error[0],SizeOf(Error))<>0 then
    raise Exception.Create('Capture materialization: '+string(PChar(@Error[0])));
end;
end.
