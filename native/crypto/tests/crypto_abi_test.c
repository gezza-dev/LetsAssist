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

/*
 * A credential sealed on one machine opens on the other under the same key
 * and associated data, and under nothing else. Run from C because the
 * envelope's shape - nonce, ciphertext, tag - is part of the ABI, and a
 * Pascal binding that agreed with itself would prove nothing about it.
 */
static int run_sealing(void)
{
    static const uint8_t material[] = "sixty-four bytes of opaque session key stand in for by this";
    static const uint8_t label[] = "netbird credential";
    static const uint8_t other_label[] = "something else";
    static const uint8_t aad[] = "assistant-to-receiver";
    static const uint8_t other_aad[] = "receiver-to-assistant";
    static const uint8_t secret[] = "61EA4C2B-9988-4A8B-9F81-09219D80D8D2";
    struct la_crypto_buffer key = {0};
    struct la_crypto_buffer other_key = {0};
    struct la_crypto_buffer sealed = {0};
    struct la_crypto_buffer again = {0};
    struct la_crypto_buffer opened = {0};
    int32_t status;
    int result = 0;

    status = la_derive_key(material, sizeof(material) - 1, label, sizeof(label) - 1, &key);
    CHECK(status == LA_CRYPTO_OK && key.length == LA_SEAL_KEY_SIZE, "key derivation failed");
    status = la_derive_key(material, sizeof(material) - 1, other_label,
        sizeof(other_label) - 1, &other_key);
    CHECK(status == LA_CRYPTO_OK && other_key.length == LA_SEAL_KEY_SIZE,
        "second key derivation failed");
    CHECK(memcmp(key.data, other_key.data, key.length) != 0,
        "two labels derived the same key");

    status = la_seal(key.data, key.length, aad, sizeof(aad) - 1, secret,
        sizeof(secret) - 1, &sealed);
    CHECK(status == LA_CRYPTO_OK, "sealing failed");
    CHECK(sealed.length == LA_SEAL_NONCE_SIZE + (sizeof(secret) - 1) + LA_SEAL_TAG_SIZE,
        "sealed envelope has an unexpected length");

    status = la_seal(key.data, key.length, aad, sizeof(aad) - 1, secret,
        sizeof(secret) - 1, &again);
    CHECK(status == LA_CRYPTO_OK, "second sealing failed");
    CHECK(memcmp(sealed.data, again.data, LA_SEAL_NONCE_SIZE) != 0,
        "two envelopes shared a nonce");

    status = la_open(key.data, key.length, aad, sizeof(aad) - 1, sealed.data,
        sealed.length, &opened);
    CHECK(status == LA_CRYPTO_OK, "opening failed");
    CHECK(opened.length == sizeof(secret) - 1 &&
        memcmp(opened.data, secret, opened.length) == 0,
        "the envelope did not open to what was sealed");
    la_crypto_buffer_free(&opened);

    status = la_open(other_key.data, other_key.length, aad, sizeof(aad) - 1,
        sealed.data, sealed.length, &opened);
    CHECK(status == LA_CRYPTO_AUTH_FAILED && opened.data == NULL,
        "another key opened the envelope");

    status = la_open(key.data, key.length, other_aad, sizeof(other_aad) - 1,
        sealed.data, sealed.length, &opened);
    CHECK(status == LA_CRYPTO_AUTH_FAILED && opened.data == NULL,
        "other associated data opened the envelope");

    sealed.data[LA_SEAL_NONCE_SIZE] ^= 1;
    status = la_open(key.data, key.length, aad, sizeof(aad) - 1, sealed.data,
        sealed.length, &opened);
    CHECK(status == LA_CRYPTO_AUTH_FAILED && opened.data == NULL,
        "a changed envelope opened");

cleanup:
    la_crypto_buffer_free(&opened);
    la_crypto_buffer_free(&again);
    la_crypto_buffer_free(&sealed);
    la_crypto_buffer_free(&other_key);
    la_crypto_buffer_free(&key);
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

    if (run_sealing() != 0) {
        return 1;
    }
    puts("Sealed envelope round trip and refusals: OK");
    puts("LetsAssist crypto C ABI tests: OK");
    return 0;
}
