unit LinuxSessionBorder;
{$mode objfpc}{$H+}
interface
uses Dynlibs,SysUtils;
type TLinuxSessionBorder=class
 private
  FLib:TLibHandle;FHandle:Pointer;
  FShow:function(Handle:Pointer;X,Y,W,H,Paused:LongInt):LongInt;cdecl;
  FHide,FDestroy:procedure(Handle:Pointer);cdecl;
 public
  constructor Create;
  destructor Destroy;override;
  function Show(X,Y,W,H:LongInt;Paused:Boolean):Boolean;
  procedure Hide;
end;
implementation
constructor TLinuxSessionBorder.Create;
type TOpen=function(Gnome:LongInt):Pointer;cdecl;
var Open:TOpen;
begin
 inherited Create;
 FLib:=LoadLibrary(ExtractFilePath(ParamStr(0))+'libletsassist_video.so');
 if FLib=NilHandle then Exit;
 Pointer(Open):=GetProcedureAddress(FLib,'la_linux_border_open');
 Pointer(FShow):=GetProcedureAddress(FLib,'la_linux_border_show');
 Pointer(FHide):=GetProcedureAddress(FLib,'la_linux_border_hide');
 Pointer(FDestroy):=GetProcedureAddress(FLib,'la_linux_border_destroy');
 if Assigned(Open) and Assigned(FShow) and Assigned(FHide) and Assigned(FDestroy) then FHandle:=Open(0);
end;
destructor TLinuxSessionBorder.Destroy;
begin
 if FHandle<>nil then FDestroy(FHandle);
 if FLib<>NilHandle then UnloadLibrary(FLib);
 inherited Destroy;
end;
function TLinuxSessionBorder.Show(X,Y,W,H:LongInt;Paused:Boolean):Boolean;
begin Result:=(FHandle<>nil);if Result then Result:=FShow(FHandle,X,Y,W,H,Ord(Paused))=1;end;
procedure TLinuxSessionBorder.Hide;
begin if FHandle<>nil then FHide(FHandle);end;
end.
