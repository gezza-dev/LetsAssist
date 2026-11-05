unit LinuxDesktopCommand;
{$mode objfpc}{$H+}
interface
{$IFDEF LETSASSIST_TEST_ACCESS}
type TDesktopCommandFixture=function(const Executable:string;const Arguments:array of string):string;
var DesktopCommandFixture:TDesktopCommandFixture;
{$ENDIF}
function RunDesktopCommand(const Executable:string;const Arguments:array of string;
  TimeoutMilliseconds:Cardinal=3000):string;
implementation
uses Classes,SysUtils,Process;
function RunDesktopCommand(const Executable:string;const Arguments:array of string;
  TimeoutMilliseconds:Cardinal):string;
const Limit=1048576;
var P:TProcess;I,N:Integer;Start:QWord;Buffer:array[0..8191]of Byte;Stream:TMemoryStream;
begin
  {$IFDEF LETSASSIST_TEST_ACCESS}if Assigned(DesktopCommandFixture) then Exit(DesktopCommandFixture(Executable,Arguments));{$ENDIF}
  Result:='';P:=TProcess.Create(nil);Stream:=TMemoryStream.Create;
  try
    P.Executable:=Executable;for I:=0 to High(Arguments) do P.Parameters.Add(Arguments[I]);
    P.Options:=[poUsePipes,poStderrToOutPut];P.Execute;Start:=GetTickCount64;
    repeat
      while P.Output.NumBytesAvailable>0 do begin
        N:=P.Output.Read(Buffer,SizeOf(Buffer));if N<1 then Break;
        if Stream.Size+N>Limit then raise Exception.Create('Desktop command output exceeded its limit');
        Stream.WriteBuffer(Buffer,N);
      end;
      if not P.Running and (P.Output.NumBytesAvailable=0) then Break;
      if GetTickCount64-Start>TimeoutMilliseconds then raise Exception.Create('Desktop command timed out');
      Sleep(5);
    until False;
    SetLength(Result,Stream.Size);if Stream.Size>0 then Move(Stream.Memory^,Result[1],Stream.Size);
    if P.ExitStatus<>0 then raise Exception.Create('Desktop command failed: '+ExtractFileName(Executable));
  finally
    if P.Running then begin
      P.Terminate(15);if not P.WaitOnExit(250) then begin P.Terminate(9);P.WaitOnExit(250);end;
    end;
    Stream.Free;P.Free;
  end;
end;
end.
