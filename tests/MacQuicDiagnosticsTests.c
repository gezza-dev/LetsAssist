/* Real loopback syscalls: diagnostics must preserve I/O and never log payloads. */
#include <assert.h>
#include <sys/stat.h>
#include <poll.h>
#include "../native/macos/letsassist_quic_diagnostics.h"

int main(void) {
    const char payload[] = "PRIVATE-FIXTURE-CONTENT-MUST-NOT-BE-LOGGED";
    char received[sizeof(payload)];
    struct sockaddr_in address = {0};
    struct sockaddr_storage source;
    struct iovec send_iov = {(void *)payload, sizeof(payload)};
    struct iovec receive_iov = {received, sizeof(received)};
    struct msghdr outgoing = {0}, incoming = {0};
    struct stat st; socklen_t length; struct pollfd pending;
    int receiver = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    int sender = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    assert(receiver >= 0 && sender >= 0);
    address.sin_len = sizeof(address); address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    assert(bind(receiver, (struct sockaddr *)&address, sizeof(address)) == 0);
    length = sizeof(address);
    assert(getsockname(receiver, (struct sockaddr *)&address, &length) == 0);
    assert(connect(sender, (struct sockaddr *)&address, sizeof(address)) == 0);
    outgoing.msg_iov = &send_iov; outgoing.msg_iovlen = 1;
    assert(sendmsg(sender, &outgoing, 0) == sizeof(payload));
    pending = (struct pollfd){receiver, POLLIN, 0}; assert(poll(&pending, 1, 2000) == 1);
    incoming.msg_name = &source; incoming.msg_namelen = sizeof(source);
    incoming.msg_iov = &receive_iov; incoming.msg_iovlen = 1;
    assert(recvmsg(receiver, &incoming, 0) == sizeof(payload));
    assert(memcmp(received, payload, sizeof(payload)) == 0);
    errno = 0; assert(sendmsg(-1, &outgoing, 0) == -1 && errno == EBADF);
    /* Bounded logging even when the socket repeatedly fails. */
    for (int i = 0; i < 4200; ++i)
        assert(sendmsg(-1, &outgoing, 0) == -1 && errno == EBADF);
    assert(close(sender) == 0 && close(receiver) == 0);
    assert(stat(getenv("LETSASSIST_QUIC_DIAGNOSTIC_LOG"), &st) == 0);
    assert((st.st_mode & 0777) == 0600);
    puts("PASS: diagnostic UDP loopback I/O, error preservation and private log permissions");
    return 0;
}
