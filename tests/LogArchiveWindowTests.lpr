program LogArchiveWindowTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes, SysUtils, LetsAssistLogArchive;
type TQueued = record Due: QWord; ToSender: Boolean; Packet: UTF8String; end;
procedure Check(Value: Boolean; const Message: string);
begin if not Value then raise Exception.Create(Message); end;
var Root, Source, Local: string; G: TGUID; Data: RawByteString; FileStream: TFileStream;
function Run(Window: Integer; Lose: Boolean; Compressed: Boolean=False): QWord;
var Sender, Receiver: TLogArchive; Queue: array of TQueued; Tick: QWord;
  I, N, Peak: Integer; P: UTF8String; DroppedData, DroppedAck: Boolean;
  BeforeAck: Int64;
  LastProgress, DrainDeadline: QWord;
  Delivered: Int64;
  procedure Schedule(const Packet: UTF8String; ToSender: Boolean);
  var Count: Integer;
  begin
    if Packet = '' then Exit;
    Check(Length(Packet) <= 1900, 'Diagnostic packet exceeds existing cap');
    if Lose and not DroppedData and ((Copy(Packet,1,7)='@LA1|D|') or (Copy(Packet,1,7)='@LA1|Z|')) then
    begin DroppedData := True; Exit; end;
    if Lose and not DroppedAck and (Copy(Packet, 1, 7) = '@LA1|A|') then
    begin DroppedAck := True; Exit; end;
    Count := Length(Queue); SetLength(Queue, Count + 1);
    Queue[Count].Due := Tick + 150; Queue[Count].ToSender := ToSender;
    Queue[Count].Packet := Packet;
  end;
begin
  Sender := TLogArchive.Create(Root + 'sender-' + IntToStr(Window) + BoolToStr(Lose) + BoolToStr(Compressed), Source);
  Receiver := TLogArchive.Create(Root + 'receiver-' + IntToStr(Window) + BoolToStr(Lose) + BoolToStr(Compressed), Local);
  Queue := nil; DroppedData := False; DroppedAck := False; Peak := 0;
  try
    Sender.Start(True, Window, Compressed); Receiver.Start(False,LOG_ARCHIVE_WINDOW,Compressed);
    Tick := 0;
    for N := 1 to 2400 do
    begin
      Tick := N * 50; Sleep(1);
      if Tick = 3000 then
      begin
        Receiver.BeginClose(0);
        LastProgress := Tick;
        Delivered := Receiver.DeliveredBytes;
      end;
      if (Window = LOG_ARCHIVE_WINDOW) and (Tick >= 3000) then
      begin
        if Receiver.DeliveredBytes > Delivered then
        begin Delivered := Receiver.DeliveredBytes; LastProgress := Tick; end;
        DrainDeadline := ArchiveDrainDeadline(Tick, 3000, LastProgress);
        Check(Tick < DrainDeadline, 'Progressing mobile archive exceeded drain budget');
      end;
      I := 0;
      while I < Length(Queue) do
        if Queue[I].Due <= Tick then
        begin
          if Queue[I].ToSender then Sender.Receive(Queue[I].Packet)
          else Receiver.Receive(Queue[I].Packet);
          Delete(Queue, I, 1);
        end
        else Inc(I);
      if Sender.RemoteClosing then Sender.BeginClose(Length(Data));
      if Tick = 5000 then
        Check(Sender.RemoteClosing, 'Data/ACK traffic starved the closing request');
      { 60% of attempts are withheld to model priority admission on mobile.
        A 300 ms RTT applies independently to data, ACK and closing packets. }
      if Tick mod 250 >= 150 then
      begin
        P := Sender.NextPacket(Tick);
        if (Copy(P,1,7)='@LA1|D|') or (Copy(P,1,7)='@LA1|Z|') then
        begin
          BeforeAck := Sender.PendingBytes;
          Sender.Receive('@LA1|A|' + Copy(P, 8, 32) + '|999999');
          Check(Sender.PendingBytes = BeforeAck, 'Unsent offset ACK advanced archive');
        end;
        Schedule(P, False);
        P := Receiver.NextPacket(Tick); Schedule(P, True);
      end;
      Check((Sender.PendingBytes >= 0) and
        (Sender.PendingBytes <= Window * 8192), 'Unbounded diagnostic window');
      if Sender.PendingBytes > Peak then Peak := Sender.PendingBytes;
      if Sender.CloseReady and Receiver.CloseReady then
      begin
        Check(ArchiveFileSize(Receiver.PeerFile) = Length(Data), 'Missing bytes after mobile transfer');
        Check(ArchiveHash(Receiver.PeerFile, Length(Data)) = ArchiveHash(Source, Length(Data)), 'Mobile transfer hash mismatch');
        Result := Tick;
        WriteLn('Compressed=',Compressed,' ',Sender.TransferStatistics); WriteLn('Window=',Window,' loss=',Lose,' simulated ms=',Tick,' peak pending=',Peak);
        Exit;
      end;
    end;
    raise Exception.Create('Delayed archive did not finish');
  finally Sender.Free; Receiver.Free; end;
end;
var Baseline, Improved, Recovered, LongTransfer: QWord;
begin
  try
    Check(ArchiveDrainDeadline(6000, 1000, 1000) = 6000,
      'Stalled diagnostic drain must stop after five seconds');
    Check(ArchiveDrainDeadline(29000, 1000, 29000) = 34000,
      'Progressing diagnostic drain must continue beyond thirty seconds');
    Check(ArchiveDrainDeadline(65000, 1000, 60000) = 65000,
      'A later stall must still stop after five seconds');
    Check(ArchiveDrainDeadline(119000, 1000, 119000) = 121000,
      'Diagnostic progress must not extend past two minutes');
    CreateGUID(G); Root := IncludeTrailingPathDelimiter(GetTempDir) + 'LetsAssistWindow-' + GUIDToString(G) + DirectorySeparator;
    ForceDirectories(Root); Source := Root + 'source.log'; Local := Root + 'local.log';
    Data := StringOfChar('x', 96 * 1024);
    FileStream := TFileStream.Create(Source, fmCreate);
    try FileStream.WriteBuffer(Data[1], Length(Data)); finally FileStream.Free; end;
    FileStream := TFileStream.Create(Local, fmCreate); FileStream.Free;
    Baseline := Run(1, False); Improved := Run(LOG_ARCHIVE_WINDOW, False);
    Check(Improved * 2 < Baseline, 'Window did not materially improve delayed mobile throughput');
    Recovered := Run(LOG_ARCHIVE_WINDOW, True);
    Check(Recovered < Baseline, 'Window loss recovery slower than stop-and-wait baseline');
    Check(Run(LOG_ARCHIVE_WINDOW,True,True)*2<Improved,'Compression did not reduce mobile duration');
    Data := StringOfChar('x', 512 * 1024);
    FileStream := TFileStream.Create(Source, fmCreate);
    try FileStream.WriteBuffer(Data[1], Length(Data)); finally FileStream.Free; end;
    LongTransfer := Run(LOG_ARCHIVE_WINDOW, True);
    Check(LongTransfer > 33000, 'Large archive did not exercise the former deadline');
    Check(LongTransfer < 123000, 'Large archive exceeded the new deadline');
    WriteLn('Mobile latency/admission, bounded window, packet and ACK loss, exact originals: OK');
  except on E: Exception do begin WriteLn(StdErr,E.Message); Halt(1); end; end;
end.
