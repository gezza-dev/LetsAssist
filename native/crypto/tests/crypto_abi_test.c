#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "letsassist_crypto.h"

#define CHECK(condition, message) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "%s\n", message); \
            result = 1; \
            goto cleanup; \
        } \
    } while (0)

static int run_login(const uint8_t *server_password, size_t server_password_length,
    const uint8_t *client_password, size_t client_password_length,
    int expect_success, int mismatch_context)
{
    static const uint8_t identity[] = "letsassist-receiver-test";
    static const uint8_t context[] = "letsassist-session-context-0001";
    static const uint8_t other_context[] = "letsassist-session-context-0002";
    struct la_crypto_buffer request = {0};
    struct la_crypto_buffer response = {0};
    struct la_crypto_buffer finalization = {0};
    struct la_crypto_buffer client_key = {0};
    struct la_crypto_buffer server_key = {0};
    void *server = NULL;
    void *client_login = NULL;
    void *server_login = NULL;
    int32_t status;
    int result = 0;

    status = la_opaque_server_create(server_password, server_password_length,
        identity, sizeof(identity) - 1, &server);
    CHECK(status == LA_CRYPTO_OK && server != NULL, "server creation failed");

    status = la_opaque_client_login_start(client_password, client_password_length,
        identity, sizeof(identity) - 1, context, sizeof(context) - 1,
        &client_login, &request);
    CHECK(status == LA_CRYPTO_OK && request.length > 0,
        "client login start failed");

    status = la_opaque_server_login_start(server, request.data, request.length,
        mismatch_context ? other_context : context,
        mismatch_context ? sizeof(other_context) - 1 : sizeof(context) - 1,
        &server_login, &response);
    CHECK(status == LA_CRYPTO_OK && response.length > 0,
        "server login start failed");

    status = la_opaque_client_login_finish(client_login, response.data,
        response.length, &finalization, &client_key);
    if (!expect_success) {
        CHECK(status == LA_CRYPTO_AUTH_FAILED,
            "invalid authentication attempt was not rejected by the client");
        CHECK(finalization.data == NULL && client_key.data == NULL,
            "failed authentication returned sensitive output");
        goto cleanup;
    }

    CHECK(status == LA_CRYPTO_OK, "client login finish failed");
    CHECK(client_key.length == LA_CRYPTO_SESSION_KEY_SIZE,
        "unexpected client session key length");

    status = la_opaque_server_login_finish(server_login, finalization.data,
        finalization.length, &server_key);
    CHECK(status == LA_CRYPTO_OK, "server login finish failed");
    CHECK(server_key.length == client_key.length,
        "session key lengths differ");
    CHECK(memcmp(server_key.data, client_key.data, client_key.length) == 0,
        "client and server session keys differ");

    la_crypto_buffer_free(&server_key);
    status = la_opaque_server_login_finish(server_login, finalization.data,
        finalization.length, &server_key);
    CHECK(status == LA_CRYPTO_INVALID_STATE,
        "server login state was reusable");

cleanup:
    la_crypto_buffer_free(&server_key);
    la_crypto_buffer_free(&client_key);
    la_crypto_buffer_free(&finalization);
    la_crypto_buffer_free(&response);
    la_crypto_buffer_free(&request);
    la_opaque_server_login_free(server_login);
    la_opaque_client_login_free(client_login);
    la_opaque_server_free(server);
    return result;
}

int main(void)
{
    static const uint8_t correct_password[] = "J7KM-4P2Q-X9TR";
    static const uint8_t wrong_password[] = "WRONG-PASSWORD";
    struct la_crypto_buffer random_bytes = {0};

    if (la_crypto_abi_version() != LA_CRYPTO_ABI_VERSION) {
        fprintf(stderr, "crypto ABI version mismatch\n");
        return 1;
    }
    if (la_crypto_random_bytes(32, &random_bytes) != LA_CRYPTO_OK ||
            random_bytes.length != 32 || random_bytes.data == NULL) {
        fprintf(stderr, "operating-system random byte generation failed\n");
        la_crypto_buffer_free(&random_bytes);
        return 1;
    }
    la_crypto_buffer_free(&random_bytes);
    puts("Operating-system random bytes: OK");
    if (run_login(correct_password, sizeof(correct_password) - 1,
            correct_password, sizeof(correct_password) - 1, 1, 0) != 0) {
        return 1;
    }
    puts("OPAQUE correct password and shared session key: OK");

    if (run_login(correct_password, sizeof(correct_password) - 1,
            wrong_password, sizeof(wrong_password) - 1, 0, 0) != 0) {
        return 1;
    }
    puts("OPAQUE wrong password rejection: OK");

    if (run_login(correct_password, sizeof(correct_password) - 1,
            correct_password, sizeof(correct_password) - 1, 0, 1) != 0) {
        return 1;
    }
    puts("OPAQUE session context mismatch rejection: OK");
    puts("LetsAssist crypto C ABI tests: OK");
    return 0;
}
