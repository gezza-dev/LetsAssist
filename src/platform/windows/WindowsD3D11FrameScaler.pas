unit WindowsD3D11FrameScaler;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  D3D11DxgiMinimal, LetsAssistCaptureIntf, LetsAssistVideoFramePreparation,
  SysUtils, WindowsD3D11VideoProcessor;

type
  TWindowsD3D11FrameScaler = class(TInterfacedObject, IVideoFrameScaler)
  private
    FConverter: TWindowsD3D11VideoConverter;
    FDevice: ID3D11Device;
    FContext: ID3D11DeviceContext;
    FInputWidth, FInputHeight, FWidth, FHeight: Cardinal;
    FFailure: string;
  public
    destructor Destroy; override;
    function TryScale(const ASource: TCaptureFrame; AWidth, AHeight: Cardinal;
      out ASurface: ICaptureFrameSurface; out AFailure: string): Boolean;
  end;

implementation

uses WindowsDesktopDuplicationCapture;

destructor TWindowsD3D11FrameScaler.Destroy;
begin
  FConverter.Free;
  inherited Destroy;
end;

function TWindowsD3D11FrameScaler.TryScale(const ASource: TCaptureFrame;
  AWidth, AHeight: Cardinal; out ASurface: ICaptureFrameSurface;
  out AFailure: string): Boolean;
var
  Access: ID3D11CaptureFrameSurfaceAccess;
  Device: ID3D11Device;
  Context: ID3D11DeviceContext;
  Texture, Output: ID3D11Texture2D;
  Desc: TD3D11Texture2DDesc;
begin
  ASurface := nil;
  AFailure := '';
  Result := False;
  if not Supports(ASource.Surface, ID3D11CaptureFrameSurfaceAccess, Access) then
    Exit;
  try
    Device := Access.GetD3D11Device;
    Context := Access.GetD3D11Context;
    if (Device <> FDevice) or (Context <> FContext) or
      (ASource.Width <> FInputWidth) or (ASource.Height <> FInputHeight) or
      (AWidth <> FWidth) or (AHeight <> FHeight) then
    begin
      FreeAndNil(FConverter);
      FDevice := Device;
      FContext := Context;
      FInputWidth := ASource.Width;
      FInputHeight := ASource.Height;
      FWidth := AWidth;
      FHeight := AHeight;
      FFailure := '';
    end;
    { Avoid rebuilding a refused processor on every capture. A new device or
      geometry gets a fresh attempt. CPU fallback keeps the session usable. }
    if FFailure <> '' then
    begin
      AFailure := FFailure;
      Exit;
    end;
    Texture := Access.GetD3D11Texture;
    if not Assigned(Texture) then
      raise EWindowsD3D11VideoProcessor.Create('GPU scaling source is unavailable');
    Texture.GetDesc(Desc);
    if (Desc.Width <> ASource.Width) or (Desc.Height <> ASource.Height) then
      raise EWindowsD3D11VideoProcessor.Create('GPU scaling source geometry mismatch');
    if not Assigned(FConverter) then
      FConverter := TWindowsD3D11VideoConverter.Create(Device, Context,
        FInputWidth, FInputHeight, FWidth, FHeight, 24, 1,
        DXGI_FORMAT_B8G8R8A8_UNORM);
    Output := FConverter.ConvertToTexture(Texture);
    ASurface := TD3D11CaptureFrameSurface.Create(Device, Context, Output);
    Result := True;
  except
    on E: Exception do
    begin
      FreeAndNil(FConverter);
      FFailure := E.Message;
      AFailure := FFailure;
      ASurface := nil;
    end;
  end;
end;

end.
