/* Public RemoteDesktop + ScreenCast portal and PipeWire capture.
   This module owns no session/authentication policy and never enables input.
   Capture begins only when its caller starts an authenticated desktop session. */
#define _GNU_SOURCE
#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <pipewire/pipewire.h>
#include <spa/param/video/format-utils.h>
#include <spa/param/buffers.h>
#include <spa/buffer/meta.h>
#include <spa/pod/builder.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include "letsassist_wayland_input.h"

#define PORTAL "org.freedesktop.portal.Desktop"
#define DESKTOP "/org/freedesktop/portal/desktop"
#define REMOTE "org.freedesktop.portal.RemoteDesktop"
#define SCREEN "org.freedesktop.portal.ScreenCast"
typedef void (*FrameReady)(void *context);
typedef struct {
    pthread_t worker;
    pthread_mutex_t lock;
    GCancellable *cancel;
    GMainContext *main;
    GDBusConnection *bus;
    char *session,*parent;
    int stop,state;
    char error[256];
    uint32_t fps,node,devices,logical_width,logical_height;
    int32_t logical_left,logical_top;
    int logical_position_valid;
    int targeted;int32_t target_left,target_top;uint32_t target_width,target_height;
    int geometry_stale;
    struct pw_thread_loop *loop;
    struct pw_context *pwcontext;
    struct pw_core *core;
    struct pw_stream *stream;
    struct spa_hook stream_listener;
    struct spa_video_info_raw format;
    uint8_t *pixels;
    size_t bytes;
    uint64_t timestamp;
    uint32_t width,height;
    uint32_t expected_width,expected_height;
    int unread;
    FrameReady notify;
    void *notify_context;
    int clipboard_requested,clipboard_granted,clipboard_owner,clipboard_cached,clipboard_read_pending;
    uint64_t clipboard_revision;
    uint32_t clipboard_length;
    char clipboard_text[16385],clipboard_mime[64];
    guint clipboard_subscription;
    int cursor_requested,cursor_metadata,cursor_seen;
    uint32_t cursor_values[11],cursor_bytes;
    uint8_t cursor_pixels[96*96*4];
    LinuxInputState input;
} WaylandSession;
#include "letsassist_wayland_input.inc"
#include "letsassist_wayland_clipboard.inc"
#include "letsassist_wayland_cursor.inc"
typedef struct {int done;uint32_t code;GVariant *result;} PortalResponse;
static pthread_once_t pipewire_once=PTHREAD_ONCE_INIT;
static void initialize_pipewire(void){pw_init(NULL,NULL);}
static void fail(WaylandSession *s,const char *message){
    pthread_mutex_lock(&s->lock);
    if(s->state>=0){s->state=-1;g_strlcpy(s->error,message,sizeof(s->error));}
    if(s->notify)s->notify(s->notify_context);
    pthread_mutex_unlock(&s->lock);
}
static void response(GDBusConnection *bus,const char *sender,const char *path,
    const char *interface,const char *signal,GVariant *parameters,void *data){
    (void)bus;(void)sender;(void)path;(void)interface;(void)signal;
    PortalResponse *r=data;
    if(r->done)return;
    g_variant_get(parameters,"(u@a{sv})",&r->code,&r->result);r->done=1;
}
static void closed(GDBusConnection *bus,const char *sender,const char *path,
    const char *interface,const char *signal,GVariant *parameters,void *data){
    (void)bus;(void)sender;(void)path;(void)interface;(void)signal;(void)parameters;
    WaylandSession *s=data;g_atomic_int_set(&s->stop,1);
    pthread_mutex_lock(&s->lock);s->state=-2;pthread_mutex_unlock(&s->lock);
}
static void free_response(void *data){PortalResponse *r=data;if(r->result)g_variant_unref(r->result);g_free(r);}
static char *token(void){char *id=g_uuid_string_random();for(char *p=id;*p;p++)if(*p=='-')*p='_';return id;}
static void options(GVariantBuilder *b,char **handle){
    g_variant_builder_init(b,G_VARIANT_TYPE_VARDICT);*handle=token();
    char *value=g_strconcat("la_",*handle,NULL);
    g_variant_builder_add(b,"{sv}","handle_token",g_variant_new_string(value));
    g_free(*handle);*handle=value;
}
static GVariant *request(WaylandSession *s,const char *interface,const char *method,
    GVariant *arguments,const char *handle){
    pthread_mutex_lock(&s->lock);
    g_snprintf(s->error,sizeof(s->error),"Waiting for %s.%s",interface,method);
    pthread_mutex_unlock(&s->lock);
    const char *unique=g_dbus_connection_get_unique_name(s->bus);
    char *name=g_strdup(unique+1);for(char *p=name;*p;p++)if(*p=='.')*p='_';
    char *path=g_strdup_printf("/org/freedesktop/portal/desktop/request/%s/%s",name,handle);g_free(name);
    PortalResponse *r=g_new0(PortalResponse,1);GError *error=NULL;
    guint subscription=g_dbus_connection_signal_subscribe(s->bus,PORTAL,
        "org.freedesktop.portal.Request","Response",path,NULL,G_DBUS_SIGNAL_FLAGS_NONE,response,r,free_response);
    GVariant *reply=g_dbus_connection_call_sync(s->bus,PORTAL,DESKTOP,interface,method,
        arguments,G_VARIANT_TYPE("(o)"),G_DBUS_CALL_FLAGS_NONE,5000,s->cancel,&error);
    if(reply){
        const char *returned;g_variant_get(reply,"(&o)",&returned);
        if(strcmp(path,returned))fail(s,"Portal returned an unexpected request handle");
        else {
            gint64 deadline=g_get_monotonic_time()+120*G_USEC_PER_SEC;
            while(!r->done && !g_atomic_int_get(&s->stop) && g_get_monotonic_time()<deadline){
                while(g_main_context_iteration(s->main,FALSE)){}
                if(!r->done)g_usleep(10000);
            }
        }
        g_variant_unref(reply);
    }
    if(!r->done){
        g_dbus_connection_call(s->bus,PORTAL,path,"org.freedesktop.portal.Request","Close",NULL,
            NULL,G_DBUS_CALL_FLAGS_NONE,1000,NULL,NULL,NULL);
        fail(s,"Desktop permission request was cancelled or timed out");
    }else if(r->code!=0)fail(s,"Desktop permission was not granted by the system portal");
    if(error)g_error_free(error);
    GVariant *result=NULL;
    if(r->done && !r->code){result=r->result;r->result=NULL;}
    g_dbus_connection_signal_unsubscribe(s->bus,subscription);g_free(path);
    return result;
}
static int portal_properties(WaylandSession *s,const char *interface,uint32_t *version,uint32_t *capability,const char *name){
    GError *error=NULL;
    GVariant *reply=g_dbus_connection_call_sync(s->bus,PORTAL,DESKTOP,
        "org.freedesktop.DBus.Properties","GetAll",g_variant_new("(s)",interface),
        G_VARIANT_TYPE("(a{sv})"),G_DBUS_CALL_FLAGS_NONE,5000,s->cancel,&error);
    if(!reply){if(error)g_error_free(error);return 0;}
    GVariant *dict;g_variant_get(reply,"(@a{sv})",&dict);
    int ok=g_variant_lookup(dict,"version","u",version) && g_variant_lookup(dict,name,"u",capability);
    g_variant_unref(dict);g_variant_unref(reply);return ok;
}
static int select_monitor_stream(WaylandSession *s,GVariant *streams){
    unsigned matches=0;
    if(streams && g_variant_n_children(streams)<=64){
      for(gsize i=0;i<g_variant_n_children(streams);i++){
        GVariant *stream=g_variant_get_child_value(streams,i),*properties;uint32_t node;
        g_variant_get(stream,"(u@a{sv})",&node,&properties);
        int32_t left=0,top=0,width=0,height=0;
        int sized=g_variant_lookup(properties,"size","(ii)",&width,&height) && width>0 && height>0 && width<=32768 && height<=32768;
        int positioned=g_variant_lookup(properties,"position","(ii)",&left,&top);
        int chosen=s->targeted?(sized && positioned && left==s->target_left && top==s->target_top &&
            (uint32_t)width==s->target_width && (uint32_t)height==s->target_height):g_variant_n_children(streams)==1;
        if(chosen && matches++==0){
            s->node=node;s->logical_width=width;s->logical_height=height;
            s->logical_left=left;s->logical_top=top;s->logical_position_valid=positioned;
            const char *mapping=NULL;
            if(g_variant_lookup(properties,"mapping_id","&s",&mapping))s->input.mapping=g_strdup(mapping);
        }
        g_variant_unref(properties);g_variant_unref(stream);
      }
    }
    if(!s->node || matches!=1){fail(s,"The selected monitor was not uniquely authorized by the system screen-sharing dialog");return 0;}
    return 1;
}
static int authorize(WaylandSession *s){
    uint32_t version,devices,sources;GVariantBuilder b;char *handle;
    if(!portal_properties(s,REMOTE,&version,&devices,"AvailableDeviceTypes") || version<1 ||
       !portal_properties(s,SCREEN,&version,&sources,"AvailableSourceTypes") || !(sources&1)){
        fail(s,"The desktop does not expose the required remote desktop portals");return 0;
    }
    options(&b,&handle);char *session_token=token();
    char *session_value=g_strconcat("la_",session_token,NULL);g_free(session_token);
    g_variant_builder_add(&b,"{sv}","session_handle_token",g_variant_new_string(session_value));g_free(session_value);
    GVariant *r=request(s,REMOTE,"CreateSession",g_variant_new("(@a{sv})",g_variant_builder_end(&b)),handle);g_free(handle);
    if(!r)return 0;
    const char *session=NULL;
    if((g_variant_lookup(r,"session_handle","&o",&session) ||
        g_variant_lookup(r,"session_handle","&s",&session)) && g_variant_is_object_path(session))s->session=g_strdup(session);
    g_variant_unref(r);if(!s->session){fail(s,"Portal did not create a desktop session");return 0;}
    options(&b,&handle);g_variant_builder_add(&b,"{sv}","types",g_variant_new_uint32(devices&3));
    r=request(s,REMOTE,"SelectDevices",g_variant_new("(o@a{sv})",s->session,g_variant_builder_end(&b)),handle);g_free(handle);
    if(!r)return 0;g_variant_unref(r);
    options(&b,&handle);
    g_variant_builder_add(&b,"{sv}","types",g_variant_new_uint32(1));
    g_variant_builder_add(&b,"{sv}","multiple",g_variant_new_boolean(s->targeted));
    /* Metadata only when explicitly requested; otherwise retain embedded cursor. */
    uint32_t cursor_version,cursors;
    if(portal_properties(s,SCREEN,&cursor_version,&cursors,"AvailableCursorModes")){
        uint32_t mode=0;
        if(s->cursor_requested && (cursors&4)){mode=4;s->cursor_metadata=1;}
        else if(cursors&2)mode=2;
        if(mode)g_variant_builder_add(&b,"{sv}","cursor_mode",g_variant_new_uint32(mode));
    }
    r=request(s,SCREEN,"SelectSources",g_variant_new("(o@a{sv})",s->session,g_variant_builder_end(&b)),handle);g_free(handle);
    if(!r)return 0;g_variant_unref(r);
    if(s->clipboard_requested){
        GVariant *clip=clipboard_call(s,"RequestClipboard",g_variant_new("(o@a{sv})",s->session,empty_options()));
        if(!clip){fail(s,"The desktop clipboard portal is unavailable");return 0;}
        g_variant_unref(clip);
        s->clipboard_subscription=g_dbus_connection_signal_subscribe(s->bus,PORTAL,
            CLIPBOARD,NULL,DESKTOP,NULL,G_DBUS_SIGNAL_FLAGS_NONE,clipboard_signal,s,NULL);
    }
    options(&b,&handle);
    r=request(s,REMOTE,"Start",g_variant_new("(os@a{sv})",s->session,s->parent,g_variant_builder_end(&b)),handle);g_free(handle);
    if(!r)return 0;
    g_variant_lookup(r,"devices","u",&s->devices);
    gboolean clipboard_enabled=FALSE;g_variant_lookup(r,"clipboard_enabled","b",&clipboard_enabled);
    s->clipboard_granted=s->clipboard_requested && clipboard_enabled;
    s->clipboard_revision=1;
    GVariant *streams=g_variant_lookup_value(r,"streams",G_VARIANT_TYPE("a(ua{sv})"));
    int selected=select_monitor_stream(s,streams);
    if(streams)g_variant_unref(streams);g_variant_unref(r);
    if(!selected)return 0;
    return 1;
}
static void format_changed(void *data,uint32_t id,const struct spa_pod *param){
    WaylandSession *s=data;if(id!=SPA_PARAM_Format || !param)return;
    struct spa_video_info_raw format={0};
    if(spa_format_video_raw_parse(param,&format)<0 || !format.size.width || !format.size.height ||
       format.size.width>8192 || format.size.height>8192 ||
       (uint64_t)format.size.width*format.size.height>33554432){fail(s,"Invalid PipeWire video format");return;}
    pthread_mutex_lock(&s->lock);
    if(s->format.size.width && (s->format.size.width!=format.size.width || s->format.size.height!=format.size.height) &&
       (!s->expected_width || s->expected_width!=format.size.width || s->expected_height!=format.size.height)){
        s->geometry_stale=1;s->input.banner_valid=0;s->input.enabled=0;s->input.wanted=0;s->input.count=0;
    }
    s->format=format;pthread_mutex_unlock(&s->lock);
    uint8_t buffer[512];struct spa_pod_builder builder=SPA_POD_BUILDER_INIT(buffer,sizeof(buffer));
    const struct spa_pod *params[2];uint32_t count=1;
    params[0]=spa_pod_builder_add_object(&builder,SPA_TYPE_OBJECT_ParamBuffers,SPA_PARAM_Buffers,
        SPA_PARAM_BUFFERS_buffers,SPA_POD_CHOICE_RANGE_Int(4,2,8),
        SPA_PARAM_BUFFERS_dataType,SPA_POD_CHOICE_FLAGS_Int((1<<SPA_DATA_MemPtr)|(1<<SPA_DATA_MemFd)));
    if(s->cursor_metadata){
        params[count++]=spa_pod_builder_add_object(&builder,SPA_TYPE_OBJECT_ParamMeta,SPA_PARAM_Meta,
            SPA_PARAM_META_type,SPA_POD_Id(SPA_META_Cursor),
            SPA_PARAM_META_size,SPA_POD_CHOICE_RANGE_Int(
                sizeof(struct spa_meta_cursor)+sizeof(struct spa_meta_bitmap)+256*256*4,
                sizeof(struct spa_meta_cursor)+sizeof(struct spa_meta_bitmap),
                sizeof(struct spa_meta_cursor)+sizeof(struct spa_meta_bitmap)+512*512*4));
    }
    if(s->stream)pw_stream_update_params(s->stream,params,count);
}
static void stream_state(void *data,enum pw_stream_state old,enum pw_stream_state state,const char *error){
    (void)old;WaylandSession *s=data;
    if(state==PW_STREAM_STATE_ERROR){
        char detail[256];g_snprintf(detail,sizeof(detail),"PipeWire capture stream failed: %s",error?error:"unknown error");fail(s,detail);
    }
}
/* Called with the session lock held; also exercised with synthetic SPA buffers. */
static void consume_frame(WaylandSession *s,struct spa_buffer *buffer){
    if(s->state<0 || g_atomic_int_get(&s->stop))return;
    uint32_t w=s->format.size.width,h=s->format.size.height;enum spa_video_format format=s->format.format;
    if(s->expected_width && (w!=s->expected_width || h!=s->expected_height))return;
    update_cursor(s,spa_buffer_find_meta(buffer,SPA_META_Cursor),w,h);
    if(!w || !h || !buffer->n_datas || !buffer->datas[0].data || !buffer->datas[0].chunk)return;
    struct spa_data *plane=&buffer->datas[0];struct spa_chunk *chunk=plane->chunk;
    /* KWin sends cursor-only buffers with CORRUPTED pixel chunks: their
       storage still contains an older desktop image. Keep cursor metadata,
       but never publish those pixels as a new video frame. */
    if(chunk->flags & (SPA_CHUNK_FLAG_CORRUPTED | SPA_CHUNK_FLAG_EMPTY))return;
    int stride=chunk->stride;if(!stride)stride=w*4;
    if(stride<0 || (uint32_t)stride<w*4 || chunk->offset>plane->maxsize ||
       (uint64_t)stride*(h-1)+w*4>plane->maxsize-chunk->offset ||
       (uint64_t)stride*(h-1)+w*4>chunk->size ||
       (format!=SPA_VIDEO_FORMAT_BGRA && format!=SPA_VIDEO_FORMAT_BGRx &&
        format!=SPA_VIDEO_FORMAT_RGBA && format!=SPA_VIDEO_FORMAT_RGBx))return;
    size_t size=(size_t)w*h*4;
    if(size!=s->bytes){
        uint8_t *pixels=malloc(size);if(!pixels)return;
        if(s->pixels){explicit_bzero(s->pixels,s->bytes);free(s->pixels);}
        s->pixels=pixels;s->bytes=size;
    }
    const uint8_t *source=(const uint8_t *)plane->data+chunk->offset;
    for(uint32_t y=0;y<h;y++){
        uint8_t *out=s->pixels+(size_t)y*w*4;const uint8_t *in=source+(size_t)y*stride;
        if(format==SPA_VIDEO_FORMAT_BGRA || format==SPA_VIDEO_FORMAT_BGRx)memcpy(out,in,w*4);
        else for(uint32_t x=0;x<w;x++){out[x*4]=in[x*4+2];out[x*4+1]=in[x*4+1];out[x*4+2]=in[x*4];out[x*4+3]=255;}
    }
    s->width=w;s->height=h;s->timestamp=g_get_monotonic_time()/1000;s->unread=1;s->state=1;
    s->error[0]=0;
    if(s->notify)s->notify(s->notify_context);
}
static void process_frame(void *data){
    WaylandSession *s=data;struct pw_buffer *item,*latest=NULL;
    while((item=pw_stream_dequeue_buffer(s->stream))){
        if(latest)pw_stream_queue_buffer(s->stream,latest);latest=item;
    }
    if(!latest)return;
    struct spa_buffer *buffer=latest->buffer;
    pthread_mutex_lock(&s->lock);
    consume_frame(s,buffer);
    pthread_mutex_unlock(&s->lock);pw_stream_queue_buffer(s->stream,latest);
}
static const struct pw_stream_events events={PW_VERSION_STREAM_EVENTS,
    .state_changed=stream_state,.param_changed=format_changed,.process=process_frame};
static const struct spa_pod *capture_format(WaylandSession *s,struct spa_pod_builder *builder){
    return spa_pod_builder_add_object(builder,SPA_TYPE_OBJECT_Format,SPA_PARAM_EnumFormat,
        SPA_FORMAT_mediaType,SPA_POD_Id(SPA_MEDIA_TYPE_video),SPA_FORMAT_mediaSubtype,SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
        SPA_FORMAT_VIDEO_format,SPA_POD_CHOICE_ENUM_Id(4,SPA_VIDEO_FORMAT_BGRA,SPA_VIDEO_FORMAT_BGRx,SPA_VIDEO_FORMAT_RGBA,SPA_VIDEO_FORMAT_RGBx),
        SPA_FORMAT_VIDEO_size,SPA_POD_CHOICE_RANGE_Rectangle(&SPA_RECTANGLE(1920,1080),&SPA_RECTANGLE(1,1),&SPA_RECTANGLE(8192,8192)),
        SPA_FORMAT_VIDEO_framerate,SPA_POD_CHOICE_RANGE_Fraction(&SPA_FRACTION(0,1),&SPA_FRACTION(0,1),&SPA_FRACTION(s->fps,1)),
        SPA_FORMAT_VIDEO_maxFramerate,SPA_POD_CHOICE_RANGE_Fraction(&SPA_FRACTION(s->fps,1),&SPA_FRACTION(0,1),&SPA_FRACTION(s->fps,1)));
}
static int start_pipewire(WaylandSession *s){
    GUnixFDList *fds=NULL;GError *error=NULL;int index;
    GVariantBuilder options;g_variant_builder_init(&options,G_VARIANT_TYPE_VARDICT);
    GVariant *reply=g_dbus_connection_call_with_unix_fd_list_sync(s->bus,PORTAL,DESKTOP,SCREEN,
        "OpenPipeWireRemote",g_variant_new("(o@a{sv})",s->session,g_variant_builder_end(&options)),
        G_VARIANT_TYPE("(h)"),G_DBUS_CALL_FLAGS_NONE,5000,NULL,&fds,s->cancel,&error);
    if(!reply){if(error)g_error_free(error);return 0;}
    g_variant_get(reply,"(h)",&index);g_variant_unref(reply);
    int fd=g_unix_fd_list_get(fds,index,&error);g_object_unref(fds);
    if(fd<0){if(error)g_error_free(error);return 0;}
    pthread_once(&pipewire_once,initialize_pipewire);
    s->loop=pw_thread_loop_new("LetsAssist capture",NULL);
    if(!s->loop){close(fd);return 0;}
    s->pwcontext=pw_context_new(pw_thread_loop_get_loop(s->loop),NULL,0);
    if(!s->pwcontext){close(fd);return 0;}
    s->core=pw_context_connect_fd(s->pwcontext,fd,NULL,0);
    if(!s->core)return 0;
    s->stream=pw_stream_new(s->core,"LetsAssist screen",pw_properties_new(
        PW_KEY_MEDIA_TYPE,"Video",PW_KEY_MEDIA_CATEGORY,"Capture",PW_KEY_MEDIA_ROLE,"Screen",NULL));
    if(!s->stream)return 0;
    pw_stream_add_listener(s->stream,&s->stream_listener,&events,s);
    uint8_t buffer[1024];struct spa_pod_builder builder=SPA_POD_BUILDER_INIT(buffer,sizeof(buffer));
    const struct spa_pod *params[1];
    params[0]=capture_format(s,&builder);
    if(pw_stream_connect(s->stream,PW_DIRECTION_INPUT,s->node,PW_STREAM_FLAG_AUTOCONNECT|PW_STREAM_FLAG_MAP_BUFFERS,params,1)<0)return 0;
    return pw_thread_loop_start(s->loop)>=0;
}
static void *worker(void *data){
    WaylandSession *s=data;s->main=g_main_context_new();g_main_context_push_thread_default(s->main);
    GError *error=NULL;s->bus=g_bus_get_sync(G_BUS_TYPE_SESSION,s->cancel,&error);guint subscription=0;
    if(!s->bus){if(error)g_error_free(error);fail(s,"Cannot connect to desktop session bus");goto done;}
    if(!authorize(s))goto done;
    subscription=g_dbus_connection_signal_subscribe(s->bus,PORTAL,"org.freedesktop.portal.Session",
        "Closed",s->session,NULL,G_DBUS_SIGNAL_FLAGS_NONE,closed,s,NULL);
    if(!start_pipewire(s)){fail(s,"Cannot connect to the granted PipeWire stream");goto done;}
    start_input(s);
    while(!g_atomic_int_get(&s->stop)){
        while(g_main_context_iteration(s->main,FALSE)){}
        process_input(s);process_clipboard(s);
        pthread_mutex_lock(&s->lock);int failed=s->state<0;pthread_mutex_unlock(&s->lock);
        if(failed)break;g_usleep(10000);
    }
done:
    stop_input(s);
    pthread_mutex_lock(&s->lock);s->clipboard_granted=0;s->clipboard_owner=0;
    explicit_bzero(s->clipboard_text,sizeof(s->clipboard_text));s->clipboard_length=0;
    pthread_mutex_unlock(&s->lock);
    if(s->loop)pw_thread_loop_stop(s->loop);
    if(s->stream)pw_stream_destroy(s->stream);
    if(s->core)pw_core_disconnect(s->core);
    if(s->pwcontext)pw_context_destroy(s->pwcontext);
    if(s->loop)pw_thread_loop_destroy(s->loop);
    if(s->bus){
        if(subscription)g_dbus_connection_signal_unsubscribe(s->bus,subscription);
        if(s->clipboard_subscription)g_dbus_connection_signal_unsubscribe(s->bus,s->clipboard_subscription);
        if(s->session){GVariant *reply=g_dbus_connection_call_sync(s->bus,PORTAL,s->session,
            "org.freedesktop.portal.Session","Close",NULL,NULL,G_DBUS_CALL_FLAGS_NONE,1500,NULL,NULL);if(reply)g_variant_unref(reply);}
    }
    g_main_context_pop_thread_default(s->main);g_main_context_unref(s->main);
    g_atomic_int_set(&s->stop,1);return NULL;
}
uint32_t la_wayland_abi(void){return 1;}
int la_wayland_geometry(void *handle,int32_t *left,int32_t *top,uint32_t *width,uint32_t *height){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);
    int valid=s->state==1 && !s->geometry_stale && s->logical_position_valid && s->logical_width && s->logical_height;
    if(valid){*left=s->logical_left;*top=s->logical_top;*width=s->logical_width;*height=s->logical_height;}
    pthread_mutex_unlock(&s->lock);return valid?0:-1;
}
uint32_t la_wayland_cursor_status(void *handle){WaylandSession *s=handle;pthread_mutex_lock(&s->lock);
    uint32_t result=(s->cursor_requested?1:0)|(s->cursor_metadata?2:0)|(s->cursor_seen?4:0);pthread_mutex_unlock(&s->lock);return result;}
int la_wayland_update_geometry(void *handle,int32_t left,int32_t top,uint32_t width,uint32_t height,uint32_t pixels_w,uint32_t pixels_h){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);
    int status=0;
    if(s->state!=1)status=-ENOTCONN;
    else if(!s->logical_position_valid)status=-ENODEV;
    else if(s->input.enabled || s->input.wanted)status=-EBUSY;
    else if(s->input.applied<s->input.generation)status=-EAGAIN;
    else if(!width || !height || width>32768 || height>32768 ||
        !pixels_w || !pixels_h || pixels_w>8192 || pixels_h>8192 || (uint64_t)pixels_w*pixels_h>33554432){
        status=-EINVAL;
    }
    if(status){pthread_mutex_unlock(&s->lock);return status;}
    s->logical_left=left;s->logical_top=top;s->logical_width=width;s->logical_height=height;
    s->geometry_stale=0;
    s->expected_width=pixels_w;s->expected_height=pixels_h;s->unread=0;
    s->input.banner_valid=0;s->input.pointer_known=0;s->input.pointer_prediction=0;
    pthread_mutex_unlock(&s->lock);return 0;
}
static void *open_desktop(const char *parent,uint32_t fps,uint32_t flags,int targeted,int32_t left,int32_t top,uint32_t width,uint32_t height){
    if(flags&~7u)return NULL;
    if(targeted && (!width || !height || width>32768 || height>32768))return NULL;
    if(!fps || fps>60)return NULL;
    WaylandSession *s=calloc(1,sizeof(*s));if(!s)return NULL;
    s->clipboard_requested=(flags&1)!=0;s->cursor_requested=(flags&2)!=0;s->input.notify_relative=(flags&4)!=0;
    s->targeted=targeted;s->target_left=left;s->target_top=top;s->target_width=width;s->target_height=height;
    pthread_mutex_init(&s->lock,NULL);s->parent=g_strdup(parent?parent:"");s->fps=fps;s->cancel=g_cancellable_new();
    pthread_cond_init(&s->input.condition,NULL);
    if(pthread_create(&s->worker,NULL,worker,s)){g_object_unref(s->cancel);g_free(s->parent);pthread_cond_destroy(&s->input.condition);pthread_mutex_destroy(&s->lock);free(s);return NULL;}
    return s;
}
void *la_wayland_open_features(const char *parent,uint32_t fps,uint32_t flags){return open_desktop(parent,fps,flags,0,0,0,0,0);}
void *la_wayland_open_monitor(const char *parent,uint32_t fps,uint32_t flags,int32_t left,int32_t top,uint32_t width,uint32_t height){return open_desktop(parent,fps,flags,1,left,top,width,height);}
void *la_wayland_open(const char *parent,uint32_t fps){return la_wayland_open_features(parent,fps,0);}
int la_wayland_state(void *handle,char *error,uint32_t capacity){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);int state=s->state;
    if(error && capacity)g_strlcpy(error,s->error,capacity);pthread_mutex_unlock(&s->lock);return state;
}
int64_t la_wayland_frame(void *handle,void *pixels,uint64_t capacity,uint32_t *w,uint32_t *h,uint64_t *timestamp){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);int64_t result=0;
    if(s->state<0)result=-1;
    else if(s->unread){
        result=s->bytes;*w=s->width;*h=s->height;*timestamp=s->timestamp;
        if(pixels && capacity>=s->bytes){memcpy(pixels,s->pixels,s->bytes);s->unread=0;}
    }
    pthread_mutex_unlock(&s->lock);return result;
}
int la_wayland_notify(void *handle,FrameReady notify,void *context){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);s->notify=notify;s->notify_context=context;pthread_mutex_unlock(&s->lock);return 0;
}
void la_wayland_close(void *handle){
    WaylandSession *s=handle;if(!s)return;
    g_atomic_int_set(&s->stop,1);g_cancellable_cancel(s->cancel);pthread_join(s->worker,NULL);
    if(s->bus)g_object_unref(s->bus);
    if(s->pixels){explicit_bzero(s->pixels,s->bytes);free(s->pixels);}
    explicit_bzero(s->clipboard_text,sizeof(s->clipboard_text));explicit_bzero(s->cursor_pixels,sizeof(s->cursor_pixels));
    g_object_unref(s->cancel);g_free(s->session);g_free(s->parent);g_free(s->input.mapping);
    pthread_cond_destroy(&s->input.condition);pthread_mutex_destroy(&s->lock);free(s);
}
