/* Offline probe of the production decoder. No capture hooks in the app. */
#include "../native/macos/letsassist_video.c"

static void save(const char *dir, const char *name, const void *data, size_t size) {
    char path[4096];
    snprintf(path, sizeof(path), "%s/%s", dir, name);
    FILE *f = fopen(path, "wb");
    if (!f || fwrite(data, 1, size, f) != size) { perror(path); exit(1); }
    fclose(f);
}
int main(int argc, char **argv) {
    if (argc != 7) return 2; /* packets width height codec hardware output-dir */
    FILE *input = fopen(argv[1], "rb");
    if (!input) return 2;
    void *handle = NULL; char error[256];
    if (la_mac_video_open(atoi(argv[4]), atoi(argv[2]), atoi(argv[3]),
        atoi(argv[5]), &handle, error, sizeof(error))) { puts(error); return 1; }
    uint8_t *pixels; uint32_t width, height, stride, hardware; int64_t pts;
    int result = 0;
    while (!result) {
        uint32_t size;
        if (fread(&size, 4, 1, input) != 1) {
            if (la_mac_video_drain(handle)) return 1;
        } else {
            if (!size || size > 32*1024*1024 || fread(&pts, 8, 1, input) != 1) return 1;
            uint8_t *packet = malloc(size);
            if (!packet || fread(packet, 1, size, input) != size) return 1;
            int sent = la_mac_video_send(handle, packet, size, pts); free(packet);
            if (sent) return 1;
        }
        result = la_mac_video_receive(handle, &pixels, &width, &height, &stride, &pts, &hardware);
        if (result < 0 || (!result && feof(input))) { puts(la_mac_video_error(handle)); return 1; }
    }
    Decoder *d = handle; AVFrame *f = hardware ? d->cpu : d->frame;
    if (f->format != AV_PIX_FMT_NV12 && f->format != AV_PIX_FMT_YUV420P) return 1;
    if ((width & 1) || (height & 1)) return 1;
    size_t luma = (size_t)width * height;
    uint8_t *planes = malloc(luma * 3 / 2);
    if (!planes) return 1;
    for (uint32_t y = 0; y < height; y++)
        memcpy(planes + y*width, f->data[0] + y*f->linesize[0], width);
    for (uint32_t y = 0; y < height/2; y++) for (uint32_t x = 0; x < width/2; x++) {
        size_t p = y*(width/2)+x;
        if (f->format == AV_PIX_FMT_NV12) {
            planes[luma+p] = f->data[1][y*f->linesize[1]+2*x];
            planes[luma+luma/4+p] = f->data[1][y*f->linesize[1]+2*x+1];
        } else {
            planes[luma+p] = f->data[1][y*f->linesize[1]+x];
            planes[luma+luma/4+p] = f->data[2][y*f->linesize[2]+x];
        }
    }
    save(argv[6], "decoded.yuv420p", planes, luma*3/2);
    save(argv[6], "converted.bgra", pixels, (size_t)stride*height);
    printf("width=%u height=%u hardware=%u format=%s matrix=%d range=%d chroma=%d pts=%lld\n",
        width, height, hardware, av_get_pix_fmt_name(f->format), f->colorspace,
        f->color_range, d->frame->chroma_location, (long long)pts);
    free(planes); fclose(input); la_mac_video_close(handle); return 0;
}
