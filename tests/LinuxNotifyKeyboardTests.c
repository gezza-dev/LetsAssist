/* Actual private D-Bus calls, no desktop keys or clipboard access. */
#include "../native/linux/letsassist_wayland.c"
#include <assert.h>
#include <stdio.h>
static GTestDBus *testbus;
static GMainLoop *loop;
static int ready,modifiers,texts,pairs,bad_modifiers,shortcut,fail_release;
static uint32_t pressed_symbol;
static double pointer_x,pointer_y;static unsigned portal_width,portal_height;
static int pointer_down,pointer_moves,pointer_fail_release,pointer_releases;
static const char xml[]="<node><interface name='org.freedesktop.portal.RemoteDesktop'>"
"<method name='NotifyPointerMotion'><arg type='o' direction='in'/><arg type='a{sv}' direction='in'/><arg type='d' direction='in'/><arg type='d' direction='in'/></method>"
"<method name='NotifyPointerMotionAbsolute'><arg type='o' direction='in'/><arg type='a{sv}' direction='in'/><arg type='u' direction='in'/><arg type='d' direction='in'/><arg type='d' direction='in'/></method>"
"<method name='NotifyPointerButton'><arg type='o' direction='in'/><arg type='a{sv}' direction='in'/><arg type='i' direction='in'/><arg type='u' direction='in'/></method>"

"<method name='NotifyKeyboardKeycode'><arg type='o' direction='in'/><arg type='a{sv}' direction='in'/><arg type='i' direction='in'/><arg type='u' direction='in'/></method>"
"<method name='NotifyKeyboardKeysym'><arg type='o' direction='in'/><arg type='a{sv}' direction='in'/><arg type='i' direction='in'/><arg type='u' direction='in'/></method>"
"</interface></node>";
static void method(GDBusConnection *c,const char *sender,const char *path,const char *interface,
 const char *name,GVariant *args,GDBusMethodInvocation *invocation,void *data){
 (void)c;(void)sender;(void)path;(void)interface;(void)data;
 assert(!(g_dbus_message_get_flags(g_dbus_method_invocation_get_message(invocation))&G_DBUS_MESSAGE_FLAGS_NO_REPLY_EXPECTED));
 if(!strcmp(name,"NotifyPointerMotion")){
  const char *path;GVariant *options;double dx,dy;
  g_variant_get(args,"(&o@a{sv}dd)",&path,&options,&dx,&dy);g_variant_unref(options);
  pointer_x+=dx;pointer_y+=dy;g_dbus_method_invocation_return_value(invocation,NULL);return;
 }
 if(!strcmp(name,"NotifyPointerMotionAbsolute")){
  const char *path;GVariant *options;uint32_t node;
  g_variant_get(args,"(&o@a{sv}udd)",&path,&options,&node,&pointer_x,&pointer_y);g_variant_unref(options);
  if(portal_width && (pointer_x<0 || pointer_y<0 || pointer_x>=portal_width || pointer_y>=portal_height)){
   g_dbus_method_invocation_return_dbus_error(invocation,"org.freedesktop.DBus.Error.Failed","Invalid position");return;
  }
  pointer_moves++;g_dbus_method_invocation_return_value(invocation,NULL);return;
 }
 if(!strcmp(name,"NotifyPointerButton")){
  const char *session;GVariant *options;int32_t code;uint32_t down;
  g_variant_get(args,"(&o@a{sv}iu)",&session,&options,&code,&down);g_variant_unref(options);
  assert(code==BTN_LEFT);
  if(!down){pointer_releases++;if(g_atomic_int_compare_and_exchange(&pointer_fail_release,1,0)){
   g_dbus_method_invocation_return_dbus_error(invocation,"org.freedesktop.portal.Error.Failed","Fixture pointer release failure");return;
  }}
  pointer_down=down;g_dbus_method_invocation_return_value(invocation,NULL);return;
 }
 const char *session;GVariant *options;int32_t code;uint32_t down;
 g_variant_get(args,"(&o@a{sv}iu)",&session,&options,&code,&down);g_variant_unref(options);
 if(!strcmp(name,"NotifyKeyboardKeycode")){
  int bit=code==KEY_LEFTCTRL?1:code==KEY_RIGHTALT?2:0;
  if(down)modifiers|=bit;else modifiers&=~bit;
  if(code==KEY_A && down)shortcut=modifiers==3;
 }else{
  if(!down && g_atomic_int_compare_and_exchange(&fail_release,1,0)){
   g_dbus_method_invocation_return_dbus_error(invocation,"org.freedesktop.portal.Error.Failed","Fixture release failure");return;
  }
  if(down){texts++;bad_modifiers|=modifiers!=0;assert(!pressed_symbol);pressed_symbol=code;}
  else if(pressed_symbol){assert(pressed_symbol==(uint32_t)code);pressed_symbol=0;pairs++;}
 }
 g_dbus_method_invocation_return_value(invocation,NULL);
}
static const GDBusInterfaceVTable table={.method_call=method};
static void *serve(void *unused){
 (void)unused;GMainContext *context=g_main_context_new();g_main_context_push_thread_default(context);
 GDBusConnection *bus=g_dbus_connection_new_for_address_sync(g_test_dbus_get_bus_address(testbus),
  G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT|G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION,NULL,NULL,NULL);assert(bus);
 GDBusNodeInfo *info=g_dbus_node_info_new_for_xml(xml,NULL);assert(info);
 assert(g_dbus_connection_register_object(bus,DESKTOP,info->interfaces[0],&table,NULL,NULL,NULL));
 GVariant *r=g_dbus_connection_call_sync(bus,"org.freedesktop.DBus","/org/freedesktop/DBus","org.freedesktop.DBus","RequestName",
  g_variant_new("(su)",PORTAL,0),NULL,0,1000,NULL,NULL);assert(r);g_variant_unref(r);
 loop=g_main_loop_new(context,FALSE);g_atomic_int_set(&ready,1);g_main_loop_run(loop);
 g_object_unref(bus);g_dbus_node_info_unref(info);g_main_loop_unref(loop);
 g_main_context_pop_thread_default(context);g_main_context_unref(context);return NULL;
}
static void key(WaylandSession *s,unsigned usage,int down){
 assert(!la_wayland_inject(s,4,down?1:2,0,0,0,0,7,usage,0));
}
int main(void){
 testbus=g_test_dbus_new(G_TEST_DBUS_NONE);g_test_dbus_up(testbus);pthread_t thread;
 pthread_create(&thread,NULL,serve,NULL);while(!g_atomic_int_get(&ready))g_usleep(1000);
 WaylandSession s={0};pthread_mutex_init(&s.lock,NULL);pthread_cond_init(&s.input.condition,NULL);
 s.cancel=g_cancellable_new();s.bus=g_dbus_connection_new_for_address_sync(g_test_dbus_get_bus_address(testbus),
  G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT|G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION,NULL,NULL,NULL);assert(s.bus);
 s.session="/fixture/session";s.state=1;s.devices=3;s.logical_width=1536;s.logical_height=960;
 s.input.mode=2;s.input.wanted=1;s.input.enabled=1;s.input.capabilities=31;
 assert(!s.input.main_window_control && !s.input.banner_valid);
 assert(la_wayland_main_window_control(&s)==-EACCES); /* Cannot switch policy during injected input. */
 s.input.enabled=0;s.input.wanted=0;
 assert(!la_wayland_main_window_control(&s) && s.input.main_window_control);
 s.geometry_stale=1;assert(la_wayland_main_window_control(&s)==-EACCES);s.geometry_stale=0;
 s.input.enabled=1;s.input.wanted=1;
 /* The UI may poll during a slow clipboard request with no input worker
    progress. Reaffirming an active grant must not create/wait for a generation. */
 uint64_t generation=s.input.generation;
 assert(!la_wayland_control(&s,1) && s.input.generation==generation);
 s.geometry_stale=1;assert(la_wayland_control(&s,1)==-EACCES);s.geometry_stale=0;
 key(&s,224,1);key(&s,230,1);
 assert(!la_wayland_inject(&s,5,0,0,0,0,0,0,0,'@'));
 assert(!la_wayland_inject(&s,5,0,0,0,0,0,0,0,'#'));
 key(&s,4,1);key(&s,4,0);key(&s,230,0);key(&s,224,0);process_input(&s);
 assert(s.state==1 && texts==2 && pairs==2 && !bad_modifiers && shortcut && !modifiers && !pressed_symbol);
 s.input.enabled=0;s.input.wanted=0;assert(!la_wayland_banner_rect(&s,0,0,1,1));s.input.enabled=1;s.input.wanted=1;
 assert(!la_wayland_inject(&s,1,0,0,20000,20000,0,0,0,0));
 assert(!la_wayland_inject(&s,2,1,1,0,0,0,0,0,0));
 for(unsigned i=0;i<1000;i++)assert(!la_wayland_inject(&s,1,0,0,20000+i,20000+i,0,0,0,0));
 assert(!la_wayland_inject(&s,2,2,1,0,0,0,0,0,0));process_input(&s);g_usleep(10000);
 assert(s.state==1 && !pointer_down && !s.input.buttons[0] && pointer_releases==1 && pointer_moves==2);
 /* Logical stream geometry differs from Mutter's pixel-space injection. */
 s.logical_width=1280;s.logical_height=800;s.format.size=SPA_RECTANGLE(1920,1200);
 assert(!la_wayland_inject(&s,1,0,0,65535,65535,0,0,0,0));process_input(&s);
 assert(pointer_x==1279 && pointer_y==799);
 portal_width=1280;portal_height=800;
 s.input.notify_relative=1;s.cursor_seen=1;s.cursor_values[0]=1;
 s.cursor_values[1]=s.cursor_values[2]=0;pointer_x=pointer_y=0;
 assert(!la_wayland_inject(&s,1,0,0,65535,65535,0,0,0,0));process_input(&s);
 assert(pointer_x==1279 && pointer_y==799);
 assert(!la_wayland_inject(&s,1,0,0,0,0,0,0,0,0));process_input(&s);
 assert(pointer_x==0 && pointer_y==0);
 s.logical_width=960;s.logical_height=600;s.logical_left=-960;s.logical_top=120;
 s.input.pointer_prediction=0;
 assert(!la_wayland_inject(&s,1,0,0,65535,65535,0,0,0,0));process_input(&s);
 assert(pointer_x==959 && pointer_y==599);
 s.logical_left=s.logical_top=0;
 s.logical_width=1280;s.logical_height=800;s.cursor_seen=0;s.input.pointer_prediction=0;
 assert(!la_wayland_inject(&s,1,0,0,65535,65535,0,0,0,0));process_input(&s);
 assert(s.state==1 && pointer_x==1279 && pointer_y==799);
 portal_width=portal_height=0;
 s.expected_width=s.expected_height=0;s.input.notify_relative=0;s.logical_width=1536;s.logical_height=960;
 assert(!la_wayland_inject(&s,2,1,1,0,0,0,0,0,0));process_input(&s);assert(pointer_down);
 g_atomic_int_set(&pointer_fail_release,1);
 assert(!la_wayland_inject(&s,2,2,1,0,0,0,0,0,0));process_input(&s);
 assert(s.state<0 && !s.input.enabled && !pointer_down && !s.input.buttons[0] && pointer_releases==3);
 s.state=1;s.input.enabled=1;s.input.wanted=1;
 g_atomic_int_set(&fail_release,1);assert(!la_wayland_inject(&s,5,0,0,0,0,0,0,0,'z'));process_input(&s);
 assert(s.state<0 && !s.input.enabled && !s.input.text_keysym && !pressed_symbol);
 g_object_unref(s.bus);g_object_unref(s.cancel);pthread_cond_destroy(&s.input.condition);pthread_mutex_destroy(&s.lock);
 g_main_loop_quit(loop);pthread_join(thread,NULL);g_test_dbus_down(testbus);g_object_unref(testbus);
 puts("PASS Notify input: coalesced drag motion, acknowledged buttons, failed pointer release retried/revoked; keyboard: acknowledged ordered pairs, AltGr text isolated from owned modifiers, shortcut modifiers restored, failed release retried and session revoked");
 return 0;
}
