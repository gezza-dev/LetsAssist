#include "letsassist_hid_evdev.h"
#include <errno.h>
static GVariant *empty_options(void){return g_variant_new_array(G_VARIANT_TYPE("{sv}"),NULL,0);}
static int portal_input(WaylandSession *s,const char *method,GVariant *parameters){
    /* Keep the selected Notify backend ordered and bounded, including button
       releases. Sending without a reply only acknowledges the local D-Bus
       queue and hides a rejected release from held-button bookkeeping. */
    GError *error=NULL;
    GVariant *reply=g_dbus_connection_call_sync(s->bus,PORTAL,DESKTOP,REMOTE,method,
        parameters,G_VARIANT_TYPE_UNIT,G_DBUS_CALL_FLAGS_NONE,250,s->cancel,&error);
    if(!reply){
        char *remote=error?g_dbus_error_get_remote_error(error):NULL;
        g_snprintf(s->error,sizeof(s->error),"%s failed (domain=%s code=%d remote=%s)",method,
            error?g_quark_to_string(error->domain):"unknown",error?error->code:0,remote?remote:"none");
        if(!strcmp(method,"NotifyPointerMotionAbsolute"))
            g_snprintf(s->error,sizeof(s->error),"Pointer absolute refused: %.110s; portal=%ux%u frame=%ux%u expected=%ux%u",
                error?error->message:"unknown",s->logical_width,s->logical_height,
                s->format.size.width,s->format.size.height,s->expected_width,s->expected_height);
        g_free(remote);if(error)g_error_free(error);return -EIO;
    }
    g_variant_unref(reply);return 0;
}
static struct ei_region *input_region(WaylandSession *s,struct ei_device *device){
    struct ei_region *region;
    for(size_t i=0;(region=ei_device_get_region(device,i));i++){
        const char *mapping=ei_region_get_mapping_id(region);
        if(s->input.mapping && mapping && !strcmp(s->input.mapping,mapping))return region;
    }
    /* Without a mapping ID, a single region can be paired with a single
       granted stream only if its logical size matches the portal metadata. */
    region=ei_device_get_region(device,0);
    if(region && !ei_device_get_region(device,1) &&
       ei_region_get_width(region)==s->logical_width &&
       ei_region_get_height(region)==s->logical_height)return region;
    return NULL;
}
static int input_device(WaylandSession *s,enum ei_device_capability capability){
    for(unsigned i=0;i<16;i++){
        LinuxEIDevice *d=&s->input.devices[i];
        if(d->device && d->resumed && ei_device_has_capability(d->device,capability) &&
           (capability!=EI_DEVICE_CAP_POINTER_ABSOLUTE || input_region(s,d->device)))return (int)i;
    }
    return -1;
}
static void update_input_capabilities(WaylandSession *s){
    LinuxInputState *in=&s->input;uint32_t caps=0;
    if(in->mode==1){
        if(input_device(s,EI_DEVICE_CAP_POINTER_ABSOLUTE)>=0)caps|=1;
        if(input_device(s,EI_DEVICE_CAP_BUTTON)>=0)caps|=2;
        if(input_device(s,EI_DEVICE_CAP_SCROLL)>=0)caps|=4;
        if(input_device(s,EI_DEVICE_CAP_KEYBOARD)>=0)caps|=8;
    }else if(in->mode==2){
        if((s->devices&2) && s->logical_width && s->logical_height)caps|=7;
        if(s->devices&1)caps|=8;
    }
    if(in->mode==2 && (s->devices&1))caps|=16; /* Notify and EIS cannot be mixed. */
    in->capabilities=caps;
}
static int input_key(WaylandSession *s,unsigned key,int pressed,int device){
    if(s->input.mode==1){
        struct ei_device *d=s->input.devices[device].device;
        ei_device_keyboard_key(d,key,pressed);ei_device_frame(d,ei_now(s->input.ei));
        return 0;
    }else return portal_input(s,"NotifyKeyboardKeycode",g_variant_new("(o@a{sv}iu)",s->session,empty_options(),(int32_t)key,(uint32_t)pressed));
}
static const uint32_t input_buttons[5]={BTN_LEFT,BTN_RIGHT,BTN_MIDDLE,BTN_SIDE,BTN_EXTRA};
static int input_button(WaylandSession *s,unsigned button,int pressed,int device){
    if(s->input.mode==1){
        struct ei_device *d=s->input.devices[device].device;
        ei_device_button_button(d,input_buttons[button],pressed);ei_device_frame(d,ei_now(s->input.ei));return 0;
    }else return portal_input(s,"NotifyPointerButton",g_variant_new("(o@a{sv}iu)",s->session,empty_options(),(int32_t)input_buttons[button],(uint32_t)pressed));
}
static void release_input(WaylandSession *s){
    LinuxInputState *in=&s->input;in->pointer_prediction=0;
    if(in->text_keysym && in->mode==2){
        if(!portal_input(s,"NotifyKeyboardKeysym",g_variant_new("(o@a{sv}iu)",s->session,empty_options(),(int32_t)in->text_keysym,0u)))in->text_keysym=0;
    }
    for(unsigned key=0;key<KEY_CNT;key++)if(in->keys[key]){
        int index=in->keys[key]-1;
        if(in->mode==2 || (in->devices[index].device && in->devices[index].resumed && in->devices[index].emulating)){
            if(input_key(s,key,0,index)<0)break;
            in->keys[key]=0;
        }
    }
    for(unsigned button=0;button<5;button++)if(in->buttons[button]){
        int index=in->buttons[button]-1;
        if(in->mode==2 || (in->devices[index].device && in->devices[index].resumed && in->devices[index].emulating)){
            if(input_button(s,button,0,index)<0)break;
            in->buttons[button]=0;
        }
    }
    for(unsigned i=0;i<16;i++)if(in->devices[i].device && in->devices[i].emulating && in->devices[i].resumed){
        ei_device_stop_emulating(in->devices[i].device);in->devices[i].emulating=0;
    }
    in->count=0;in->enabled=0;in->pointer_known=0;memset(in->logical_buttons,0,sizeof(in->logical_buttons));
}
static void dispatch_eis(WaylandSession *s){
    LinuxInputState *in=&s->input;if(in->mode!=1 || !in->ei)return;
    ei_dispatch(in->ei);struct ei_event *event;
    while((event=ei_get_event(in->ei))){
        enum ei_event_type type=ei_event_get_type(event);
        #ifdef LETSASSIST_INPUT_TEST_TRACE
        fprintf(stderr,"EI lifecycle %d\n",type);
        #endif
        struct ei_device *device=ei_event_get_device(event);
        if(type==EI_EVENT_SEAT_ADDED)ei_seat_bind_capabilities(ei_event_get_seat(event),
            EI_DEVICE_CAP_POINTER_ABSOLUTE,EI_DEVICE_CAP_BUTTON,EI_DEVICE_CAP_SCROLL,EI_DEVICE_CAP_KEYBOARD,NULL);
        if(type==EI_EVENT_DEVICE_ADDED){
            unsigned i;for(i=0;i<16;i++)if(!in->devices[i].device){in->devices[i].device=ei_device_ref(device);break;}
            if(i==16)ei_device_close(device);
        }
        for(unsigned i=0;i<16;i++)if(device && in->devices[i].device==device){
            if(type==EI_EVENT_DEVICE_RESUMED){
                in->devices[i].resumed=1;
                if(!in->wanted && in->devices[i].emulating)release_input(s);
            }
            if(type==EI_EVENT_DEVICE_PAUSED){in->devices[i].resumed=0;in->wanted=0;in->enabled=0;in->count=0;}
            if(type==EI_EVENT_DEVICE_REMOVED){
                for(unsigned k=0;k<KEY_CNT;k++)if(in->keys[k]==i+1)in->keys[k]=0;
                for(unsigned b=0;b<5;b++)if(in->buttons[b]==i+1)in->buttons[b]=0;
                ei_device_unref(device);memset(&in->devices[i],0,sizeof(in->devices[i]));
                in->wanted=0;in->enabled=0;in->count=0;
            }
        }
        if(type==EI_EVENT_DISCONNECT){in->mode=0;in->wanted=0;in->enabled=0;in->count=0;}
        ei_event_unref(event);
    }
    update_input_capabilities(s);
}
static int inject_event(WaylandSession *s,const LinuxInputEvent *e){
    LinuxInputState *in=&s->input;int device=0;
    if(e->kind==1){
        if(in->mode==1){
            device=input_device(s,EI_DEVICE_CAP_POINTER_ABSOLUTE);if(device<0)return -ENODEV;
            struct ei_device *d=in->devices[device].device;struct ei_region *r=input_region(s,d);
            double x=ei_region_get_x(r)+(double)e->x*(ei_region_get_width(r)-1)/65535.0;
            double y=ei_region_get_y(r)+(double)e->y*(ei_region_get_height(r)-1)/65535.0;
            ei_device_pointer_motion_absolute(d,x,y);ei_device_frame(d,ei_now(in->ei));
        }else{
            double x=(double)e->x*(s->logical_width-1)/65535.0;
            double y=(double)e->y*(s->logical_height-1)/65535.0;
            if(in->notify_relative){
                /* GNOME's absolute path has conflicting portal-logical bounds
                   and Mutter pixel transforms. Relative motion is stage-local
                   and preserves ordering with subsequent button notifications. */
                gint64 now=g_get_monotonic_time();
                if(!in->pointer_prediction || now-in->pointer_sent_at>=300000){
                    uint32_t w=s->expected_width?s->expected_width:s->format.size.width;
                    uint32_t h=s->expected_height?s->expected_height:s->format.size.height;
                    if(s->cursor_seen && s->cursor_values[0] && w>1 && h>1){
                        in->predicted_x=(double)s->cursor_values[1]/65535.0*(w-1)*s->logical_width/w;
                        in->predicted_y=(double)s->cursor_values[2]/65535.0*(h-1)*s->logical_height/h;
                    }else{
                        int status=portal_input(s,"NotifyPointerMotionAbsolute",g_variant_new("(o@a{sv}udd)",s->session,empty_options(),s->node,0.0,0.0));
                        if(status)return status;
                        in->predicted_x=in->predicted_y=0;
                    }
                    in->pointer_prediction=1;
                }
                int status=portal_input(s,"NotifyPointerMotion",g_variant_new("(o@a{sv}dd)",s->session,empty_options(),x-in->predicted_x,y-in->predicted_y));
                if(status)return status;
                in->predicted_x=x;in->predicted_y=y;in->pointer_sent_at=now;
                return 0;
            }
            return portal_input(s,"NotifyPointerMotionAbsolute",g_variant_new("(o@a{sv}udd)",s->session,empty_options(),s->node,x,y));
        }
    }else if(e->kind==2){
        unsigned b=e->button-1;
        if(e->action==1){if(in->buttons[b])return 0;if(in->mode==1)device=input_device(s,EI_DEVICE_CAP_BUTTON);}
        else {if(!in->buttons[b])return 0;device=in->buttons[b]-1;}
        if(device<0)return -ENODEV;
        if(e->action==1)in->buttons[b]=device+1;
        int status=input_button(s,b,e->action==1,device);if(status)return status;
        if(e->action!=1)in->buttons[b]=0;
    }else if(e->kind==3){
        if(in->mode==1){
            device=input_device(s,EI_DEVICE_CAP_SCROLL);if(device<0)return -ENODEV;
            struct ei_device *d=in->devices[device].device;
            ei_device_scroll_discrete(d,0,-e->wheel);ei_device_frame(d,ei_now(in->ei));
        }else return portal_input(s,"NotifyPointerAxis",g_variant_new("(o@a{sv}dd)",s->session,empty_options(),0.0,-e->wheel/120.0*15.0));
    }else if(e->kind==4){
        unsigned key=hid_evdev[e->usage];
        if(e->action==1){if(in->keys[key])return 0;if(in->mode==1)device=input_device(s,EI_DEVICE_CAP_KEYBOARD);}
        else {if(!in->keys[key])return 0;device=in->keys[key]-1;}
        if(device<0)return -ENODEV;
        if(e->action==1)in->keys[key]=device+1;
        int status=input_key(s,key,e->action==1,device);if(status)return status;
        if(e->action!=1)in->keys[key]=0;
    }else if(e->kind==5){
        if(in->mode!=2)return -ENOTSUP;
        /* A text event already contains the composed character. In particular,
           Windows sends AltGr as held Control+RightAlt: those shortcut modifiers
           must not accompany a keysym used to commit that character. Preserve
           logical held state and restore it only after the complete text pair. */
        static const unsigned modifiers[]={KEY_LEFTCTRL,KEY_RIGHTCTRL,KEY_LEFTSHIFT,KEY_RIGHTSHIFT,
            KEY_LEFTALT,KEY_RIGHTALT,KEY_LEFTMETA,KEY_RIGHTMETA};
        for(unsigned i=0;i<G_N_ELEMENTS(modifiers);i++)if(in->keys[modifiers[i]]){
            int status=input_key(s,modifiers[i],0,0);if(status)return status;
        }
        uint32_t symbol=e->codepoint<256?e->codepoint:0x01000000|e->codepoint;
        in->text_keysym=symbol;
        int status=portal_input(s,"NotifyKeyboardKeysym",g_variant_new("(o@a{sv}iu)",s->session,empty_options(),(int32_t)symbol,1u));
        if(status)return status;
        status=portal_input(s,"NotifyKeyboardKeysym",g_variant_new("(o@a{sv}iu)",s->session,empty_options(),(int32_t)symbol,0u));
        if(status)return status;in->text_keysym=0;
        for(unsigned i=0;i<G_N_ELEMENTS(modifiers);i++)if(in->keys[modifiers[i]]){
            status=input_key(s,modifiers[i],1,0);if(status)return status;
        }
        return 0;
    }
    return 0;
}
static void process_input(WaylandSession *s){
    pthread_mutex_lock(&s->lock);LinuxInputState *in=&s->input;dispatch_eis(s);
    if(!in->wanted || (in->capabilities&15)!=15 || s->state<0){release_input(s);}
    else if(!in->enabled){
        for(unsigned i=0;i<16;i++)if(in->devices[i].device && in->devices[i].resumed){
            ei_device_start_emulating(in->devices[i].device,++in->sequence);in->devices[i].emulating=1;
        }
        in->enabled=1;
    }
    if(in->enabled){
        for(unsigned i=0;i<in->count;i++)if(inject_event(s,&in->events[i])<0){
            in->wanted=0;release_input(s);
            s->state=-1;if(!s->error[0])g_strlcpy(s->error,"Remote desktop input was refused; session closed to release held input",sizeof(s->error));break;
        }
        in->count=0;
    }
    in->applied=in->generation;pthread_cond_broadcast(&in->condition);pthread_mutex_unlock(&s->lock);
}
static void start_input(WaylandSession *s){
    /* EIS has no arbitrary keysym/text event. Once connected, Notify methods
       are forbidden by the RemoteDesktop API. Preserve the shared Unicode
       semantics with the public Notify backend exclusively. The EIS candidate
       above is exercised only by the isolated test server until text parity
       can be provided without shortcuts, clipboard injection or remapping. */
    pthread_mutex_lock(&s->lock);s->input.mode=2;update_input_capabilities(s);pthread_mutex_unlock(&s->lock);
}
static void stop_input(WaylandSession *s){
    pthread_mutex_lock(&s->lock);release_input(s);
    for(unsigned i=0;i<16;i++)if(s->input.devices[i].device)ei_device_unref(s->input.devices[i].device);
    if(s->input.ei)ei_unref(s->input.ei);s->input.ei=NULL;s->input.mode=0;s->input.capabilities=0;
    s->input.applied=s->input.generation;pthread_cond_broadcast(&s->input.condition);pthread_mutex_unlock(&s->lock);
}
uint32_t la_wayland_input_capabilities(void *handle){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);uint32_t caps=s->input.capabilities;pthread_mutex_unlock(&s->lock);return caps;
}
int la_wayland_input_backend(void *handle){WaylandSession *s=handle;pthread_mutex_lock(&s->lock);int mode=s->input.mode;pthread_mutex_unlock(&s->lock);return mode;}
int la_wayland_main_window_control(void *handle){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);
    if(s->state!=1 || s->geometry_stale || (s->input.enabled && !s->input.main_window_control)){
        pthread_mutex_unlock(&s->lock);return -EACCES;
    }
    /* Explicit frontend policy for a visible main-window safety control.
       The default remains fail-closed until a banner rectangle is supplied. */
    s->input.main_window_control=1;
    pthread_mutex_unlock(&s->lock);return 0;
}
int la_wayland_control(void *handle,int enabled){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);LinuxInputState *in=&s->input;
    if(enabled && (s->state!=1 || s->geometry_stale || (in->capabilities&15)!=15 || (!in->banner_valid && !in->main_window_control))){pthread_mutex_unlock(&s->lock);return -EACCES;}
    /* Repeated UI updates are observations, not new control transitions.
       A slow clipboard owner must not revoke already acknowledged input. */
    if(enabled && in->wanted && in->enabled){pthread_mutex_unlock(&s->lock);return 0;}
    in->wanted=enabled!=0;if(!enabled)in->enabled=0;
    uint64_t generation=++in->generation;
    if(!enabled && !in->mode){
        int held=in->text_keysym!=0;
        for(unsigned k=0;k<KEY_CNT;k++)held|=in->keys[k]!=0;
        for(unsigned b=0;b<5;b++)held|=in->buttons[b]!=0;
        if(!held){in->count=0;in->pointer_known=0;memset(in->logical_buttons,0,sizeof(in->logical_buttons));in->applied=generation;}
        pthread_mutex_unlock(&s->lock);return held?-EAGAIN:0;
    }
    struct timespec until;clock_gettime(CLOCK_REALTIME,&until);until.tv_sec++;
    while(in->applied<generation && !g_atomic_int_get(&s->stop)){
        if(pthread_cond_timedwait(&in->condition,&s->lock,&until)==ETIMEDOUT){in->wanted=0;in->enabled=0;pthread_mutex_unlock(&s->lock);return -ETIMEDOUT;}
    }
    int pending=!enabled && in->text_keysym!=0;
    if(!enabled){
        for(unsigned k=0;k<KEY_CNT;k++)pending|=in->keys[k]!=0;
        for(unsigned b=0;b<5;b++)pending|=in->buttons[b]!=0;
    }
    int ok=!enabled || in->enabled;pthread_mutex_unlock(&s->lock);
    /* A compositor pause discards outgoing events. Preserve pending releases
       until resume and report this limitation instead of claiming success. */
    return pending?-EAGAIN:(ok?0:-EACCES);
}
int la_wayland_control_enabled(void *handle){WaylandSession *s=handle;pthread_mutex_lock(&s->lock);int enabled=s->input.enabled;pthread_mutex_unlock(&s->lock);return enabled;}
int la_wayland_banner_rect(void *handle,int32_t left,int32_t top,uint32_t width,uint32_t height){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);LinuxInputState *in=&s->input;
    if(in->enabled || in->wanted || left<0 || top<0 || !width || !height ||
       (uint64_t)left+width>s->logical_width || (uint64_t)top+height>s->logical_height){
        pthread_mutex_unlock(&s->lock);return -EINVAL;
    }
    in->banner_left=left;in->banner_top=top;in->banner_width=width;in->banner_height=height;in->banner_valid=1;
    pthread_mutex_unlock(&s->lock);return 0;
}
static int pointer_over_banner(WaylandSession *s){
    LinuxInputState *in=&s->input;
    double x=(double)in->pointer_x*(s->logical_width-1)/65535.0;
    double y=(double)in->pointer_y*(s->logical_height-1)/65535.0;
    return in->banner_valid && in->pointer_known && x>=in->banner_left && y>=in->banner_top &&
        x<in->banner_left+in->banner_width && y<in->banner_top+in->banner_height;
}
int la_wayland_inject(void *handle,uint32_t kind,uint32_t action,uint32_t button,uint32_t x,uint32_t y,
    int32_t wheel,uint32_t page,uint32_t usage,uint32_t codepoint){
    if(kind<1 || kind>5 || (kind==1 && (x>65535 || y>65535)) ||
       (kind==2 && (button<1 || button>5)) || ((kind==2 || kind==4) && action!=1 && action!=2) ||
       (kind==3 && (!wheel || wheel>12000 || wheel< -12000)) ||
       (kind==4 && (page!=7 || usage>255 || !hid_evdev[usage])) ||
       (kind==5 && (!codepoint || codepoint>0x10ffff || (codepoint>=0xd800 && codepoint<=0xdfff))))return -EINVAL;
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);LinuxInputState *in=&s->input;
    if(kind==5 && in->mode!=2){pthread_mutex_unlock(&s->lock);return -ENOTSUP;}
    if(!in->enabled || s->state!=1){pthread_mutex_unlock(&s->lock);return -EACCES;}
    if(kind==1){in->pointer_x=x;in->pointer_y=y;in->pointer_known=1;}
    if(kind==2){
        unsigned b=button-1;
        if(action==1){
            if(in->logical_buttons[b]){pthread_mutex_unlock(&s->lock);return 1;}
            if(!in->pointer_known){pthread_mutex_unlock(&s->lock);return -EINVAL;}
            if(pointer_over_banner(s)){in->logical_buttons[b]=2;pthread_mutex_unlock(&s->lock);return 1;}
            in->logical_buttons[b]=1;
        }else{
            unsigned previous=in->logical_buttons[b];in->logical_buttons[b]=0;
            if(previous!=1){pthread_mutex_unlock(&s->lock);return 1;}
            /* Always forward release of an admitted down, even over banner. */
        }
    }
    if(kind==3 && !in->pointer_known){pthread_mutex_unlock(&s->lock);return -EINVAL;}
    if(kind==3 && pointer_over_banner(s)){pthread_mutex_unlock(&s->lock);return 1;}
    LinuxInputEvent event={kind,action,button,x,y,page,usage,codepoint,wheel};
    if(kind==1 && in->count && in->events[in->count-1].kind==1)in->events[in->count-1]=event;
    else if(in->count<128)in->events[in->count++]=event;
    else {in->wanted=0;in->enabled=0;pthread_mutex_unlock(&s->lock);return -ENOBUFS;}
    pthread_mutex_unlock(&s->lock);return 0;
}
