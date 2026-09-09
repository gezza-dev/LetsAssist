unit LetsAssistNv12Preparation;
{$mode objfpc}{$H+}
{$interfaces com}
interface
uses SysUtils, LetsAssistCaptureIntf;
type
  TNv12PreparationTimes = record
    SetupUs, SubmitUs, ReadbackUs: QWord;
  end;
  INv12GpuSurface = interface
    ['{DC2A3AA6-1F03-4835-BBA0-E797578851E7}']
    function NativeDevice: Pointer;
    function NativeTexture: Pointer;
  end;
  INv12Preparation = interface
    ['{720F1727-016F-4A79-A11A-07A672FCE7D0}']
    function TryPrepareGpu(const Frame: TCaptureFrame; FPSNum, FPSDen: Cardinal;
      out Surface: INv12GpuSurface; out Times: TNv12PreparationTimes): Boolean;
    function TryPrepare(const Frame: TCaptureFrame; FPSNum, FPSDen: Cardinal;
      out Pixels: TBytes; out Times: TNv12PreparationTimes): Boolean;
  end;
implementation
end.
