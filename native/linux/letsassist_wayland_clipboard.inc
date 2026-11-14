/* Text-only Clipboard portal, bound to the explicitly authorized desktop session.
   No reads occur at load/open or in signals: the shared session policy polls. */
#define CLIPBOARD "org.freedesktop.portal.Clipboard"
#define CLIPBOARD_LIMIT 16384
static GVariant *clipboard_call(WaylandSession *s,const char *method,GVariant *args){
    return g_dbus_connection_call_sync(s->bus,PORTAL,DESKTOP,CLIPBOARD,method,args,NULL,
        G_DBUS_CALL_FLAGS_NONE,1000,s->cancel,NULL);
}
static int clipboard_fd(WaylandSession *s,const char *method,GVariant *args){
    GUnixFDList *list=NULL;
    GVariant *r=g_dbus_connection_call_with_unix_fd_list_sync(s->bus,PORTAL,DESKTOP,
        CLIPBOARD,method,args,G_VARIANT_TYPE("(h)"),G_DBUS_CALL_FLAGS_NONE,1000,NULL,&list,s->cancel,NULL);
    int fd=-1,index;
    if(r){g_variant_get(r,"(h)",&index);if(list)fd=g_unix_fd_list_get(list,index,NULL);g_variant_unref(r);}
    if(list)g_object_unref(list);
    if(fd>=0){int flags=fcntl(fd,F_GETFL);if(flags<0 || fcntl(fd,F_SETFL,flags|O_NONBLOCK)<0){close(fd);return -1;}}
    return fd;
}
static ssize_t clipboard_pipe_write(int fd,const void *bytes,size_t size){
    sigset_t set,old,pending;sigemptyset(&set);sigaddset(&set,SIGPIPE);
    if(pthread_sigmask(SIG_BLOCK,&set,&old))return -1;
    sigpending(&pending);int was_pending=sigismember(&pending,SIGPIPE);
    ssize_t n=write(fd,bytes,size);int saved=errno;
    if(n<0 && saved==EPIPE && !was_pending){struct timespec zero={0};sigtimedwait(&set,NULL,&zero);}
    pthread_sigmask(SIG_SETMASK,&old,NULL);errno=saved;return n;
}
static int clipboard_io(WaylandSession *s,int fd,char *bytes,size_t *size,int writing){
    if(writing && !*size){close(fd);return 1;}
    size_t offset=0;gint64 deadline=g_get_monotonic_time()+G_USEC_PER_SEC;int ok=0;
    while(!g_atomic_int_get(&s->stop) && g_get_monotonic_time()<deadline){
        struct pollfd p={.fd=fd,.events=writing?POLLOUT:POLLIN};
        int ready=poll(&p,1,20);if(ready<0 && errno!=EINTR)break;if(ready<=0)continue;
        ssize_t n=writing?clipboard_pipe_write(fd,bytes+offset,*size-offset):read(fd,bytes+offset,CLIPBOARD_LIMIT+1-offset);
        if(n<0){if(errno==EINTR || errno==EAGAIN)continue;break;}
        if(!n){ok=!writing;break;}
        offset+=(size_t)n;
        if(writing && offset==*size){ok=1;break;}
        if(!writing && offset>CLIPBOARD_LIMIT)break;
    }
    close(fd);if(!writing)*size=offset;return ok;
}
static void clipboard_signal(GDBusConnection *bus,const char *sender,const char *path,
    const char *interface,const char *signal,GVariant *parameters,void *data){
    (void)bus;(void)sender;(void)path;(void)interface;
    WaylandSession *s=data;const char *session;
    if(!strcmp(signal,"SelectionOwnerChanged")){
        GVariant *options;g_variant_get(parameters,"(&o@a{sv})",&session,&options);
        if(!strcmp(session,s->session)){
            gboolean own=FALSE;g_variant_lookup(options,"session_is_owner","b",&own);
            const char *mime=NULL;GVariant *types=g_variant_lookup_value(options,"mime_types",G_VARIANT_TYPE("as"));
            if(types){GVariantIter iter;const char *type;g_variant_iter_init(&iter,types);
                while(g_variant_iter_next(&iter,"&s",&type)){
                    if(!strcmp(type,"text/plain;charset=utf-8")){mime="text/plain;charset=utf-8";break;}
                    if(!strcmp(type,"text/plain"))mime="text/plain";
                }
            }
            pthread_mutex_lock(&s->lock);
            if(!own || !s->clipboard_owner)++s->clipboard_revision;
            s->clipboard_owner=own;
            g_strlcpy(s->clipboard_mime,mime?mime:"",sizeof(s->clipboard_mime));
            if(!own){s->clipboard_cached=0;s->clipboard_read_pending=0;explicit_bzero(s->clipboard_text,sizeof(s->clipboard_text));s->clipboard_length=0;}
            pthread_mutex_unlock(&s->lock);
            if(types)g_variant_unref(types);
        }
        g_variant_unref(options);
    }else if(!strcmp(signal,"SelectionTransfer")){
        const char *mime;uint32_t serial;char text[CLIPBOARD_LIMIT+1];size_t size=0;int allowed;
        g_variant_get(parameters,"(&o&su)",&session,&mime,&serial);if(strcmp(session,s->session))return;
        pthread_mutex_lock(&s->lock);
        allowed=s->clipboard_granted && s->state==1 && s->clipboard_owner &&
            (!strcmp(mime,"text/plain;charset=utf-8") || !strcmp(mime,"text/plain"));
        if(allowed){size=s->clipboard_length;memcpy(text,s->clipboard_text,size);}
        pthread_mutex_unlock(&s->lock);
        int success=0;
        if(allowed){int fd=clipboard_fd(s,"SelectionWrite",g_variant_new("(ou)",s->session,serial));
            if(fd>=0)success=clipboard_io(s,fd,text,&size,1);}
        explicit_bzero(text,sizeof(text));
        GVariant *r=clipboard_call(s,"SelectionWriteDone",g_variant_new("(oub)",s->session,serial,success));
        if(r)g_variant_unref(r);
    }
}
uint64_t la_wayland_clipboard_sequence(void *handle){
    WaylandSession *s=handle;pthread_mutex_lock(&s->lock);
    uint64_t result=s->clipboard_granted && s->state==1?s->clipboard_revision:0;
    pthread_mutex_unlock(&s->lock);return result;
}
/* Never block the GUI owner of a Qt/Wayland selection while asking it for
   its own data. The worker fills a bounded cache and advances the revision. */
static void process_clipboard(WaylandSession *s){
    char mime[64];uint64_t revision;
    pthread_mutex_lock(&s->lock);
    if(!s->clipboard_read_pending || !s->clipboard_granted || s->state!=1 || s->clipboard_owner){pthread_mutex_unlock(&s->lock);return;}
    s->clipboard_read_pending=0;revision=s->clipboard_revision;
    g_strlcpy(mime,s->clipboard_mime,sizeof(mime));pthread_mutex_unlock(&s->lock);
    char bytes[CLIPBOARD_LIMIT+1];size_t size=0;
    int fd=clipboard_fd(s,"SelectionRead",g_variant_new("(os)",s->session,mime));
    int ok=fd>=0 && clipboard_io(s,fd,bytes,&size,0) && size<=CLIPBOARD_LIMIT &&
        !memchr(bytes,0,size) && g_utf8_validate(bytes,size,NULL);
    pthread_mutex_lock(&s->lock);
    if(ok && s->state==1 && s->clipboard_granted && revision==s->clipboard_revision && !s->clipboard_owner){
        explicit_bzero(s->clipboard_text,sizeof(s->clipboard_text));memcpy(s->clipboard_text,bytes,size);
        s->clipboard_length=size;s->clipboard_cached=1;++s->clipboard_revision;
    }
    pthread_mutex_unlock(&s->lock);explicit_bzero(bytes,sizeof(bytes));
}
int la_wayland_clipboard_read(void *handle,char *text,uint32_t capacity,uint32_t *length,uint64_t *revision){
    WaylandSession *s=handle;*length=0;
    pthread_mutex_lock(&s->lock);*revision=s->clipboard_revision;
    if(!s->clipboard_granted || s->state!=1){pthread_mutex_unlock(&s->lock);return -EACCES;}
    if(s->clipboard_owner || s->clipboard_cached){
        if(capacity<s->clipboard_length){pthread_mutex_unlock(&s->lock);return -ENOBUFS;}
        *length=s->clipboard_length;if(*length)memcpy(text,s->clipboard_text,*length);
        pthread_mutex_unlock(&s->lock);return 1;
    }
    if(*s->clipboard_mime)s->clipboard_read_pending=1;
    pthread_mutex_unlock(&s->lock);return 0;
}
int la_wayland_clipboard_write(void *handle,const char *text,uint32_t length,uint64_t *revision){
    WaylandSession *s=handle;
    if(length>CLIPBOARD_LIMIT || (!text && length) || (length && (memchr(text,0,length) || !g_utf8_validate(text,length,NULL))))return -EINVAL;
    pthread_mutex_lock(&s->lock);
    if(!s->clipboard_granted || s->state!=1){pthread_mutex_unlock(&s->lock);return -EACCES;}
    explicit_bzero(s->clipboard_text,sizeof(s->clipboard_text));if(length)memcpy(s->clipboard_text,text,length);
    s->clipboard_length=length;s->clipboard_owner=1;s->clipboard_cached=1;s->clipboard_read_pending=0;*revision=++s->clipboard_revision;
    g_strlcpy(s->clipboard_mime,"text/plain;charset=utf-8",sizeof(s->clipboard_mime));
    pthread_mutex_unlock(&s->lock);
    const char *mimes[]={"text/plain;charset=utf-8","text/plain",NULL};GVariantBuilder b;
    g_variant_builder_init(&b,G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&b,"{sv}","mime_types",g_variant_new_strv(mimes,-1));
    GVariant *r=clipboard_call(s,"SetSelection",g_variant_new("(o@a{sv})",s->session,g_variant_builder_end(&b)));
    if(!r){pthread_mutex_lock(&s->lock);s->clipboard_owner=0;s->clipboard_cached=0;explicit_bzero(s->clipboard_text,sizeof(s->clipboard_text));s->clipboard_length=0;pthread_mutex_unlock(&s->lock);return -EIO;}
    g_variant_unref(r);return 0;
}
