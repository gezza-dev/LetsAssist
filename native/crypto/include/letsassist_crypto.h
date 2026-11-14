#ifndef LETSASSIST_CRYPTO_H
#define LETSASSIST_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32) && defined(LETSASSIST_CRYPTO_EXPORTS)
#define LA_CRYPTO_API __declspec(dllexport)
#elif defined(_WIN32)
#define LA_CRYPTO_API __declspec(dllimport)
#else
#define LA_CRYPTO_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define LA_CRYPTO_ABI_VERSION 4u
#define LA_CRYPTO_SESSION_KEY_SIZE 64u

enum la_crypto_status {
    LA_CRYPTO_OK = 0,
    LA_CRYPTO_INVALID_ARGUMENT = 1,
    LA_CRYPTO_INVALID_MESSAGE = 2,
    LA_CRYPTO_AUTH_FAILED = 3,
    LA_CRYPTO_INVALID_STATE = 4,
    LA_CRYPTO_ERROR = 5,
    LA_CRYPTO_PANIC = 6
};

struct la_crypto_buffer {
    uint8_t *data;
    size_t length;
};

/*
 * Handles and buffers are owned by the caller after a successful return.
 * Release every handle with its matching free function and every returned
 * buffer with la_crypto_buffer_free. Login handles are single-use after finish.
 * A handle must not be used concurrently by multiple threads.
 */

LA_CRYPTO_API uint32_t la_crypto_abi_version(void);

LA_CRYPTO_API int32_t la_crypto_random_bytes(
    size_t length,
    struct la_crypto_buffer *output);

LA_CRYPTO_API int32_t la_opaque_server_create(
    const uint8_t *password,
    size_t password_length,
    const uint8_t *server_identity,
    size_t server_identity_length,
    void **server_context);

LA_CRYPTO_API void la_opaque_server_free(void *server_context);

LA_CRYPTO_API int32_t la_opaque_client_login_start(
    const uint8_t *password,
    size_t password_length,
    const uint8_t *server_identity,
    size_t server_identity_length,
    const uint8_t *session_context,
    size_t session_context_length,
    void **client_login_context,
    struct la_crypto_buffer *credential_request);

LA_CRYPTO_API void la_opaque_client_login_free(void *client_login_context);

LA_CRYPTO_API int32_t la_opaque_server_login_start(
    void *server_context,
    const uint8_t *credential_request,
    size_t credential_request_length,
    const uint8_t *session_context,
    size_t session_context_length,
    void **server_login_context,
    struct la_crypto_buffer *credential_response);

LA_CRYPTO_API void la_opaque_server_login_free(void *server_login_context);

LA_CRYPTO_API int32_t la_opaque_client_login_finish(
    void *client_login_context,
    const uint8_t *credential_response,
    size_t credential_response_length,
    struct la_crypto_buffer *credential_finalization,
    struct la_crypto_buffer *session_key);

LA_CRYPTO_API int32_t la_opaque_server_login_finish(
    void *server_login_context,
    const uint8_t *credential_finalization,
    size_t credential_finalization_length,
    struct la_crypto_buffer *session_key);

/*
 * Ed25519, for proving to the rendezvous that a device is the one that
 * claimed an identity. The rendezvous knows a peer only by its public key and
 * accepts a claim only from whoever can sign for it.
 *
 * Where the secret is kept is not decided here: that is a platform question,
 * and answering it in a portable library would answer it wrongly everywhere
 * but on one platform.
 */
#define LA_ED25519_SECRET_SIZE 32u
#define LA_ED25519_PUBLIC_SIZE 32u
#define LA_ED25519_SIGNATURE_SIZE 64u

LA_CRYPTO_API int32_t la_ed25519_generate(struct la_crypto_buffer *secret,
                                          struct la_crypto_buffer *public_key);

LA_CRYPTO_API int32_t la_ed25519_public_key(const uint8_t *secret,
                                            size_t secret_length,
                                            struct la_crypto_buffer *public_key);

LA_CRYPTO_API int32_t la_ed25519_sign(const uint8_t *secret,
                                      size_t secret_length,
                                      const uint8_t *message,
                                      size_t message_length,
                                      struct la_crypto_buffer *signature);

LA_CRYPTO_API int32_t la_ed25519_verify(const uint8_t *public_key,
                                        size_t public_length,
                                        const uint8_t *message,
                                        size_t message_length,
                                        const uint8_t *signature,
                                        size_t signature_length);

/*
 * Sealed envelopes, for what has to cross a channel nobody trusts once the
 * two peers share a key: the network credential that puts the assisted
 * machine inside the technician's private network travels this way.
 *
 * la_derive_key turns shared material - the 64-byte OPAQUE session key - into
 * a 32-byte key for one named purpose, so the same session never yields the
 * same key for two purposes. la_seal writes the nonce in front of the
 * ciphertext and tag; la_open expects it there, and answers
 * LA_CRYPTO_AUTH_FAILED for an envelope sealed under another key or other
 * associated data, or changed by one byte.
 */
#define LA_SEAL_KEY_SIZE 32u
#define LA_SEAL_NONCE_SIZE 24u
#define LA_SEAL_TAG_SIZE 16u

LA_CRYPTO_API int32_t la_derive_key(const uint8_t *material,
                                    size_t material_length,
                                    const uint8_t *label,
                                    size_t label_length,
                                    struct la_crypto_buffer *output);

LA_CRYPTO_API int32_t la_seal(const uint8_t *key,
                              size_t key_length,
                              const uint8_t *associated,
                              size_t associated_length,
                              const uint8_t *plaintext,
                              size_t plaintext_length,
                              struct la_crypto_buffer *output);

LA_CRYPTO_API int32_t la_open(const uint8_t *key,
                              size_t key_length,
                              const uint8_t *associated,
                              size_t associated_length,
                              const uint8_t *sealed,
                              size_t sealed_length,
                              struct la_crypto_buffer *output);

/* Bounded UTF-8 JSON public rendezvous operations; owned output uses buffer_free. */
LA_CRYPTO_API int32_t la_rendezvous_transform(const uint8_t *input,
                                             size_t length,
                                             struct la_crypto_buffer *output);

LA_CRYPTO_API void la_crypto_buffer_free(struct la_crypto_buffer *buffer);

#ifdef __cplusplus
}
#endif

#endif
