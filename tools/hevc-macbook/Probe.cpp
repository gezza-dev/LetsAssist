#include <cstdio>
#include <cstdlib>
#include <stdexcept>
#include <string>
#include <windows.h>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/opt.h>
}
static void check(int r,const char* where){if(r<0){char e[256];av_strerror(r,e,sizeof(e));throw std::runtime_error(std::string(where)+": "+e+" ("+std::to_string(r)+")");}}
int main(int argc,char** argv){
 if(argc!=6)return 2;
 setvbuf(stdout,nullptr,_IONBF,0);av_log_set_level(AV_LOG_DEBUG);
 const bool hevc=std::string(argv[1])=="hevc";int lp=atoi(argv[2]),w=atoi(argv[3]),h=atoi(argv[4]);bool minimal=atoi(argv[5])!=0;
 AVCodecContext *c=nullptr,*d=nullptr;AVFrame *f=nullptr,*decoded=nullptr;AVPacket*p=nullptr;AVDictionary*opts=nullptr;
 int result=1,count=0,packets=0;
 try{
  std::printf("codec=%s low_power=%d size=%dx%d minimal=%d\n",argv[1],lp,w,h,minimal);
  std::printf("avcodec=%u avutil=%u\nconfiguration=%s\n",avcodec_version(),avutil_version(),avcodec_configuration());
  wchar_t path[32768];if(GetModuleFileNameW(GetModuleHandleW(L"libvpl.dll"),path,32768))std::wprintf(L"dispatcher=%ls\n",path);
  auto codec=avcodec_find_encoder_by_name(hevc?"hevc_qsv":"h264_qsv");if(!codec)throw std::runtime_error("encoder missing");
  c=avcodec_alloc_context3(codec);if(!c)throw std::bad_alloc();
  c->width=w;c->height=h;c->time_base={1,1000};c->framerate={24,1};c->gop_size=1800;c->max_b_frames=0;c->pix_fmt=AV_PIX_FMT_NV12;
  c->bit_rate=2000000;c->rc_max_rate=2500000;c->rc_buffer_size=2000000;c->rc_initial_buffer_occupancy=1000000;
  c->strict_std_compliance=FF_COMPLIANCE_UNOFFICIAL;c->thread_count=1;c->color_range=AVCOL_RANGE_MPEG;c->colorspace=AVCOL_SPC_SMPTE170M;
  av_dict_set(&opts,"child_device_type","d3d11va",0);
  check(av_hwdevice_ctx_create(&c->hw_device_ctx,AV_HWDEVICE_TYPE_QSV,"hw",opts,0),"QSV device");av_dict_free(&opts);
  auto option=[&](const char*n,const char*v){check(av_opt_set(c->priv_data,n,v,0),n);};
  option("low_power",argv[2]);option("async_depth","1");option("profile",hevc?"main":"high");
  if(!minimal){option("preset","veryfast");if(hevc){option("gpb","0");option("forced_idr","1");}else option("bitrate_limit","0");option("adaptive_i","0");option("adaptive_b","0");option("look_ahead_depth","0");option("diagnostic_packet_bytes","8388608");}
  check(avcodec_open2(c,codec,nullptr),"Encoder open");std::puts("ENCODER_OPEN_OK");
  d=avcodec_alloc_context3(avcodec_find_decoder(hevc?AV_CODEC_ID_HEVC:AV_CODEC_ID_H264));if(!d)throw std::bad_alloc();check(avcodec_open2(d,d->codec,nullptr),"Software decoder open");
  f=av_frame_alloc();decoded=av_frame_alloc();p=av_packet_alloc();if(!f||!decoded||!p)throw std::bad_alloc();f->width=w;f->height=h;f->format=AV_PIX_FMT_NV12;check(av_frame_get_buffer(f,32),"frame allocation");
  auto pullDecoded=[&](){for(;;){int r=avcodec_receive_frame(d,decoded);if(r==AVERROR(EAGAIN)||r==AVERROR_EOF)break;check(r,"decode");if(decoded->width!=w||decoded->height!=h||decoded->decode_error_flags)throw std::runtime_error("invalid decoded frame");++count;av_frame_unref(decoded);}};
  auto pull=[&](){for(;;){int r=avcodec_receive_packet(c,p);if(r==AVERROR(EAGAIN)||r==AVERROR_EOF)return r;check(r,"receive");++packets;check(avcodec_send_packet(d,p),"send decoder");pullDecoded();av_packet_unref(p);}};
  for(int i=0;i<30;++i){check(av_frame_make_writable(f),"writable");for(int y=0;y<h;++y)for(int x=0;x<w;++x)f->data[0][y*f->linesize[0]+x]=16+((x+y+i*9)%220);for(int y=0;y<h/2;++y)for(int x=0;x<w;++x)f->data[1][y*f->linesize[1]+x]=128;f->pts=i*42;f->pict_type=i==15?AV_PICTURE_TYPE_I:AV_PICTURE_TYPE_NONE;int r=avcodec_send_frame(c,f);if(r==AVERROR(EAGAIN)){pull();r=avcodec_send_frame(c,f);}check(r,"send frame");pull();}
  int r=avcodec_send_frame(c,nullptr);if(r==AVERROR(EAGAIN)){pull();r=avcodec_send_frame(c,nullptr);}check(r,"drain");if(pull()!=AVERROR_EOF)throw std::runtime_error("encoder drain incomplete");check(avcodec_send_packet(d,nullptr),"decoder drain");pullDecoded();
  std::printf("packets=%d decoded=%d\n",packets,count);if(count!=30)throw std::runtime_error("missing decoded frames");std::puts("RESULT=PASS");result=0;
 }catch(const std::exception&e){std::printf("RESULT=FAIL detail=%s\n",e.what());}
 av_dict_free(&opts);av_packet_free(&p);av_frame_free(&f);av_frame_free(&decoded);avcodec_free_context(&d);avcodec_free_context(&c);return result;
}
