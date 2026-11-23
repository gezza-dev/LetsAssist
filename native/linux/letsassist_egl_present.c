#include "letsassist_gpu_surface.h"

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/Xfixes.h>
#include <X11/extensions/shape.h>
#include <libdrm/drm_fourcc.h>
#include <wayland-client.h>
#include <wayland-egl.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    GLuint texture;
    int x, y, w, h;
} Overlay;

typedef struct {
    EGLDisplay display;
    EGLConfig config;
    EGLContext context;
    EGLSurface surface;
    PFNEGLCREATEIMAGEKHRPROC create_image;
    PFNEGLDESTROYIMAGEKHRPROC destroy_image;
    PFNGLEGLIMAGETARGETTEXTURE2DOESPROC bind_image;
    int modifiers, visible;
    int x, y, width, height, scale;
    int32_t cutouts[12];
    GLuint program, vertices, overlay_program;
    Overlay toolbar, toolbar_bar, monitor, cursor;
    GLint size, limit, offset, red, green, blue;
    Display *x11;
    Window child;
    Colormap colormap;
    struct wl_display *wayland;
    struct wl_event_queue *queue;
    struct wl_compositor *compositor;
    struct wl_subcompositor *subcompositor;
    struct wl_surface *wl_surface;
    struct wl_subsurface *subsurface;
    struct wl_egl_window *egl_window;
} Presenter;

static void registry_add(void *data, struct wl_registry *registry, uint32_t name,
                         const char *interface, uint32_t version) {
    Presenter *p=data;
    if(!strcmp(interface,wl_compositor_interface.name) && version>=3)
        p->compositor=wl_registry_bind(registry,name,&wl_compositor_interface,3);
    else if(!strcmp(interface,wl_subcompositor_interface.name))
        p->subcompositor=wl_registry_bind(registry,name,&wl_subcompositor_interface,1);
}

static void registry_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data;
    (void)registry;
    (void)name;
}

static int setup_wayland(Presenter *p, struct wl_surface *parent, int width, int height, int scale) {
    static const struct wl_registry_listener listener={registry_add,registry_remove};
    p->queue=wl_display_create_queue(p->wayland);
    if(!p->queue)return 0;
    struct wl_display *wrapped=wl_proxy_create_wrapper(p->wayland);
    if(!wrapped)return 0;
    wl_proxy_set_queue((struct wl_proxy *)wrapped,p->queue);
    struct wl_registry *registry=wl_display_get_registry(wrapped);
    wl_proxy_wrapper_destroy(wrapped);
    if(!registry)return 0;
    wl_registry_add_listener(registry,&listener,p);
    int roundtrip=wl_display_roundtrip_queue(p->wayland,p->queue);
    wl_registry_destroy(registry);
    if(roundtrip<0 || !p->compositor || !p->subcompositor)return 0;
    p->wl_surface=wl_compositor_create_surface(p->compositor);
    if(!p->wl_surface)return 0;
    p->subsurface=wl_subcompositor_get_subsurface(p->subcompositor,p->wl_surface,parent);
    if(!p->subsurface)return 0;
    wl_subsurface_set_desync(p->subsurface);
    struct wl_region *empty=wl_compositor_create_region(p->compositor);
    if(!empty)return 0;
    wl_surface_set_input_region(p->wl_surface,empty);
    wl_region_destroy(empty);
    p->egl_window=wl_egl_window_create(p->wl_surface,width*scale,height*scale);
    if(!p->egl_window)return 0;
    p->surface=eglCreateWindowSurface(p->display,p->config,(EGLNativeWindowType)p->egl_window,NULL);
    return p->surface!=EGL_NO_SURFACE;
}

static int setup_x11(Presenter *p, Window parent, int width, int height) {
    EGLint visual_id;
    int count,event_base,error_base;
    if(!XFixesQueryExtension(p->x11,&event_base,&error_base) ||
       !eglGetConfigAttrib(p->display,p->config,EGL_NATIVE_VISUAL_ID,&visual_id))return 0;
    XVisualInfo query={.visualid=(VisualID)visual_id};
    XVisualInfo *visual=XGetVisualInfo(p->x11,VisualIDMask,&query,&count);
    if(!visual)return 0;
    p->colormap=XCreateColormap(p->x11,parent,visual->visual,AllocNone);
    XSetWindowAttributes attributes={.colormap=p->colormap,.border_pixel=0};
    p->child=XCreateWindow(p->x11,parent,0,0,width,height,0,visual->depth,
                           InputOutput,visual->visual,CWColormap|CWBorderPixel,&attributes);
    XFree(visual);
    if(!p->child)return 0;
    XserverRegion empty=XFixesCreateRegion(p->x11,NULL,0);
    XFixesSetWindowShapeRegion(p->x11,p->child,ShapeInput,0,0,empty);
    XFixesDestroyRegion(p->x11,empty);
    XSync(p->x11,False);
    p->surface=eglCreateWindowSurface(p->display,p->config,(EGLNativeWindowType)p->child,NULL);
    return p->surface!=EGL_NO_SURFACE;
}

static GLuint shader(GLenum type, const char *source) {
    GLuint id=glCreateShader(type);
    glShaderSource(id,1,&source,NULL);
    glCompileShader(id);
    GLint compiled;
    glGetShaderiv(id,GL_COMPILE_STATUS,&compiled);
    if(compiled)return id;
    glDeleteShader(id);
    return 0;
}

static GLuint make_program(const char *fragment) {
    const char *vertex=
        "attribute vec2 position;attribute vec2 uv;varying vec2 coord;"
        "void main(){gl_Position=vec4(position,0.,1.);coord=uv;}";
    GLuint vs=shader(GL_VERTEX_SHADER,vertex),fs=shader(GL_FRAGMENT_SHADER,fragment);
    GLuint program=0;
    GLint linked=0;
    if(vs && fs) {
        program=glCreateProgram();
        glAttachShader(program,vs);
        glAttachShader(program,fs);
        glBindAttribLocation(program,0,"position");
        glBindAttribLocation(program,1,"uv");
        glLinkProgram(program);
        glGetProgramiv(program,GL_LINK_STATUS,&linked);
    }
    if(vs)glDeleteShader(vs);
    if(fs)glDeleteShader(fs);
    if(linked)return program;
    if(program)glDeleteProgram(program);
    return 0;
}

static int setup_gl(Presenter *p) {
    const char *renderer=(const char *)glGetString(GL_RENDERER);
    if(!renderer || strstr(renderer,"llvmpipe") || strstr(renderer,"softpipe") ||
       strstr(renderer,"Software Rasterizer"))return 0;
    const char *fragment=
        "precision mediump float;varying vec2 coord;"
        "uniform sampler2D planeY,planeUV;uniform vec2 extent;uniform vec4 edge;"
        "uniform vec3 offset,red,green,blue;"
        "void main(){vec2 pos=coord*extent;"
        "vec3 yuv=vec3(texture2D(planeY,min(pos,edge.xy)).r,"
        "texture2D(planeUV,min(pos,edge.zw)).rg)-offset;"
        "gl_FragColor=vec4(dot(red,yuv),dot(green,yuv),dot(blue,yuv),1.);}";
    p->program=make_program(fragment);
    p->overlay_program=make_program(
        "precision mediump float;varying vec2 coord;uniform sampler2D popup;"
        "void main(){gl_FragColor=texture2D(popup,coord);}");
    if(!p->program || !p->overlay_program)return 0;

    glUseProgram(p->program);
    glUniform1i(glGetUniformLocation(p->program,"planeY"),0);
    glUniform1i(glGetUniformLocation(p->program,"planeUV"),1);
    p->size=glGetUniformLocation(p->program,"extent");
    p->limit=glGetUniformLocation(p->program,"edge");
    p->offset=glGetUniformLocation(p->program,"offset");
    p->red=glGetUniformLocation(p->program,"red");
    p->green=glGetUniformLocation(p->program,"green");
    p->blue=glGetUniformLocation(p->program,"blue");

    const GLfloat quad[]={-1,-1,0,1, 1,-1,1,1, -1,1,0,0, 1,1,1,0};
    glGenBuffers(1,&p->vertices);
    glBindBuffer(GL_ARRAY_BUFFER,p->vertices);
    glBufferData(GL_ARRAY_BUFFER,sizeof(quad),quad,GL_STATIC_DRAW);
    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,4*sizeof(GLfloat),NULL);
    glVertexAttribPointer(1,2,GL_FLOAT,GL_FALSE,4*sizeof(GLfloat),(void *)(2*sizeof(GLfloat)));
    return glGetError()==GL_NO_ERROR;
}

void la_linux_present_close(void *handle) {
    Presenter *p=handle;
    if(!p)return;
    if(p->context!=EGL_NO_CONTEXT) {
        if(eglGetCurrentContext()==p->context)
            eglMakeCurrent(p->display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
        eglDestroyContext(p->display,p->context);
    }
    if(p->surface!=EGL_NO_SURFACE)eglDestroySurface(p->display,p->surface);
    if(p->wayland) {
        if(p->egl_window)wl_egl_window_destroy(p->egl_window);
        if(p->subsurface)wl_subsurface_destroy(p->subsurface);
        if(p->wl_surface)wl_surface_destroy(p->wl_surface);
        if(p->subcompositor)wl_subcompositor_destroy(p->subcompositor);
        if(p->compositor)wl_compositor_destroy(p->compositor);
        if(p->queue)wl_event_queue_destroy(p->queue);
        wl_display_flush(p->wayland);
    } else if(p->x11) {
        if(p->display!=EGL_NO_DISPLAY)eglTerminate(p->display);
        if(p->child)XDestroyWindow(p->x11,p->child);
        if(p->colormap)XFreeColormap(p->x11,p->colormap);
        XCloseDisplay(p->x11);
    }
    eglReleaseThread();
    free(p);
}

void *la_linux_present_open(uintptr_t parent, void *wayland, int width, int height, int scale) {
    Presenter *p=calloc(1,sizeof(*p));
    if(!p)return NULL;
    p->wayland=wayland;
    if(wayland) {
        p->display=eglGetPlatformDisplay(EGL_PLATFORM_WAYLAND_KHR,wayland,NULL);
    } else {
        p->x11=XOpenDisplay(NULL);
        if(!p->x11)goto fail;
        p->display=eglGetPlatformDisplay(EGL_PLATFORM_X11_KHR,p->x11,NULL);
    }
    if(p->display==EGL_NO_DISPLAY || !eglInitialize(p->display,NULL,NULL) ||
       !eglBindAPI(EGL_OPENGL_ES_API))goto fail;
    const char *extensions=eglQueryString(p->display,EGL_EXTENSIONS);
    if(!extensions || !strstr(extensions,"EGL_EXT_image_dma_buf_import"))goto fail;
    p->modifiers=strstr(extensions,"EGL_EXT_image_dma_buf_import_modifiers")!=NULL;
    p->create_image=(PFNEGLCREATEIMAGEKHRPROC)eglGetProcAddress("eglCreateImageKHR");
    p->destroy_image=(PFNEGLDESTROYIMAGEKHRPROC)eglGetProcAddress("eglDestroyImageKHR");
    p->bind_image=(PFNGLEGLIMAGETARGETTEXTURE2DOESPROC)eglGetProcAddress("glEGLImageTargetTexture2DOES");
    if(!p->create_image || !p->destroy_image || !p->bind_image)goto fail;
    const EGLint config[]={EGL_SURFACE_TYPE,EGL_WINDOW_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_ALPHA_SIZE,wayland?8:0,EGL_NONE};
    EGLint count;
    if(!eglChooseConfig(p->display,config,&p->config,1,&count) || count<1)goto fail;
    if(!(wayland?setup_wayland(p,(struct wl_surface *)parent,width,height,scale):
                 setup_x11(p,(Window)parent,width,height)))goto fail;
    const EGLint context[]={EGL_CONTEXT_CLIENT_VERSION,2,EGL_NONE};
    p->context=eglCreateContext(p->display,p->config,EGL_NO_CONTEXT,context);
    if(p->context==EGL_NO_CONTEXT || !eglMakeCurrent(p->display,p->surface,p->surface,p->context) ||
       !setup_gl(p))goto fail;
    eglSwapInterval(p->display,0);
    return p;
fail:
    la_linux_present_close(p);
    return NULL;
}

void la_linux_present_hide(void *handle) {
    Presenter *p=handle;
    if(!p || !p->visible)return;
    p->visible=0;
    if(p->wayland) {
        wl_surface_attach(p->wl_surface,NULL,0,0);
        wl_surface_commit(p->wl_surface);
        wl_display_flush(p->wayland);
    } else {
        XUnmapWindow(p->x11,p->child);
        XFlush(p->x11);
    }
}

static int update_overlay(Overlay *overlay, int x, int y, int w, int h,
                          const uint8_t *rgba, int sw, int sh) {
    if(w<=0 || h<=0) {
        overlay->w=0;
        return 1;
    }
    if(rgba) {
        if(sw<1 || sh<1)return 0;
        if(!overlay->texture)glGenTextures(1,&overlay->texture);
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D,overlay->texture);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
        glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA,sw,sh,0,GL_RGBA,GL_UNSIGNED_BYTE,rgba);
        if(glGetError()!=GL_NO_ERROR) {
            overlay->w=0;
            return 0;
        }
    }
    if(!overlay->texture)return 0;
    overlay->x=x;overlay->y=y;overlay->w=w;overlay->h=h;
    return 1;
}

int la_linux_present_toolbar(void *handle, int x, int y, int w, int h,
                             const uint8_t *rgba, int sw, int sh) {
    Presenter *p=handle;
    return update_overlay(&p->toolbar,x,y,rgba?w:0,h,rgba,sw,sh);
}

int la_linux_present_toolbar_bar(void *handle, int x, int y, int w, int h,
                                 const uint8_t *rgba, int sw, int sh) {
    Presenter *p=handle;
    return update_overlay(&p->toolbar_bar,x,y,rgba?w:0,h,rgba,sw,sh);
}

int la_linux_present_monitor(void *handle, int x, int y, int w, int h,
                             const uint8_t *rgba, int sw, int sh) {
    Presenter *p=handle;
    return update_overlay(&p->monitor,x,y,rgba?w:0,h,rgba,sw,sh);
}

int la_linux_present_cursor(void *handle, int x, int y, int w, int h,
                            const uint8_t *rgba, int sw, int sh) {
    Presenter *p=handle;
    return update_overlay(&p->cursor,x,y,w,h,rgba,sw,sh);
}

static void draw_overlay(Presenter *p, const Overlay *overlay, int w, int h, int scale) {
    if(overlay->w<=0)return;
    int left=p->wayland?p->x:0;
    int clip_padding=p->wayland && (p->x>0 || p->y>0);
    if(clip_padding) {
        glEnable(GL_SCISSOR_TEST);
        glScissor(left*scale,0,w*scale,h*scale);
    }
    glViewport((left+overlay->x)*scale,(h-overlay->y-overlay->h)*scale,overlay->w*scale,overlay->h*scale);
    glUseProgram(p->overlay_program);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D,overlay->texture);
    glEnable(GL_BLEND);
    glBlendFuncSeparate(GL_SRC_ALPHA,GL_ONE_MINUS_SRC_ALPHA,GL_ONE,GL_ONE_MINUS_SRC_ALPHA);
    glDrawArrays(GL_TRIANGLE_STRIP,0,4);
    glDisable(GL_BLEND);
    if(clip_padding)glDisable(GL_SCISSOR_TEST);
    glUseProgram(p->program);
    glViewport(left*scale,0,w*scale,h*scale);
}

static EGLImageKHR import_plane(Presenter *p, const VADRMPRIMESurfaceDescriptor *desc, int i) {
    if(desc->layers[i].num_planes!=1 || desc->layers[i].object_index[0]>=desc->num_objects)
        return EGL_NO_IMAGE_KHR;
    unsigned object=desc->layers[i].object_index[0];
    uint64_t modifier=desc->objects[object].drm_format_modifier;
    EGLint attrs[]={EGL_WIDTH,(EGLint)(i?(desc->width+1)/2:desc->width),
        EGL_HEIGHT,(EGLint)(i?(desc->height+1)/2:desc->height),
        EGL_LINUX_DRM_FOURCC_EXT,(EGLint)desc->layers[i].drm_format,
        EGL_DMA_BUF_PLANE0_FD_EXT,desc->objects[object].fd,
        EGL_DMA_BUF_PLANE0_OFFSET_EXT,(EGLint)desc->layers[i].offset[0],
        EGL_DMA_BUF_PLANE0_PITCH_EXT,(EGLint)desc->layers[i].pitch[0],
        EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,(EGLint)modifier,
        EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,(EGLint)(modifier>>32),EGL_NONE};
    if(!p->modifiers && modifier!=DRM_FORMAT_MOD_INVALID && modifier!=DRM_FORMAT_MOD_LINEAR)
        return EGL_NO_IMAGE_KHR;
    if(modifier==DRM_FORMAT_MOD_INVALID || !p->modifiers)attrs[12]=EGL_NONE;
    return p->create_image(p->display,EGL_NO_CONTEXT,EGL_LINUX_DMA_BUF_EXT,NULL,attrs);
}

static void shape_x11(Presenter *p, int w, int h, const int32_t *cutouts) {
    XRectangle bounds={0,0,(unsigned short)w,(unsigned short)h};
    XserverRegion region=XFixesCreateRegion(p->x11,&bounds,1);
    for(int i=0;i<3;i++) {
        const int32_t *r=cutouts+i*4;
        if(r[2]<=0 || r[3]<=0)continue;
        XRectangle rect={(short)r[0],(short)r[1],(unsigned short)r[2],(unsigned short)r[3]};
        XserverRegion cut=XFixesCreateRegion(p->x11,&rect,1);
        XFixesSubtractRegion(p->x11,region,region,cut);
        XFixesDestroyRegion(p->x11,cut);
    }
    XFixesSetWindowShapeRegion(p->x11,p->child,ShapeBounding,0,0,region);
    XFixesDestroyRegion(p->x11,region);
}

static void update_layout(Presenter *p, int x, int y, int w, int h, int scale,
                          const int32_t *cutouts) {
    int moved=p->x!=x || p->y!=y;
    int resized=p->width!=w || p->height!=h || p->scale!=scale;
    if(p->wayland) {
        /* A subsurface position only takes effect on a parent commit. Keep
         * the surface at the parent's origin and draw the letterbox padding
         * inside the same buffer as the video. */
        if(p->x+p->width!=x+w || p->y+p->height!=y+h || p->scale!=scale) {
            wl_surface_set_buffer_scale(p->wl_surface,scale);
            wl_egl_window_resize(p->egl_window,(x+w)*scale,(y+h)*scale,0,0);
        }
    } else {
        int reshaped=resized || memcmp(p->cutouts,cutouts,sizeof(p->cutouts));
        if(moved || resized)XMoveResizeWindow(p->x11,p->child,x,y,w,h);
        if(reshaped)shape_x11(p,w,h,cutouts);
        int mapped=!p->visible;
        if(mapped) {
            XMapWindow(p->x11,p->child);
            p->visible=1;
        }
        if(moved || reshaped || mapped)XSync(p->x11,False);
    }
    p->x=x;p->y=y;p->width=w;p->height=h;p->scale=scale;
    memcpy(p->cutouts,cutouts,sizeof(p->cutouts));
    if(resized || moved)glViewport(p->wayland?x*scale:0,0,w*scale,h*scale);
}

int la_linux_present_frame(void *handle, void *frame, int x, int y, int w, int h,
                           int scale, const int32_t *cutouts) {
    Presenter *p=handle;
    VADRMPRIMESurfaceDescriptor desc;
    uint32_t width,height;
    int matrix,full;
    if(!la_linux_video_surface_export(frame,&desc,&matrix,&full,&width,&height) ||
       desc.fourcc!=DRM_FORMAT_NV12 || desc.num_layers!=2 || !desc.width || !desc.height ||
       width>desc.width || height>desc.height)return 0;

    EGLImageKHR images[2]={EGL_NO_IMAGE_KHR,EGL_NO_IMAGE_KHR};
    GLuint textures[2]={0,0};
    int success=0;
    glGenTextures(2,textures);
    for(int i=0;i<2;i++) {
        images[i]=import_plane(p,&desc,i);
        if(images[i]==EGL_NO_IMAGE_KHR)goto cleanup;
        glActiveTexture(GL_TEXTURE0+i);
        glBindTexture(GL_TEXTURE_2D,textures[i]);
        p->bind_image(GL_TEXTURE_2D,images[i]);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
        if(glGetError()!=GL_NO_ERROR)goto cleanup;
    }
    update_layout(p,x,y,w,h,scale,cutouts);
    if(p->wayland && (x>0 || y>0)) {
        glClearColor(0.f,0.f,0.f,0.f);
        glClear(GL_COLOR_BUFFER_BIT);
    }
    glUniform2f(p->size,(float)width/desc.width,(float)height/desc.height);
    glUniform4f(p->limit,(width-.5f)/desc.width,(height-.5f)/desc.height,
        ((width+1)/2-.5f)/((desc.width+1)/2),((height+1)/2-.5f)/((desc.height+1)/2));
    const float luma=full?1.f:255.f/219.f,chroma=full?1.f:255.f/224.f;
    glUniform3f(p->offset,full?0.f:16.f/255.f,128.f/255.f,128.f/255.f);
    glUniform3f(p->red,luma,0.f,(matrix==709?1.5748f:1.402f)*chroma);
    glUniform3f(p->green,luma,(matrix==709?-.1873f:-.3441f)*chroma,(matrix==709?-.4681f:-.7141f)*chroma);
    glUniform3f(p->blue,luma,(matrix==709?1.8556f:1.772f)*chroma,0.f);
    glDrawArrays(GL_TRIANGLE_STRIP,0,4);
    draw_overlay(p,&p->cursor,w,h,scale);
    draw_overlay(p,&p->monitor,w,h,scale);
    draw_overlay(p,&p->toolbar_bar,w,h,scale);
    if(p->wayland) {
        glEnable(GL_SCISSOR_TEST);
        glClearColor(0.f,0.f,0.f,0.f);
        for(int i=0;i<3;i++) {
            const int32_t *r=cutouts+i*4;
            if(r[2]<=0 || r[3]<=0)continue;
            glScissor((x+r[0])*scale,(h-r[1]-r[3])*scale,r[2]*scale,r[3]*scale);
            glClear(GL_COLOR_BUFFER_BIT);
        }
        glDisable(GL_SCISSOR_TEST);
    }
    draw_overlay(p,&p->toolbar,w,h,scale);
    // Finish sampling before the decoder can recycle the leased VAAPI surface.
    glFinish();
    if(glGetError()!=GL_NO_ERROR || !eglSwapBuffers(p->display,p->surface))goto cleanup;
    if(p->wayland) {
        wl_display_dispatch_queue_pending(p->wayland,p->queue);
        wl_display_flush(p->wayland);
    }
    p->visible=1;
    success=1;
cleanup:
    glDeleteTextures(2,textures);
    for(int i=0;i<2;i++)if(images[i]!=EGL_NO_IMAGE_KHR)p->destroy_image(p->display,images[i]);
    return success;
}
