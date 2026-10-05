/* Compile the exact cgo preamble, replacing only the old Keychain read. */
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <assert.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
static int legacy_reads,mode;
static OSStatus legacy_fixture(CFDictionaryRef q,CFTypeRef *result) {
 (void)q;legacy_reads++;*result=NULL;
 if(mode==1)return errSecAuthFailed;
 if(mode==2)return errSecItemNotFound;
 unsigned char key[32];for(int i=0;i<32;i++)key[i]=(unsigned char)(i+1);
 *result=CFDataCreate(NULL,key,32);return 0;
}
#define SecItemCopyMatching legacy_fixture
#include "../artifacts/macos-arm64/secure-vault-diagnosis/proxy-preamble.h"
#undef SecItemCopyMatching
int main(void) {
 char root[]="/private/tmp/letsassist-proxy-vault-XXXXXX";assert(mkdtemp(root));
 char directory[1024],path[1100];snprintf(directory,sizeof(directory),"%s/vault",root);
 unsigned char key[32]={0};
 assert(proxy_vault_key(directory,0,key)==errSecInteractionNotAllowed);assert(!legacy_reads);
 mode=1;assert(proxy_vault_key(directory,1,key)==errSecAuthFailed);assert(legacy_reads==1);
 mode=2;assert(proxy_vault_key(directory,1,key)==errSecItemNotFound);assert(legacy_reads==2);
 mode=0;assert(!proxy_vault_key(directory,1,key));assert(legacy_reads==3);
 for(int i=0;i<32;i++)assert(key[i]==i+1);
 unsigned char protected[16384],plain[16384];uint32_t n=0,m=0;
 assert(!proxy_transform(directory,1,"synthetic-password",18,protected,sizeof(protected),&n,1));
 assert(!proxy_transform(directory,0,protected,n,plain,sizeof(plain),&m,0));
 assert(m==18 && !memcmp(plain,"synthetic-password",18));assert(legacy_reads==3);
 uint32_t missing=0;assert(read_key(directory,"proxy-encryption",key,32,&missing,0)==1);
 snprintf(path,sizeof(path),"%s/settings.json",directory);
 int fd=open(path,O_WRONLY|O_TRUNC);assert(fd>=0);assert(write(fd,"corrupt",7)==7);close(fd);
 assert(proxy_vault_key(directory,1,key)<0);assert(legacy_reads==3);
 assert(proxy_transform(directory,1,"bad",3,protected,sizeof(protected),&n,1)<0);
 assert(!unlink(path));snprintf(path,sizeof(path),"%s/.settings.lock",directory);assert(!unlink(path));
 assert(!rmdir(directory));assert(!rmdir(root));
 puts("PASS proxy native migration: background never prompts; refused/missing legacy key fails closed; legacy key consumed without persistence; new password roundtrip; corruption cannot create a replacement key");
}
