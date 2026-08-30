program D3D11VideoPresenterTests;

{$mode objfpc}{$H+}

uses
  D3D11DxgiMinimal,
  LetsAssistVideoDecoderIntf,
  SysUtils,
  Windows,
  WindowsD3D11VideoPresenter,
  WindowsD3D11VideoPresenterWorker;

type
  TTestDecodedSurface = class(TInterfacedObject, IDecodedVideoFrameSurface,
    ID3D11DecodedFrameSurfaceAccess)
  private
    FContext: ID3D11DeviceContext;
    FDevice: ID3D11Device;
    FTexture: ID3D11Texture2D;
  public
    constructor Create(const ADevice: ID3D11Device;
      const AContext: ID3D11DeviceContext; const ATexture: ID3D11Texture2D);
    function BackendName: string;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Device: ID3D11Device;
    function GetD3D11SubresourceIndex: Cardinal;
    function GetD3D11Texture: ID3D11Texture2D;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

constructor TTestDecodedSurface.Create(const ADevice: ID3D11Device;
  const AContext: ID3D11DeviceContext; const ATexture: ID3D11Texture2D);
begin
  inherited Create;
  FDevice := ADevice;
  FContext := AContext;
  FTexture := ATexture;
end;

function TTestDecodedSurface.BackendName: string;
begin
  Result := 'test NV12 surface';
end;

function TTestDecodedSurface.GetD3D11Context: ID3D11DeviceContext;
begin
  Result := FContext;
end;

function TTestDecodedSurface.GetD3D11Device: ID3D11Device;
begin
  Result := FDevice;
end;

function TTestDecodedSurface.GetD3D11SubresourceIndex: Cardinal;
begin
  Result := 0;
end;

function TTestDecodedSurface.GetD3D11Texture: ID3D11Texture2D;
begin
  Result := FTexture;
end;

procedure TTestDecodedSurface.Materialize(out APixels: TBytes;
  out AStride: Cardinal);
begin
  raise Exception.Create('Direct D3D11 presentation materialized the frame');
end;

var
  Context: ID3D11DeviceContext;
  Device: ID3D11Device;
  FeatureLevel: TD3DFeatureLevel;
  Frame: TBytes;
  CappedHeight: Cardinal;
  CappedWidth: Cardinal;
  Index: SizeInt;
  FrameNumber: Cardinal;
  Presenter: TWindowsD3D11VideoPresenter;
  PresentedBeforeRebind: QWord;
  Surface: IDecodedVideoFrameSurface;
  Texture: ID3D11Texture2D;
  TextureDesc: TD3D11Texture2DDesc;
  Worker: TWindowsD3D11VideoPresenterWorker;
  WorkerSink: IDecodedVideoFrameSink;
  WorkerStatistics: TVideoPresenterWorkerStatistics;
  StartedAt: QWord;
  WindowHandle: HWND;
  ReboundWindowHandle: HWND;
begin
  ReboundWindowHandle := 0;
  WindowHandle := CreateWindowEx(0, 'STATIC', 'LetsAssist D3D11 presenter test',
    WS_OVERLAPPEDWINDOW, 0, 0, 960, 600, 0, 0, HInstance, nil);
  if WindowHandle = 0 then
    RaiseLastOSError;
  Presenter := nil;
  try
    SetLength(Frame, 2304 * 1440 * 4);
    for Index := 0 to Length(Frame) div 4 - 1 do
    begin
      Frame[Index * 4] := Byte(Index and $FF);
      Frame[Index * 4 + 1] := Byte((Index div 3) and $FF);
      Frame[Index * 4 + 2] := Byte((Index div 7) and $FF);
      Frame[Index * 4 + 3] := $FF;
    end;
    { The sizing rule, checked against the geometry the 0.3.91 session actually
      produced. Magnifying 2304x1440 to a 4040x2436 full-screen client area
      cost the video processor 250 ms per blit; capped, it never hands the
      processor more pixels than the source has. }
    CapPresentationSize(4040, 2436, 2304, 1440, CappedWidth, CappedHeight);
    if (CappedWidth > 2304) or (CappedHeight > 1440) then
      raise Exception.CreateFmt('Full-screen client area was not capped: ' +
        '%dx%d still magnifies a 2304x1440 source',
        [CappedWidth, CappedHeight]);
    { The cap has to be uniform, or DXGI's stretch back to the window distorts
      the picture. Allow a pixel of rounding on each axis. }
    if Abs(Int64(CappedWidth) * 2436 - Int64(CappedHeight) * 4040) >
      Int64(4040) * 2436 div 1000 then
      raise Exception.CreateFmt('Capped size %dx%d does not keep the ' +
        '4040x2436 aspect ratio', [CappedWidth, CappedHeight]);
    { A client area already at or below the source is a genuine downscale, the
      cheap direction, and must be left exactly alone. }
    CapPresentationSize(2240, 1280, 2304, 1440, CappedWidth, CappedHeight);
    if (CappedWidth <> 2240) or (CappedHeight <> 1280) then
      raise Exception.CreateFmt('A windowed client area was resized to %dx%d ' +
        'instead of being left at 2240x1280', [CappedWidth, CappedHeight]);
    { Degenerate input must not produce a zero-sized swap chain. }
    CapPresentationSize(0, 0, 2304, 1440, CappedWidth, CappedHeight);
    CapPresentationSize(4040, 2436, 0, 0, CappedWidth, CappedHeight);
    if (CappedWidth <> 4040) or (CappedHeight <> 2436) then
      raise Exception.Create('An unknown source size did not leave the ' +
        'client area untouched');
    WriteLn('LetsAssist D3D11 presentation sizing cap: OK');

    Presenter := TWindowsD3D11VideoPresenter.Create;
    if Presenter.PresentLastFrame(WindowHandle) then
      raise Exception.Create('Presenter exposed a cached frame before upload');
    StartedAt := GetTickCount64;
    for FrameNumber := 1 to 30 do
      Presenter.PresentBgra(WindowHandle, Frame, 2304, 1440, 2304 * 4);
    for FrameNumber := 1 to 10 do
    begin
      if Odd(FrameNumber) then
        SetWindowPos(WindowHandle, 0, 0, 0, 1280, 720,
          SWP_NOMOVE or SWP_NOZORDER or SWP_NOACTIVATE)
      else
        SetWindowPos(WindowHandle, 0, 0, 0, 960, 600,
          SWP_NOMOVE or SWP_NOZORDER or SWP_NOACTIVATE);
      if not Presenter.PresentLastFrame(WindowHandle) then
        raise Exception.Create('Presenter lost its cached frame during resize');
    end;
    if Presenter.ResizeCount <> 10 then
      raise Exception.CreateFmt('Presenter counted %d of 10 cached resizes',
        [Presenter.ResizeCount]);
    { IDXGIAdapter.GetDesc is a hand-written vtable binding, and a method
      declared at the wrong slot compiles perfectly and then calls whatever
      address is really there. Only a real call proves the slot: a live
      adapter returns a printable name, so an empty or unprintable one means
      the binding moved and everything measured through it is fiction. }
    if Presenter.AdapterDescription = '' then
      raise Exception.Create('Adapter description came back empty; ' +
        'IDXGIAdapter.GetDesc is bound to the wrong vtable slot');
    for Index := 1 to Length(Presenter.AdapterDescription) do
      if Presenter.AdapterDescription[Index] < ' ' then
        raise Exception.CreateFmt('Adapter description contains control ' +
          'character #%d; IDXGIAdapter.GetDesc is misbound',
          [Ord(Presenter.AdapterDescription[Index])]);
    if (Presenter.OutputWidth = 0) or (Presenter.OutputHeight = 0) or
      (Presenter.InputWidth <> 2304) or (Presenter.InputHeight <> 1440) then
      raise Exception.CreateFmt('Presenter reported scaling geometry ' +
        '%dx%d -> %dx%d instead of the 2304x1440 input it was given',
        [Presenter.InputWidth, Presenter.InputHeight,
        Presenter.OutputWidth, Presenter.OutputHeight]);
    WriteLn(Format('LetsAssist D3D11 scaling geometry: %dx%d -> %dx%d ' +
      'on adapter %s', [Presenter.InputWidth, Presenter.InputHeight,
      Presenter.OutputWidth, Presenter.OutputHeight,
      Presenter.AdapterDescription]));
    WriteLn(Format('LetsAssist D3D11 cached-frame resize presenter test: OK ' +
      '(30 uploads + 10 cached resizes in %d ms, max resize %d ms)',
      [GetTickCount64 - StartedAt,
      Presenter.MaximumResizeDurationMilliseconds]));
    FreeAndNil(Presenter);

    if D3D11CreateDevice(nil, D3D_DRIVER_TYPE_HARDWARE, 0,
      D3D11_CREATE_DEVICE_BGRA_SUPPORT or D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
      nil, 0, D3D11_SDK_VERSION, Device, FeatureLevel, Context) < 0 then
      raise Exception.Create('Cannot create direct-surface test device');
    TextureDesc := Default(TD3D11Texture2DDesc);
    TextureDesc.Width := 2304;
    TextureDesc.Height := 1440;
    TextureDesc.MipLevels := 1;
    TextureDesc.ArraySize := 1;
    TextureDesc.Format := DXGI_FORMAT_NV12;
    TextureDesc.SampleDesc.Count := 1;
    TextureDesc.Usage := D3D11_USAGE_DEFAULT;
    TextureDesc.BindFlags := D3D11_BIND_DECODER;
    if Device.CreateTexture2D(TextureDesc, nil, Texture) < 0 then
      raise Exception.Create('Cannot create direct NV12 test texture');
    Surface := TTestDecodedSurface.Create(Device, Context, Texture);
    Presenter := TWindowsD3D11VideoPresenter.Create;
    StartedAt := GetTickCount64;
    for FrameNumber := 1 to 30 do
      if not Presenter.PresentD3D11Surface(WindowHandle, Surface,
        2304, 1440) then
        raise Exception.Create('Direct D3D11 surface was rejected');
    if not Presenter.PresentLastFrame(WindowHandle) then
      raise Exception.Create('Presenter lost the cached direct surface');
    { The texture lives on a different device than the presenter, exactly as
      a DXVA-decoded frame does, so this run exercises the whole cross-device
      path on real hardware: shared NV12 creation, keyed-mutex handshakes,
      the copy on the source device and the blit on the presenter's own. If
      the bridge did not engage, the driver fell back to sharing the source
      device, which resurrects the coupling in which a display-stalled blit
      stretches decode calls to 484 ms. }
    if not Presenter.SharedBridgeActive then
      raise Exception.Create('Presenter fell back to the decoder''s device ' +
        'instead of bridging the surface to its own');
    WriteLn(Format('LetsAssist direct D3D11 decoded-surface presenter test: ' +
      'OK (30 cross-device presents in %d ms, one GPU copy each)',
      [GetTickCount64 - StartedAt]));
    FreeAndNil(Presenter);

    Worker := TWindowsD3D11VideoPresenterWorker.Create(WindowHandle);
    WorkerSink := Worker;
    try
      StartedAt := GetTickCount64;
      for FrameNumber := 1 to 120 do
        if not Worker.QueueD3D11Surface(Surface, 2304, 1440) then
          raise Exception.Create('Presenter worker rejected a valid surface');
      if GetTickCount64 - StartedAt > 250 then
        raise Exception.Create('Presenter worker blocked the submitting thread');
      Worker.RequestResize;
      StartedAt := GetTickCount64;
      repeat
        Sleep(10);
        WorkerStatistics := Worker.Statistics;
      until (WorkerStatistics.FramesPresented +
        WorkerStatistics.FramesReplaced >= 120) or
        (GetTickCount64 - StartedAt >= 3000);
      if WorkerStatistics.LastError <> '' then
        raise Exception.Create('Presenter worker failed: ' +
          WorkerStatistics.LastError);
      if WorkerStatistics.FramesPresented = 0 then
        raise Exception.Create('Presenter worker did not present a frame');
      if WorkerStatistics.FramesReplaced = 0 then
        raise Exception.Create('Presenter worker did not replace stale work');
      { A real swap chain on this machine retires frames, so the worker must
        never have had to fall back on its liveness bound. If this fires, the
        frame-latency object is not doing the pacing and presentation is being
        forced through instead. }
      if WorkerStatistics.FrameLatencyWaitTimeouts <> 0 then
        raise Exception.CreateFmt('Presenter worker timed out %d times ' +
          'waiting on a healthy swap chain',
          [WorkerStatistics.FrameLatencyWaitTimeouts]);
      { The frame-latency object is a semaphore that only Present replenishes,
        so Microsoft's "wait once for every frame you render" is an invariant,
        not a style note. Waiting before reading the mailbox broke it: the
        worker woke on an event left set by a replaced frame, waited, found
        nothing to show and consumed a count it never gave back. Enough of
        those and the object stops signalling for good, which is why it looked
        dead in a Remote Desktop session and why the wait bound turned into the
        frame rate. }
      if WorkerStatistics.FrameLatencyWaits >
        WorkerStatistics.FramesPresented then
        raise Exception.CreateFmt('Presenter worker waited on the frame-' +
          'latency object %d times but presented only %d frames, so it is ' +
          'draining the semaphore',
          [WorkerStatistics.FrameLatencyWaits,
          WorkerStatistics.FramesPresented]);
      WriteLn(Format('LetsAssist frame-latency presenter worker test: OK ' +
        '(queued/presented/replaced %d/%d/%d, max queue age %d ms)',
        [WorkerStatistics.FramesQueued, WorkerStatistics.FramesPresented,
        WorkerStatistics.FramesReplaced,
        WorkerStatistics.MaximumQueueAgeMilliseconds]));
      ReboundWindowHandle := CreateWindowEx(0, 'STATIC',
        'LetsAssist rebound presenter test', WS_OVERLAPPEDWINDOW,
        0, 0, 1280, 720, 0, 0, HInstance, nil);
      if ReboundWindowHandle = 0 then
        RaiseLastOSError;
      PresentedBeforeRebind := WorkerStatistics.FramesPresented;
      Worker.SetTargetWindow(ReboundWindowHandle);
      if not Worker.QueueD3D11Surface(Surface, 2304, 1440) then
        raise Exception.Create('Presenter worker rejected a post-rebind frame');
      StartedAt := GetTickCount64;
      repeat
        Sleep(10);
        WorkerStatistics := Worker.Statistics;
      until ((WorkerStatistics.TargetRebinds >= 1) and
        (WorkerStatistics.FramesPresented > PresentedBeforeRebind)) or
        (GetTickCount64 - StartedAt >= 3000);
      if WorkerStatistics.LastError <> '' then
        raise Exception.Create('Rebound presenter worker failed: ' +
          WorkerStatistics.LastError);
      if WorkerStatistics.TargetRebinds <> 1 then
        raise Exception.CreateFmt('Presenter counted %d target rebinds',
          [WorkerStatistics.TargetRebinds]);
      WriteLn('LetsAssist recreated-HWND presenter rebind test: OK');
    finally
      Worker := nil;
      WorkerSink := nil;
    end;
  finally
    Presenter.Free;
    if ReboundWindowHandle <> 0 then
      DestroyWindow(ReboundWindowHandle);
    DestroyWindow(WindowHandle);
  end;
end.
