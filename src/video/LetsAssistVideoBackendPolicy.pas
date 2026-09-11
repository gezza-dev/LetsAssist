unit LetsAssistVideoBackendPolicy;
{$mode objfpc}{$H+}
interface
type
  TVideoBackendPolicy = record
    UseFFmpegEncoder, UseFFmpegDecoder, ForceSoftware, ProbeHEVC: Boolean;
  end;
function ResolveVideoBackendPolicy(const Codec, Encoder, Decoder: string): TVideoBackendPolicy;
implementation
uses SysUtils;
function ResolveVideoBackendPolicy(const Codec, Encoder, Decoder: string): TVideoBackendPolicy;
begin
  Result := Default(TVideoBackendPolicy);
  { Empty settings select the automatic path. Explicit compatibility settings
    remain available for diagnostics and installations without FFmpeg. }
  Result.UseFFmpegEncoder := (Encoder = '') or SameText(Encoder, 'auto') or
    SameText(Encoder, 'ffmpeg-qsv') or SameText(Encoder, 'ffmpeg-x264') or
    SameText(Encoder, 'ffmpeg-amf') or SameText(Encoder, 'ffmpeg-nvenc');
  Result.UseFFmpegDecoder := (Decoder = '') or SameText(Decoder, 'auto') or
    SameText(Decoder, 'ffmpeg');
  Result.ForceSoftware := SameText(Encoder, 'ffmpeg-x264');
  Result.ProbeHEVC := Result.UseFFmpegEncoder and Result.UseFFmpegDecoder and
    not Result.ForceSoftware and ((Codec = '') or SameText(Codec, 'auto') or
    SameText(Codec, 'hevc'));
end;
end.
