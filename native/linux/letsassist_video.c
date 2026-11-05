/* VAAPI decoder; CPU BGRA readback is an explicit compatibility path. */
#define LA_HW_PIXEL_FORMAT AV_PIX_FMT_VAAPI
#define LA_HW_DEVICE_TYPE AV_HWDEVICE_TYPE_VAAPI
#define LA_HW_LABEL "VAAPI"
#define LA_VIDEO_ABI la_linux_video_abi
#define LA_VIDEO_ERROR la_linux_video_error
#define LA_VIDEO_OPEN la_linux_video_open
#define LA_VIDEO_CLOSE la_linux_video_close
#define LA_VIDEO_SEND la_linux_video_send
#define LA_VIDEO_DRAIN la_linux_video_drain
#define LA_VIDEO_RECEIVE la_linux_video_receive
#include "../common/letsassist_ffmpeg_decoder.inc"
int la_linux_video_decoder_hardware(void *handle) {
    Decoder *d=handle;
    if(!d->prefer_hw) return 0;
    return d->hardware ? 1 : -1;
}
