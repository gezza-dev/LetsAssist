/* Production adapter against an in-process EIS server. No compositor, desktop
   input device, capture grant, or user keyboard state is involved. */
#include "../native/linux/letsassist_wayland.c"
#include <libeis.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>
static struct eis *server;
static struct eis_device *device;
static WaylandSession client;
static int key_balance,button_balance,motions,scrolls;
static double last_x,last_y;
static void pump(void){
    process_input(&client);eis_dispatch(server);struct eis_event *event;
    while((event=eis_get_event(server))){
        switch(eis_event_get_type(event)){
        case EIS_EVENT_CLIENT_CONNECT:{
            struct eis_client *c=eis_event_get_client(event);eis_client_connect(c);
            struct eis_seat *seat=eis_client_new_seat(c,"fixture");
            eis_seat_configure_capability(seat,EIS_DEVICE_CAP_POINTER_ABSOLUTE);
            eis_seat_configure_capability(seat,EIS_DEVICE_CAP_BUTTON);
            eis_seat_configure_capability(seat,EIS_DEVICE_CAP_SCROLL);
            eis_seat_configure_capability(seat,EIS_DEVICE_CAP_KEYBOARD);
            eis_seat_add(seat);eis_seat_unref(seat);break;
        }
        case EIS_EVENT_SEAT_BIND:{
            if(device)break;
            struct eis_seat *seat=eis_event_get_seat(event);device=eis_seat_new_device(seat);
            eis_device_configure_name(device,"fixture");eis_device_configure_type(device,EIS_DEVICE_TYPE_VIRTUAL);
            eis_device_configure_capability(device,EIS_DEVICE_CAP_POINTER_ABSOLUTE);
            eis_device_configure_capability(device,EIS_DEVICE_CAP_BUTTON);
            eis_device_configure_capability(device,EIS_DEVICE_CAP_SCROLL);
            eis_device_configure_capability(device,EIS_DEVICE_CAP_KEYBOARD);
            struct eis_region *region=eis_device_new_region(device);
            eis_region_set_offset(region,120,80);eis_region_set_size(region,1536,960);
            eis_region_set_physical_scale(region,1.25);eis_region_set_mapping_id(region,"fixture-monitor");
            eis_region_add(region);eis_region_unref(region);eis_device_add(device);eis_device_resume(device);break;
        }
        case EIS_EVENT_KEYBOARD_KEY:
            assert(eis_event_keyboard_get_key(event)==KEY_A);
            key_balance+=eis_event_keyboard_get_key_is_press(event)?1:-1;break;
        case EIS_EVENT_BUTTON_BUTTON:
            assert(eis_event_button_get_button(event)==BTN_LEFT);
            button_balance+=eis_event_button_get_is_press(event)?1:-1;break;
        case EIS_EVENT_POINTER_MOTION_ABSOLUTE:
            motions++;last_x=eis_event_pointer_get_absolute_x(event);last_y=eis_event_pointer_get_absolute_y(event);break;
        case EIS_EVENT_SCROLL_DISCRETE:
            scrolls++;assert(eis_event_scroll_get_discrete_dy(event)==-120);break;
        default:break;
        }
        eis_event_unref(event);
    }
    usleep(1000);
}
static int control_value,control_result;
static void *set_control(void *unused){(void)unused;control_result=la_wayland_control(&client,control_value);return NULL;}
static void control_expected(int value,int expected){
    control_value=value;pthread_t thread;assert(!pthread_create(&thread,NULL,set_control,NULL));
    for(unsigned i=0;i<30;i++)pump();pthread_join(thread,NULL);assert(control_result==expected);
}
static void control(int value){control_expected(value,0);}
int main(void){
    pthread_mutex_init(&client.lock,NULL);pthread_cond_init(&client.input.condition,NULL);
    /* A hidden banner must not wait for a worker stuck in an OS chooser. */
    uint64_t started=g_get_monotonic_time();
    assert(!la_wayland_control(&client,0));assert(g_get_monotonic_time()-started<100000);
    client.input.keys[KEY_A]=1;assert(la_wayland_control(&client,0)==-EAGAIN);client.input.keys[KEY_A]=0;
    client.state=1;client.devices=3;client.logical_width=1536;client.logical_height=960;
    client.input.mapping=g_strdup("fixture-monitor");client.input.mode=1;
    server=eis_new(NULL);assert(server);assert(eis_setup_backend_fd(server)==0);
    int fd=eis_backend_fd_add_client(server);assert(fd>=0);
    client.input.ei=ei_new_sender(NULL);assert(client.input.ei);
    assert(ei_setup_backend_fd(client.input.ei,fd)==0);
    for(unsigned i=0;i<200 && la_wayland_input_capabilities(&client)!=15;i++)pump();
    assert(la_wayland_input_capabilities(&client)==15);
    assert(!la_wayland_banner_rect(&client,0,0,240,40));
    assert(la_wayland_inject(&client,4,1,0,0,0,0,7,4,0)==-EACCES);
    assert(la_wayland_inject(&client,5,0,0,0,0,0,0,0,0xd800)==-EINVAL);
    control(1);assert(la_wayland_control_enabled(&client));
    for(unsigned i=0;i<100;i++)assert(!la_wayland_inject(&client,1,0,0,65535,65535,0,0,0,0));
    assert(client.input.count==1); /* Latest pointer position, bounded queue. */
    assert(!la_wayland_inject(&client,4,1,0,0,0,0,7,4,0));
    assert(!la_wayland_inject(&client,2,1,1,0,0,0,0,0,0));
    assert(!la_wayland_inject(&client,3,0,0,0,0,120,0,0,0));
    for(unsigned i=0;i<20;i++)pump();
    assert(motions==1 && fabs(last_x-1655)<.1 && fabs(last_y-1039)<.1);
    assert(scrolls==1 && key_balance==1 && button_balance==1);
    control(0);assert(!la_wayland_control_enabled(&client));
    assert(key_balance==0 && button_balance==0);
    assert(la_wayland_inject(&client,4,1,0,0,0,0,7,4,0)==-EACCES);
    control(1);
    assert(!la_wayland_inject(&client,1,0,0,0,0,0,0,0,0));
    assert(la_wayland_inject(&client,2,1,1,0,0,0,0,0,0)==1);
    assert(!la_wayland_inject(&client,1,0,0,65535,65535,0,0,0,0));
    assert(la_wayland_inject(&client,2,2,1,0,0,0,0,0,0)==1);
    for(unsigned i=0;i<20;i++)pump();assert(!button_balance);
    assert(!la_wayland_inject(&client,2,1,1,0,0,0,0,0,0));
    assert(!la_wayland_inject(&client,1,0,0,0,0,0,0,0,0));
    assert(!la_wayland_inject(&client,2,2,1,0,0,0,0,0,0));
    for(unsigned i=0;i<20;i++)pump();assert(!button_balance);
    assert(la_wayland_inject(&client,3,0,0,0,0,120,0,0,0)==1);
    assert(!la_wayland_inject(&client,4,1,0,0,0,0,7,4,0));
    for(unsigned i=0;i<20;i++)pump();assert(key_balance==1);
    control(0);assert(key_balance==0);
    /* libeis 1.5's public pause only transitions a RESUMED device, so pause
       after stopping emulation. Active revocation/release is tested above. */
    eis_device_pause(device);for(unsigned i=0;i<20;i++)pump();
    assert(!la_wayland_control_enabled(&client));
    assert(la_wayland_inject(&client,4,1,0,0,0,0,7,4,0)==-EACCES);
    assert(la_wayland_control(&client,1)==-EACCES);
    control(0);
    eis_device_resume(device);for(unsigned i=0;i<20;i++)pump();assert(key_balance==0);
    control(1);
    int status=0;
    for(unsigned i=0;i<129;i++)status=la_wayland_inject(&client,4,1+(i&1),0,0,0,0,7,4,0);
    assert(status==-ENOBUFS);
    for(unsigned i=0;i<20;i++)pump();
    assert(!la_wayland_control_enabled(&client) && !key_balance && !button_balance);
    stop_input(&client);eis_dispatch(server);
    if(device)eis_device_unref(device);eis_unref(server);g_free(client.input.mapping);
    pthread_cond_destroy(&client.input.condition);pthread_mutex_destroy(&client.lock);
    puts("PASS: isolated libei/EIS grant gate, HID keys, pointer mapping/scaling, buttons, wheel, revocation releases and bounded queue");
    return 0;
}
