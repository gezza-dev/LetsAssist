#include <windows.h>
#include <d3d11.h>
#include <d3d10.h>
#include <dxgi.h>
#include <cstdio>
#include <cstring>
#include <stdexcept>
static void require(bool ok,const char *message){if(!ok)throw std::runtime_error(message);}
int main(){
 try{
  SetEnvironmentVariableA("LETSASSIST_VIDEO_ENCODER",nullptr);
  wchar_t path[32768];require(GetFullPathNameW(L"ffmpeg\\letsassist_ffmpeg.dll",32768,path,nullptr)>0,"Bridge path");
  auto dll=LoadLibraryExW(path,nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  require(dll!=nullptr,"Bridge load failed");
  using Available=unsigned(*)(unsigned,unsigned);
  using Open=int(*)(unsigned,unsigned,void*,unsigned,unsigned,unsigned,unsigned,unsigned,void**,char*,unsigned);
  using Name=const char*(*)(void*);using Close=void(*)(void*);
  auto available=(Available)GetProcAddress(dll,"la_ffmpeg_backend_available");
  auto open=(Open)GetProcAddress(dll,"la_ffmpeg_open_hardware");
  auto name=(Name)GetProcAddress(dll,"la_ffmpeg_encoder_name");
  auto close=(Close)GetProcAddress(dll,"la_ffmpeg_close");
  require(available&&open&&name&&close,"Missing hardware extension");
  for(unsigned backend=1;backend<=3;++backend)for(unsigned codec=0;codec<2;++codec)
   require(available(backend,codec)==1,"Missing compiled encoder");
  void *handle=(void*)1;char error[512]={};
  require(open(4,0,nullptr,640,360,24,1,2000000,&handle,error,sizeof(error))<0&&!handle&&error[0],"Invalid backend accepted");
  ID3D11Device *device=nullptr;ID3D11DeviceContext *context=nullptr;D3D_FEATURE_LEVEL level;
  require(SUCCEEDED(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,D3D11_CREATE_DEVICE_VIDEO_SUPPORT,nullptr,0,D3D11_SDK_VERSION,&device,&level,&context)),"No test D3D device");
  ID3D10Multithread *guard=nullptr;
  require(SUCCEEDED(context->QueryInterface(__uuidof(ID3D10Multithread),(void**)&guard)),"D3D multithread guard");
  guard->SetMultithreadProtected(TRUE);guard->Release();
  IDXGIDevice *dx=nullptr;IDXGIAdapter *adapter=nullptr;DXGI_ADAPTER_DESC desc={};
  require(SUCCEEDED(device->QueryInterface(__uuidof(IDXGIDevice),(void**)&dx)),"DXGI device");
  require(SUCCEEDED(dx->GetAdapter(&adapter))&&SUCCEEDED(adapter->GetDesc(&desc)),"DXGI adapter");
  unsigned own=desc.VendorId==0x8086?1:desc.VendorId==0x1002?2:desc.VendorId==0x10de?3:0;
  require(own!=0,"Unsupported test adapter");
  for(unsigned backend=1;backend<=3;++backend)if(backend!=own){
   require(open(backend,0,device,640,360,24,1,2000000,&handle,error,sizeof(error))<0&&!handle,"Foreign GPU accepted direct input");
   for(unsigned codec=0;codec<2;++codec){
    int status=open(backend,codec,nullptr,640,360,24,1,2000000,&handle,error,sizeof(error));
    if(status==0){require(handle!=nullptr,"Successful open without handle");printf("Additional hardware available: %s\n",name(handle));close(handle);}
    else{require(!handle&&error[0],"Failed hardware open did not return a clean error");printf("Backend %u codec %u unavailable: %.160s\n",backend,codec,error);}
   }
  }
  require(open(0,0,device,640,360,24,1,2000000,&handle,error,sizeof(error))==0,error);
  const char *expected=own==1?"h264_qsv":own==2?"h264_amf":"h264_nvenc";
  require(strcmp(name(handle),expected)==0,"Auto selected wrong capture vendor");close(handle);
  // A forced foreign backend must reject GPU input, not silently use QSV.
  SetEnvironmentVariableA("LETSASSIST_VIDEO_ENCODER",own==2?"ffmpeg-nvenc":"ffmpeg-amf");
  require(open(0,0,device,640,360,24,1,2000000,&handle,error,sizeof(error))<0&&!handle,"Explicit override ignored");
  SetEnvironmentVariableA("LETSASSIST_VIDEO_ENCODER",nullptr);
  adapter->Release();dx->Release();context->Release();device->Release();FreeLibrary(dll);
  puts("PASS all six wrappers, invalid backend, capture vendor selection, foreign GPU rejection and explicit override");return 0;
 }catch(const std::exception &e){fprintf(stderr,"FAIL: %s\n",e.what());return 1;}
}
