/* Linked into test runtimes only. No environment flags or production exports. */
#ifndef LA_MAC_VIDEO_FAULTS_H
#define LA_MAC_VIDEO_FAULTS_H
#include <libavcodec/avcodec.h>
int la_test_open(AVCodecContext *,const AVCodec *,AVDictionary **);
int la_test_send_frame(AVCodecContext *,const AVFrame *);
int la_test_receive_packet(AVCodecContext *,AVPacket *);
int la_test_send_packet(AVCodecContext *,const AVPacket *);
int la_test_receive_frame(AVCodecContext *,AVFrame *);
#ifndef LA_FAULT_IMPLEMENTATION
#define avcodec_open2 la_test_open
#define avcodec_send_frame la_test_send_frame
#define avcodec_receive_packet la_test_receive_packet
#define avcodec_send_packet la_test_send_packet
#define avcodec_receive_frame la_test_receive_frame
#endif
#endif
