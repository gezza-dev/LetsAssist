/* PipeWire cursor metadata for the validated KWin producer. Called under lock.
   KWin 6.7.5 supplies premultiplied RGBA; the shared cursor wire is straight BGRA. */
static int update_cursor(WaylandSession *s,const struct spa_meta *meta,uint32_t width,uint32_t height){
    if(!s->cursor_metadata || !meta || !meta->data || meta->size<sizeof(struct spa_meta_cursor) || width<2 || height<2)return 0;
    struct spa_meta_cursor cursor_value;memcpy(&cursor_value,meta->data,sizeof(cursor_value));
    uint32_t visible=s->cursor_values[0],old_x=s->cursor_values[1],old_y=s->cursor_values[2];
    const struct spa_meta_cursor *cursor=&cursor_value;s->cursor_seen=1;
    if(!cursor->id){s->cursor_values[0]=0;return visible!=0;} /* KWin uses id=0 for hidden/outside. */
    int x=cursor->position.x,y=cursor->position.y;
    s->cursor_values[0]=x>=0 && y>=0 && (uint32_t)x<width && (uint32_t)y<height;
    if(x<0)x=0;if(y<0)y=0;if((uint32_t)x>=width)x=width-1;if((uint32_t)y>=height)y=height-1;
    s->cursor_values[1]=(uint64_t)x*65535/(width-1);s->cursor_values[2]=(uint64_t)y*65535/(height-1);
    int changed=visible!=s->cursor_values[0] || old_x!=s->cursor_values[1] || old_y!=s->cursor_values[2];
    if(!cursor->bitmap_offset)return changed;
    uint32_t offset=cursor->bitmap_offset;
    if(offset<sizeof(*cursor) || offset>meta->size || meta->size-offset<sizeof(struct spa_meta_bitmap))goto invalid;
    const uint8_t *bitmap_base=(const uint8_t *)meta->data+offset;
    struct spa_meta_bitmap bitmap_value;memcpy(&bitmap_value,bitmap_base,sizeof(bitmap_value));
    const struct spa_meta_bitmap *bitmap=&bitmap_value;
    if(!bitmap->format)return changed;
    if(!bitmap->offset){s->cursor_values[0]=0;return visible!=0;}
    uint32_t w=bitmap->size.width,h=bitmap->size.height;
    if(!w || !h || w>512 || h>512 || bitmap->stride<0 || (uint32_t)bitmap->stride<w*4 ||
        bitmap->offset<sizeof(*bitmap) || bitmap->offset>meta->size-offset ||
        (uint64_t)bitmap->stride*(h-1)+w*4>meta->size-offset-bitmap->offset ||
        (bitmap->format!=SPA_VIDEO_FORMAT_RGBA && bitmap->format!=SPA_VIDEO_FORMAT_BGRA))goto invalid;
    uint32_t iw=w,ih=h;
    if(iw>96 || ih>96){if(w>=h){iw=96;ih=(uint64_t)h*96/w;if(!ih)ih=1;}else{ih=96;iw=(uint64_t)w*96/h;if(!iw)iw=1;}}
    uint32_t hx=cursor->hotspot.x<0?0:(uint32_t)cursor->hotspot.x,hy=cursor->hotspot.y<0?0:(uint32_t)cursor->hotspot.y;
    if(hx>=w)hx=w-1;if(hy>=h)hy=h-1;
    const uint8_t *bytes=bitmap_base+bitmap->offset;
    for(uint32_t yy=0;yy<ih;yy++)for(uint32_t xx=0;xx<iw;xx++){
        const uint8_t *p=bytes+(size_t)(yy*h/ih)*bitmap->stride+(xx*w/iw)*4;
        uint8_t *out=&s->cursor_pixels[(yy*iw+xx)*4];unsigned a=p[3];
        for(unsigned c=0;c<3;c++){
            unsigned value=p[bitmap->format==SPA_VIDEO_FORMAT_RGBA?2-c:c];
            value=a?(value*255+a/2)/a:0;out[c]=value>255?255:value;
        }
        out[3]=a;
    }
    s->cursor_values[3]=w;s->cursor_values[4]=h;s->cursor_values[5]=hx;s->cursor_values[6]=hy;
    s->cursor_values[7]=iw;s->cursor_values[8]=ih;s->cursor_values[9]=(uint64_t)hx*iw/w;s->cursor_values[10]=(uint64_t)hy*ih/h;
    s->cursor_bytes=iw*ih*4;return 1;
invalid:
    s->cursor_values[0]=0;s->cursor_bytes=0;memset(s->cursor_values+3,0,8*sizeof(uint32_t));
    return changed || visible!=0;
}
int la_wayland_cursor(void *handle,uint32_t *values,void *pixels,uint32_t capacity){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);int result=0;
    if(s->state==1 && s->cursor_metadata && s->cursor_seen){
        if(capacity<s->cursor_bytes)result=-ENOBUFS;
        else {memcpy(values,s->cursor_values,sizeof(s->cursor_values));if(!s->cursor_bytes)values[0]=0;if(s->cursor_bytes)memcpy(pixels,s->cursor_pixels,s->cursor_bytes);result=1;}
    }
    pthread_mutex_unlock(&s->lock);return result;
}
