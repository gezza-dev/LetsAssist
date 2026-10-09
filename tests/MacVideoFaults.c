#define LA_FAULT_IMPLEMENTATION
#include "MacVideoFaults.h"
#undef avcodec_open2
#undef avcodec_send_frame
#undef avcodec_receive_packet
#undef avcodec_send_packet
#undef avcodec_receive_frame
#include <string.h>
static int mode,remaining,failures;
void la_test_set_fault(int value,int after) {mode=value;remaining=after;failures=0;}
int la_test_fault_count(void) {return failures;}
static int hardware_encoder(AVCodecContext *v) {return v->codec && strstr(v->codec->name,"videotoolbox")!=NULL;}
static int fault(int value) {
    if(mode!=value)return 0;
    if(remaining-->0)return 0;
    mode=0;failures++;return 1;
}
int la_test_open(AVCodecContext *v,const AVCodec *c,AVDictionary **o) {
    if((av_codec_is_encoder(c) && strstr(c->name,"videotoolbox") && fault(1)) ||
       (av_codec_is_decoder(c) && v->hw_device_ctx && fault(4)))return AVERROR_EXTERNAL;
    return avcodec_open2(v,c,o);
}
int la_test_send_frame(AVCodecContext *v,const AVFrame *f) {
    if(f && hardware_encoder(v) && mode==9)return 0;
    if(f && fault(hardware_encoder(v)?2:7))return AVERROR_EXTERNAL;
    return avcodec_send_frame(v,f);
}
int la_test_receive_packet(AVCodecContext *v,AVPacket *p) {
    if(hardware_encoder(v) && mode==9){failures=1;return AVERROR(EAGAIN);}
    if(hardware_encoder(v) && fault(3))return AVERROR_EXTERNAL;
    return avcodec_receive_packet(v,p);
}
int la_test_send_packet(AVCodecContext *v,const AVPacket *p) {
    if(p && fault(v->hw_device_ctx?5:8))return AVERROR_INVALIDDATA;
    return avcodec_send_packet(v,p);
}
int la_test_receive_frame(AVCodecContext *v,AVFrame *f) {
    if(v->hw_device_ctx && fault(6))return AVERROR_EXTERNAL;
    return avcodec_receive_frame(v,f);
}
