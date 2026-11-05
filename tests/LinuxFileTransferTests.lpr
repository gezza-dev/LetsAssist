program LinuxFileTransferTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,SysUtils,FileTransferChecks;
begin
 Application.Initialize;
 try RunFileTransferChecks;
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
