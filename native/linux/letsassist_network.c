/* Linux identity persistence and the shared POSIX IPv4 discovery socket ABI.
   LAN identity never contacts Secret Service or opens a desktop keyring. */
#define _GNU_SOURCE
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
#include <sys/random.h>

typedef struct { uint32_t address, mask; } la_interface;
int la_network_abi(void) { return 1; }

static int private_file(int fd) {
    struct stat st;
    return fstat(fd,&st)==0 && S_ISREG(st.st_mode) && st.st_uid==geteuid() &&
        st.st_nlink==1 && (st.st_mode&077)==0 && st.st_size==32;
}

int la_signing_seed_vault(const char *directory,const uint8_t candidate[32],
                         uint8_t seed[32],char *error,size_t capacity) {
    int status=0,dir=-1,fd=-1; struct stat st; char temporary[80]={0};
    uint8_t nonce[16];
    if (!directory || !*directory || !candidate || !seed) { status=EINVAL; goto done; }
    if (mkdir(directory,0700) && errno!=EEXIST) { status=errno; goto done; }
    dir=open(directory,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
    if (dir<0) { status=errno; goto done; }
    if (fstat(dir,&st) || !S_ISDIR(st.st_mode) || st.st_uid!=geteuid() || (st.st_mode&077)) {
        status=EACCES; goto done;
    }
    fd=openat(dir,"ed25519.seed",O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
    if (fd<0 && errno==ENOENT) {
        if (getrandom(nonce,sizeof(nonce),0)!=(ssize_t)sizeof(nonce)) { status=EIO; goto done; }
        char *p=temporary; p+=sprintf(p,".seed-");
        for (size_t i=0;i<sizeof(nonce);i++) p+=sprintf(p,"%02x",nonce[i]);
        fd=openat(dir,temporary,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
        if (fd<0) { status=errno; temporary[0]=0; goto done; }
        size_t written=0;
        while (written<32) {
            ssize_t n=write(fd,candidate+written,32-written);
            if (n<0 && errno==EINTR) continue;
            if (n<=0) { status=n<0?errno:EIO; goto done; }
            written+=(size_t)n;
        }
        if (fsync(fd)) { status=errno; goto done; }
        close(fd); fd=-1;
        /* Publish a complete key atomically; another process's identity wins. */
        if (renameat2(dir,temporary,dir,"ed25519.seed",RENAME_NOREPLACE)) {
            if (errno!=EEXIST) { status=errno; goto done; }
            if (unlinkat(dir,temporary,0)) { status=errno; goto done; }
        }
        temporary[0]=0;
        if (fsync(dir)) { status=errno; goto done; }
        fd=openat(dir,"ed25519.seed",O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
    }
    if (fd<0) { status=errno; goto done; }
    if (!private_file(fd)) { status=EACCES; goto done; }
    size_t received=0;
    while (received<32) {
        ssize_t n=read(fd,seed+received,32-received);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) { status=n<0?errno:EIO; goto done; }
        received+=(size_t)n;
    }
done:
    if (fd>=0) close(fd);
    if (dir>=0) { if (temporary[0]) unlinkat(dir,temporary,0); close(dir); }
    if (status && seed) explicit_bzero(seed,32);
    explicit_bzero(nonce,sizeof(nonce));
    if (error && capacity) {
        if (status) snprintf(error,capacity,"Cannot access private LAN identity (%d)",status);
        else error[0]=0;
    }
    return status;
}

static int la_lan_interface_allowed(const char *name) {
    char path[256];
    /* Hardware LAN interfaces and Linux bridges, excluding virtual VPN links. */
    if (snprintf(path,sizeof(path),"/sys/class/net/%s/device",name)>=(int)sizeof(path)) return 0;
    if (access(path,F_OK)==0) return 1;
    if (snprintf(path,sizeof(path),"/sys/class/net/%s/bridge",name)>=(int)sizeof(path)) return 0;
    return access(path,F_OK)==0;
}
#include "../common/letsassist_posix_lan.inc"
