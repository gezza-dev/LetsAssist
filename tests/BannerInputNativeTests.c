#include <assert.h>
#include <stdio.h>
#include "../native/macos/letsassist_banner_input.h"
int main(void) {
    int pressed=0,toggle=0;
    assert(!la_banner_filter(&pressed,1,1,1,1,&toggle) && !pressed);
    assert(!la_banner_filter(&pressed,0,1,1,1,&toggle) && !toggle);
    assert(la_banner_filter(&pressed,1,1,1,0,&toggle) && !toggle);
    assert(!la_banner_filter(&pressed,0,1,1,1,&toggle) && pressed);
    assert(la_banner_filter(&pressed,0,1,1,0,&toggle) && toggle);
    assert(!la_banner_filter(&pressed,1,0,1,0,&toggle));
    assert(!la_banner_filter(&pressed,0,1,1,0,&toggle) && !toggle);
    assert(la_banner_filter(&pressed,1,1,1,0,&toggle));
    assert(la_banner_filter(&pressed,0,0,1,0,&toggle) && !toggle);
    assert(!la_banner_filter(&pressed,1,1,0,0,&toggle));
    assert(!la_banner_filter(&pressed,0,1,1,0,&toggle) && !toggle);
    assert(la_banner_filter(&pressed,1,1,1,0,&toggle));
    assert(la_banner_filter(&pressed,0,1,0,0,&toggle) && !toggle);
    puts("PASS native banner gestures: remote bypass, mixed input, local click, drag cancellation, disabled state");
}
