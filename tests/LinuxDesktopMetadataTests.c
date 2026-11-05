/* Production metadata parser on synthetic buffers: no desktop access. */
#include "../native/linux/letsassist_wayland.c"
#include <assert.h>
#include <stdio.h>
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-parameter"
#include <spa/pod/filter.h>
#pragma GCC diagnostic pop
static void variable_refresh_test(void){
 WaylandSession session={.fps=60};
 uint8_t a[1024],b[1024],c[2048];
 struct spa_pod_builder consumer_builder=SPA_POD_BUILDER_INIT(a,sizeof(a));
 const struct spa_pod *consumer=capture_format(&session,&consumer_builder);
 for(unsigned refresh=30;refresh<=60;refresh+=refresh==30?29:1){
  struct spa_pod_builder producer_builder=SPA_POD_BUILDER_INIT(b,sizeof(b));
  const struct spa_pod *producer=spa_pod_builder_add_object(&producer_builder,SPA_TYPE_OBJECT_Format,SPA_PARAM_EnumFormat,
   SPA_FORMAT_mediaType,SPA_POD_Id(SPA_MEDIA_TYPE_video),SPA_FORMAT_mediaSubtype,SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
   SPA_FORMAT_VIDEO_format,SPA_POD_Id(SPA_VIDEO_FORMAT_BGRx),SPA_FORMAT_VIDEO_size,SPA_POD_Rectangle(&SPA_RECTANGLE(1600,900)),
   SPA_FORMAT_VIDEO_framerate,SPA_POD_Fraction(&SPA_FRACTION(0,1)),SPA_FORMAT_VIDEO_maxFramerate,
   SPA_POD_CHOICE_RANGE_Fraction(&SPA_FRACTION(refresh,1),&SPA_FRACTION(0,1),&SPA_FRACTION(refresh,1)));
  struct spa_pod_builder filtered_builder=SPA_POD_BUILDER_INIT(c,sizeof(c));struct spa_pod *filtered=NULL;
  assert(spa_pod_filter(&filtered_builder,&filtered,consumer,producer)==0);spa_pod_fixate(filtered);
  struct spa_video_info_raw info={0};assert(spa_format_video_raw_parse(filtered,&info)>=0);
  assert(info.size.width==1600 && info.size.height==900 && info.max_framerate.denom &&
    info.max_framerate.num && info.max_framerate.num<=refresh*info.max_framerate.denom);
 }
}
static void set_format(WaylandSession *s,uint32_t w,uint32_t h){
 uint8_t bytes[512];struct spa_pod_builder builder=SPA_POD_BUILDER_INIT(bytes,sizeof(bytes));
 const struct spa_pod *format=spa_pod_builder_add_object(&builder,SPA_TYPE_OBJECT_Format,SPA_PARAM_Format,
 SPA_FORMAT_mediaType,SPA_POD_Id(SPA_MEDIA_TYPE_video),SPA_FORMAT_mediaSubtype,SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
 SPA_FORMAT_VIDEO_format,SPA_POD_Id(SPA_VIDEO_FORMAT_BGRA),SPA_FORMAT_VIDEO_size,SPA_POD_Rectangle(&SPA_RECTANGLE(w,h)));
 format_changed(s,SPA_PARAM_Format,format);
}
static GVariant *monitor_streams(int duplicate){
 GVariantBuilder streams;g_variant_builder_init(&streams,G_VARIANT_TYPE("a(ua{sv})"));
 for(unsigned i=0;i<(duplicate?3:2);i++){
  GVariantBuilder props;g_variant_builder_init(&props,G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&props,"{sv}","size",g_variant_new("(ii)",1536,960));
  g_variant_builder_add(&props,"{sv}","position",g_variant_new("(ii)",i?0:-1536,0));
  g_variant_builder_add(&props,"{sv}","mapping_id",g_variant_new_string(i?"chosen":"other"));
  g_variant_builder_add(&streams,"(u@a{sv})",100+i,g_variant_builder_end(&props));
 }
 return g_variant_ref_sink(g_variant_builder_end(&streams));
}
static void monitor_selection_test(void){
 WaylandSession s={0};pthread_mutex_init(&s.lock,NULL);s.targeted=1;s.target_width=1536;s.target_height=960;
 GVariant *streams=monitor_streams(0);assert(select_monitor_stream(&s,streams));
 assert(s.node==101 && s.logical_left==0 && s.logical_width==1536 && !strcmp(s.input.mapping,"chosen"));
 g_free(s.input.mapping);s.input.mapping=NULL;s.node=0;s.target_left=99;
 assert(!select_monitor_stream(&s,streams));g_variant_unref(streams);
 s.node=0;s.target_left=0;streams=monitor_streams(1);
 assert(!select_monitor_stream(&s,streams));g_free(s.input.mapping);g_variant_unref(streams);
 pthread_mutex_destroy(&s.lock);
}
static void cursor_only_frame_test(void){
 WaylandSession s={0};s.state=1;s.cursor_metadata=1;
 s.format.size=SPA_RECTANGLE(2,2);s.format.format=SPA_VIDEO_FORMAT_BGRA;
 uint8_t pixels[16]={1};struct spa_chunk chunk={.size=16,.stride=8};
 struct spa_data plane={.data=pixels,.maxsize=16,.chunk=&chunk};
 struct spa_meta_cursor cursor={.id=1};
 struct spa_meta meta={.type=SPA_META_Cursor,.size=sizeof(cursor),.data=&cursor};
 struct spa_buffer buffer={.n_datas=1,.datas=&plane,.n_metas=1,.metas=&meta};
 consume_frame(&s,&buffer);assert(s.unread && s.pixels[0]==1);
 s.unread=0;uint64_t timestamp=s.timestamp;pixels[0]=99;cursor.position.x=1;
 chunk.flags=SPA_CHUNK_FLAG_CORRUPTED;consume_frame(&s,&buffer);
 assert(!s.unread && s.pixels[0]==1 && s.timestamp==timestamp);
 assert(s.cursor_values[1]==65535); /* Cursor still advances without stale video. */
 chunk.flags=SPA_CHUNK_FLAG_EMPTY;consume_frame(&s,&buffer);
 assert(!s.unread && s.pixels[0]==1 && s.timestamp==timestamp);
 chunk.flags=0;consume_frame(&s,&buffer);assert(s.unread && s.pixels[0]==99);
 free(s.pixels);
}
int main(void){
 cursor_only_frame_test();
 variable_refresh_test();
 monitor_selection_test();
 WaylandSession s={0};pthread_mutex_init(&s.lock,NULL);s.state=1;s.logical_position_valid=1;s.cursor_metadata=1;
 set_format(&s,1920,1200);assert(!s.geometry_stale);
 s.input.enabled=1;assert(la_wayland_update_geometry(&s,0,0,1280,720,1600,900)==-EBUSY);s.input.enabled=0;
 assert(!la_wayland_update_geometry(&s,100,200,1280,720,1600,900));assert(!s.input.banner_valid);
 assert(!la_wayland_banner_rect(&s,10,8,200,28));set_format(&s,1600,900);
 assert(!s.geometry_stale && s.input.banner_valid); /* Expected native mode transition. */
 set_format(&s,1920,1200);assert(s.geometry_stale && !s.input.banner_valid && !s.input.enabled);
 int32_t l,t;uint32_t w,h;assert(la_wayland_geometry(&s,&l,&t,&w,&h)<0);
 assert(!la_wayland_update_geometry(&s,0,0,1536,960,1920,1200));assert(!la_wayland_geometry(&s,&l,&t,&w,&h));
 assert(w==1536 && h==960);
 size_t size=sizeof(struct spa_meta_cursor)+sizeof(struct spa_meta_bitmap)+128*64*4;
 uint8_t *bytes=calloc(1,size);assert(bytes);struct spa_meta_cursor *cursor=(void *)bytes;
 cursor->id=1;cursor->position.x=1919;cursor->position.y=1199;cursor->hotspot.x=127;cursor->hotspot.y=63;
 cursor->bitmap_offset=sizeof(*cursor);struct spa_meta_bitmap *bitmap=(void *)(bytes+cursor->bitmap_offset);
 bitmap->format=SPA_VIDEO_FORMAT_RGBA;bitmap->size=SPA_RECTANGLE(128,64);bitmap->stride=512;bitmap->offset=sizeof(*bitmap);
 uint8_t *pixels=(void *)((uint8_t *)bitmap+bitmap->offset);
 for(size_t i=0;i<128*64;i++){pixels[i*4]=64;pixels[i*4+3]=128;}
 struct spa_meta meta={.type=SPA_META_Cursor,.size=size,.data=bytes};
 update_cursor(&s,&meta,1920,1200);assert(s.cursor_values[0] && s.cursor_values[1]==65535 && s.cursor_values[2]==65535);
 assert(s.cursor_values[3]==128 && s.cursor_values[4]==64 && s.cursor_values[7]==96 && s.cursor_values[8]==48);
 assert(s.cursor_values[9]==95 && s.cursor_values[10]==47);assert(s.cursor_pixels[2]==128 && s.cursor_pixels[3]==128 && !s.cursor_pixels[0]);
 uint32_t values[11];uint8_t copy[96*96*4];assert(la_wayland_cursor(&s,values,copy,1)==-ENOBUFS);
 assert(la_wayland_cursor(&s,values,copy,sizeof(copy))==1 && values[0]);
 cursor->bitmap_offset=0;cursor->position.x=0;cursor->position.y=0;update_cursor(&s,&meta,1920,1200);
 assert(!s.cursor_values[1] && !s.cursor_values[2] && s.cursor_bytes==96*48*4);
 cursor->id=0;update_cursor(&s,&meta,1920,1200);assert(!s.cursor_values[0]);
 cursor->id=1;cursor->bitmap_offset=size-1;update_cursor(&s,&meta,1920,1200);assert(!s.cursor_bytes && !s.cursor_values[0]);
 cursor->bitmap_offset=sizeof(*cursor);bitmap->stride=1;update_cursor(&s,&meta,1920,1200);assert(!s.cursor_bytes);
 s.state=-2;assert(!la_wayland_cursor(&s,values,copy,sizeof(copy)));
 free(bytes);pthread_mutex_destroy(&s.lock);
 puts("PASS selected monitor: exact node/mapping, missing and ambiguous grants rejected; desktop metadata: controlled geometry changes, stale-input revocation, cursor positions/hide/cache, premultiplied RGBA, bounds and wire-size downsampling");
 return 0;
}
