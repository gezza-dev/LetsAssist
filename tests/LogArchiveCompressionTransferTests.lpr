program LogArchiveCompressionTransferTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes, SysUtils, LetsAssistLogArchive;
procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S);end;
var Root,Source,Local:string; G:TGUID; Data:RawByteString; S:TFileStream;
    I,Mode,N,Compressed,RawCount:Integer; Seed:Cardinal;
    A,B,Old:TLogArchive; P:UTF8String; Tick,WireBytes:QWord; Failed:Boolean;
begin
  try
    CreateGUID(G);Root:=IncludeTrailingPathDelimiter(GetTempDir)+'LetsAssistCompressed-'+GUIDToString(G);
    ForceDirectories(Root);Source:=Root+'/source.log';Local:=Root+'/local.log';
    if ParamCount>0 then begin
      S:=TFileStream.Create(ParamStr(1),fmOpenRead or fmShareDenyNone);
      try SetLength(Data,S.Size);if Length(Data)>0 then S.ReadBuffer(Data[1],Length(Data));finally S.Free;end;
    end else begin
      SetLength(Data,65536);Seed:=12345;
      for I:=1 to Length(Data) do begin Seed:=Cardinal(QWord(Seed)*1664525+1013904223);Data[I]:=AnsiChar(Seed shr 24);end;
      Data:=Data+StringOfChar('x',65536)+#$C3#$A8+#13#10;
    end;
    S:=TFileStream.Create(Source,fmCreate);try S.WriteBuffer(Data[1],Length(Data));finally S.Free;end;
    S:=TFileStream.Create(Local,fmCreate);S.Free;
    for Mode:=0 to 1 do begin
      A:=TLogArchive.Create(Root+'/sender'+IntToStr(Mode),Source);
      B:=TLogArchive.Create(Root+'/receiver'+IntToStr(Mode),Local);
      Old:=TLogArchive.Create(Root+'/old'+IntToStr(Mode),Local);
      try
        A.Start(True,8,Mode=1);B.Start(False,8,Mode=1);Old.Start(False);
        A.BeginClose(Length(Data));B.BeginClose(0);
        WireBytes:=0;Compressed:=0;RawCount:=0;
        for N:=1 to 10000 do begin
          Tick:=N*50;Sleep(1);
          P:=B.NextPacket(Tick);if P<>'' then A.Receive(P);
          P:=A.NextPacket(Tick);Check(Length(P)<=1900,'Packet size');
          if Copy(P,1,7)='@LA1|B|' then Old.Receive(P);
          if Copy(P,1,7)='@LA1|Z|' then begin
            Inc(Compressed);Failed:=False;
            try Old.Receive(P);except on Exception do Failed:=True;end;
            Check(Failed and (ArchiveFileSize(Old.PeerFile)=0),'Unnegotiated Z packet modified original');
          end;
          if Copy(P,1,7)='@LA1|D|' then Inc(RawCount);
          Inc(WireBytes,Length(P));if P<>'' then B.Receive(P);
          if A.CloseReady and B.CloseReady then Break;
        end;
        Check(A.CloseReady and B.CloseReady,'Transfer failed to complete');
        Check((ArchiveFileSize(B.PeerFile)=Length(Data)) and
          (ArchiveHash(B.PeerFile,Length(Data))=ArchiveHash(Source,Length(Data))),'Original bytes differ');
        if Mode=0 then Check(Compressed=0,'Legacy transfer sent compressed data')
        else if ParamCount=0 then Check((Compressed>0) and (RawCount>0),'Mixed data did not exercise raw fallback');
        WriteLn('mode=',Mode,' original=',Length(Data),' compressed/raw packets=',Compressed,'/',RawCount,
          ' sender wire bytes=',WireBytes,' ',A.TransferStatistics);
      finally A.Free;B.Free;Old.Free;end;
    end;
    WriteLn('Mixed binary/UTF8 exact transfer, incompressible fallback, legacy mode and unnegotiated rejection: OK');
  except on E:Exception do begin WriteLn(E.Message);Halt(1);end;end;
end.
