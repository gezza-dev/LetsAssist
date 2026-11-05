/* Private Secret Service: background reads must never request unlock.
   No connection to the real desktop keyring is made. */
#include "../native/linux/letsassist_settings.c"
#include <gio/gio.h>
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
static GTestDBus *testbus;
static GMainLoop *loop;
static int ready,scenario,unlocks;
static const char *item1="/org/freedesktop/secrets/collection/fixture/one";
static const char *item2="/org/freedesktop/secrets/collection/fixture/two";
static const char xml[]=
"<node><interface name='org.freedesktop.Secret.Service'>"
"<method name='SearchItems'><arg type='a{ss}' direction='in'/><arg type='ao' direction='out'/><arg type='ao' direction='out'/></method>"
"<method name='Unlock'><arg type='ao' direction='in'/><arg type='ao' direction='out'/><arg type='o' direction='out'/></method>"
"<property name='Collections' type='ao' access='read'/></interface>"
"<interface name='org.freedesktop.Secret.Item'>"
"<property name='Locked' type='b' access='read'/><property name='Attributes' type='a{ss}' access='read'/>"
"<property name='Label' type='s' access='read'/><property name='Created' type='t' access='read'/>"
"<property name='Modified' type='t' access='read'/></interface></node>";
static GVariant *property(GDBusConnection *c,const char *sender,const char *path,
 const char *interface,const char *name,GError **error,void *data){
 (void)c;(void)sender;(void)path;(void)interface;(void)error;(void)data;
 if(!strcmp(name,"Collections"))return g_variant_new_objv(NULL,0);
 if(!strcmp(name,"Locked"))return g_variant_new_boolean(TRUE);
 if(!strcmp(name,"Label"))return g_variant_new_string("private fixture");
 if(!strcmp(name,"Attributes"))return g_variant_new_array(G_VARIANT_TYPE("{ss}"),NULL,0);
 return g_variant_new_uint64(0);
}
static void method(GDBusConnection *c,const char *sender,const char *path,
 const char *interface,const char *name,GVariant *args,GDBusMethodInvocation *invocation,void *data){
 (void)c;(void)sender;(void)path;(void)interface;(void)args;(void)data;
 if(!strcmp(name,"SearchItems")){
  const char *none[]={NULL},*one[]={item1,NULL},*two[]={item1,item2,NULL};
  int mode=g_atomic_int_get(&scenario);
  g_dbus_method_invocation_return_value(invocation,g_variant_new("(^ao^ao)",none,mode==1?one:mode==2?two:none));
 }else{
  g_atomic_int_inc(&unlocks);
  g_dbus_method_invocation_return_dbus_error(invocation,"org.freedesktop.Secret.Error.IsLocked","Fixture must remain locked");
 }
}
static const GDBusInterfaceVTable table={.method_call=method,.get_property=property};
static void *serve(void *unused){
 (void)unused;GMainContext *context=g_main_context_new();g_main_context_push_thread_default(context);
 GDBusConnection *bus=g_dbus_connection_new_for_address_sync(g_test_dbus_get_bus_address(testbus),
  G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT|G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION,NULL,NULL,NULL);assert(bus);
 GDBusNodeInfo *info=g_dbus_node_info_new_for_xml(xml,NULL);assert(info);
 assert(g_dbus_connection_register_object(bus,"/org/freedesktop/secrets",info->interfaces[0],&table,NULL,NULL,NULL));
 assert(g_dbus_connection_register_object(bus,item1,info->interfaces[1],&table,NULL,NULL,NULL));
 assert(g_dbus_connection_register_object(bus,item2,info->interfaces[1],&table,NULL,NULL,NULL));
 GVariant *r=g_dbus_connection_call_sync(bus,"org.freedesktop.DBus","/org/freedesktop/DBus","org.freedesktop.DBus","RequestName",
  g_variant_new("(su)","org.freedesktop.secrets",0),NULL,0,1000,NULL,NULL);assert(r);g_variant_unref(r);
 loop=g_main_loop_new(context,FALSE);g_atomic_int_set(&ready,1);g_main_loop_run(loop);
 g_object_unref(bus);g_dbus_node_info_unref(info);g_main_loop_unref(loop);
 g_main_context_pop_thread_default(context);g_main_context_unref(context);return NULL;
}
int main(void){
 testbus=g_test_dbus_new(G_TEST_DBUS_NONE);g_test_dbus_up(testbus);
 pthread_t thread;pthread_create(&thread,NULL,serve,NULL);while(!g_atomic_int_get(&ready))g_usleep(1000);
 char out[256];uint32_t length=99;
 g_atomic_int_set(&scenario,1);assert(la_settings_read("fixture",out,sizeof(out),&length)==EACCES);assert(!length && !unlocks);
 g_atomic_int_set(&scenario,2);assert(la_settings_read("fixture",out,sizeof(out),&length)==EEXIST);assert(!length && !unlocks);
 g_atomic_int_set(&scenario,0);assert(la_settings_read("fixture",out,sizeof(out),&length)==1);assert(!length && !unlocks);
 secret_service_disconnect();g_main_loop_quit(loop);pthread_join(thread,NULL);g_test_dbus_down(testbus);g_object_unref(testbus);
 puts("PASS private Secret Service: locked differs from absent, duplicate credentials fail, no automatic unlock or secret read");
 return 0;
}
