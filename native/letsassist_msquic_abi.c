#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include "msquic.h"

_Static_assert(sizeof(QUIC_STATUS) == 4, "QUIC_STATUS size mismatch");
_Static_assert(sizeof(HQUIC) == sizeof(void *), "HQUIC size mismatch");
_Static_assert(sizeof(QUIC_REGISTRATION_CONFIG) == 16,
    "QUIC_REGISTRATION_CONFIG size mismatch");
_Static_assert(sizeof(QUIC_BUFFER) == 16, "QUIC_BUFFER size mismatch");
_Static_assert(sizeof(QUIC_CERTIFICATE_HASH) == 20,
    "QUIC_CERTIFICATE_HASH size mismatch");
_Static_assert(sizeof(QUIC_CREDENTIAL_CONFIG) == 56,
    "QUIC_CREDENTIAL_CONFIG size mismatch");
_Static_assert(sizeof(QUIC_SETTINGS) == 144,
    "QUIC_SETTINGS size mismatch");
_Static_assert(sizeof(QUIC_API_TABLE) == 256,
    "QUIC_API_TABLE size mismatch");
_Static_assert(offsetof(QUIC_BUFFER, Buffer) == 8,
    "QUIC_BUFFER.Buffer offset mismatch");
_Static_assert(QUIC_SEND_FLAG_FIN == 0x0004,
    "QUIC_SEND_FLAG_FIN value mismatch");

int main(void)
{
    const QUIC_API_TABLE *api = NULL;
    QUIC_REGISTRATION_CONFIG config = {
        "LetsAssistCAbi",
        QUIC_EXECUTION_PROFILE_LOW_LATENCY
    };
    HQUIC registration = NULL;
    QUIC_STATUS status = MsQuicOpenVersion(
        QUIC_API_VERSION_2,
        (const void **)&api);

    if (QUIC_FAILED(status)) {
        fprintf(stderr, "MsQuicOpenVersion failed: 0x%08x\n",
            (unsigned int)status);
        return 1;
    }
    status = api->RegistrationOpen(&config, &registration);
    if (QUIC_FAILED(status)) {
        fprintf(stderr, "RegistrationOpen failed: 0x%08x\n",
            (unsigned int)status);
        MsQuicClose(api);
        return 1;
    }
    api->RegistrationClose(registration);
    MsQuicClose(api);
    puts("LetsAssist MsQuic C ABI/runtime checks: OK");
    return 0;
}
