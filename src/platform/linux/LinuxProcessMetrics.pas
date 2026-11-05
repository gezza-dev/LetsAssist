unit LinuxProcessMetrics;
{$mode objfpc}{$H+}{$packrecords c}
interface
uses LetsAssistProcessMetrics;
function CaptureLinuxProcessResourceSnapshot(out Snapshot:TProcessResourceSnapshot):Boolean;
implementation
uses SysUtils,Classes;
type TProcessClock=record Seconds,Nanoseconds:Int64;end;
function ProcessClockGetTime(ID:LongInt;out Value:TProcessClock):LongInt;cdecl;external 'c' name 'clock_gettime';
function CaptureLinuxProcessResourceSnapshot(out Snapshot:TProcessResourceSnapshot):Boolean;
var Clock:TProcessClock;Lines:TStringList;Line,Key,Value:string;I,P:Integer;Amount:QWord;HaveRSS:Boolean;
begin
  Snapshot:=Default(TProcessResourceSnapshot);Result:=False;HaveRSS:=False;
  if ProcessClockGetTime(2,Clock)<>0 then Exit;
  Snapshot.ProcessorTime100Nanoseconds:=QWord(Clock.Seconds)*10000000+QWord(Clock.Nanoseconds) div 100;
  Snapshot.ProcessorCount:=TThread.ProcessorCount;
  Lines:=TStringList.Create;
  try
    try Lines.LoadFromFile('/proc/self/smaps_rollup');except Exit;end;
    for I:=0 to Lines.Count-1 do begin
      Line:=Lines[I];P:=Pos(':',Line);if P=0 then Continue;
      Key:=Copy(Line,1,P-1);Value:=Trim(Copy(Line,P+1,MaxInt));P:=Pos(' ',Value);
      if P<>0 then Value:=Copy(Value,1,P-1);
      if not TryStrToQWord(Value,Amount) or (Amount>High(QWord) div 1024) then Continue;
      if Key='Rss' then begin Snapshot.WorkingSetBytes:=Amount*1024;HaveRSS:=True;end;
      if (Key='Private_Clean') or (Key='Private_Dirty') or (Key='Private_Hugetlb') then
        Inc(Snapshot.PrivateBytes,Amount*1024);
    end;
    Snapshot.TimestampMilliseconds:=GetTickCount64;
    Result:=HaveRSS and (Snapshot.ProcessorCount>0);
  finally Lines.Free;end;
end;
end.
