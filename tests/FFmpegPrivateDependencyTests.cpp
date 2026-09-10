#include <windows.h>
#include <cstdio>
#include <string>
#include "../src/video/ffmpeg/letsassist_ffmpeg.h"
int main() {
    wchar_t exe[32768];
    if(!GetModuleFileNameW(nullptr,exe,32768))return 1;
    std::wstring folder(exe);folder.resize(folder.find_last_of(L"\\/")+1);
    auto bridge=folder+L"ffmpeg\\letsassist_ffmpeg.dll";
    auto lib=LoadLibraryExW(bridge.c_str(),nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
    if(!lib){std::printf("Private bridge load failed: %lu\n",GetLastError());return 2;}
    auto vpl=GetModuleHandleW(L"libvpl.dll");
    wchar_t path[32768];
    if(!vpl || !GetModuleFileNameW(vpl,path,32768))return 3;
    auto expected=folder+L"ffmpeg\\libvpl.dll";
    if(_wcsicmp(path,expected.c_str())!=0){std::puts("System dispatcher used instead of private copy");return 4;}
    auto open=reinterpret_cast<decltype(&la_ffmpeg_open_x264)>(GetProcAddress(lib,"la_ffmpeg_open_x264"));
    auto close=reinterpret_cast<decltype(&la_ffmpeg_close)>(GetProcAddress(lib,"la_ffmpeg_close"));
    void *handle=nullptr;char error[512]={};
    if(!open || !close || open(640,360,24,1,2000000,&handle,error,sizeof(error))!=0){std::printf("x264 open failed: %s\n",error);return 5;}
    close(handle);
    FreeLibrary(lib);
    std::puts("Private dispatcher loaded with restricted DLL search; x264 initialization: OK");
    return 0;
}
