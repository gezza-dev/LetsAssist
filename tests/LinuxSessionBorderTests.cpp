#include <QApplication>
#include <QWidget>
#include <QScreen>
#include <QImage>
#include <cassert>
#include <cstdio>
extern "C" {void *la_linux_border_open(int);int la_linux_border_show(void *,int,int,int,int,int);void la_linux_border_hide(void *);void la_linux_border_destroy(void *);}
int main(int argc,char **argv){
 QApplication app(argc,argv);assert(!la_linux_border_open(1));auto h=la_linux_border_open(0);assert(h);
 QRect r=app.primaryScreen()->geometry();
 for(int paused=0;paused<2;paused++){
  assert(la_linux_border_show(h,r.x(),r.y(),r.width(),r.height(),paused));app.processEvents();int count=0,total=0;
  for(auto edge:app.topLevelWidgets())if(edge->windowTitle().startsWith("LetsAssist screen sharing border ")){
   count++;assert(edge->isVisible());assert(!edge->isFullScreen());
   assert(edge->width()==3||edge->height()==3);
   assert(!edge->geometry().contains(r.center()));assert(r.contains(edge->geometry()));
   assert(edge->windowFlags()&Qt::WindowTransparentForInput);assert(edge->windowFlags()&Qt::WindowDoesNotAcceptFocus);
   total+=edge->width()*edge->height();auto image=edge->grab().toImage();
   assert(image.pixelColor(image.width()/2,image.height()/2)==(paused?QColor(0,180,0):QColor(255,0,0)));
  }
  assert(count==4);assert(total==r.width()*6+(r.height()-6)*6);
 }
 la_linux_border_hide(h);for(auto edge:app.topLevelWidgets())if(edge->windowTitle().startsWith("LetsAssist screen sharing border "))assert(!edge->isVisible());
 la_linux_border_destroy(h);puts("PASS four thin edges: no fullscreen/central surface, colors, passive flags and cleanup");
}
