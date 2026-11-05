/* Real D-Bus UnixFD transfers on a private test bus. No desktop clipboard. */
#include "../native/linux/letsassist_wayland.c"
#include <assert.h>
#include <sys/mman.h>
#include <stdio.h>
static GTestDBus *testbus;
static GDBusConnection *service;
static GMainLoop *loop;
static int ready,stopping,read_count,write_done,write_ok,transfer_fd=-1;
static const char *payload="fixture \xc3\xa8 \xf0\x9f\x98\x80";
static const char xml[]="<node><interface name='org.freedesktop.portal.Clipboard'>"
"<method name='SetSelection'><arg type='o' direction='in'/><arg type='a{sv}' direction='in'/></method>"
"<method name='SelectionRead'><arg type='o' direction='in'/><arg type='s' direction='in'/><arg type='h' direction='out'/></method>"
"<method name='SelectionWrite'><arg type='o' direction='in'/><arg type='u' direction='in'/><arg type='h' direction='out'/></method>"
"<method name='SelectionWriteDone'><arg type='o' direction='in'/><arg type='u' direction='in'/><arg type='b' direction='in'/></method>"
"<signal name='SelectionOwnerChanged'><arg type='o'/><arg type='a{sv}'/></signal>"
"<signal name='SelectionTransfer'><arg type='o'/><arg type='s'/><arg type='u'/></signal>"
"</interface></node>";
static GDBusConnection *connect_bus(void){
 GError *error=NULL;GDBusConnection *bus=g_dbus_connection_new_for_address_sync(g_test_dbus_get_bus_address(testbus),
 G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT|G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION,NULL,NULL,&error);
 assert(bus && !error);return bus;
}
static void method(GDBusConnection *connection,const char *sender,const char *path,const char *interface,
 const char *name,GVariant *args,GDBusMethodInvocation *invocation,void *context){
 (void)sender;(void)path;(void)interface;(void)context;
 if(!strcmp(name,"SelectionRead") || !strcmp(name,"SelectionWrite")){
   int fd=memfd_create("clipboard-fixture",MFD_CLOEXEC);assert(fd>=0);
   if(!strcmp(name,"SelectionRead")){g_atomic_int_inc(&read_count);assert(write(fd,payload,strlen(payload))==(ssize_t)strlen(payload));lseek(fd,0,SEEK_SET);}
   else {if(transfer_fd>=0)close(transfer_fd);transfer_fd=dup(fd);}
   GUnixFDList *fds=g_unix_fd_list_new();int index=g_unix_fd_list_append(fds,fd,NULL);assert(index>=0);
   g_dbus_method_invocation_return_value_with_unix_fd_list(invocation,g_variant_new("(h)",index),fds);g_object_unref(fds);close(fd);
 }else{
   if(!strcmp(name,"SelectionWriteDone")){const char *session;uint32_t serial;gboolean success;g_variant_get(args,"(&oub)",&session,&serial,&success);
     assert(serial==7);g_atomic_int_set(&write_ok,success);g_atomic_int_inc(&write_done);}
   assert(!strcmp(name,"SetSelection") || !strcmp(name,"SelectionWriteDone"));
   g_dbus_method_invocation_return_value(invocation,NULL);
 }
 (void)connection;
}
static const GDBusInterfaceVTable table={.method_call=method};
static void *serve(void *unused){
 (void)unused;GMainContext *context=g_main_context_new();g_main_context_push_thread_default(context);
 service=connect_bus();GDBusNodeInfo *info=g_dbus_node_info_new_for_xml(xml,NULL);assert(info);
 assert(g_dbus_connection_register_object(service,DESKTOP,info->interfaces[0],&table,NULL,NULL,NULL));
 GVariant *r=g_dbus_connection_call_sync(service,"org.freedesktop.DBus","/org/freedesktop/DBus","org.freedesktop.DBus","RequestName",g_variant_new("(su)",PORTAL,0),NULL,0,1000,NULL,NULL);assert(r);g_variant_unref(r);
 loop=g_main_loop_new(context,FALSE);g_atomic_int_set(&ready,1);g_main_loop_run(loop);
 g_object_unref(service);g_dbus_node_info_unref(info);g_main_loop_unref(loop);g_main_context_pop_thread_default(context);g_main_context_unref(context);return NULL;
}
static void dispatch(void){for(int i=0;i<30;i++){while(g_main_context_iteration(NULL,FALSE)){}g_usleep(1000);}}
static void owner(WaylandSession *s,const char *mime,int own){
 GVariantBuilder b;g_variant_builder_init(&b,G_VARIANT_TYPE_VARDICT);const char *types[]={mime,NULL};
 g_variant_builder_add(&b,"{sv}","mime_types",g_variant_new_strv(types,-1));
 g_variant_builder_add(&b,"{sv}","session_is_owner",g_variant_new_boolean(own));
 assert(g_dbus_connection_emit_signal(service,g_dbus_connection_get_unique_name(s->bus),DESKTOP,CLIPBOARD,"SelectionOwnerChanged",g_variant_new("(o@a{sv})",s->session,g_variant_builder_end(&b)),NULL));
 g_dbus_connection_flush_sync(service,NULL,NULL);dispatch();
}
int main(void){
 testbus=g_test_dbus_new(G_TEST_DBUS_NONE);g_test_dbus_up(testbus);pthread_t thread;pthread_create(&thread,NULL,serve,NULL);
 while(!g_atomic_int_get(&ready))g_usleep(1000);
 WaylandSession s={0};pthread_mutex_init(&s.lock,NULL);s.cancel=g_cancellable_new();s.bus=connect_bus();s.session="/fixture/session";s.state=1;
 s.clipboard_revision=1;uint64_t revision=0;uint32_t length;char bytes[16385];
 assert(!la_wayland_clipboard_sequence(&s));assert(la_wayland_clipboard_read(&s,bytes,sizeof(bytes),&length,&revision)==-EACCES);
 assert(la_wayland_clipboard_write(&s,"x",1,&revision)==-EACCES);
 s.clipboard_granted=1;
 guint sub=g_dbus_connection_signal_subscribe(s.bus,PORTAL,CLIPBOARD,NULL,DESKTOP,NULL,0,clipboard_signal,&s,NULL);
 dispatch();
 assert(!la_wayland_clipboard_write(&s,payload,strlen(payload),&revision));uint64_t own_revision=revision;
 owner(&s,"text/plain;charset=utf-8",1);assert(la_wayland_clipboard_sequence(&s)==own_revision);
 assert(la_wayland_clipboard_read(&s,bytes,1,&length,&revision)==-ENOBUFS);
 assert(la_wayland_clipboard_read(&s,bytes,sizeof(bytes),&length,&revision)==1 && length==strlen(payload) && !memcmp(bytes,payload,length));assert(!read_count);
 assert(g_dbus_connection_emit_signal(service,g_dbus_connection_get_unique_name(s.bus),DESKTOP,CLIPBOARD,"SelectionTransfer",g_variant_new("(osu)",s.session,"text/plain;charset=utf-8",7),NULL));
 dispatch();assert(write_done==1 && write_ok && transfer_fd>=0);lseek(transfer_fd,0,SEEK_SET);assert(read(transfer_fd,bytes,sizeof(bytes))==(ssize_t)strlen(payload));assert(!memcmp(bytes,payload,strlen(payload)));close(transfer_fd);transfer_fd=-1;
 owner(&s,"image/png",0);assert(la_wayland_clipboard_read(&s,bytes,sizeof(bytes),&length,&revision)==0 && !read_count);
 owner(&s,"text/plain;charset=utf-8",0);assert(la_wayland_clipboard_read(&s,bytes,sizeof(bytes),&length,&revision)==0);process_clipboard(&s);assert(la_wayland_clipboard_read(&s,bytes,sizeof(bytes),&length,&revision)==1);assert(read_count==1 && length==strlen(payload));
 payload="\xff";owner(&s,"text/plain;charset=utf-8",0);assert(la_wayland_clipboard_read(&s,bytes,sizeof(bytes),&length,&revision)==0);process_clipboard(&s);assert(!s.clipboard_cached);
 char too_big[16386];memset(too_big,'a',sizeof(too_big));too_big[16385]=0;payload=too_big;owner(&s,"text/plain;charset=utf-8",0);
 assert(la_wayland_clipboard_read(&s,bytes,sizeof(bytes),&length,&revision)==0);
 process_clipboard(&s);assert(!s.clipboard_cached);
 assert(la_wayland_clipboard_write(&s,too_big,16385,&revision)==-EINVAL);
 s.clipboard_granted=0;assert(!la_wayland_clipboard_sequence(&s));assert(la_wayland_clipboard_write(&s,"x",1,&revision)==-EACCES);
 int pipes[2];assert(!pipe(pipes));close(pipes[0]);size_t size=1;assert(!clipboard_io(&s,pipes[1],"x",&size,1)); /* SIGPIPE must not terminate the caller. */
 assert(!pipe(pipes));size=0;assert(clipboard_io(&s,pipes[1],"",&size,1));close(pipes[0]);
 g_dbus_connection_signal_unsubscribe(s.bus,sub);g_object_unref(s.bus);g_object_unref(s.cancel);pthread_mutex_destroy(&s.lock);
 g_main_loop_quit(loop);pthread_join(thread,NULL);g_test_dbus_down(testbus);g_object_unref(testbus);
 (void)stopping;puts("PASS private Clipboard portal: grant gates, UTF-8, UnixFD read/write, owner revisions, unsupported MIME, limits, revocation and SIGPIPE");return 0;
}
