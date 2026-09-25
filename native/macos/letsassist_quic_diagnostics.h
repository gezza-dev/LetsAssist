/* Local diagnostic build only. Included in MsQuic's Darwin UDP datapath.
 * Never inspect payloads, TLS material or ancillary data; preserve errno and
 * syscall results. The stock MsQuic source/runtime is not modified. */
#ifndef LETSASSIST_QUIC_DIAGNOSTICS_H
#define LETSASSIST_QUIC_DIAGNOSTICS_H
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static pthread_mutex_t la_diag_lock = PTHREAD_MUTEX_INITIALIZER;
static FILE *la_diag_file;
static int la_diag_initialized;
static unsigned la_diag_lines, la_diag_serial;
static struct { int fd; unsigned serial, sends, receives; } la_diag_sockets[256];

static void la_diag_address(const struct sockaddr *a, char *out, size_t size) {
    char ip[INET6_ADDRSTRLEN] = "?";
    if (!a) { snprintf(out, size, "none"); return; }
    if (a->sa_family == AF_INET) {
        const struct sockaddr_in *v = (const struct sockaddr_in *)a;
        inet_ntop(AF_INET, &v->sin_addr, ip, sizeof(ip));
        snprintf(out, size, "%s:%u", ip, ntohs(v->sin_port));
    } else if (a->sa_family == AF_INET6) {
        const struct sockaddr_in6 *v = (const struct sockaddr_in6 *)a;
        inet_ntop(AF_INET6, &v->sin6_addr, ip, sizeof(ip));
        snprintf(out, size, "[%s%%%u]:%u", ip, v->sin6_scope_id, ntohs(v->sin6_port));
    } else snprintf(out, size, "family:%d", a->sa_family);
}

static void la_diag_init(void) {
    char path[4096], stamp[32]; struct tm tm; time_t now = time(NULL);
    const char *override = getenv("LETSASSIST_QUIC_DIAGNOSTIC_LOG");
    const char *home = getenv("HOME");
    int fd, n;
    if (la_diag_initialized) return;
    la_diag_initialized = 1;
    localtime_r(&now, &tm); strftime(stamp, sizeof(stamp), "%Y%m%d-%H%M%S", &tm);
    if (override && *override) n = snprintf(path, sizeof(path), "%s", override);
    else if (home) n = snprintf(path, sizeof(path),
        "%s/Library/Application Support/LetsAssist/Logs/LetsAssist-quic-network-%s-%d.log",
        home, stamp, getpid());
    else return;
    if (n < 0 || (size_t)n >= sizeof(path)) return;
    fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return;
    la_diag_file = fdopen(fd, "w");
    if (!la_diag_file) { close(fd); return; }
    fprintf(la_diag_file, "LetsAssist MsQuic Darwin UDP diagnostics v1; pid=%d; "
        "metadata only; first 16 sends/receives per socket; errors; max 4096 records\n", getpid());
    fflush(la_diag_file);
}

static void la_diag_event(const char *op, int fd, long long result, int error,
                          const struct sockaddr *destination, size_t bytes) {
    struct sockaddr_storage local, peer; socklen_t length;
    char local_text[96], peer_text[96], dest_text[96], ifname[IF_NAMESIZE] = "default";
    char stamp[32]; struct tm tm; struct timespec wall, mono;
    unsigned serial = 0, ifindex = 0; int slot = -1;
    pthread_mutex_lock(&la_diag_lock);
    la_diag_init();
    if (!la_diag_file || la_diag_lines >= 4096) goto done;
    for (int i = 0; i < 256; ++i)
        if (la_diag_sockets[i].serial && la_diag_sockets[i].fd == fd) { slot = i; break; }
    if (strcmp(op, "socket") == 0 && result >= 0) {
        if (slot < 0) for (int i = 0; i < 256; ++i)
            if (!la_diag_sockets[i].serial) { slot = i; break; }
        if (slot >= 0) {
            la_diag_sockets[slot].fd = fd;
            la_diag_sockets[slot].serial = ++la_diag_serial;
            la_diag_sockets[slot].sends = la_diag_sockets[slot].receives = 0;
        }
    }
    if (slot >= 0) {
        serial = la_diag_sockets[slot].serial;
        if (strcmp(op, "sendmsg") == 0 && ++la_diag_sockets[slot].sends > 16 && !error) goto done;
        if (strcmp(op, "recvmsg") == 0 && ++la_diag_sockets[slot].receives > 16 && !error) goto done;
        if (strcmp(op, "close") == 0) la_diag_sockets[slot].serial = 0;
    }
    memset(&local, 0, sizeof(local)); length = sizeof(local);
    la_diag_address(getsockname(fd, (struct sockaddr *)&local, &length) == 0 ?
        (struct sockaddr *)&local : NULL, local_text, sizeof(local_text));
    memset(&peer, 0, sizeof(peer)); length = sizeof(peer);
    la_diag_address(getpeername(fd, (struct sockaddr *)&peer, &length) == 0 ?
        (struct sockaddr *)&peer : NULL, peer_text, sizeof(peer_text));
    la_diag_address(destination, dest_text, sizeof(dest_text));
    length = sizeof(ifindex);
    if (getsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &ifindex, &length) != 0 || !ifindex) {
        length = sizeof(ifindex); ifindex = 0;
        if (getsockopt(fd, IPPROTO_IPV6, IPV6_BOUND_IF, &ifindex, &length) != 0) ifindex = 0;
    }
    if (ifindex && !if_indextoname(ifindex, ifname)) snprintf(ifname, sizeof(ifname), "unknown");
    clock_gettime(CLOCK_REALTIME, &wall); clock_gettime(CLOCK_MONOTONIC, &mono);
    localtime_r(&wall.tv_sec, &tm); strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", &tm);
    fprintf(la_diag_file, "%s.%03ld mono_ms=%lld socket=%u fd=%d op=%s result=%lld "
        "errno=%d (%s) bytes=%zu local=%s peer=%s destination=%s bound_if=%u/%s\n",
        stamp, wall.tv_nsec/1000000, (long long)mono.tv_sec*1000+mono.tv_nsec/1000000,
        serial, fd, op, result, error, error ? strerror(error) : "OK", bytes,
        local_text, peer_text, dest_text, ifindex, ifname);
    if (++la_diag_lines == 4096) fputs("Diagnostic record limit reached\n", la_diag_file);
    fflush(la_diag_file);
done:
    pthread_mutex_unlock(&la_diag_lock);
}

__attribute__((constructor)) static void la_diag_loaded(void) {
    int saved = errno;
    la_diag_event("diagnostic-library-loaded", -1, 0, 0, NULL, 0);
    errno = saved;
}

static int la_diag_socket(int domain, int type, int protocol) {
    int r = socket(domain, type, protocol), e = errno;
    la_diag_event("socket", r, r, r < 0 ? e : 0, NULL, 0); errno = e; return r;
}
static int la_diag_bind(int fd, const struct sockaddr *a, socklen_t length) {
    int r = bind(fd, a, length), e = errno;
    la_diag_event("bind", fd, r, r < 0 ? e : 0, a, 0); errno = e; return r;
}
static int la_diag_connect(int fd, const struct sockaddr *a, socklen_t length) {
    int r = connect(fd, a, length), e = errno;
    la_diag_event("connect", fd, r, r < 0 ? e : 0, a, 0); errno = e; return r;
}
static ssize_t la_diag_sendmsg(int fd, const struct msghdr *m, int flags) {
    ssize_t r = sendmsg(fd, m, flags); int e = errno; size_t bytes = 0;
    for (int i = 0; i < m->msg_iovlen; ++i) bytes += m->msg_iov[i].iov_len;
    la_diag_event("sendmsg", fd, r, r < 0 ? e : 0, m->msg_name, bytes); errno = e; return r;
}
static ssize_t la_diag_recvmsg(int fd, struct msghdr *m, int flags) {
    ssize_t r = recvmsg(fd, m, flags); int e = errno;
    if (r >= 0 || (e != EAGAIN && e != EWOULDBLOCK))
        la_diag_event("recvmsg", fd, r, r < 0 ? e : 0, r >= 0 ? m->msg_name : NULL,
            r >= 0 ? (size_t)r : 0);
    errno = e; return r;
}
static int la_diag_close(int fd) {
    /* Observe the endpoints before close; never act on an FD reused by another thread. */
    int saved = errno; la_diag_event("close", fd, 0, 0, NULL, 0); errno = saved;
    return close(fd);
}
#define socket la_diag_socket
#define bind la_diag_bind
#define connect la_diag_connect
#define sendmsg la_diag_sendmsg
#define recvmsg la_diag_recvmsg
#define close la_diag_close
#endif
