/* Isolated migration fixtures: no user Keychain calls, no real device keys. */
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <assert.h>
#include <sys/wait.h>
static int reads=0,mode=0;
static OSStatus fixture_read(CFDictionaryRef q,CFTypeRef *result) {
 (void)q;reads++;*result=NULL;
 if(mode==1) return errSecItemNotFound;
 if(mode==2) return errSecAuthFailed;
 unsigned char b[32];for(int i=0;i<32;i++) b[i]=(unsigned char)(i+1);
 *result=CFDataCreate(NULL,b,32);return 0;
}
#define SecItemCopyMatching fixture_read
#include "../native/macos/letsassist_network.c"
#undef SecItemCopyMatching
static void load(const char *d,int expected) {
 unsigned char candidate[32]={99},seed[32]={0};char error[512]={0};
 int s=la_signing_seed_file(d,candidate,seed,error,sizeof(error));
 assert((s==0)==(expected==0));
 if(!s) assert(seed[0]==(mode==1 ? 99 : 1));
 else for(int i=0;i<32;i++) assert(seed[i]==0);
}
int main(void) {
 char root[]="/private/tmp/letsassist-signing-XXXXXX";assert(mkdtemp(root));
 char dir[1024],file[1100];snprintf(dir,sizeof(dir),"%s/identity",root);
 load(dir,0);assert(reads==1);load(dir,0);assert(reads==1);
 snprintf(file,sizeof(file),"%s/ed25519.seed",dir);
 struct stat s;assert(!stat(file,&s));assert((s.st_mode&0777)==0600);
 assert(!chmod(file,0644));load(dir,1);assert(reads==1);assert(!chmod(file,0600));
 assert(!unlink(file));assert(!symlink("/dev/zero",file));load(dir,1);assert(reads==1);assert(!unlink(file));
 int fd=open(file,O_WRONLY|O_CREAT,0600);assert(fd>=0);assert(write(fd,"short",5)==5);close(fd);
 load(dir,1);assert(reads==1);assert(!unlink(file));
 mode=2;load(dir,1);assert(access(file,F_OK)!=0);assert(reads==2);
 mode=0;load(dir,0);assert(reads==3);assert(!unlink(file));assert(!rmdir(dir));
 assert(!symlink(root,dir));load(dir,1);assert(reads==3);assert(!unlink(dir));
 assert(!mkdir(dir,0755));load(dir,1);assert(reads==3);assert(!rmdir(dir));
 mode=1;load(dir,0);assert(reads==4);load(dir,0);assert(reads==4);
 assert(!unlink(file));assert(!rmdir(dir));assert(!rmdir(root));
 puts("PASS signing seed migration preserves bytes; later starts skip Keychain; missing item creation; denied migration preserves identity; symlink, malformed file and unsafe permissions rejected");
}
