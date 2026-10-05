/* Synthetic IOSurface-backed NV12 only. No user's desktop or permissions. */
#include "../native/macos/letsassist_encoder.c"
#include <assert.h>
#include <CoreVideo/CoreVideo.h>
static unsigned decoded,keys;
static int64_t last_pts;
static enum AVColorTransferCharacteristic expected_transfer;
static void receive(MacEncoder *e,AVCodecContext *decoder) {
    const uint8_t *data;uint32_t bytes,key;int64_t pts;int r;
    AVFrame *f=av_frame_alloc();assert(f);
    while((r=la_ffmpeg_receive(e,&data,&bytes,&pts,&key))==0) {
        assert(pts>last_pts);last_pts=pts;keys+=key!=0;
        AVPacket *p=av_packet_alloc();assert(p && !av_new_packet(p,bytes));
        memcpy(p->data,data,bytes);p->pts=pts;assert(!avcodec_send_packet(decoder,p));av_packet_free(&p);
        while((r=avcodec_receive_frame(decoder,f))==0) {
            assert(f->width==640 && f->height==480);
            assert(f->colorspace==AVCOL_SPC_SMPTE170M && f->color_range==AVCOL_RANGE_MPEG);
            assert(f->color_primaries==AVCOL_PRI_BT709 && f->color_trc==expected_transfer);
            /* Six solid RGB patches, BT.601 NV12 source. Decode using the same
               signaled matrix/range. Chroma edges excluded from sampling. */
            struct SwsContext *sws=sws_getContext(640,480,f->format,640,480,AV_PIX_FMT_BGRA,SWS_POINT,NULL,NULL,NULL);
            assert(sws);const int *coeff=sws_getCoefficients(SWS_CS_ITU601);
            assert(sws_setColorspaceDetails(sws,coeff,0,coeff,1,0,1<<16,1<<16)==0);
            uint8_t *rgb=malloc(640*480*4),*out[4]={rgb,NULL,NULL,NULL};int pitch[4]={2560,0,0,0};assert(rgb);
            assert(sws_scale(sws,(const uint8_t *const *)f->data,f->linesize,0,480,out,pitch)==480);
            static const uint8_t expected[6][3]={{0,0,0},{255,255,255},{32,32,32},{0,0,255},{0,255,0},{255,0,0}};
            for(unsigned x=0;x<6;x++)for(unsigned channel=0;channel<3;channel++) {
                int actual=rgb[((size_t)240*640+x*100+50)*4+channel];
                assert(abs(actual-expected[x][channel])<=12);
            }
            free(rgb);sws_freeContext(sws);decoded++;av_frame_unref(f);
        }
        assert(r==AVERROR(EAGAIN));
    }
    assert(r==1 || r==2);av_frame_free(&f);
}
int main(int argc,char **argv) {
    unsigned fps=argc>1?(unsigned)atoi(argv[1]):30;assert(fps==30 || fps==60);
    unsigned interval=(1000+fps-1)/fps;
    CFMutableDictionaryRef options=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFDictionaryRef surfaceOptions=CFDictionaryCreate(NULL,NULL,NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(options,kCVPixelBufferIOSurfacePropertiesKey,surfaceOptions);CFRelease(surfaceOptions);
    CVPixelBufferRef pixel=NULL;
    assert(CVPixelBufferCreate(NULL,640,480,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,options,&pixel)==0);CFRelease(options);
    CVBufferSetAttachment(pixel,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_601_4,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pixel,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pixel,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_sRGB,kCVAttachmentMode_ShouldPropagate);
    assert(CVPixelBufferGetIOSurface(pixel));
    assert(!CVPixelBufferLockBaseAddress(pixel,0));
    uint8_t *rgb=malloc(640*480*4);assert(rgb);
    static const uint8_t colors[6][3]={{0,0,0},{255,255,255},{32,32,32},{0,0,255},{0,255,0},{255,0,0}};
    for(unsigned y=0;y<480;y++)for(unsigned x=0;x<640;x++) {
        unsigned bar=x/100;if(bar>5)bar=5;uint8_t *p=rgb+((size_t)y*640+x)*4;
        memcpy(p,colors[bar],3);p[3]=255;
    }
    assert(!ARGBToNV12(rgb,2560,CVPixelBufferGetBaseAddressOfPlane(pixel,0),CVPixelBufferGetBytesPerRowOfPlane(pixel,0),
        CVPixelBufferGetBaseAddressOfPlane(pixel,1),CVPixelBufferGetBytesPerRowOfPlane(pixel,1),640,480));
    free(rgb);CVPixelBufferUnlockBaseAddress(pixel,0);
    CFIndex baseline=CFGetRetainCount(pixel);
    for(unsigned codec=0;codec<2;codec++)for(unsigned cycle=0;cycle<5;cycle++) {
        expected_transfer=cycle<2?AVCOL_TRC_IEC61966_2_1:AVCOL_TRC_BT709;
        CVBufferSetAttachment(pixel,kCVImageBufferTransferFunctionKey,cycle<2?kCVImageBufferTransferFunction_sRGB:kCVImageBufferTransferFunction_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
            char error[512]={0};void *handle=NULL;
        int r=la_ffmpeg_open_cvpixelbuffer(codec,pixel,640,480,fps,1,6000000,&handle,error,sizeof(error));
        if(r)fprintf(stderr,"OPEN %s\n",error);assert(!r);MacEncoder *e=handle;
        assert(e->codec->framerate.num==(int)fps && e->codec->framerate.den==1);
        assert(e->codec->pix_fmt==AV_PIX_FMT_VIDEOTOOLBOX && e->codec->sw_pix_fmt==AV_PIX_FMT_NV12);
        const AVCodec *c=avcodec_find_decoder(codec?AV_CODEC_ID_HEVC:AV_CODEC_ID_H264);
        AVCodecContext *decoder=avcodec_alloc_context3(c);assert(decoder && !avcodec_open2(decoder,c,NULL));
        decoded=keys=0;last_pts=-1;
        for(unsigned n=0;n<20;n++) {
            int64_t pts=42000000+n*interval;
            r=la_ffmpeg_send_cvpixelbuffer(e,pixel,pts,n==0 || n==10);
            if(r==1){receive(e,decoder);r=la_ffmpeg_send_cvpixelbuffer(e,pixel,pts,n==0 || n==10);}
            if(r)fprintf(stderr,"SEND %s\n",la_ffmpeg_error(e));assert(!r);
            if(n==5 || n==15) {
                uint32_t rate=n==5?8000000:2000000;
                assert(la_ffmpeg_bitrate(e,rate)==0);
                LAVTEncoderStatistics state;
                assert(!av_letsassist_vt_statistics(e->codec,&state,sizeof(state)));
                assert(state.requested_bps==rate && state.accepted_bps==rate && state.limit_bps==0);
            }
            av_usleep(interval*1000);receive(e,decoder);
        }
        /* Last static update must leave the ready queue with no new capture.
           Retained input is reused unchanged by the established startup/idle. */
        int64_t deadline=av_gettime_relative()+1500000;
        while(av_gettime_relative()<deadline){receive(e,decoder);av_usleep(10000);}
        assert(decoded>=18 && keys==2 && last_pts>=42000000+19*interval);
        /* Wrong format/matrix must be rejected, never silently relabeled. */
        CVBufferSetAttachment(pixel,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
        assert(la_ffmpeg_send_cvpixelbuffer(e,pixel,44000000,0)<0);
        CVBufferSetAttachment(pixel,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_601_4,kCVAttachmentMode_ShouldPropagate);
        LAVTEncoderStatistics stats;assert(!av_letsassist_vt_statistics(e->codec,&stats,sizeof(stats)));
        assert(!stats.callback_errors && !stats.dropped && !stats.null_samples);
        la_ffmpeg_close(e);avcodec_free_context(&decoder);
        assert(CFGetRetainCount(pixel)==baseline);
        printf("PASS native surface codec=%s fps=%u reopen=%u colors/metadata/order/static/keyframes/retain-release\n",codec?"hevc":"h264",fps,cycle+1);
    }
    CVPixelBufferRelease(pixel);return 0;
}
