unit LinuxQtGlStartup;
{$mode objfpc}{$H+}
{ Must precede Interfaces, which constructs QApplication. }
interface
var LinuxUnifiedGlConfigured:Boolean=False;
    LinuxNativeGlConfigured:Boolean=False;
implementation
uses SysUtils,Dynlibs,LinuxDesktopEnvironment;
type TConfigure=function:LongInt;cdecl;
var LibraryHandle:TLibHandle=NilHandle;Configure:TConfigure;NativeRequested:Boolean;
initialization
 NativeRequested:=(GetEnvironmentVariable('LETSASSIST_LINUX_NATIVE_GL_WINDOW')='1') or
   (LinuxIsGnome and (GetEnvironmentVariable('LETSASSIST_LINUX_NATIVE_GL_WINDOW')<>'0') and
    (GetEnvironmentVariable('LETSASSIST_LINUX_CPU_PRESENTATION')<>'1') and
    (GetEnvironmentVariable('LETSASSIST_LINUX_UNIFIED_GL')<>'1'));
 if (GetEnvironmentVariable('LETSASSIST_LINUX_UNIFIED_GL')='1') or NativeRequested then begin
  LibraryHandle:=LoadLibrary(ExtractFilePath(ParamStr(0))+'libletsassist_video.so');
  if LibraryHandle=NilHandle then raise Exception.Create('Cannot load early Qt GL configuration');
  if NativeRequested then begin
   Pointer(Configure):=GetProcedureAddress(LibraryHandle,'la_linux_configure_qt_native_gl');
   if not Assigned(Configure) then raise Exception.Create('Missing native Qt GL configuration');
   if Configure()<>1 then raise Exception.Create('Native Qt GL must be configured before QApplication');
   LinuxNativeGlConfigured:=True;
   WriteLn(StdErr,'Qt GL startup: native GL child with raster widgets configured before QApplication');
  end;
  if GetEnvironmentVariable('LETSASSIST_LINUX_UNIFIED_GL')='1' then begin
   Pointer(Configure):=GetProcedureAddress(LibraryHandle,'la_linux_configure_qt_gl');
   if not Assigned(Configure) then raise Exception.Create('Missing early Qt GL configuration');
   if Configure()<>1 then raise Exception.Create('Qt GL must be configured before QApplication');
   LinuxUnifiedGlConfigured:=True;
   WriteLn(StdErr,'Qt GL startup: shared contexts and global GLES2 format configured before QApplication');
  end;
  Flush(StdErr);
 end;
finalization
 if LibraryHandle<>NilHandle then UnloadLibrary(LibraryHandle);
end.
