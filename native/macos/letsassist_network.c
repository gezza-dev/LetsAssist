/* Small Darwin ABI: Keychain signing seed, IPv4 LAN interfaces and UDP.
   Network addresses and masks stay in network byte order across the ABI. */
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include "letsassist_user_vault.h"

typedef struct { uint32_t address, mask; } la_interface;
int la_network_abi(void) { return 1; }

/* candidate must be random; only persist it if no installation key exists.
   No file fallback and no overwriting an unreadable existing Keychain item. */
int la_signing_seed(const uint8_t candidate[32], uint8_t seed[32], char *error, size_t capacity) {
    const void *keys[] = { kSecClass, kSecAttrService, kSecAttrAccount,
                          kSecReturnData, kSecMatchLimit };
    const void *values[] = { kSecClassGenericPassword,
        CFSTR("org.letsassist.LetsAssist.device-signing"), CFSTR("ed25519-v1"),
        kCFBooleanTrue, kSecMatchLimitOne };
    CFDictionaryRef query = CFDictionaryCreate(NULL, keys, values, 5,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching(query, &result);
    if (status == errSecItemNotFound && candidate) {
        CFMutableDictionaryRef add = CFDictionaryCreateMutableCopy(NULL, 0, query);
        CFDictionaryRemoveValue(add, kSecReturnData);
        CFDictionaryRemoveValue(add, kSecMatchLimit);
        CFDataRef data = CFDataCreate(NULL, candidate, 32);
        CFDictionarySetValue(add, kSecValueData, data);
        CFDictionarySetValue(add, kSecAttrLabel, CFSTR("LetsAssist device identity"));
        status = SecItemAdd(add, NULL);
        CFRelease(data); CFRelease(add);
        if (status == errSecSuccess || status == errSecDuplicateItem)
            status = SecItemCopyMatching(query, &result);
    }
    CFRelease(query);
    if (status == errSecSuccess) {
        if (!result || CFGetTypeID(result) != CFDataGetTypeID() ||
            CFDataGetLength((CFDataRef)result) != 32) status = errSecDecode;
        else memcpy(seed, CFDataGetBytePtr((CFDataRef)result), 32);
    }
    if (result) CFRelease(result);
    if (status != errSecSuccess && error && capacity) {
        CFStringRef detail = SecCopyErrorMessageString(status, NULL);
        if (!detail || !CFStringGetCString(detail, error, capacity, kCFStringEncodingUTF8))
            snprintf(error, capacity, "Keychain error %d", (int)status);
        if (detail) CFRelease(detail);
    }
    return (int)status;
}
/* The caller explicitly selects a private identity directory. This also works
   for a future service-owned directory; no GUI/login Keychain dependency remains
   once migration is complete. Never replace an unreadable or malformed identity. */
static void clear_seed(void *buffer,size_t length) {
    volatile uint8_t *p=buffer;while(length--) *p++=0;
}
static int read_private_seed(int directory, uint8_t seed[32]) {
    int fd=openat(directory,"ed25519.seed",O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
    if(fd<0) return errno==ENOENT ? 1 : -errno;
    struct stat st; int status=0;
    if(fstat(fd,&st)) status=-errno;
    else if(!S_ISREG(st.st_mode) || st.st_uid!=geteuid() ||
            (st.st_mode&077)!=0 || st.st_nlink!=1 || st.st_size!=32) status=-EPERM;
    else {
        size_t offset=0;
        while(offset<32) {
            ssize_t n=read(fd,seed+offset,32-offset);
            if(n<0 && errno==EINTR) continue;
            if(n<=0) {status=n<0 ? -errno : -EIO;break;}
            offset+=(size_t)n;
        }
    }
    close(fd);return status;
}
int la_signing_seed_file(const char *directory,const uint8_t candidate[32],
                        uint8_t seed[32],char *error,size_t capacity) {
    if(!directory || !candidate || !seed) return -EINVAL;
    memset(seed,0,32);
    int fd=-1,status=0;char temporary[80]={0};uint8_t imported[32]={0};
    if(mkdir(directory,0700) && errno!=EEXIST) {status=-errno;goto done;}
    fd=open(directory,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if(fd<0) {status=-errno;goto done;}
    struct stat st;
    if(fstat(fd,&st)) {status=-errno;goto done;}
    if(st.st_uid!=geteuid() || (st.st_mode&077)!=0) {status=-EPERM;goto done;}
    status=read_private_seed(fd,seed);
    if(status!=1) goto done;
    /* A missing file is migration, never permission to replace a locked key.
       The legacy item is retained as a recovery copy and never overwritten. */
    status=la_signing_seed(NULL,imported,error,capacity);
    if(status==errSecItemNotFound) {memcpy(imported,candidate,32);status=0;if(error && capacity) error[0]=0;}
    if(status) goto done;
    snprintf(temporary,sizeof(temporary),".seed-%ld-%08x",(long)getpid(),arc4random());
    int out=openat(fd,temporary,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
    if(out<0) {status=-errno;temporary[0]=0;goto done;}
    size_t offset=0;
    while(offset<32) {
        ssize_t n=write(out,imported+offset,32-offset);
        if(n<0 && errno==EINTR) continue;
        if(n<=0) {status=n<0 ? -errno : -EIO;break;}
        offset+=(size_t)n;
    }
    if(!status && fsync(out)) status=-errno;
    close(out);
    /* linkat publishes without replacing an identity created concurrently. */
    if(!status && linkat(fd,temporary,fd,"ed25519.seed",0) && errno!=EEXIST) status=-errno;
    if(unlinkat(fd,temporary,0) && !status) status=-errno;
    temporary[0]=0;
    if(!status && fsync(fd)) status=-errno;
    if(!status) status=read_private_seed(fd,seed);
 done:
    clear_seed(imported,sizeof(imported));
    if(fd>=0) {if(temporary[0]) unlinkat(fd,temporary,0);close(fd);}
    if(status) {
        clear_seed(seed,32);
        if(error && capacity && error[0]==0)
            snprintf(error,capacity,"Cannot access the private device identity (%d)",status);
    }
    return status;
}
/* Migrate only the signing identity actually needed by discovery. NetBird and
   proxy records are never touched here. Preserve bytes/ID and fail closed on an
   unreadable archive. The legacy Keychain item remains a recovery copy until
   migration has been validated; it is not read once the archive record exists. */
int la_signing_seed_vault(const char *directory,const uint8_t candidate[32],
                         uint8_t seed[32],char *error,size_t capacity) {
    if(!directory || !candidate || !seed) return -EINVAL;
    /* LAN does not unlock Internet credentials on machines without an enclave. */
    if(!la_user_vault_hardware_available())
        return la_signing_seed_file(directory,candidate,seed,error,capacity);
    memset(seed,0,32);
    char vault[4096];size_t size=strlen(directory);
    if(size>=sizeof(vault)) return -EINVAL;
    memcpy(vault,directory,size+1);char *slash=strrchr(vault,'/');
    if(!slash || slash==vault || (size_t)(slash-vault)+14>=sizeof(vault)) return -EINVAL;
    *slash=0; /* Shared Settings directory; device-identity is the legacy path. */
    uint32_t length=0;int status=la_user_vault_read(vault,"device-signing",seed,32,&length);
    int fd=-1,had_file=0;uint8_t imported[32]={0};
    if(status==0) {
        if(length!=32) {status=-EINVAL;goto done;}
        /* Also finish cleanup after a crash between publication and unlink. */
        fd=open(directory,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
        if(fd<0) {if(errno!=ENOENT) status=-errno;goto done;}
        struct stat st;
        if(fstat(fd,&st) || st.st_uid!=geteuid() || (st.st_mode&077)!=0) {status=-EPERM;goto done;}
        status=read_private_seed(fd,imported);
        if(status==1) {status=0;goto done;}
        if(status) goto done;
        had_file=1;goto cleanup;
    }
    if(status!=1) goto done;
    fd=open(directory,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if(fd<0 && errno!=ENOENT) {status=-errno;goto done;}
    if(fd>=0) {
        struct stat st;
        if(fstat(fd,&st) || st.st_uid!=geteuid() || (st.st_mode&077)!=0) {status=-EPERM;goto done;}
        status=read_private_seed(fd,imported);
        if(status==0) had_file=1;
        else if(status!=1) goto done;
    } else status=1;
    if(status==1) {
        status=la_signing_seed(NULL,imported,error,capacity);
        if(status==errSecItemNotFound) {memcpy(imported,candidate,32);status=0;}
        if(status) goto done;
    }
    status=la_user_vault_write(vault,"device-signing",imported,32,0);
    if(status) goto done;
    status=la_user_vault_read(vault,"device-signing",seed,32,&length);
    if(!status && (length!=32 || (had_file && memcmp(seed,imported,32)))) status=-EINVAL;
 cleanup:
    if(!status && had_file) {
        /* Remove the plaintext predecessor only after a verified durable write.
           Deletion is not a secure erase of historical APFS snapshots/backups. */
        uint8_t check[32]={0};int check_status=read_private_seed(fd,check);
        if(check_status || memcmp(check,seed,32)) status=-EINVAL;
        else if(unlinkat(fd,"ed25519.seed",0) || fsync(fd)) status=-errno;
        clear_seed(check,sizeof(check));
    }
 done:
    if(fd>=0) close(fd);
    clear_seed(imported,sizeof(imported));
    if(status) {
        clear_seed(seed,32);
        if(error && capacity && error[0]==0)
            snprintf(error,capacity,"Cannot access the user identity archive (%d)",status);
    } else if(error && capacity) error[0]=0;
    return status;
}
int la_lan_interfaces(la_interface *out, int capacity) {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list)) return -errno;
    int count = 0;
    for (struct ifaddrs *p=list; p && count<capacity; p=p->ifa_next) {
        if (!p->ifa_addr || !p->ifa_netmask || p->ifa_addr->sa_family != AF_INET ||
            !(p->ifa_flags & IFF_UP) || !(p->ifa_flags & IFF_BROADCAST) ||
            (p->ifa_flags & (IFF_LOOPBACK|IFF_POINTOPOINT))) continue;
        /* Ethernet/Wi-Fi and software LAN bridges, excluding AWDL and VPNs. */
        if (strncmp(p->ifa_name,"en",2) && strncmp(p->ifa_name,"bridge",6)) continue;
        struct sockaddr_in *a=(struct sockaddr_in *)p->ifa_addr;
        struct sockaddr_in *m=(struct sockaddr_in *)p->ifa_netmask;
        uint32_t host=ntohl(a->sin_addr.s_addr);
        if (!host || (host>>24)==127 || (host>>16)==0xa9fe || !m->sin_addr.s_addr) continue;
        out[count++]=(la_interface){a->sin_addr.s_addr,m->sin_addr.s_addr};
    }
    freeifaddrs(list); return count;
}
int la_lan_open(uint16_t port) {
    int fd=socket(AF_INET,SOCK_DGRAM,0), one=1;
    if (fd<0) return -errno;
    struct sockaddr_in a={0}; a.sin_len=sizeof(a); a.sin_family=AF_INET; a.sin_port=htons(port);
    if (setsockopt(fd,SOL_SOCKET,SO_BROADCAST,&one,sizeof(one)) ||
        fcntl(fd,F_SETFL,O_NONBLOCK) || fcntl(fd,F_SETFD,FD_CLOEXEC) ||
        bind(fd,(struct sockaddr *)&a,sizeof(a))) {
        int error=errno; close(fd); return -error;
    }
    return fd;
}
void la_lan_close(int fd) { if (fd>=0) close(fd); }
int la_lan_send(int fd,uint32_t address,uint16_t port,const char *data,int bytes) {
    struct sockaddr_in a={0}; a.sin_len=sizeof(a); a.sin_family=AF_INET;
    a.sin_port=htons(port); a.sin_addr.s_addr=address;
    ssize_t n=sendto(fd,data,bytes,0,(struct sockaddr *)&a,sizeof(a));
    return n<0 ? -errno : (int)n;
}
int la_lan_receive(int fd,uint32_t *address,uint16_t *port,char *data,int capacity) {
    struct sockaddr_in a={0}; socklen_t size=sizeof(a);
    ssize_t n=recvfrom(fd,data,capacity,0,(struct sockaddr *)&a,&size);
    if (n<0) return (errno==EAGAIN || errno==EWOULDBLOCK) ? 0 : -errno;
    if (a.sin_family!=AF_INET || n>=capacity) return 0;
    *address=a.sin_addr.s_addr; *port=ntohs(a.sin_port); return (int)n;
}
