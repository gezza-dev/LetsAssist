/* Optional native Wayland GL child: keeps the QWidget toplevel raster based. */
#pragma once
#include <QOpenGLWindow>
#include <QOpenGLContext>
#include <QOpenGLFunctions>
#include <QPointer>
#include <EGL/egl.h>
#include <QWidget>
#include <QResizeEvent>
#include <QMoveEvent>
#include <QHideEvent>
#include <QRegion>
#include <cstdio>
class LinuxNativeGlHost;
class LinuxNativeGlWindow:public QOpenGLWindow {
    LinuxNativeGlHost *host;
protected:
    void initializeGL()override;
    void paintGL()override;
public:
    explicit LinuxNativeGlWindow(LinuxNativeGlHost *owner):QOpenGLWindow(NoPartialUpdate),host(owner){}
};
class LinuxNativeGlHost:public QWidget {
    friend class LinuxNativeGlWindow;
    QPointer<LinuxNativeGlWindow> surface;
protected:
    virtual void initializeGL()=0;
    virtual void paintGL()=0;
    void resizeEvent(QResizeEvent *event)override{QWidget::resizeEvent(event);syncGeometry();}
    void moveEvent(QMoveEvent *event)override{QWidget::moveEvent(event);syncGeometry();}
    void hideEvent(QHideEvent *event)override{if(surface)surface->hide();QWidget::hideEvent(event);}
    void showEvent(QShowEvent *event)override{
        QWidget::showEvent(event);
        if(!surface||!window()->windowHandle())return;
        // Attach directly to the real raster toplevel. QWindowContainer may
        // insert native scroll-area ancestors without their own raster buffer.
        surface->setParent(window()->windowHandle());syncGeometry();
        surface->setMask(QRegion());surface->setMask(QRegion(-2,-2,1,1));
        surface->show();surface->update();
    }
public:
    explicit LinuxNativeGlHost(QWidget *parent):QWidget(parent){
        surface=new LinuxNativeGlWindow(this);
        QSurfaceFormat format;format.setRenderableType(QSurfaceFormat::OpenGLES);
        format.setVersion(2,0);format.setAlphaBufferSize(8);surface->setFormat(format);
    }
    ~LinuxNativeGlHost()override{delete surface.data();}
    void syncGeometry(){
        if(!surface||!surface->parent())return;
        auto root=window();QRect target(mapTo(root,QPoint(0,0)),QWidget::size());
        target=target.intersected(root->rect());
        if(surface->geometry()!=target)surface->setGeometry(target);
    }
    int width()const{return surface?surface->width():QWidget::width();}
    int height()const{return surface?surface->height():QWidget::height();}
    qreal devicePixelRatioF()const{return surface?surface->devicePixelRatio():QWidget::devicePixelRatioF();}
    QOpenGLContext *context()const{return surface?surface->context():nullptr;}
    void makeCurrent(){if(surface)surface->makeCurrent();}
    void doneCurrent(){if(surface)surface->doneCurrent();}
    bool surfaceLost()const{return surface.isNull();}
    bool canPresent()const{return surface&&surface->isExposed();}
    bool isValid()const{return surface&&surface->isValid();}
    void setFormat(const QSurfaceFormat &format){if(surface)surface->setFormat(format);}
    void update(){syncGeometry();if(surface)surface->update();}
    int properties()const{
        if(!surface)return 0;
        bool raster=window()->windowHandle()&&window()->windowHandle()->surfaceType()==QSurface::RasterSurface;
        bool transparent=!surface->mask().isEmpty()&&!surface->mask().intersects(QRect(0,0,surface->width(),surface->height()));
        return 1|(raster?2:0)|(transparent?4:0);
    }
    void debugState(){if(surface)fprintf(stderr,"Native GL surface visible=%d exposed=%d size=%dx%d parent-raster=%d\n",int(surface->isVisible()),int(surface->isExposed()),surface->width(),surface->height(),int(properties()&2));}
    QImage snapshot(){
        if(!surface||!isValid())return QImage();
        surface->makeCurrent();paintGL();
        EGLint w=0,h=0;EGLDisplay display=eglGetCurrentDisplay();EGLSurface buffer=eglGetCurrentSurface(EGL_READ);
        if(!eglQuerySurface(display,buffer,EGL_WIDTH,&w)||!eglQuerySurface(display,buffer,EGL_HEIGHT,&h)||w<1||h<1){surface->doneCurrent();return QImage();}
        QImage image(w,h,QImage::Format_RGBA8888);auto gl=context()->functions();gl->glPixelStorei(GL_PACK_ALIGNMENT,1);
        if(context()->format().majorVersion()>=3){gl->glPixelStorei(0x0D02,0);gl->glPixelStorei(0x0D03,0);gl->glPixelStorei(0x0D04,0);}
        gl->glReadPixels(0,0,w,h,GL_RGBA,GL_UNSIGNED_BYTE,image.bits());
        surface->doneCurrent();image=image.mirrored();image.setDevicePixelRatio(surface->devicePixelRatio());return image;
    }
};
inline void LinuxNativeGlWindow::initializeGL(){host->initializeGL();}
inline void LinuxNativeGlWindow::paintGL(){host->paintGL();}
