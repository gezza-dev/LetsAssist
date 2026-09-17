unit LetsAssistQuickAnnouncement;
{$mode objfpc}{$H+}
interface
function ValidQuickURL(const URL:string):Boolean;
function FindQuickAnnouncement(const Records,ID:string;NowSec:Int64):string;
function MakeQuickAnnouncement(const ID,URL:string;Expires:Int64):string;
implementation
uses SysUtils,fpjson,jsonparser,Dynlibs,Windows;
function ValidQuickURL(const URL:string):Boolean;
var Host:string;I:Integer;
begin
 Result:=False;if Copy(URL,1,8)<>'https://' then Exit;Host:=Copy(URL,9,MaxInt);
 if (Length(Host)<=Length('.trycloudflare.com')) or
    (Copy(Host,Length(Host)-Length('.trycloudflare.com')+1,MaxInt)<>'.trycloudflare.com') then Exit;
 Host:=Copy(Host,1,Length(Host)-Length('.trycloudflare.com'));
 if (Length(Host)>63) or (Host[1]='-') or (Host[Length(Host)]='-') then Exit;
 for I:=1 to Length(Host) do if not (Host[I] in ['a'..'z','0'..'9','-']) then Exit;
 Result:=True;
end;
function NativeCall(const Name:string;Args:TJSONObject):string;
type TCall=function(P:PChar):PChar;cdecl;TFree=procedure(P:PChar);cdecl;
var Lib:TLibHandle;Call:TCall;FreeText:TFree;P:PChar;
begin
 Lib:=Windows.GetModuleHandle('LetsAssistNetBird.dll');
 if Lib=NilHandle then Lib:=Dynlibs.LoadLibrary(ExtractFilePath(ParamStr(0))+'LetsAssistNetBird.dll');
 if Lib=NilHandle then raise Exception.Create('Quick Tunnel library is missing');
 Call:=TCall(GetProcedureAddress(Lib,Name));FreeText:=TFree(GetProcedureAddress(Lib,'la_netbird_string_free'));
 if not Assigned(Call) or not Assigned(FreeText) then raise Exception.Create('Update the Quick Tunnel library for encrypted announcements');
 P:=Call(PChar(Args.AsJSON));
 if P=nil then raise Exception.Create('Quick Tunnel returned no result');
 try Result:=StrPas(P);finally FreeText(P);end;
end;
function MakeQuickAnnouncement(const ID,URL:string;Expires:Int64):string;
var Args:TJSONObject;D:TJSONData;
begin
 Args:=TJSONObject.Create;
 try
  Args.Add('ID',ID);Args.Add('URL',URL);Args.Add('Expires',Expires);
  D:=GetJSON(NativeCall('la_quick_seal',Args));
  try
   if not (D is TJSONObject) or (TJSONObject(D).Get('error','')<>'') then raise Exception.Create('Could not encrypt Quick Tunnel announcement');
   Result:=TJSONObject(D).Get('message','');
   if Result='' then raise Exception.Create('Empty encrypted announcement');
  finally D.Free;end;
 finally Args.Free;end;
end;
function FindQuickAnnouncement(const Records,ID:string;NowSec:Int64):string;
var Args:TJSONObject;
begin
 if Length(Records)>262144 then raise Exception.Create('ntfy response too large');
 Args:=TJSONObject.Create;
 try
  Args.Add('ID',ID);Args.Add('Records',Records);Args.Add('Now',NowSec);
  Result:=NativeCall('la_quick_find',Args);
  if (Result<>'') and not ValidQuickURL(Result) then Result:='';
 finally Args.Free;end;
end;
end.
