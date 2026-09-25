unit WindowsProxyAdapter;
{$mode objfpc}{$H+}
interface
uses LetsAssistNativeProxy;
type IWindowsProxyAdapter=INativeProxyAdapter;
function OpenWindowsProxyAdapter:IWindowsProxyAdapter;
procedure ConfigureNativeProxy;
implementation
function OpenWindowsProxyAdapter:IWindowsProxyAdapter;
begin Result:=OpenNativeProxyAdapter;end;
procedure ConfigureNativeProxy;
begin LetsAssistNativeProxy.ConfigureNativeProxy;end;
end.
