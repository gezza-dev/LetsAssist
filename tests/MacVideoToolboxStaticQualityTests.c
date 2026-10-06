/* Static synthetic Retina picture, no desktop capture. Characterizes the
 * startup frame budget independently from rate/transport adaptation. */
#include "../native/macos/letsassist_encoder.c"
#include <assert.h>
static unsigned sample(unsigned x,unsigned y) {
 unsigned v=30+x*120/2304+y*40/1440;
 if(y>360&&y<1080&&x>576&&x<1728){v=40;if(y%32<12&&x%11<4)v=210;}
 return v;
}
int main(int argc,char **argv) {
 const int vary_fps=argc>1&&!strcmp(argv[1],"--fps");
 const unsigned w=2304,h=1440;
 CFMutableDictionaryRef options=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
 CFDictionaryRef surface=CFDictionaryCreate(NULL,NULL,NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
 CFDictionarySetValue(options,kCVPixelBufferIOSurfacePropertiesKey,surface);CFRelease(surface);
 CVPixelBufferRef pixel=NULL;assert(!CVPixelBufferCreate(NULL,w,h,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,options,&pixel));CFRelease(options);
 CVBufferSetAttachment(pixel,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_601_4,kCVAttachmentMode_ShouldPropagate);
 CVBufferSetAttachment(pixel,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
 CVBufferSetAttachment(pixel,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_sRGB,kCVAttachmentMode_ShouldPropagate);
 assert(!CVPixelBufferLockBaseAddress(pixel,0));uint8_t *y=CVPixelBufferGetBaseAddressOfPlane(pixel,0);size_t stride=CVPixelBufferGetBytesPerRowOfPlane(pixel,0);
 for(unsigned row=0;row<h;row++)for(unsigned x=0;x<w;x++)y[row*stride+x]=sample(x,row);
 memset(CVPixelBufferGetBaseAddressOfPlane(pixel,1),128,CVPixelBufferGetBytesPerRowOfPlane(pixel,1)*h/2);CVPixelBufferUnlockBaseAddress(pixel,0);
 for(unsigned codec=0;codec<2;codec++)for(unsigned trial=0;trial<3;trial++) {
  const unsigned rate=vary_fps?2000000:trial==0?2000000:trial==1?6000000:8000000;
  const unsigned fps=vary_fps?(trial==0?1:trial==1?10:60):60;
  char error[512]={0};void *handle=NULL;
  assert(!la_ffmpeg_open_cvpixelbuffer(codec,pixel,w,h,fps,1,rate,&handle,error,sizeof(error)));
  const AVCodec *c=avcodec_find_decoder(codec?AV_CODEC_ID_HEVC:AV_CODEC_ID_H264);
  AVCodecContext *decoder=avcodec_alloc_context3(c);assert(decoder&&!avcodec_open2(decoder,c,NULL));
  assert(!la_ffmpeg_send_cvpixelbuffer(handle,pixel,42000000,1));
  int64_t deadline=av_gettime_relative()+3000000;unsigned count=0;
  while(av_gettime_relative()<deadline&&!count) {
   const uint8_t *data;uint32_t bytes,key;int64_t pts;
   int r=la_ffmpeg_receive(handle,&data,&bytes,&pts,&key);
   if(!r) {
    AVPacket *packet=av_packet_alloc();assert(!av_new_packet(packet,bytes));memcpy(packet->data,data,bytes);assert(!avcodec_send_packet(decoder,packet));av_packet_free(&packet);
    AVFrame *frame=av_frame_alloc();
    while(!avcodec_receive_frame(decoder,frame)) {
     uint64_t sum=0,n=0;
     for(unsigned row=0;row<h;row+=3)for(unsigned x=0;x<w;x+=3){sum+=abs((int)frame->data[0][row*frame->linesize[0]+x]-(int)sample(x,row));n++;}
     printf("STATIC codec=%u expected_fps=%u target=%u first_bytes=%u luma_MAE=%.4f\n",codec,fps,rate,bytes,(double)sum/n);count++;av_frame_unref(frame);
    }
    av_frame_free(&frame);
   } else assert(r==1);
   av_usleep(1000);
  }
  assert(count);la_ffmpeg_close(handle);avcodec_free_context(&decoder);

 }
 CVPixelBufferRelease(pixel);return 0;
}
