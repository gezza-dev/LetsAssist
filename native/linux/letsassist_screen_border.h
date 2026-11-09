#pragma once
#include <QPainter>
class LinuxScreenEdge:public QWidget {
 void paintEvent(QPaintEvent *)override{QPainter p(this);p.fillRect(rect(),paused?QColor(0,180,0):QColor(255,0,0));}
public:
 bool paused=false;
 explicit LinuxScreenEdge(const char *edge):QWidget(nullptr,Qt::Tool|Qt::FramelessWindowHint|Qt::WindowStaysOnTopHint|
    Qt::WindowDoesNotAcceptFocus|Qt::WindowTransparentForInput){
  setAttribute(Qt::WA_ShowWithoutActivating);setAttribute(Qt::WA_TransparentForMouseEvents);
  setFocusPolicy(Qt::NoFocus);setWindowTitle(QString("LetsAssist screen sharing border ")+edge);
 }
};
struct LinuxBorderHandle {
 LinuxScreenEdge *edges[4];QRect last;int lastPaused=-1;bool visible=false;
 LinuxBorderHandle(){const char *names[]={"top","bottom","left","right"};for(int i=0;i<4;i++)edges[i]=new LinuxScreenEdge(names[i]);}
 ~LinuxBorderHandle(){for(auto edge:edges)delete edge;}
};
extern "C" {
void *la_linux_border_open(int gnome){if(gnome)return nullptr;return new LinuxBorderHandle;}
int la_linux_border_show(void *handle,int x,int y,int w,int h,int paused){
 auto b=static_cast<LinuxBorderHandle *>(handle);if(!b||w<6||h<6)return 0;
 QRect r(x,y,w,h);if(b->visible&&b->last==r&&b->lastPaused==paused)return 1;
 QRect bounds[]={QRect(x,y,w,3),QRect(x,y+h-3,w,3),QRect(x,y+3,3,h-6),QRect(x+w-3,y+3,3,h-6)};
 for(int i=0;i<4;i++){
  auto edge=b->edges[i];edge->paused=paused!=0;edge->setGeometry(bounds[i]);
  // KWin's exact-title rule owns placement. Never create a fullscreen surface.
  edge->show();edge->update();
 }
 b->last=r;b->lastPaused=paused;b->visible=true;return 1;
}
void la_linux_border_hide(void *handle){auto b=static_cast<LinuxBorderHandle *>(handle);if(b){for(auto edge:b->edges)edge->hide();b->visible=false;}}
void la_linux_border_destroy(void *handle){delete static_cast<LinuxBorderHandle *>(handle);}
}
