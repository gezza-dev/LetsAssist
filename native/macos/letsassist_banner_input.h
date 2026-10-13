#ifndef LETSASSIST_BANNER_INPUT_H
#define LETSASSIST_BANNER_INPUT_H
#include <stdint.h>
#define LA_REMOTE_INPUT_MARKER INT64_C(0x4c4152454d4f5445)
/* Same press/release policy as TLocalBannerGesture. Remote events neither
 * consume input nor alter a local gesture already in progress. */
static inline int la_banner_filter(int *pressed,int down,int inside,int enabled,
                                  int remote,int *toggle) {
    *toggle=0;
    if(remote)return 0;
    if(down) { *pressed=enabled && inside;return *pressed; }
    if(!*pressed)return 0;
    *pressed=0;*toggle=enabled && inside;return 1;
}
#endif
