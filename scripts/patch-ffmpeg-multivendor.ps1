param([Parameter(Mandatory=$true)][string]$Source)
$ErrorActionPreference='Stop'
$path=Join-Path $Source 'libavcodec/amfenc.c'
$text=[IO.File]::ReadAllText($path)
if(-not $text.Contains('LetsAssist AMF applied:')){
 $helper=@'
static int letsassist_amf_rate(AVCodecContext *avctx)
{
    AMFEncoderContext *ctx = avctx->priv_data;
    AMF_RESULT res;
    AMFVariantStruct value = {0};
    const wchar_t *property;
    if (avctx->codec_id != AV_CODEC_ID_H264 && avctx->codec_id != AV_CODEC_ID_HEVC)
        return 0;
    if (ctx->letsassist_rate == avctx->bit_rate)
        return 0;
    property = avctx->codec_id == AV_CODEC_ID_HEVC ?
        AMF_VIDEO_ENCODER_HEVC_TARGET_BITRATE : AMF_VIDEO_ENCODER_TARGET_BITRATE;
    AMF_ASSIGN_PROPERTY_INT64(res, ctx->encoder, property, avctx->bit_rate);
    AMF_RETURN_IF_FALSE(ctx, res == AMF_OK, AVERROR_EXTERNAL, "AMF bitrate update failed: %d\n", res);
    res = ctx->encoder->pVtbl->GetProperty(ctx->encoder, property, &value);
    AMF_RETURN_IF_FALSE(ctx, res == AMF_OK && value.type == AMF_VARIANT_INT64 && value.int64Value == avctx->bit_rate,
        AVERROR_EXTERNAL, "AMF bitrate readback failed: %d\n", res);
    ctx->letsassist_rate = value.int64Value;
    av_log(avctx, AV_LOG_INFO, "LetsAssist AMF applied: bitrate=%lld\n", (long long)ctx->letsassist_rate);
    return 0;
}

'@
 $anchor='static int amf_submit_frame(AVCodecContext *avctx, AVFrame    *frame, AMFSurface **surface_resubmit)'
 if(-not $text.Contains($anchor)){throw 'AMF source signature changed'}
 $text=$text.Replace($anchor,$helper+"`n"+$anchor)
 # Update once per changed target, before allocating/submitting a surface.
 $anchor='    int                     output_delay = FFMAX(ctx->max_b_frames, 0) + ((avctx->flags & AV_CODEC_FLAG_LOW_DELAY) ? 0 : 1);'
 if(-not $text.Contains($anchor)){throw 'AMF submission signature changed'}
 $text=$text.Replace($anchor,$anchor+"`n    ret = letsassist_amf_rate(avctx);`n    if (ret < 0) return ret;")
 [IO.File]::WriteAllText($path,$text)
 $header=Join-Path $Source 'libavcodec/amfenc.h'
 $text=[IO.File]::ReadAllText($header).Replace('    int64_t             submitted_frame;',"    int64_t             letsassist_rate;`n    int64_t             submitted_frame;")
 [IO.File]::WriteAllText($header,$text)
}
$path=Join-Path $Source 'libavcodec/nvenc.c'
$text=[IO.File]::ReadAllText($path)
if(-not $text.Contains('LetsAssist NVENC applied:')){
 $anchor='    cpb_props->avg_bitrate = avctx->bit_rate;'
 $text=$text.Replace($anchor,$anchor+"`n    av_log(avctx, AV_LOG_INFO, `"LetsAssist NVENC applied: bitrate=%u\n`", ctx->encode_config.rcParams.averageBitRate);")
 $anchor='                ctx->encode_config.rcParams.vbvBufferSize = params.reInitEncodeParams.encodeConfig->rcParams.vbvBufferSize;'
 if(-not $text.Contains($anchor)){throw 'NVENC reconfigure signature changed'}
 $text=$text.Replace($anchor,$anchor+"`n                av_log(avctx, AV_LOG_INFO, `"LetsAssist NVENC applied: bitrate=%u\n`", ctx->encode_config.rcParams.averageBitRate);")
 [IO.File]::WriteAllText($path,$text)
}
