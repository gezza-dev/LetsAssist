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
    if (status == errSecItemNotFound) {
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
