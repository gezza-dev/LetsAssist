#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include <string>
int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR,int){
 int argc;auto argv=CommandLineToArgvW(GetCommandLineW(),&argc);if(argc!=4)return 5;
 wchar_t cwd[32768];GetCurrentDirectoryW(32768,cwd);
 std::wstring text=std::wstring(cwd)+L"\n"+argv[2]+L"\n"+argv[3];
 HANDLE f=CreateFileW(argv[1],GENERIC_WRITE,0,nullptr,CREATE_ALWAYS,FILE_ATTRIBUTE_NORMAL,nullptr);
 if(f==INVALID_HANDLE_VALUE)return 6;DWORD written;WriteFile(f,text.data(),DWORD(text.size()*2),&written,nullptr);CloseHandle(f);LocalFree(argv);
 Sleep(300);return 23;
}
