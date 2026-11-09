/* Qt owns the GL context and backing-store integration. Imported DMA-BUFs
 * remain leased until all GPU sampling has completed. No desktop pixels leave
 * the VAAPI/EGL path unless the caller explicitly requests materialization. */
#include "letsassist_gpu_surface.h"
#include <QOpenGLWidget>
#include <QOpenGLFunctions>
#include <QOpenGLShaderProgram>
#include <QOpenGLContext>
#include <QSurfaceFormat>
#include <QThread>
#include <QElapsedTimer>
#include <QApplication>
#include <QImage>
#include <QMenu>
#include <QEvent>
#include <QTimer>
#include <QPainter>
#include <QPainterPath>
#include <QVariant>
#include <QGraphicsOpacityEffect>
#include <QWindow>
#include <QSet>
#include <QVector>
#include <type_traits>
#include "letsassist_native_gl_host.h"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <drm_fourcc.h>
#include <cstdio>
#include <cstring>
#include <cfenv>
#include <functional>
#include <utility>

static bool unifiedGlFormat=false;
static bool nativeGlConfigured=false;

// The toolbar artwork and captions contain no solid white foreground.
// Only the solid white surface gets alpha; hover, text and icons keep
// their original pixels. Never capture or read back the video itself.
class ToolbarSurfaceEffect final : public QGraphicsEffect {
    static constexpr int opacity=224;
    bool native=false;
protected:
    void draw(QPainter *painter) override {
        QPoint offset;
        const auto source=sourcePixmap(Qt::LogicalCoordinates,&offset,NoPad);
        if(source.isNull())return;
        auto image=source.toImage().convertToFormat(QImage::Format_ARGB32_Premultiplied);
        QImage next;
        if(native)next=QImage(image.size(),QImage::Format_RGBA8888_Premultiplied);
        for(int y=0;y<image.height();++y){
            auto pixels=reinterpret_cast<QRgb *>(image.scanLine(y));
            auto row=native?next.scanLine(y):nullptr;
            for(int x=0;x<image.width();++x){
                const bool background=pixels[x]==qRgb(255,255,255);
                if(native){row[4*x]=row[4*x+1]=row[4*x+2]=0;row[4*x+3]=background?255-opacity:0;}
                else if(background)pixels[x]=qRgba(opacity,opacity,opacity,opacity);
            }
        }
        if(native){
            painter->drawPixmap(offset,source);
            if(mask!=next){mask=std::move(next);if(repaintVideo)repaintVideo();}
        }else painter->drawImage(offset,image);
    }
public:
    explicit ToolbarSurfaceEffect(QWidget *owner):QGraphicsEffect(owner){}
    QImage mask;
    std::function<void()> repaintVideo;
    void setNative(bool enabled){
        if(native==enabled)return;
        native=enabled;mask=QImage();update();
    }
};

template<class Host> class LinuxVideoSurface:public Host,protected QOpenGLFunctions {
public:
    using Host::context;using Host::width;using Host::height;using Host::devicePixelRatioF;
    using Host::isVisible;using Host::geometry;using Host::setGeometry;using Host::setVisible;
    using Host::lower;using Host::update;using Host::setAttribute;using Host::setFocusPolicy;
    using Host::setFormat;using Host::hide;using Host::makeCurrent;using Host::doneCurrent;using Host::isValid;
private:
    QVector<QRect> overlays;
    QVector<QPointer<QWidget>> toolbarPanels;
    QRect translucentOverlay;float overlayOpacity=195.f/255.f;
    void *frame=nullptr;
    QImage cursorImage;QRect cursorRect;
    QOpenGLShaderProgram program,cursorProgram;GLuint cursorTexture=0,cursorVertices=0;
    GLuint textures[2]={0,0},vertices=0;
    EGLImageKHR images[2]={EGL_NO_IMAGE_KHR,EGL_NO_IMAGE_KHR};
    EGLDisplay display=EGL_NO_DISPLAY;
    PFNEGLCREATEIMAGEKHRPROC createImage=nullptr;
    PFNEGLDESTROYIMAGEKHRPROC destroyImage=nullptr;
    typedef void (*ImageTarget)(GLenum,void *);
    ImageTarget imageTarget=nullptr;
    QElapsedTimer queued,progress;bool ready=false;uint64_t lastPresented=0;float visibleX=1.f,visibleY=1.f;QVector2D minimumY,maximumY,minimumUV,maximumUV;
    void clearImages(){
        if(ready)glFinish();
        for(int i=0;i<2;i++)if(images[i]!=EGL_NO_IMAGE_KHR){destroyImage(display,images[i]);images[i]=EGL_NO_IMAGE_KHR;}
    }
    bool importFrame(int &matrix,int &full){
        VADRMPRIMESurfaceDescriptor drm={};uint32_t visibleW=0,visibleH=0;
        if(!la_linux_video_surface_export(frame,&drm,&matrix,&full,&visibleW,&visibleH)||drm.num_layers!=2||drm.fourcc!=DRM_FORMAT_NV12)return false;
        if(!drm.width||!drm.height||visibleW>drm.width||visibleH>drm.height)return false;
        visibleX=float(visibleW)/drm.width;visibleY=float(visibleH)/drm.height;
        minimumY=QVector2D(.5f/drm.width,.5f/drm.height);
        maximumY=QVector2D((visibleW-.5f)/drm.width,(visibleH-.5f)/drm.height);
        minimumUV=QVector2D(.5f/((drm.width+1)/2),.5f/((drm.height+1)/2));
        maximumUV=QVector2D(((visibleW+1)/2-.5f)/((drm.width+1)/2),((visibleH+1)/2-.5f)/((drm.height+1)/2));
        for(unsigned i=0;i<2;i++){
            auto &layer=drm.layers[i];
            if(layer.num_planes!=1||layer.object_index[0]>=drm.num_objects)return false;
            auto &object=drm.objects[layer.object_index[0]];
            EGLint attributes[]={EGL_WIDTH,EGLint(i?(drm.width+1)/2:drm.width),EGL_HEIGHT,EGLint(i?(drm.height+1)/2:drm.height),
                EGL_LINUX_DRM_FOURCC_EXT,EGLint(layer.drm_format),EGL_DMA_BUF_PLANE0_FD_EXT,object.fd,
                EGL_DMA_BUF_PLANE0_OFFSET_EXT,EGLint(layer.offset[0]),EGL_DMA_BUF_PLANE0_PITCH_EXT,EGLint(layer.pitch[0]),
                EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,EGLint(object.drm_format_modifier&0xffffffffu),
                EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,EGLint(object.drm_format_modifier>>32),EGL_NONE};
            if(object.drm_format_modifier==DRM_FORMAT_MOD_INVALID)attributes[12]=EGL_NONE;
            images[i]=createImage(display,EGL_NO_CONTEXT,EGL_LINUX_DMA_BUF_EXT,nullptr,attributes);
            if(images[i]==EGL_NO_IMAGE_KHR)return false;
            glActiveTexture(GL_TEXTURE0+i);glBindTexture(GL_TEXTURE_2D,textures[i]);imageTarget(GL_TEXTURE_2D,images[i]);
            if(glGetError()!=GL_NO_ERROR)return false;
        }
        return true;
    }
    void compositeImage(const QImage &image,const QRect &rect,bool mask){
        if(!image.isNull()){
            float left=2.f*rect.x()/width()-1.f,right=2.f*(rect.x()+rect.width())/width()-1.f;
            float top=1.f-2.f*rect.y()/height(),bottom=1.f-2.f*(rect.y()+rect.height())/height();
            const float quad[]={left,bottom,0,1,right,bottom,1,1,left,top,0,0,right,top,1,0};
            auto rgba=image.convertToFormat(QImage::Format_RGBA8888_Premultiplied);
            glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,cursorTexture);
            glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
            glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
            glPixelStorei(GL_UNPACK_ALIGNMENT,1);
            if(context()->format().majorVersion()>=3){glPixelStorei(0x0CF2,0);glPixelStorei(0x0CF3,0);glPixelStorei(0x0CF4,0);}
            glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA,rgba.width(),rgba.height(),0,GL_RGBA,GL_UNSIGNED_BYTE,rgba.constBits());
            cursorProgram.bind();cursorProgram.setUniformValue("glyph",0);

            glBindBuffer(GL_ARRAY_BUFFER,cursorVertices);glBufferData(GL_ARRAY_BUFFER,sizeof(quad),quad,GL_STREAM_DRAW);
            glEnableVertexAttribArray(0);glEnableVertexAttribArray(1);glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,4*sizeof(float),nullptr);
            glVertexAttribPointer(1,2,GL_FLOAT,GL_FALSE,4*sizeof(float),(void *)(2*sizeof(float)));
            glEnable(GL_BLEND);glBlendEquation(GL_FUNC_ADD);if(mask)glBlendFunc(GL_ZERO,GL_SRC_ALPHA);else glBlendFuncSeparate(GL_ONE,GL_ONE_MINUS_SRC_ALPHA,GL_ONE,GL_ONE_MINUS_SRC_ALPHA);glDrawArrays(GL_TRIANGLE_STRIP,0,4);glDisable(GL_BLEND);
            glDisableVertexAttribArray(0);glDisableVertexAttribArray(1);cursorProgram.release();
        }
    }
protected:
    void initializeGL()override{
        fenv_t saved;feholdexcept(&saved);struct Restore{fenv_t *s;~Restore(){fesetenv(s);}}restore{&saved};
        initializeOpenGLFunctions();display=eglGetCurrentDisplay();
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value)fprintf(stderr,"Native GL initialized: GLES=%d version=%d.%d EGL=%p\n",int(context()->isOpenGLES()),context()->format().majorVersion(),context()->format().minorVersion(),static_cast<void *>(display));
        const char *extensions=display==EGL_NO_DISPLAY?nullptr:eglQueryString(display,EGL_EXTENSIONS);
        if(!extensions||!strstr(extensions,"EGL_EXT_image_dma_buf_import")){failed=true;return;}
        createImage=(PFNEGLCREATEIMAGEKHRPROC)eglGetProcAddress("eglCreateImageKHR");
        destroyImage=(PFNEGLDESTROYIMAGEKHRPROC)eglGetProcAddress("eglDestroyImageKHR");
        imageTarget=(ImageTarget)context()->getProcAddress("glEGLImageTargetTexture2DOES");
        if(!createImage||!destroyImage||!imageTarget){failed=true;return;}
        const char *vertex="attribute vec2 position;attribute vec2 uv;uniform vec2 uvScale;varying vec2 coord;void main(){gl_Position=vec4(position,0.,1.);coord=uv*uvScale;}";
        const char *fragment="#ifdef GL_ES\nprecision mediump float;\n#endif\nvarying vec2 coord;uniform sampler2D planeY;uniform sampler2D planeUV;uniform vec2 rangeY;uniform vec2 minimumY;uniform vec2 maximumY;uniform vec2 minimumUV;uniform vec2 maximumUV;uniform vec3 red;uniform vec3 green;uniform vec3 blue;void main(){vec2 c=texture2D(planeUV,clamp(coord,minimumUV,maximumUV)).rg-vec2(0.5);vec3 yuv=vec3((texture2D(planeY,clamp(coord,minimumY,maximumY)).r-rangeY.x)*rangeY.y,c);gl_FragColor=vec4(dot(red,yuv),dot(green,yuv),dot(blue,yuv),1.);}";
        if(!program.addShaderFromSourceCode(QOpenGLShader::Vertex,vertex)||!program.addShaderFromSourceCode(QOpenGLShader::Fragment,fragment)){failed=true;return;}
        program.bindAttributeLocation("position",0);program.bindAttributeLocation("uv",1);
        if(!program.link()){failed=true;return;}
        const float quad[]={-1,-1,0,1, 1,-1,1,1, -1,1,0,0, 1,1,1,0};
        glGenBuffers(1,&vertices);glBindBuffer(GL_ARRAY_BUFFER,vertices);glBufferData(GL_ARRAY_BUFFER,sizeof(quad),quad,GL_STATIC_DRAW);
        glGenTextures(2,textures);
        for(int i=0;i<2;i++){glBindTexture(GL_TEXTURE_2D,textures[i]);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);}
        if(!cursorProgram.addShaderFromSourceCode(QOpenGLShader::Vertex,"attribute vec2 position;attribute vec2 uv;varying vec2 coord;void main(){gl_Position=vec4(position,0.,1.);coord=uv;}")||
           !cursorProgram.addShaderFromSourceCode(QOpenGLShader::Fragment,"#ifdef GL_ES\nprecision mediump float;\n#endif\nvarying vec2 coord;uniform sampler2D glyph;void main(){gl_FragColor=texture2D(glyph,coord);}")){failed=true;return;}
        cursorProgram.bindAttributeLocation("position",0);cursorProgram.bindAttributeLocation("uv",1);if(!cursorProgram.link()){failed=true;return;}
        glGenTextures(1,&cursorTexture);glGenBuffers(1,&cursorVertices);
        ready=true;
    }
    void paintGL()override{
        fenv_t saved;feholdexcept(&saved);struct Restore{fenv_t *s;~Restore(){fesetenv(s);}}restore{&saved};
        if(!ready||failed||!frame)return;
        clearImages();int matrix=601,full=0;
        if(!importFrame(matrix,full)){fprintf(stderr,"Video surface import failed GL=%x EGL=%x\n",glGetError(),eglGetError());clearImages();failed=true;return;}
        int pixelWidth=qRound(width()*devicePixelRatioF()),pixelHeight=qRound(height()*devicePixelRatioF());
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value){
            EGLint w=0,h=0;auto target=eglGetCurrentSurface(EGL_DRAW);
            if(eglQuerySurface(display,target,EGL_WIDTH,&w)&&eglQuerySurface(display,target,EGL_HEIGHT,&h)&&w>0&&h>0){pixelWidth=w;pixelHeight=h;}
        }
        glViewport(0,0,pixelWidth,pixelHeight);
        program.bind();program.setUniformValue("uvScale",QVector2D(visibleX,visibleY));program.setUniformValue("planeY",0);program.setUniformValue("planeUV",1);
        program.setUniformValue("minimumY",minimumY);program.setUniformValue("maximumY",maximumY);
        program.setUniformValue("minimumUV",minimumUV);program.setUniformValue("maximumUV",maximumUV);
        program.setUniformValue("rangeY",QVector2D(full?0.f:16.f/255.f,full?1.f:255.f/219.f));
        const float chroma=full?1.f:255.f/224.f;
        program.setUniformValue("red",QVector3D(1,0,(matrix==709?1.5748f:1.402f)*chroma));
        program.setUniformValue("green",QVector3D(1,(matrix==709?-.187324f:-.344136f)*chroma,(matrix==709?-.468124f:-.714136f)*chroma));
        program.setUniformValue("blue",QVector3D(1,(matrix==709?1.8556f:1.772f)*chroma,0));
        glBindBuffer(GL_ARRAY_BUFFER,vertices);glEnableVertexAttribArray(0);glEnableVertexAttribArray(1);
        glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,4*sizeof(float),nullptr);glVertexAttribPointer(1,2,GL_FLOAT,GL_FALSE,4*sizeof(float),(void *)(2*sizeof(float)));
        glDrawArrays(GL_TRIANGLE_STRIP,0,4);glDisableVertexAttribArray(0);glDisableVertexAttribArray(1);program.release();
        if(glGetError()!=GL_NO_ERROR){failed=true;return;}
        compositeImage(cursorImage,cursorRect,false);
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value){
            glEnable(GL_SCISSOR_TEST);glClearColor(0,0,0,0);
            if(qgetenv("LETSASSIST_NATIVE_GL_DEBUG")=="1"){
                GLint alpha=0;GLboolean mask[4];glGetIntegerv(GL_ALPHA_BITS,&alpha);glGetBooleanv(GL_COLOR_WRITEMASK,mask);
                fprintf(stderr,"Native clear alpha bits=%d mask=%d%d%d%d size=%dx%d\n",int(alpha),int(mask[0]),int(mask[1]),int(mask[2]),int(mask[3]),width(),height());
            }
            for(auto area:overlays){area=area.intersected(QRect(0,0,width(),height()));
                bool hasMask=false;
                for(const auto &panel:toolbarPanels){
                    if(!panel||!panel->isVisible())continue;
                    auto rect=panel->geometry().translated(-geometry().topLeft());
                    if(rect.intersected(QRect(0,0,width(),height()))!=area)continue;
                    auto effect=dynamic_cast<ToolbarSurfaceEffect *>(panel->graphicsEffect());
                    if(effect&&!effect->mask.isNull()){hasMask=true;break;}
                }
                if(hasMask)continue;
                if(area.isEmpty())continue;double scaleX=double(pixelWidth)/width(),scaleY=double(pixelHeight)/height();
                int left=qRound(area.x()*scaleX),right=qRound((area.x()+area.width())*scaleX);
                int bottom=qRound((height()-area.y()-area.height())*scaleY),top=qRound((height()-area.y())*scaleY);
                glScissor(left,bottom,right-left,top-bottom);
                glClear(GL_COLOR_BUFFER_BIT);
            }
            // Native video is above the raster controls. Attenuating its
            // premultiplied color/alpha reveals the opaque panel below with
            // the same whole-panel opacity as Cocoa, without video readback.
            auto monitor=QRegion(translucentOverlay.intersected(QRect(0,0,width(),height())));
            for(const auto &bar:overlays)monitor-=QRegion(bar);
            for(const auto &area:monitor){
                double sx=double(pixelWidth)/width(),sy=double(pixelHeight)/height();
                int left=qRound(area.x()*sx),right=qRound((area.x()+area.width())*sx);
                int bottom=qRound((height()-area.bottom()-1)*sy),top=qRound((height()-area.y())*sy);
                glScissor(left,bottom,right-left,top-bottom);
                program.bind();glBindBuffer(GL_ARRAY_BUFFER,vertices);
                glEnableVertexAttribArray(0);glEnableVertexAttribArray(1);
                glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,4*sizeof(float),nullptr);
                glVertexAttribPointer(1,2,GL_FLOAT,GL_FALSE,4*sizeof(float),(void *)(2*sizeof(float)));
                glEnable(GL_BLEND);glBlendColor(0,0,0,1-overlayOpacity);
                glBlendFunc(GL_ZERO,GL_CONSTANT_ALPHA);glDrawArrays(GL_TRIANGLE_STRIP,0,4);
                glDisable(GL_BLEND);glDisableVertexAttribArray(0);glDisableVertexAttribArray(1);program.release();
            }
            glDisable(GL_SCISSOR_TEST);
            for(const auto &panel:toolbarPanels){
                if(!panel||!panel->isVisible())continue;
                auto effect=dynamic_cast<ToolbarSurfaceEffect *>(panel->graphicsEffect());
                if(effect)compositeImage(effect->mask,panel->geometry().translated(-geometry().topLeft()),true);
            }
        }
        glFinish();paintCount++;if(lastPresented!=submitted){presented++;lastPresented=submitted;lastQueueMs=uint64_t(queued.elapsed());}
    }
public:
    QImage snapshot(){
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value){
            if(qgetenv("LETSASSIST_NATIVE_GL_DEBUG")=="1"){
                fprintf(stderr,"Native snapshot overlays:");for(auto r:overlays)fprintf(stderr," [%d,%d %dx%d]",r.x(),r.y(),r.width(),r.height());fprintf(stderr,"\n");
            }
            return Host::snapshot();
        }else return Host::grabFramebuffer();
    }
    void setOverlays(const QVector<QRect> &areas){
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value){
            toolbarPanels.clear();
            for(auto object:this->parentWidget()->children()){
                auto panel=qobject_cast<QWidget *>(object);
                auto effect=panel?dynamic_cast<ToolbarSurfaceEffect *>(panel->graphicsEffect()):nullptr;
                if(!effect)continue;
                toolbarPanels.append(panel);
                effect->repaintVideo=[video=QPointer<LinuxVideoSurface<Host>>(this)]{if(video)video->update();};
            }
        }
        if(overlays!=areas){overlays=areas;update();}
    }
    void setTranslucentOverlay(const QRect &area,float opacity){if(area!=translucentOverlay||opacity!=overlayOpacity){translucentOverlay=area;overlayOpacity=opacity;update();}}
    void cursor(const QImage &image,const QRect &rect){cursorImage=image;cursorRect=rect;update();}
    void layout(int x,int y,int w,int h,bool visible){
        bool changed=geometry()!=QRect(x,y,w,h)||isVisible()!=visible;
        setGeometry(x,y,w,h);setVisible(visible&&w>0&&h>0);lower();
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value)this->syncGeometry();
        if(changed)update();
        if constexpr(std::is_same<Host,QOpenGLWidget>::value){if(isVisible()&&!isValid())failed=true;}
    }
    bool failed=false;uint64_t paintCount=0,submitted=0,presented=0,replaced=0,lastQueueMs=0;
    explicit LinuxVideoSurface(QWidget *parent):Host(parent){
        setAttribute(Qt::WA_TransparentForMouseEvents);setFocusPolicy(Qt::NoFocus);
        QSurfaceFormat format=QSurfaceFormat::defaultFormat();
        if(!unifiedGlFormat){format.setRenderableType(QSurfaceFormat::OpenGLES);format.setVersion(2,0);}
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value)format.setAlphaBufferSize(8);
        setFormat(format);
        hide();lower();
    }
    ~LinuxVideoSurface()override{
        if(context()&&context()->isValid()){makeCurrent();clearImages();if(ready){glDeleteTextures(2,textures);glDeleteBuffers(1,&vertices);glDeleteTextures(1,&cursorTexture);glDeleteBuffers(1,&cursorVertices);}program.removeAllShaders();cursorProgram.removeAllShaders();doneCurrent();}
        if(frame)la_linux_video_surface_release(frame);
    }
    bool submit(void *value){
        if(failed||!value)return false;
        la_linux_video_surface_retain(value);
        // paintGL finishes sampling before it returns, so a superseded frame
        // can be returned to the decoder pool immediately on this UI thread.
        if(!frame||lastPresented==submitted)progress.start();
        if(frame){if(lastPresented!=submitted)replaced++;la_linux_video_surface_release(frame);}
        frame=value;submitted++;queued.start();update();return true;
    }
    bool hasFailed(){
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value){if(this->surfaceLost()){failed=true;return true;}if(!this->canPresent()){if(progress.isValid())progress.restart();return failed;}}
        if(isVisible()&&lastPresented!=submitted&&progress.isValid()&&progress.elapsed()>1000){
        if constexpr(!std::is_same<Host,QOpenGLWidget>::value)this->debugState();
        failed=true;
    }return failed;}
    void reset(){
        cursorImage=QImage();
        if(context()&&context()->isValid()){makeCurrent();clearImages();doneCurrent();}
        if(frame)la_linux_video_surface_release(frame);frame=nullptr;submitted=presented=lastPresented=replaced=lastQueueMs=0;progress.invalidate();hide();
    }
};
using LinuxVideoWidget=LinuxVideoSurface<QOpenGLWidget>;
using LinuxNativeVideoWidget=LinuxVideoSurface<LinuxNativeGlHost>;
static QSet<void *> nativeVideoHandles;
template<class F> auto visitVideo(void *handle,F function){
    if(nativeVideoHandles.contains(handle))return function(static_cast<LinuxNativeVideoWidget *>(handle));
    return function(static_cast<LinuxVideoWidget *>(handle));
}
extern "C" {
int la_linux_configure_qt_native_gl(){
    if(QCoreApplication::instance())return 0;
    QCoreApplication::setAttribute(Qt::AA_ForceRasterWidgets);nativeGlConfigured=true;return 1;
}
int la_linux_configure_qt_gl(){
    if(QCoreApplication::instance())return 0;
    QCoreApplication::setAttribute(Qt::AA_ShareOpenGLContexts);
    QSurfaceFormat format;
    format.setRenderableType(QSurfaceFormat::OpenGLES);format.setVersion(2,0);
    format.setAlphaBufferSize(8);format.setDepthBufferSize(0);format.setStencilBufferSize(0);format.setSamples(0);
    QSurfaceFormat::setDefaultFormat(format);unifiedGlFormat=true;return 1;
}

uint64_t la_linux_present_paint_count(void *host){
    if(!host||QThread::currentThread()!=qApp->thread())return 0;
    for(auto child:static_cast<QWidget *>(host)->findChildren<QOpenGLWidget *>()){
        if(auto video=dynamic_cast<LinuxVideoWidget *>(child))return video->paintCount;
    }
    for(auto child:static_cast<QWidget *>(host)->findChildren<QWidget *>())
        if(auto video=dynamic_cast<LinuxNativeVideoWidget *>(child))return video->paintCount;
    return 0;
}

int la_linux_refresh_window_decorations(){
    if(QThread::currentThread()!=qApp->thread()||!QGuiApplication::platformName().startsWith("wayland"))return 0;
    int count=0;
    for(auto window:QGuiApplication::topLevelWindows()){
        auto flags=window->flags();
        if(!window->isVisible()||(flags&Qt::FramelessWindowHint)||(flags&Qt::BypassWindowManagerHint))continue;
        if(window->type()!=Qt::Window&&window->type()!=Qt::Dialog&&window->type()!=Qt::Tool)continue;
        // Bradient caches palette colors in its constructor. QWindow flag
        // changes replace only the decoration, without hiding the QWidget or
        // destroying the Wayland surface, focus, input or video renderer.
        window->setFlags(flags|Qt::FramelessWindowHint);
        window->setFlags(flags);
        window->requestUpdate();count++;
    }
    return count;
}

int la_linux_present_cursor(void *host,const unsigned char *pixels,int w,int h,int x,int y,int dw,int dh){
    if(!host||QThread::currentThread()!=qApp->thread())return 0;
    auto parent=static_cast<QWidget *>(host);
    for(auto child:parent->findChildren<QOpenGLWidget *>()){
        auto video=dynamic_cast<LinuxVideoWidget *>(child);
        if(video&&video->isVisible()&&!video->failed){
            QImage image;if(pixels&&w>0&&h>0&&w<=512&&h<=512)image=QImage(pixels,w,h,w*4,QImage::Format_ARGB32).copy();
            video->cursor(image,QRect(video->mapFrom(parent,QPoint(x,y)),QSize(dw,dh)));return 1;
        }
    }
    for(auto child:parent->findChildren<QWidget *>()){
        auto video=dynamic_cast<LinuxNativeVideoWidget *>(child);
        if(video&&video->isVisible()&&!video->failed){
            QImage image;if(pixels&&w>0&&h>0&&w<=512&&h<=512)image=QImage(pixels,w,h,w*4,QImage::Format_ARGB32).copy();
            video->cursor(image,QRect(video->mapFrom(parent,QPoint(x,y)),QSize(dw,dh)));return 1;
        }
    }
    return 0;
}

void la_linux_present_overlays(void *handle,const int *rectangles,int count){
    QVector<QRect> areas;if(count<0||count>8)return;
    for(int i=0;i<count;i++)areas.append(QRect(rectangles[i*4],rectangles[i*4+1],rectangles[i*4+2],rectangles[i*4+3]));
    visitVideo(handle,[&](auto video){video->setOverlays(areas);});
}
void la_linux_present_translucent_overlay(void *handle,int x,int y,int w,int h,int opacity){
    visitVideo(handle,[&](auto video){video->setTranslucentOverlay(QRect(x,y,w,h),qBound(0,opacity,255)/255.f);});
}
void la_linux_set_monitor_presentation(void *panel,int gpu){
    auto monitor=static_cast<QWidget *>(panel);bool native=gpu&&nativeGlConfigured;
    if(native){if(monitor->graphicsEffect())monitor->setGraphicsEffect(nullptr);}
    else if(!monitor->graphicsEffect()){auto effect=new QGraphicsOpacityEffect(monitor);effect->setOpacity(195./255.);monitor->setGraphicsEffect(effect);}
}
void la_linux_set_toolbar_presentation(void *panel,int gpu){
    auto widget=static_cast<QWidget *>(panel);
    auto effect=dynamic_cast<ToolbarSurfaceEffect *>(widget->graphicsEffect());
    if(!effect){effect=new ToolbarSurfaceEffect(widget);widget->setGraphicsEffect(effect);}
    effect->setNative(gpu&&(nativeGlConfigured||qgetenv("LETSASSIST_LINUX_NATIVE_GL_WINDOW")=="1"));
}
// Synthetic GUI tests close their own nested Qt popup loop without input.
void la_linux_test_close_popup_after(int milliseconds){
    QTimer::singleShot(qBound(1,milliseconds,1000),qApp,[](){if(auto popup=qApp->activePopupWidget())popup->close();});
}
static QCursor monitorMoveCursor(QWidget *root){
    static QCursor cached;static qreal scale=0;
    qreal dpr=root->devicePixelRatioF();
    if(scale!=dpr){
        QPixmap image(qRound(24*dpr),qRound(24*dpr));image.setDevicePixelRatio(dpr);image.fill(Qt::transparent);
        QPainter painter(&image);painter.setRenderHint(QPainter::Antialiasing);
        QPainterPath cross;
        cross.moveTo(12,1);cross.lineTo(7,6);cross.lineTo(10,6);cross.lineTo(10,10);
        cross.lineTo(6,10);cross.lineTo(6,7);cross.lineTo(1,12);cross.lineTo(6,17);
        cross.lineTo(6,14);cross.lineTo(10,14);cross.lineTo(10,18);cross.lineTo(7,18);
        cross.lineTo(12,23);cross.lineTo(17,18);cross.lineTo(14,18);cross.lineTo(14,14);
        cross.lineTo(18,14);cross.lineTo(18,17);cross.lineTo(23,12);cross.lineTo(18,7);
        cross.lineTo(18,10);cross.lineTo(14,10);cross.lineTo(14,6);cross.lineTo(17,6);cross.closeSubpath();
        painter.setPen(QPen(QColor(25,25,25),1.5,Qt::SolidLine,Qt::RoundCap,Qt::RoundJoin));
        painter.setBrush(Qt::white);painter.drawPath(cross);painter.end();
        cached=QCursor(image,12,12);scale=dpr;
    }
    return cached;
}
static QPointer<QWidget> monitorCursorOwner;
void la_linux_monitor_move_cursor(void *panel,int enabled){
    auto monitor=static_cast<QWidget *>(panel);auto root=monitor->window();
    if(enabled){
        if(monitorCursorOwner!=monitor){
            if(monitorCursorOwner)QGuiApplication::restoreOverrideCursor();
            QGuiApplication::setOverrideCursor(monitorMoveCursor(root));monitorCursorOwner=monitor;
        }
    }else if(monitorCursorOwner==monitor){QGuiApplication::restoreOverrideCursor();monitorCursorOwner.clear();}
    if(root->windowHandle())root->windowHandle()->setCursor(enabled?monitorMoveCursor(root):monitor->parentWidget()->cursor());
}
void la_linux_style_viewer_overlays(void *panel,void *actions,void *display){
    auto monitor=static_cast<QWidget *>(panel);
    la_linux_set_monitor_presentation(panel,nativeGlConfigured);
    monitor->setCursor(Qt::SizeAllCursor);
    // Lazarus destroys/recreates QMenus at every popup. Observe the actual
    // new Qt popup instead of retaining the initial menu objects.
    class PopupStyle:public QObject{
        QPointer<QWidget> viewer;
        bool styling=false;
        bool eventFilter(QObject *object,QEvent *event)override{
            if(styling||!viewer||!viewer->isVisible()||
               (event->type()!=QEvent::Polish&&event->type()!=QEvent::Show))return false;
            auto m=qobject_cast<QMenu *>(object);if(!m)return false;
            auto active=qApp->activePopupWidget();
            auto activeWindow=qApp->activeWindow();
            if(activeWindow&&activeWindow!=viewer&&!qobject_cast<QMenu *>(activeWindow)&&
               !(active&&active->property("letsassistViewerMenu").toBool()))return false;
            styling=true;m->setProperty("letsassistViewerMenu",true);
            m->setAttribute(Qt::WA_TranslucentBackground);
            m->setStyleSheet("QMenu {background-color: rgba(246,246,246,195); color:#202020; border:1px solid rgba(128,128,128,80); border-radius:6px; padding:4px;} QMenu::item {padding:5px 24px 5px 20px; border-radius:3px;} QMenu::item:selected {background:#367bd6; color:white;} QMenu::item:disabled {color:#888888;} QMenu::separator {height:1px; background:rgba(128,128,128,80); margin:4px 8px;}");
            styling=false;return false;
        }
    public:explicit PopupStyle(QWidget *root):QObject(root),viewer(root){qApp->installEventFilter(this);}
    };
    Q_UNUSED(actions);Q_UNUSED(display);
    new PopupStyle(monitor->window());
}
int la_linux_present_native_properties(void *host){
    for(auto child:static_cast<QWidget *>(host)->findChildren<QWidget *>())
        if(auto video=dynamic_cast<LinuxNativeVideoWidget *>(child))return video->properties();
    return 0;
}
int la_linux_present_native_snapshot(void *host,void *image){
    for(auto child:static_cast<QWidget *>(host)->findChildren<QWidget *>())
        if(auto video=dynamic_cast<LinuxNativeVideoWidget *>(child)){*static_cast<QImage *>(image)=video->snapshot();return 1;}
    return 0;
}
int la_linux_present_open(void *parent,void **out){
    *out=nullptr;if(!parent||QThread::currentThread()!=qApp->thread())return -1;
    if(!QGuiApplication::platformName().startsWith("wayland"))return -1;
    fenv_t saved;feholdexcept(&saved);if(nativeGlConfigured||qgetenv("LETSASSIST_LINUX_NATIVE_GL_WINDOW")=="1"){
        auto video=new LinuxNativeVideoWidget(static_cast<QWidget *>(parent));*out=video;nativeVideoHandles.insert(video);
    }else *out=new LinuxVideoWidget(static_cast<QWidget *>(parent));fesetenv(&saved);return 0;
}
int la_linux_present_submit(void *handle,void *surface){fenv_t saved;feholdexcept(&saved);int result=visitVideo(handle,[&](auto video){return video->submit(surface);})?1:0;fesetenv(&saved);return result;}
void la_linux_present_layout(void *handle,int x,int y,int w,int h,int visible){fenv_t saved;feholdexcept(&saved);struct Restore{fenv_t *s;~Restore(){fesetenv(s);}}restore{&saved};visitVideo(handle,[&](auto video){video->layout(x,y,w,h,visible);});}

int la_linux_present_failed(void *handle){return visitVideo(handle,[](auto video){return video->hasFailed();})?1:0;}
void la_linux_present_reset(void *handle){fenv_t saved;feholdexcept(&saved);visitVideo(handle,[](auto video){video->reset();});fesetenv(&saved);}
void la_linux_present_destroy(void *handle){fenv_t saved;feholdexcept(&saved);if(nativeVideoHandles.remove(handle))delete static_cast<LinuxNativeVideoWidget *>(handle);else delete static_cast<LinuxVideoWidget *>(handle);fesetenv(&saved);}
void la_linux_present_stats(void *handle,uint64_t *submitted,uint64_t *presented,uint64_t *replaced,uint64_t *queue){visitVideo(handle,[&](auto widget){*submitted=widget->submitted;*presented=widget->presented;*replaced=widget->replaced;*queue=widget->lastQueueMs;});}
}

#include "letsassist_screen_border.h"
