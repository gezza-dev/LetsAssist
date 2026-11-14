/* Qt5-free VAAPI GPU surface RGBA materializer for Stage 2 viewer interop on Linux. */
#include <stdint.h>
#include <string.h>

int la_linux_video_surface_materialize(void *surface, uint8_t **pixels, uint32_t *stride);

__attribute__((visibility("default")))
int la_linux_video_surface_rgba(void *surface, uint32_t width, uint32_t height,
                                uint8_t *dstRGBA, uint32_t capacity, uint32_t dstStride) {
    if (!surface || !dstRGBA || !width || !height || dstStride < width * 4 ||
        capacity < (height - 1) * dstStride + width * 4) {
        return -1;
    }
    uint8_t *bgra = NULL;
    uint32_t srcStride = 0;
    if (la_linux_video_surface_materialize(surface, &bgra, &srcStride) <= 0 || !bgra) {
        return -1;
    }
    for (uint32_t y = 0; y < height; y++) {
        const uint8_t *src = bgra + (size_t)y * srcStride;
        uint8_t *dst = dstRGBA + (size_t)y * dstStride;
        for (uint32_t x = 0; x < width; x++) {
            dst[x * 4 + 0] = src[x * 4 + 2];
            dst[x * 4 + 1] = src[x * 4 + 1];
            dst[x * 4 + 2] = src[x * 4 + 0];
            dst[x * 4 + 3] = src[x * 4 + 3];
        }
    }
    return 0;
}
