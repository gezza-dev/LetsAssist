program VideoBackendPolicyTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistVideoBackendPolicy;
procedure Check(const C,E,D: string; Encode,Decode,Software,HEVC: Boolean);
var P: TVideoBackendPolicy;
begin
  P:=ResolveVideoBackendPolicy(C,E,D);
  if (P.UseFFmpegEncoder<>Encode) or (P.UseFFmpegDecoder<>Decode) or
    (P.ForceSoftware<>Software) or (P.ProbeHEVC<>HEVC) then
    raise Exception.Create('Incorrect backend policy: '+C+'/'+E+'/'+D);
end;
begin
  Check('','','',True,True,False,True);
  Check('auto','auto','auto',True,True,False,True);
  Check('h264','ffmpeg-qsv','ffmpeg',True,True,False,False);
  Check('hevc','ffmpeg-qsv','ffmpeg',True,True,False,True);
  Check('hevc','ffmpeg-x264','ffmpeg',True,True,True,False);
  Check('','ffmpeg-x264','',True,True,True,False);
  Check('h264','mft','mft',False,False,False,False);
  Check('hevc','','mft',True,False,False,False);
  Check('hevc','mft','',False,True,False,False);
  Check('HEVC','FFMPEG-QSV','FFMPEG',True,True,False,True);
  Check('hevc','ffmpeg-amf','ffmpeg',True,True,False,True);
  Check('hevc','ffmpeg-nvenc','ffmpeg',True,True,False,True);
  Check('unknown','unknown','unknown',False,False,False,False);
  WriteLn('Automatic, forced codec/software, compatibility and conflicting overrides: OK');
end.
