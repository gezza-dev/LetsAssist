/* Synthetic local codec/VAAPI/EGL interoperability; never captures the desktop. */
#include <QApplication>
#include <QWidget>
#include <QOpenGLWidget>
#include <QImage>
#include <QThread>
#include <cassert>
#include <cstdio>
#include <vector>
#include <string>
#include "../src/video/ffmpeg/letsassist_ffmpeg.h"
#include "../native/linux/letsassist_gpu_surface.h"
extern "C" {
int la_linux_video_open(uint32_t,uint32_t,uint32_t,uint32_t,void **,char *,uint32_t);
int la_linux_video_send(void *,const uint8_t *,uint32_t,int64_t);
int la_linux_video_receive_surface(void *,void **,uint8_t **,uint32_t *,uint32_t *,uint32_t *,int64_t *,uint32_t *);
int la_linux_video_surface_materialize(void *,uint8_t **,uint32_t *);
void la_linux_video_close(void *);
int la_linux_present_cursor(void *,const unsigned char *,int,int,int,int,int,int);
int la_linux_refresh_window_decorations();
int la_linux_configure_qt_native_gl();
int la_linux_present_native_snapshot(void *,void *);
int la_linux_present_native_properties(void *);
void la_linux_present_overlays(void *,const int *,int);
int la_linux_present_open(void *,void **);
int la_linux_present_submit(void *,void *);
void la_linux_present_layout(void *,int,int,int,int,int);
int la_linux_present_failed(void *);
void la_linux_present_destroy(void *);
void la_linux_present_stats(void *,uint64_t *,uint64_t *,uint64_t *,uint64_t *);
}
int main(int argc,char **argv){
 const unsigned codec=(argc>1&&std::string(argv[1])=="--hevc")?1:0;
 const unsigned width=(argc>1&&std::string(argv[1])=="--unaligned")?638:640;const unsigned height=358;
 if(qgetenv("LETSASSIST_LINUX_NATIVE_GL_WINDOW")=="1")assert(la_linux_configure_qt_native_gl()==1);
 QApplication app(argc,argv);QWidget host;host.resize(width,height);host.setWindowTitle("LetsAssist synthetic GPU verification");host.show();
 void *encoder=nullptr;char error[512]={};
 assert(!la_ffmpeg_open_codec(codec,nullptr,width,height,30,1,2000000,&encoder,error,sizeof(error)));
 std::vector<uint8_t> pixels(width*height*4);
 for(unsigned i=0;i<width*height;i++){pixels[i*4]=20;pixels[i*4+1]=80;pixels[i*4+2]=200;pixels[i*4+3]=255;}
 assert(!la_ffmpeg_send(encoder,pixels.data(),pixels.size(),width*4,0,1));
 assert(!la_ffmpeg_drain(encoder));const uint8_t *data;uint32_t bytes,key;int64_t pts;
 assert(!la_ffmpeg_receive(encoder,&data,&bytes,&pts,&key));assert(bytes>0&&key);
 void *decoder=nullptr;assert(!la_linux_video_open(codec,width,height,1,&decoder,error,sizeof(error)));
 assert(!la_linux_video_send(decoder,data,bytes,pts));la_ffmpeg_close(encoder);
 void *surface=nullptr;uint8_t *cpu=nullptr;uint32_t w,h,stride,hardware;
 assert(la_linux_video_receive_surface(decoder,&surface,&cpu,&w,&h,&stride,&pts,&hardware)==1);
 assert(surface&&hardware&&!cpu&&w==width&&h==height);
 VADRMPRIMESurfaceDescriptor desc={};int matrix,full;uint32_t vw,vh;assert(la_linux_video_surface_export(surface,&desc,&matrix,&full,&vw,&vh));
 fprintf(stderr,"codec %u visible %u %u DRM %u %u\n",codec,vw,vh,desc.width,desc.height);
 // The lease must survive its decoder and retain an explicit CPU fallback.
 la_linux_video_close(decoder);
 assert(la_linux_video_surface_materialize(surface,&cpu,&stride)==1);assert(stride==width*4);
 int expectedB=cpu[0],expectedG=cpu[1],expectedR=cpu[2];
 fprintf(stderr,"CPU bottom %d %d %d\n",cpu[(height-2)*stride+2],cpu[(height-2)*stride+1],cpu[(height-2)*stride]);
 void *presenter=nullptr;assert(!la_linux_present_open(&host,&presenter));
 assert(la_linux_present_submit(presenter,surface)==1);la_linux_video_surface_release(surface);
 la_linux_present_layout(presenter,0,0,width,height,1);
 for(int i=0;i<30;i++){app.processEvents();QThread::msleep(10);}
 assert(!la_linux_present_failed(presenter));
 auto widget=static_cast<QWidget *>(presenter);
 auto snapshot=[&](){QImage result;if(!la_linux_present_native_snapshot(&host,&result))result=static_cast<QOpenGLWidget *>(presenter)->grabFramebuffer();return result;};
 assert(widget->testAttribute(Qt::WA_TransparentForMouseEvents)&&widget->focusPolicy()==Qt::NoFocus);QImage image=snapshot();assert(!image.isNull());
 fprintf(stderr,"image %d %d widget %d %d dpr %.3f\n",image.width(),image.height(),widget->width(),widget->height(),widget->devicePixelRatioF());
 auto pixel=image.pixelColor(image.width()/2,image.height()/2);
 fprintf(stderr,"GPU color %d %d %d; CPU %d %d %d\n",pixel.red(),pixel.green(),pixel.blue(),expectedR,expectedG,expectedB);
 assert(abs(pixel.red()-expectedR)<8&&abs(pixel.green()-expectedG)<8&&abs(pixel.blue()-expectedB)<8);
 for(auto edge:{image.pixelColor(image.width()-2,image.height()/2),image.pixelColor(image.width()/2,image.height()-2)}){
  fprintf(stderr,"edge %d %d %d\n",edge.red(),edge.green(),edge.blue());
  assert(abs(edge.red()-expectedR)<8&&abs(edge.green()-expectedG)<8&&abs(edge.blue()-expectedB)<8);
 }
 unsigned char cursor[4*4*4]={};
 for(int i=0;i<16;i++){cursor[i*4+2]=(i/4==1&&(i%4==1||i%4==2))?255:0;cursor[i*4+3]=(i%4==1&&i/4==1)?255:((i%4==2&&i/4==1)?128:0);}
 assert(la_linux_present_cursor(&host,cursor,4,4,20,20,40,40)==1);app.processEvents();
 auto overlay=snapshot();double ratio=widget->devicePixelRatioF();
 auto transparent=overlay.pixelColor(qRound(22*ratio),qRound(22*ratio));
 assert(abs(transparent.red()-expectedR)<8&&abs(transparent.green()-expectedG)<8);
 auto opaque=overlay.pixelColor(qRound(35*ratio),qRound(35*ratio));assert(opaque.red()>240&&opaque.green()<16);
 auto alpha=overlay.pixelColor(qRound(45*ratio),qRound(35*ratio));
 assert(abs(alpha.red()-(255+expectedR)/2)<12&&abs(alpha.green()-expectedG/2)<12);
 assert(la_linux_present_cursor(&host,nullptr,0,0,0,0,0,0)==1);app.processEvents();
 if(la_linux_present_native_properties(&host)){
  assert(la_linux_present_native_properties(&host)==7);
  const int area[]={0,0,20,20};la_linux_present_overlays(presenter,area,1);
  auto cut=snapshot();assert(cut.pixelColor(qRound(10*ratio),qRound(10*ratio)).alpha()==0);
  la_linux_present_overlays(presenter,nullptr,0);
 }
 auto window=host.windowHandle();auto oldSize=host.size();auto oldId=host.winId();
 assert(la_linux_refresh_window_decorations()>=1);app.processEvents();
 assert(host.isVisible()&&host.windowHandle()==window&&host.winId()==oldId&&host.size()==oldSize);
 assert(!la_linux_present_failed(presenter));
 uint64_t submitted,presented,replaced,queue;la_linux_present_stats(presenter,&submitted,&presented,&replaced,&queue);assert(submitted==1&&presented==1);
 la_linux_present_layout(presenter,30,20,320,180,1);app.processEvents();
 la_linux_present_destroy(presenter);
 puts("PASS VAAPI surface lease survives decoder, DMA-BUF/EGL GPU presentation matches CPU fallback color, alpha cursor composition, one-frame accounting, resize and destruction");
}
