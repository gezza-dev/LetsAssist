#ifndef LETSASSIST_DMABUF_H
#define LETSASSIST_DMABUF_H

#include <stdint.h>

/* Single-plane packed RGB. The capture lease owns fd through the VAAPI read. */
typedef struct {
    int fd;
    uint32_t fourcc, width, height, stride, offset, size;
    uint64_t modifier;
} LADmaBuf;

enum { LA_DMABUF_UNSUPPORTED = -2 };

#endif
