/* Real Secure Enclave archive, synthetic legacy sources, isolated directories. */
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <assert.h>
#include "../native/macos/letsassist_user_vault.h"
static const char *fixture_root;
static int legacy_reads, legacy_mode;
static int scoped_read(const char *dir,const char *name,void *out,uint32_t cap,uint32_t *len) {
 return la_user_vault_read(dir?dir:fixture_root,name,out,cap,len);
}
static int scoped_write(const char *dir,const char *name,const void *in,uint32_t len,int replace) {
 return la_user_vault_write(dir?dir:fixture_root,name,in,len,replace);
}
static OSStatus legacy_fixture(CFDictionaryRef q,CFTypeRef *result) {
 (void)q;legacy_reads++;*result=NULL;
 if(legacy_mode==1)return errSecAuthFailed;
 if(legacy_mode==2)return errSecItemNotFound;
 const uint8_t secret[]="{\"version\":1,\"server\":\"https://fixture.invalid\",\"kind\":0,\"secret\":\"synthetic-token\"}";
 *result=CFDataCreate(NULL,secret,sizeof(secret)-1);return 0;
}
#define la_user_vault_read scoped_read
#define la_user_vault_write scoped_write
#define SecItemCopyMatching legacy_fixture
#include "../native/macos/letsassist_network.c"
#include "../native/macos/letsassist_settings.c"
#undef la_user_vault_read
#undef la_user_vault_write
#undef SecItemCopyMatching
int main(void) {
 char root[]="/private/tmp/letsassist-migration-XXXXXX";assert(mkdtemp(root));
 char vault[1024],identity[1024],path[1100],error[512]={0};
 snprintf(vault,sizeof(vault),"%s",root);fixture_root=vault;
 snprintf(identity,sizeof(identity),"%s/device-identity",root);assert(!mkdir(identity,0700));
 snprintf(path,sizeof(path),"%s/ed25519.seed",identity);
 uint8_t expected[32],seed[32],candidate[32]={99};for(int i=0;i<32;i++)expected[i]=(uint8_t)i;
 int fd=open(path,O_WRONLY|O_CREAT|O_EXCL,0600);assert(fd>=0);assert(write(fd,expected,32)==32);close(fd);
 assert(!la_signing_seed_vault(identity,candidate,seed,error,sizeof(error)));
 assert(!memcmp(seed,expected,32));assert(legacy_reads==0);assert(access(path,F_OK));
 /* Interrupted cleanup is finished on the next open, after matching bytes. */
 fd=open(path,O_WRONLY|O_CREAT|O_EXCL,0600);assert(fd>=0);assert(write(fd,expected,32)==32);close(fd);
 assert(!la_signing_seed_vault(identity,candidate,seed,error,sizeof(error)));assert(legacy_reads==0);
 assert(access(path,F_OK));
 uint8_t output[16384]={0};uint32_t length=0;
 legacy_mode=1;assert(la_settings_read("configuration-v1",output,sizeof(output),&length)<0);
 assert(length==0 && legacy_reads==1);
 assert(scoped_read(NULL,"netbird.configuration-v1",output,sizeof(output),&length)==1);
 legacy_mode=0;assert(!la_settings_read("configuration-v1",output,sizeof(output),&length));
 assert(length>0 && strstr((char*)output,"synthetic-token"));assert(legacy_reads==2);
 assert(!la_settings_read("configuration-v1",output,sizeof(output),&length));assert(legacy_reads==2);
 const char updated[]="{\"version\":1,\"server\":\"https://fixture.invalid\",\"kind\":0,\"secret\":\"updated-fixture\"}";
 assert(!la_settings_write("configuration-v1",updated,sizeof(updated)-1));
 assert(!la_settings_read("configuration-v1",output,sizeof(output),&length));
 assert(length>0 && strstr((char*)output,"updated-fixture"));
 assert(!la_settings_delete("configuration-v1"));
 assert(la_settings_read("configuration-v1",output,sizeof(output),&length)==1);assert(legacy_reads==2);
 legacy_mode=2;assert(la_settings_read("missing-fixture",output,sizeof(output),&length)==1);
 assert(legacy_reads==3);assert(la_settings_read("missing-fixture",output,sizeof(output),&length)==1);
 assert(legacy_reads==3);
 snprintf(path,sizeof(path),"%s/settings.json",vault);
 fd=open(path,O_WRONLY|O_TRUNC);assert(fd>=0);assert(write(fd,"corrupt",7)==7);close(fd);
 assert(la_settings_read("configuration-v1",output,sizeof(output),&length)<0);assert(legacy_reads==3);
 assert(la_signing_seed_vault(identity,candidate,seed,error,sizeof(error))<0);
 for(int i=0;i<32;i++)assert(seed[i]==0);
 assert(legacy_reads==3);assert(!unlink(path));
 snprintf(path,sizeof(path),"%s/.settings.lock",vault);assert(!unlink(path));
 assert(!rmdir(identity));assert(!rmdir(root));
 puts("PASS: identity unchanged, plaintext predecessor removed after verification, no unrelated legacy reads; lazy NetBird migration/refusal/tombstones; corruption never falls back");
}
