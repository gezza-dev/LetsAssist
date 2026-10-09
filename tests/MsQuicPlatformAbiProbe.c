/* Compare this output with MsQuicPlatformAbiProbe.lpr using the pinned headers. */
#include <stdio.h>
#include <stddef.h>
#include <string.h>
#include "msquic.h"
int main(void) {
    struct address_alignment { char prefix; QUIC_ADDR address; };
    QUIC_ADDR address = {0};
    unsigned char *bytes = (unsigned char *)&address;
    printf("status=%zu,%d,%d,%d,%d,%d\n", sizeof(QUIC_STATUS),
        (int)QUIC_STATUS_PENDING, (int)QUIC_STATUS_INTERNAL_ERROR,
        (int)QUIC_STATUS_ABORTED, (int)QUIC_STATUS_CONNECTION_IDLE,
        (int)QUIC_STATUS_CONNECTION_TIMEOUT);
    printf("alignment=%zu\n", offsetof(struct address_alignment, address));
    printf("unsigned=%d\n", (QUIC_STATUS)-1 > 0);
    printf("family=%zu,%d\n", sizeof(QUIC_ADDRESS_FAMILY), QUIC_ADDRESS_FAMILY_INET6);
    printf("address=%zu,%zu\n", sizeof(address), offsetof(struct sockaddr, sa_family));
    QuicAddrSetPort(&address, 12345);
    printf("port=%u,%u,%u\n", QuicAddrGetPort(&address), bytes[2], bytes[3]);
    printf("success=%d,%d,%d\n", !!QUIC_SUCCEEDED(QUIC_STATUS_SUCCESS),
        !!QUIC_SUCCEEDED(QUIC_STATUS_PENDING), !!QUIC_SUCCEEDED(QUIC_STATUS_INTERNAL_ERROR));
    printf("certificate_file=%zu,%zu,%zu,%d\n", sizeof(QUIC_CERTIFICATE_FILE),
        offsetof(QUIC_CERTIFICATE_FILE, PrivateKeyFile),
        offsetof(QUIC_CERTIFICATE_FILE, CertificateFile), QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE);
    QUIC_SETTINGS settings = {0};
    settings.IsSet.KeepAliveIntervalMs = 1;
    printf("keepalive=%llu,%zu\n", (unsigned long long)settings.IsSetFlags,
        offsetof(QUIC_SETTINGS, KeepAliveIntervalMs));
    return 0;
}
