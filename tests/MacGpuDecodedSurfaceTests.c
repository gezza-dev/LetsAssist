/* Real codec frames, retained GPU surface lifetime and CPU fallback fixture. No screen/network access. */
#include "../native/macos/letsassist_gpu_video.h"
#include "../src/video/ffmpeg/letsassist_ffmpeg.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <CoreVideo/CoreVideo.h>
int la_mac_video_open(uint32_t,uint32_t,uint32_t,uint32_t,void **,char *,uint32_t);
int la_mac_video_send(void *,const uint8_t *,uint32_t,int64_t);
int la_mac_video_receive(void *,uint8_t **,uint32_t *,uint32_t *,uint32_t *,int64_t *,uint32_t *);
void la_mac_video_close(void *);
static void put(FILE *out,const void *p,size_t n){assert(fwrite(p,1,n,out)==n);}
int main(int argc,char **argv) {
    assert(argc==3);setvbuf(stdout,NULL,_IONBF,0);
    unsigned codec=!strcmp(argv[2],"hevc");
    unsigned w=2560,h=1440;char error[512];void *encoder=NULL;
    assert(la_ffmpeg_open_codec(codec,NULL,w,h,30,1,3000000,&encoder,error,sizeof(error))==0);
    uint8_t *pixels=malloc((size_t)w*h*4);assert(pixels);
    for(unsigned y=0;y<h;y++)for(unsigned x=0;x<w;x++) {
        uint8_t *p=pixels+((size_t)y*w+x)*4;p[0]=x<w/2?32:180;p[1]=y<h/2?80:210;p[2]=x<w/2?200:60;p[3]=255;
    }
    FILE *out=fopen(argv[1],"wb");assert(out);put(out,&codec,4);put(out,&w,4);put(out,&h,4);
    void *decoder=NULL;assert(la_mac_video_open(codec,w,h,1,&decoder,error,sizeof(error))==0);
    void *retained=NULL;int frames=0,packets=0;
    for(unsigned i=0;i<40;i++) {
        /* Make every fixture image visibly different: presentation feedback
         * must distinguish a fresh image from WindowServer retaining identical
         * content. Small single-pixel changes disappear under codec quantization. */
        for(unsigned y=200;y<280;y++)for(unsigned x=320+i*32;x<352+i*32;x++) {
            uint8_t *p=pixels+((size_t)y*w+x)*4;p[0]=p[1]=p[2]=235;
        }
        assert(la_ffmpeg_send(encoder,pixels,(size_t)w*h*4,w*4,i*34,i==0)==0);
        for(int wait=0;wait<40;wait++) {
            const uint8_t *packet=NULL;uint32_t size=0,key=0;int64_t pts=0;
            int r=la_ffmpeg_receive(encoder,&packet,&size,&pts,&key);assert(r==0 || r==1);
            if(!r) {
                put(out,&size,4);put(out,&pts,8);put(out,&key,4);put(out,packet,size);packets++;
                assert(la_mac_video_send(decoder,packet,size,pts)==0);
                void *surface=NULL;uint8_t *rgb=NULL;uint32_t fw,fh,stride,hw;int64_t time;
                while((r=la_mac_video_receive_surface(decoder,&surface,&rgb,&fw,&fh,&stride,&time,&hw))==1) {
                    assert(fw==w && fh==h && stride==w*4);frames++;
                    if(surface) {
                        assert(hw && !rgb && la_mac_video_surface_buffer(surface));
                        CVPixelBufferRef buffer=la_mac_video_surface_buffer(surface);
                        assert(CVPixelBufferGetWidth(buffer)==w && CVPixelBufferGetHeight(buffer)==h);
                        CFTypeRef matrix=CVBufferCopyAttachment(buffer,kCVImageBufferYCbCrMatrixKey,NULL);
                        assert(matrix && CFEqual(matrix,kCVImageBufferYCbCrMatrix_ITU_R_601_4));CFRelease(matrix);
                        if(!retained)retained=surface;else la_mac_video_surface_release(surface);
                    } else assert(rgb);
                }
                assert(r==0);
            } else usleep(1000);
        }
    }
    fclose(out);assert(frames>=30 && retained);
    la_mac_video_close(decoder);la_ffmpeg_close(encoder);free(pixels);
    /* Lease survives the original decoder and its reference chain. */
    uint8_t *materialized=NULL;uint32_t stride=0;
    assert(la_mac_video_surface_materialize(retained,&materialized,&stride)==1);
    assert(materialized && stride==w*4 && materialized[3]==255);
    unsigned signature=materialized[0]+materialized[1]*256+materialized[2]*65536;
    assert(la_mac_video_surface_materialize(retained,&materialized,&stride)==1);
    assert(signature==materialized[0]+materialized[1]*256+materialized[2]*65536);
    la_mac_video_surface_release(retained);
    printf("PASS native surface: codec=%u packets=%d frames=%d, BT.601 retained, materialization after decoder close, idempotent fallback\n",codec,packets,frames);
    return 0;
}
