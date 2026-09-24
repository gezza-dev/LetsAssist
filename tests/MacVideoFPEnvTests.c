/* Native ABI must not leak its floating-point environment into Pascal. */
#include "../native/macos/letsassist_video.c"
#include <assert.h>
static void check_env(void){assert(fegetround()==FE_DOWNWARD);assert(fetestexcept(FE_ALL_EXCEPT)==FE_INEXACT);}
int main(void){
    fenv_t original;fegetenv(&original);fesetround(FE_DOWNWARD);feraiseexcept(FE_INEXACT);
    for(int hw=0;hw<2;hw++){
        void *d=NULL;char error[256];uint32_t n,flags;int64_t pts;
        FILE *f=fopen("artifacts/macos-arm64/video-fixtures/h264.packets","rb");assert(f);
        assert(fread(&n,4,1,f)==1 && fread(&flags,4,1,f)==1 && fread(&pts,8,1,f)==1);
        uint8_t *data=malloc(n);assert(fread(data,1,n,f)==n);fclose(f);
        assert(la_mac_video_open(0,640,360,hw,&d,error,256)==0);check_env();
        assert(la_mac_video_send(d,data,n,pts)==0);check_env();
        uint8_t *pixels;uint32_t w,h,stride,hardware;int64_t output_pts;
        assert(la_mac_video_receive(d,&pixels,&w,&h,&stride,&output_pts,&hardware)==1);check_env();
        assert(la_mac_video_drain(d)==0);check_env();la_mac_video_close(d);check_env();free(data);
    }
    fesetenv(&original);puts("PASS: native calls preserve caller FP rounding and exception flags (hardware/software)");return 0;
}
