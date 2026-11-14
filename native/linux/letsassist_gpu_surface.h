#ifndef LETSASSIST_GPU_SURFACE_H
#define LETSASSIST_GPU_SURFACE_H
#include <stdint.h>
#include <va/va_drmcommon.h>
#ifdef __cplusplus
extern "C" {
#endif
void la_linux_video_surface_retain(void *surface);
void la_linux_video_surface_release(void *surface);
int la_linux_video_surface_export(void *surface,VADRMPRIMESurfaceDescriptor *descriptor,int *matrix,int *full,uint32_t *visible_width,uint32_t *visible_height);
#ifdef __cplusplus
}
#endif
#endif
