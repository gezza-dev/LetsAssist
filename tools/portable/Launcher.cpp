#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0602
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>
#include <bcrypt.h>
#include <compressapi.h>
#include <string>
#include <vector>
#include <stdexcept>
#include <cstdio>
struct Entry { const wchar_t* name; unsigned long long size; const wchar_t* hash; int resource; };
#include "portable_manifest.h"
struct Handle { HANDLE h=INVALID_HANDLE_VALUE; ~Handle(){if(h!=INVALID_HANDLE_VALUE&&h)CloseHandle(h);} };
static void require(bool ok,const char* text){if(!ok)throw std::runtime_error(text);}
static std::wstring digest(const std::vector<unsigned char>& data){
 BCRYPT_ALG_HANDLE alg=nullptr;BCRYPT_HASH_HANDLE hash=nullptr;unsigned char bytes[32];
 require(BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)>=0,"SHA-256 provider unavailable");
 NTSTATUS r=BCryptCreateHash(alg,&hash,nullptr,0,nullptr,0,0);
 if(r>=0)r=BCryptHashData(hash,const_cast<PUCHAR>(data.data()),ULONG(data.size()),0);
 if(r>=0)r=BCryptFinishHash(hash,bytes,32,0);
 if(hash)BCryptDestroyHash(hash);BCryptCloseAlgorithmProvider(alg,0);
 require(r>=0,"SHA-256 failed");std::wstring result;const wchar_t* hex=L"0123456789ABCDEF";
 for(auto b:bytes){result+=hex[b>>4];result+=hex[b&15];}return result;
}
static void directory(const std::wstring& path){
 DWORD a=GetFileAttributesW(path.c_str());
 if(a==INVALID_FILE_ATTRIBUTES){require(CreateDirectoryW(path.c_str(),nullptr)||GetLastError()==ERROR_ALREADY_EXISTS,"Cannot create private runtime directory");a=GetFileAttributesW(path.c_str());}
 require(a!=INVALID_FILE_ATTRIBUTES&&(a&FILE_ATTRIBUTE_DIRECTORY)&&!(a&FILE_ATTRIBUTE_REPARSE_POINT),"Unsafe runtime directory");
}
static bool valid(const std::wstring& path,const Entry& entry){
 DWORD a=GetFileAttributesW(path.c_str());if(a==INVALID_FILE_ATTRIBUTES)return false;
 require(!(a&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT)),"Unsafe runtime file");
 Handle f;f.h=CreateFileW(path.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
 if(f.h==INVALID_HANDLE_VALUE)return false;LARGE_INTEGER size;
 if(!GetFileSizeEx(f.h,&size)||size.QuadPart!=static_cast<LONGLONG>(entry.size))return false;
 std::vector<unsigned char> data(size.QuadPart);DWORD n=0;
 return ReadFile(f.h,data.data(),DWORD(data.size()),&n,nullptr)&&n==data.size()&&digest(data)==entry.hash;
}
static void unpack(const std::wstring& path,const Entry& entry){
 HRSRC resource=FindResourceW(nullptr,MAKEINTRESOURCEW(entry.resource),RT_RCDATA);
 require(resource!=nullptr,"Embedded runtime resource missing");
 DWORD size=SizeofResource(nullptr,resource);auto loaded=LoadResource(nullptr,resource);auto data=LockResource(loaded);
 require(data&&size&&entry.size>0&&entry.size<256*1024*1024,"Invalid embedded runtime size");
 std::vector<unsigned char> output(entry.size);DECOMPRESSOR_HANDLE decoder=nullptr;SIZE_T written=0;
 require(CreateDecompressor(COMPRESS_ALGORITHM_XPRESS_HUFF,nullptr,&decoder)!=FALSE,"Decompressor unavailable");
 BOOL ok=Decompress(decoder,data,size,output.data(),output.size(),&written);CloseDecompressor(decoder);
 require(ok&&written==entry.size&&digest(output)==entry.hash,"Embedded runtime integrity check failed");
 std::wstring temp=path+L".tmp-"+std::to_wstring(GetCurrentProcessId())+L"-"+std::to_wstring(GetTickCount64());
 {
  Handle f;f.h=CreateFileW(temp.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
  require(f.h!=INVALID_HANDLE_VALUE,"Cannot create runtime file");DWORD n=0;
  require(WriteFile(f.h,output.data(),DWORD(output.size()),&n,nullptr)&&n==output.size()&&FlushFileBuffers(f.h),"Cannot write runtime file");
 }
 if(!MoveFileExW(temp.c_str(),path.c_str(),MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH)){
  DeleteFileW(temp.c_str());throw std::runtime_error("Cannot replace runtime file; close older running copies and retry");
 }
}
static std::wstring quote(const std::wstring& value){
 std::wstring out=L"\"";size_t slashes=0;
 for(wchar_t c:value){if(c==L'\\'){++slashes;continue;}if(c==L'"'){out.append(slashes*2+1,L'\\');out+=c;}else{out.append(slashes,L'\\');out+=c;}slashes=0;}
 out.append(slashes*2,L'\\');return out+L"\"";
}
int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR,int){
 int argc=0;auto argv=CommandLineToArgvW(GetCommandLineW(),&argc);
 bool extractOnly=argc==2&&std::wstring(argv[1])==L"--portable-extract-only";
 try{
  PWSTR local=nullptr;require(SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData,0,nullptr,&local)),"Local application folder unavailable");
  std::wstring root(local);CoTaskMemFree(local);
  root+=L"\\LetsAssist";directory(root);root+=L"\\Portable";directory(root);
  Handle mutex;std::wstring mutexName=L"Local\\LetsAssistPortable-"+digest(std::vector<unsigned char>(reinterpret_cast<const unsigned char*>(root.data()),reinterpret_cast<const unsigned char*>(root.data()+root.size())))+BuildName;
  mutex.h=CreateMutexW(nullptr,FALSE,mutexName.c_str());require(mutex.h!=nullptr,"Cannot create extraction lock");
  DWORD wait=WaitForSingleObject(mutex.h,60000);require(wait==WAIT_OBJECT_0||wait==WAIT_ABANDONED,"Another extraction is still running; retry shortly");
  struct Unlock{HANDLE h;~Unlock(){if(h)ReleaseMutex(h);}} unlock{mutex.h};
  root+=L"\\";root+=BuildName;directory(root);directory(root+L"\\ffmpeg");
  for(const auto& e:Entries){auto path=root+L"\\"+e.name;if(!valid(path,e))unpack(path,e);require(valid(path,e),"Runtime verification failed");}
  if(extractOnly){LocalFree(argv);return 0;}
  std::wstring exe=root+L"\\LetsAssist.exe",command=quote(exe);
  for(int i=1;i<argc;++i){command+=L" ";command+=quote(argv[i]);}LocalFree(argv);argv=nullptr;
  STARTUPINFOW startup={};startup.cb=sizeof(startup);PROCESS_INFORMATION process={};
  require(CreateProcessW(exe.c_str(),command.data(),nullptr,nullptr,FALSE,0,nullptr,root.c_str(),&startup,&process)!=FALSE,"Cannot start LetsAssist");
  CloseHandle(process.hThread);Handle child;child.h=process.hProcess;
  // Other launches can reuse the verified cache while the app is running.
  ReleaseMutex(mutex.h);unlock.h=nullptr;
  WaitForSingleObject(child.h,INFINITE);DWORD exitCode=1;GetExitCodeProcess(child.h,&exitCode);return int(exitCode);
 }catch(const std::exception& e){
  if(argv)LocalFree(argv);
  if(!extractOnly)MessageBoxA(nullptr,e.what(),"LetsAssist could not start",MB_OK|MB_ICONERROR);
  return 1;
 }
}
