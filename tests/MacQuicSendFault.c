/* Test-only dyld interposer. Never linked/copied into LetsAssist.app.
 * Affect only UDP sends to the explicitly armed loopback test port. */
#include <arpa/inet.h>
#include <errno.h>
#include <pthread.h>
#include <sys/socket.h>
#include <unistd.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static int fault, remaining, injected;
static int broken_fd = -1;
static unsigned short port;

void LAQuicTestArm(int error, int count, unsigned short target) {
    pthread_mutex_lock(&lock);
    fault = error; remaining = count; port = target; injected = 0; broken_fd = -1;
    pthread_mutex_unlock(&lock);
}
int LAQuicTestInjected(void) {
    pthread_mutex_lock(&lock);
    int result = injected;
    pthread_mutex_unlock(&lock);
    return result;
}
static ssize_t fault_sendmsg(int fd, const struct msghdr *message, int flags) {
    int saved = errno, type = 0, error = 0;
    socklen_t size = sizeof(type);
    struct sockaddr_storage peer;
    const struct sockaddr *address = message ? message->msg_name : NULL;
    if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &size) == 0 && type == SOCK_DGRAM) {
        if (!address) {
            size = sizeof(peer);
            if (getpeername(fd, (struct sockaddr *)&peer, &size) == 0)
                address = (struct sockaddr *)&peer;
        }
        unsigned short remote_port = 0;
        int loopback = 0;
        if (address && address->sa_family == AF_INET) {
            const struct sockaddr_in *a = (const struct sockaddr_in *)address;
            remote_port = ntohs(a->sin_port);
            loopback = ntohl(a->sin_addr.s_addr) == INADDR_LOOPBACK;
        } else if (address && address->sa_family == AF_INET6) {
            const struct sockaddr_in6 *a = (const struct sockaddr_in6 *)address;
            remote_port = ntohs(a->sin6_port);
            loopback = IN6_IS_ADDR_LOOPBACK(&a->sin6_addr) ||
                (IN6_IS_ADDR_V4MAPPED(&a->sin6_addr) &&
                 a->sin6_addr.s6_addr[12] == 127 && a->sin6_addr.s6_addr[13] == 0 &&
                 a->sin6_addr.s6_addr[14] == 0 && a->sin6_addr.s6_addr[15] == 1);
        }
        pthread_mutex_lock(&lock);
        if (loopback && remote_port == port && remaining &&
            (remaining != -2 || broken_fd == -1 || broken_fd == fd)) {
            if (remaining == -2) broken_fd = fd;
            error = fault; ++injected;
            if (remaining > 0) --remaining;
        }
        pthread_mutex_unlock(&lock);
    }
    errno = error ? error : saved;
    return error ? -1 : sendmsg(fd, message, flags);
}
static int fault_close(int fd) {
    int saved = errno;
    pthread_mutex_lock(&lock);
    if (remaining == -2 && broken_fd == fd) {
        remaining = 0; broken_fd = -1;
    }
    pthread_mutex_unlock(&lock);
    errno = saved;
    return close(fd);
}
__attribute__((used)) static struct { const void *replacement; const void *original; }
interpose_sendmsg __attribute__((section("__DATA,__interpose"))) = {
    (const void *)fault_sendmsg, (const void *)sendmsg
};
__attribute__((used)) static struct { const void *replacement; const void *original; }
interpose_close __attribute__((section("__DATA,__interpose"))) = {
    (const void *)fault_close, (const void *)close
};
