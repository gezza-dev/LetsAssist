use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use opaque_ke::argon2::Argon2;
use opaque_ke::rand::RngCore;
use opaque_ke::rand::rngs::OsRng;
use opaque_ke::{
    CipherSuite, ClientLogin, ClientLoginFinishParameters, ClientRegistration,
    ClientRegistrationFinishParameters, CredentialFinalization, CredentialRequest,
    CredentialResponse, Identifiers, ServerLogin, ServerLoginParameters, ServerRegistration,
    ServerSetup,
};
use sha2::{Digest, Sha256, Sha512};
use std::ffi::c_void;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;
use zeroize::{Zeroize, Zeroizing};
mod rendezvous;

/// Bounded, versioned JSON interface for public rendezvous cryptography.
/// # Safety
/// Input and output follow the same ownership rules as la_seal.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn la_rendezvous_transform(
    input: *const u8,
    length: usize,
    output: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if reset_output(output).is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        let bytes = match input_bytes(input, length, 32768, false) {
            Ok(v) => v,
            Err(s) => return s,
        };
        match rendezvous::transform(bytes) {
            Ok(v) => match write_output(output, v.as_bytes()) {
                Ok(()) => STATUS_OK,
                Err(s) => s,
            },
            Err(()) => STATUS_INVALID_MESSAGE,
        }
    })
}

const ABI_VERSION: u32 = 4;

/// A sealed envelope: a key derived from something shared, a nonce drawn at
/// random and carried in front of the ciphertext, and a tag that fails the
/// whole thing if one byte has changed.
const SEAL_KEY_LENGTH: usize = 32;
const SEAL_NONCE_LENGTH: usize = 24;
const SEAL_TAG_LENGTH: usize = 16;
const MAX_LABEL_LENGTH: usize = 255;
const MAX_SEAL_LENGTH: usize = 65535;
/// Domain separation for the subkey derivation, so that a key derived here for
/// one purpose is not the key anything else would derive from the same
/// material.
const SUBKEY_DOMAIN: &[u8] = b"LetsAssist subkey v1";
const MAX_RANDOM_LENGTH: usize = 1024;
const MAX_PASSWORD_LENGTH: usize = 1024;
const MAX_IDENTITY_LENGTH: usize = 4096;
const MAX_CONTEXT_LENGTH: usize = 65535;
const MAX_MESSAGE_LENGTH: usize = 65535;

/// An Ed25519 secret scalar, and the public key and signature it produces.
const ED25519_SECRET_LENGTH: usize = 32;
const ED25519_PUBLIC_LENGTH: usize = 32;
const ED25519_SIGNATURE_LENGTH: usize = 64;

const STATUS_OK: i32 = 0;
const STATUS_INVALID_ARGUMENT: i32 = 1;
const STATUS_INVALID_MESSAGE: i32 = 2;
const STATUS_AUTH_FAILED: i32 = 3;
const STATUS_INVALID_STATE: i32 = 4;
const STATUS_CRYPTO_ERROR: i32 = 5;
const STATUS_PANIC: i32 = 6;

struct LetsAssistCipherSuite;

impl CipherSuite for LetsAssistCipherSuite {
    type OprfCs = opaque_ke::Ristretto255;
    type KeyExchange = opaque_ke::TripleDh<opaque_ke::Ristretto255, Sha512>;
    type Ksf = Argon2<'static>;
}

struct ServerContext {
    setup: ServerSetup<LetsAssistCipherSuite>,
    password_file: ServerRegistration<LetsAssistCipherSuite>,
    server_identity: Vec<u8>,
}

struct ClientLoginContext {
    state: Option<ClientLogin<LetsAssistCipherSuite>>,
    password: Zeroizing<Vec<u8>>,
    server_identity: Vec<u8>,
    session_context: Vec<u8>,
}

struct ServerLoginContext {
    state: Option<ServerLogin<LetsAssistCipherSuite>>,
    server_identity: Vec<u8>,
    session_context: Vec<u8>,
}

#[repr(C)]
pub struct LaCryptoBuffer {
    data: *mut u8,
    length: usize,
}

fn ffi_status<F>(operation: F) -> i32
where
    F: FnOnce() -> i32,
{
    catch_unwind(AssertUnwindSafe(operation)).unwrap_or(STATUS_PANIC)
}

unsafe fn input_bytes<'a>(
    data: *const u8,
    length: usize,
    maximum: usize,
    allow_empty: bool,
) -> Result<&'a [u8], i32> {
    if length > maximum || (!allow_empty && length == 0) || (length > 0 && data.is_null()) {
        return Err(STATUS_INVALID_ARGUMENT);
    }
    if length == 0 {
        Ok(&[])
    } else {
        Ok(unsafe { std::slice::from_raw_parts(data, length) })
    }
}

unsafe fn reset_output(output: *mut LaCryptoBuffer) -> Result<(), i32> {
    if output.is_null() {
        return Err(STATUS_INVALID_ARGUMENT);
    }
    unsafe {
        (*output).data = ptr::null_mut();
        (*output).length = 0;
    }
    Ok(())
}

unsafe fn write_output(output: *mut LaCryptoBuffer, bytes: &[u8]) -> Result<(), i32> {
    unsafe { reset_output(output)? };
    if bytes.is_empty() {
        return Ok(());
    }
    let mut storage = bytes.to_vec().into_boxed_slice();
    let data = storage.as_mut_ptr();
    let length = storage.len();
    std::mem::forget(storage);
    unsafe {
        (*output).data = data;
        (*output).length = length;
    }
    Ok(())
}

fn registration(password: &[u8], server_identity: &[u8]) -> Result<ServerContext, i32> {
    let mut rng = OsRng;
    let setup = ServerSetup::<LetsAssistCipherSuite>::new(&mut rng);
    let ksf = Argon2::default();
    let client_start = ClientRegistration::<LetsAssistCipherSuite>::start(&mut rng, password)
        .map_err(|_| STATUS_CRYPTO_ERROR)?;
    let server_start = ServerRegistration::<LetsAssistCipherSuite>::start(
        &setup,
        client_start.message,
        server_identity,
    )
    .map_err(|_| STATUS_CRYPTO_ERROR)?;
    let client_finish = client_start
        .state
        .finish(
            &mut rng,
            password,
            server_start.message,
            ClientRegistrationFinishParameters::new(
                Identifiers {
                    client: None,
                    server: Some(server_identity),
                },
                Some(&ksf),
            ),
        )
        .map_err(|_| STATUS_CRYPTO_ERROR)?;

    Ok(ServerContext {
        setup,
        password_file: ServerRegistration::finish(client_finish.message),
        server_identity: server_identity.to_vec(),
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn la_crypto_abi_version() -> u32 {
    ABI_VERSION
}

#[unsafe(no_mangle)]
/// # Safety
/// `output` must reference writable buffer storage. The returned buffer must
/// be released with `la_crypto_buffer_free`.
pub unsafe extern "C" fn la_crypto_random_bytes(length: usize, output: *mut LaCryptoBuffer) -> i32 {
    ffi_status(|| unsafe {
        if length == 0 || length > MAX_RANDOM_LENGTH || reset_output(output).is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        let mut random = Zeroizing::new(vec![0_u8; length]);
        OsRng.fill_bytes(&mut random);
        match write_output(output, &random) {
            Ok(()) => STATUS_OK,
            Err(status) => status,
        }
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// All input pointers must reference the stated number of readable bytes and
/// `server_context` must reference writable pointer storage.
pub unsafe extern "C" fn la_opaque_server_create(
    password: *const u8,
    password_length: usize,
    server_identity: *const u8,
    server_identity_length: usize,
    server_context: *mut *mut c_void,
) -> i32 {
    ffi_status(|| unsafe {
        if server_context.is_null() {
            return STATUS_INVALID_ARGUMENT;
        }
        *server_context = ptr::null_mut();
        let password = match input_bytes(password, password_length, MAX_PASSWORD_LENGTH, false) {
            Ok(value) => Zeroizing::new(value.to_vec()),
            Err(status) => return status,
        };
        let server_identity = match input_bytes(
            server_identity,
            server_identity_length,
            MAX_IDENTITY_LENGTH,
            false,
        ) {
            Ok(value) => value,
            Err(status) => return status,
        };
        match registration(&password, server_identity) {
            Ok(context) => {
                *server_context = Box::into_raw(Box::new(context)).cast::<c_void>();
                STATUS_OK
            }
            Err(status) => status,
        }
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// `server_context` must be null or an unfreed handle returned by this library.
pub unsafe extern "C" fn la_opaque_server_free(server_context: *mut c_void) {
    if server_context.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
        drop(Box::from_raw(server_context.cast::<ServerContext>()));
    }));
}

#[unsafe(no_mangle)]
/// # Safety
/// All input pointers must reference the stated number of readable bytes and
/// output pointers must reference writable storage.
pub unsafe extern "C" fn la_opaque_client_login_start(
    password: *const u8,
    password_length: usize,
    server_identity: *const u8,
    server_identity_length: usize,
    session_context: *const u8,
    session_context_length: usize,
    client_login_context: *mut *mut c_void,
    credential_request: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if client_login_context.is_null() || reset_output(credential_request).is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        *client_login_context = ptr::null_mut();
        let password = match input_bytes(password, password_length, MAX_PASSWORD_LENGTH, false) {
            Ok(value) => Zeroizing::new(value.to_vec()),
            Err(status) => return status,
        };
        let server_identity = match input_bytes(
            server_identity,
            server_identity_length,
            MAX_IDENTITY_LENGTH,
            false,
        ) {
            Ok(value) => value.to_vec(),
            Err(status) => return status,
        };
        let session_context = match input_bytes(
            session_context,
            session_context_length,
            MAX_CONTEXT_LENGTH,
            false,
        ) {
            Ok(value) => value.to_vec(),
            Err(status) => return status,
        };
        let mut rng = OsRng;
        let result = match ClientLogin::<LetsAssistCipherSuite>::start(&mut rng, &password) {
            Ok(value) => value,
            Err(_) => return STATUS_CRYPTO_ERROR,
        };
        let message = result.message.serialize();
        if write_output(credential_request, &message).is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        let context = ClientLoginContext {
            state: Some(result.state),
            password,
            server_identity,
            session_context,
        };
        *client_login_context = Box::into_raw(Box::new(context)).cast::<c_void>();
        STATUS_OK
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// `client_login_context` must be null or an unfreed handle returned by this library.
pub unsafe extern "C" fn la_opaque_client_login_free(client_login_context: *mut c_void) {
    if client_login_context.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
        drop(Box::from_raw(
            client_login_context.cast::<ClientLoginContext>(),
        ));
    }));
}

#[unsafe(no_mangle)]
/// # Safety
/// Handles must be valid and unfreed, input pointers must reference the stated
/// byte lengths, and output pointers must reference writable storage.
pub unsafe extern "C" fn la_opaque_server_login_start(
    server_context: *mut c_void,
    credential_request: *const u8,
    credential_request_length: usize,
    session_context: *const u8,
    session_context_length: usize,
    server_login_context: *mut *mut c_void,
    credential_response: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if server_context.is_null()
            || server_login_context.is_null()
            || reset_output(credential_response).is_err()
        {
            return STATUS_INVALID_ARGUMENT;
        }
        *server_login_context = ptr::null_mut();
        let request = match input_bytes(
            credential_request,
            credential_request_length,
            MAX_MESSAGE_LENGTH,
            false,
        ) {
            Ok(value) => match CredentialRequest::<LetsAssistCipherSuite>::deserialize(value) {
                Ok(message) => message,
                Err(_) => return STATUS_INVALID_MESSAGE,
            },
            Err(status) => return status,
        };
        let session_context = match input_bytes(
            session_context,
            session_context_length,
            MAX_CONTEXT_LENGTH,
            false,
        ) {
            Ok(value) => value.to_vec(),
            Err(status) => return status,
        };
        let server = &*server_context.cast::<ServerContext>();
        let parameters = ServerLoginParameters {
            context: Some(&session_context),
            identifiers: Identifiers {
                client: None,
                server: Some(&server.server_identity),
            },
        };
        let mut rng = OsRng;
        let result = match ServerLogin::start(
            &mut rng,
            &server.setup,
            Some(server.password_file.clone()),
            request,
            &server.server_identity,
            parameters,
        ) {
            Ok(value) => value,
            Err(_) => return STATUS_CRYPTO_ERROR,
        };
        let message = result.message.serialize();
        if write_output(credential_response, &message).is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        let context = ServerLoginContext {
            state: Some(result.state),
            server_identity: server.server_identity.clone(),
            session_context,
        };
        *server_login_context = Box::into_raw(Box::new(context)).cast::<c_void>();
        STATUS_OK
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// `server_login_context` must be null or an unfreed handle returned by this library.
pub unsafe extern "C" fn la_opaque_server_login_free(server_login_context: *mut c_void) {
    if server_login_context.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
        drop(Box::from_raw(
            server_login_context.cast::<ServerLoginContext>(),
        ));
    }));
}

#[unsafe(no_mangle)]
/// # Safety
/// The handle must be valid and unfreed, the response must be readable for its
/// stated length, and output pointers must reference writable storage.
pub unsafe extern "C" fn la_opaque_client_login_finish(
    client_login_context: *mut c_void,
    credential_response: *const u8,
    credential_response_length: usize,
    credential_finalization: *mut LaCryptoBuffer,
    session_key: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if client_login_context.is_null()
            || reset_output(credential_finalization).is_err()
            || reset_output(session_key).is_err()
        {
            return STATUS_INVALID_ARGUMENT;
        }
        let response = match input_bytes(
            credential_response,
            credential_response_length,
            MAX_MESSAGE_LENGTH,
            false,
        ) {
            Ok(value) => match CredentialResponse::<LetsAssistCipherSuite>::deserialize(value) {
                Ok(message) => message,
                Err(_) => return STATUS_INVALID_MESSAGE,
            },
            Err(status) => return status,
        };
        let client = &mut *client_login_context.cast::<ClientLoginContext>();
        let state = match client.state.take() {
            Some(value) => value,
            None => return STATUS_INVALID_STATE,
        };
        let ksf = Argon2::default();
        let parameters = ClientLoginFinishParameters::new(
            Some(&client.session_context),
            Identifiers {
                client: None,
                server: Some(&client.server_identity),
            },
            Some(&ksf),
        );
        let result = state.finish(&mut OsRng, &client.password, response, parameters);
        client.password.zeroize();
        let result = match result {
            Ok(value) => value,
            Err(_) => return STATUS_AUTH_FAILED,
        };
        let finalization = result.message.serialize();
        if write_output(credential_finalization, &finalization).is_err()
            || write_output(session_key, &result.session_key).is_err()
        {
            return STATUS_INVALID_ARGUMENT;
        }
        STATUS_OK
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// The handle must be valid and unfreed, the finalization must be readable for
/// its stated length, and `session_key` must reference writable storage.
pub unsafe extern "C" fn la_opaque_server_login_finish(
    server_login_context: *mut c_void,
    credential_finalization: *const u8,
    credential_finalization_length: usize,
    session_key: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if server_login_context.is_null() || reset_output(session_key).is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        let finalization = match input_bytes(
            credential_finalization,
            credential_finalization_length,
            MAX_MESSAGE_LENGTH,
            false,
        ) {
            Ok(value) => {
                match CredentialFinalization::<LetsAssistCipherSuite>::deserialize(value) {
                    Ok(message) => message,
                    Err(_) => return STATUS_INVALID_MESSAGE,
                }
            }
            Err(status) => return status,
        };
        let server = &mut *server_login_context.cast::<ServerLoginContext>();
        let state = match server.state.take() {
            Some(value) => value,
            None => return STATUS_INVALID_STATE,
        };
        let parameters = ServerLoginParameters {
            context: Some(&server.session_context),
            identifiers: Identifiers {
                client: None,
                server: Some(&server.server_identity),
            },
        };
        match state.finish(finalization, parameters) {
            Ok(result) => match write_output(session_key, &result.session_key) {
                Ok(()) => STATUS_OK,
                Err(status) => status,
            },
            Err(_) => STATUS_AUTH_FAILED,
        }
    })
}

/// Proving that a device is the one that claimed an identity.
///
/// The rendezvous knows a peer only by a public key and accepts a claim only
/// from whoever can sign for it. Signing lives here rather than in the
/// application because this is where the project already keeps what must not
/// leak: returned buffers are zeroized when freed, and the secret crosses the
/// boundary only to the caller that asked for it.
///
/// Where a device keeps that secret is deliberately not decided here. It is a
/// platform question - on Windows, the same place as the TLS credential - and
/// answering it inside a portable library would answer it wrongly everywhere
/// but on one platform.
#[unsafe(no_mangle)]
/// # Safety
/// `secret` and `public` must reference writable buffer storage. Both returned
/// buffers must be released with `la_crypto_buffer_free`.
pub unsafe extern "C" fn la_ed25519_generate(
    secret: *mut LaCryptoBuffer,
    public: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if reset_output(secret).is_err() || reset_output(public).is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        let mut seed = Zeroizing::new([0_u8; ED25519_SECRET_LENGTH]);
        OsRng.fill_bytes(seed.as_mut());
        let signing = SigningKey::from_bytes(&seed);
        let verifying = signing.verifying_key();
        if let Err(status) = write_output(secret, seed.as_ref()) {
            return status;
        }
        match write_output(public, verifying.as_bytes()) {
            Ok(()) => STATUS_OK,
            Err(status) => {
                la_crypto_buffer_free(secret);
                status
            }
        }
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// `secret` must reference `secret_length` readable bytes, and `public` must
/// reference writable buffer storage released with `la_crypto_buffer_free`.
pub unsafe extern "C" fn la_ed25519_public_key(
    secret: *const u8,
    secret_length: usize,
    public: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if reset_output(public).is_err() || secret_length != ED25519_SECRET_LENGTH {
            return STATUS_INVALID_ARGUMENT;
        }
        let seed_bytes = match input_bytes(secret, secret_length, ED25519_SECRET_LENGTH, false) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let mut seed = Zeroizing::new([0_u8; ED25519_SECRET_LENGTH]);
        seed.copy_from_slice(seed_bytes);
        let signing = SigningKey::from_bytes(&seed);
        match write_output(public, signing.verifying_key().as_bytes()) {
            Ok(()) => STATUS_OK,
            Err(status) => status,
        }
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// `secret` and `message` must reference their stated lengths of readable
/// bytes. `signature` must reference writable buffer storage released with
/// `la_crypto_buffer_free`.
pub unsafe extern "C" fn la_ed25519_sign(
    secret: *const u8,
    secret_length: usize,
    message: *const u8,
    message_length: usize,
    signature: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if reset_output(signature).is_err() || secret_length != ED25519_SECRET_LENGTH {
            return STATUS_INVALID_ARGUMENT;
        }
        let seed_bytes = match input_bytes(secret, secret_length, ED25519_SECRET_LENGTH, false) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let payload = match input_bytes(message, message_length, MAX_MESSAGE_LENGTH, true) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let mut seed = Zeroizing::new([0_u8; ED25519_SECRET_LENGTH]);
        seed.copy_from_slice(seed_bytes);
        let signing = SigningKey::from_bytes(&seed);
        let produced = signing.sign(payload);
        match write_output(signature, &produced.to_bytes()) {
            Ok(()) => STATUS_OK,
            Err(status) => status,
        }
    })
}

/// Checks a signature without a rendezvous, which is what lets a test prove
/// that what this library signs is what the Worker will accept.
#[unsafe(no_mangle)]
/// # Safety
/// Every pointer must reference its stated length of readable bytes.
pub unsafe extern "C" fn la_ed25519_verify(
    public: *const u8,
    public_length: usize,
    message: *const u8,
    message_length: usize,
    signature: *const u8,
    signature_length: usize,
) -> i32 {
    ffi_status(|| unsafe {
        if public_length != ED25519_PUBLIC_LENGTH || signature_length != ED25519_SIGNATURE_LENGTH {
            return STATUS_INVALID_ARGUMENT;
        }
        let public_bytes = match input_bytes(public, public_length, ED25519_PUBLIC_LENGTH, false) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let payload = match input_bytes(message, message_length, MAX_MESSAGE_LENGTH, true) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let signature_bytes =
            match input_bytes(signature, signature_length, ED25519_SIGNATURE_LENGTH, false) {
                Ok(bytes) => bytes,
                Err(status) => return status,
            };
        let mut public_array = [0_u8; ED25519_PUBLIC_LENGTH];
        public_array.copy_from_slice(public_bytes);
        let Ok(verifying) = VerifyingKey::from_bytes(&public_array) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let mut signature_array = [0_u8; ED25519_SIGNATURE_LENGTH];
        signature_array.copy_from_slice(signature_bytes);
        let candidate = Signature::from_bytes(&signature_array);
        match verifying.verify(payload, &candidate) {
            Ok(()) => STATUS_OK,
            Err(_) => STATUS_AUTH_FAILED,
        }
    })
}

/// A 32-byte key for one purpose, from material shared for another.
///
/// The admission leaves both peers holding a 64-byte OPAQUE session key. That
/// key is uniform, so a labelled hash of it is a sound subkey and no further
/// stretching is needed; what the label buys is separation, so that the key
/// under which the network credential travels is not the key anything else
/// would derive from the same session.
fn derive_subkey(material: &[u8], label: &[u8]) -> Zeroizing<[u8; SEAL_KEY_LENGTH]> {
    let mut hasher = Sha256::new();
    hasher.update(SUBKEY_DOMAIN);
    hasher.update([label.len() as u8]);
    hasher.update(label);
    hasher.update(material);
    let digest = hasher.finalize();
    let mut key = Zeroizing::new([0_u8; SEAL_KEY_LENGTH]);
    key.copy_from_slice(&digest);
    key
}

#[unsafe(no_mangle)]
/// # Safety
/// `material` and `label` must reference their stated lengths of readable
/// bytes. `output` must reference writable buffer storage released with
/// `la_crypto_buffer_free`.
pub unsafe extern "C" fn la_derive_key(
    material: *const u8,
    material_length: usize,
    label: *const u8,
    label_length: usize,
    output: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if reset_output(output).is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        let material = match input_bytes(material, material_length, MAX_MESSAGE_LENGTH, false) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let label = match input_bytes(label, label_length, MAX_LABEL_LENGTH, false) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let key = derive_subkey(material, label);
        match write_output(output, key.as_ref()) {
            Ok(()) => STATUS_OK,
            Err(status) => status,
        }
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// `key`, `associated` and `plaintext` must reference their stated lengths of
/// readable bytes. `output` must reference writable buffer storage released
/// with `la_crypto_buffer_free`. The output is the nonce followed by the
/// ciphertext and its tag.
pub unsafe extern "C" fn la_seal(
    key: *const u8,
    key_length: usize,
    associated: *const u8,
    associated_length: usize,
    plaintext: *const u8,
    plaintext_length: usize,
    output: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if reset_output(output).is_err() || key_length != SEAL_KEY_LENGTH {
            return STATUS_INVALID_ARGUMENT;
        }
        let key_bytes = match input_bytes(key, key_length, SEAL_KEY_LENGTH, false) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let associated = match input_bytes(associated, associated_length, MAX_MESSAGE_LENGTH, true)
        {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let plaintext = match input_bytes(plaintext, plaintext_length, MAX_SEAL_LENGTH, false) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let cipher = match XChaCha20Poly1305::new_from_slice(key_bytes) {
            Ok(cipher) => cipher,
            Err(_) => return STATUS_INVALID_ARGUMENT,
        };
        let mut nonce = [0_u8; SEAL_NONCE_LENGTH];
        OsRng.fill_bytes(&mut nonce);
        let sealed = match cipher.encrypt(
            XNonce::from_slice(&nonce),
            Payload {
                msg: plaintext,
                aad: associated,
            },
        ) {
            Ok(sealed) => sealed,
            Err(_) => return STATUS_CRYPTO_ERROR,
        };
        let mut envelope = Vec::with_capacity(SEAL_NONCE_LENGTH + sealed.len());
        envelope.extend_from_slice(&nonce);
        envelope.extend_from_slice(&sealed);
        match write_output(output, &envelope) {
            Ok(()) => STATUS_OK,
            Err(status) => status,
        }
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// `key`, `associated` and `sealed` must reference their stated lengths of
/// readable bytes. `output` must reference writable buffer storage released
/// with `la_crypto_buffer_free`. Returns LA_CRYPTO_AUTH_FAILED for an envelope
/// that was not sealed under this key and associated data, or has changed.
pub unsafe extern "C" fn la_open(
    key: *const u8,
    key_length: usize,
    associated: *const u8,
    associated_length: usize,
    sealed: *const u8,
    sealed_length: usize,
    output: *mut LaCryptoBuffer,
) -> i32 {
    ffi_status(|| unsafe {
        if reset_output(output).is_err() || key_length != SEAL_KEY_LENGTH {
            return STATUS_INVALID_ARGUMENT;
        }
        let key_bytes = match input_bytes(key, key_length, SEAL_KEY_LENGTH, false) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let associated = match input_bytes(associated, associated_length, MAX_MESSAGE_LENGTH, true)
        {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        let sealed = match input_bytes(
            sealed,
            sealed_length,
            MAX_SEAL_LENGTH + SEAL_NONCE_LENGTH + SEAL_TAG_LENGTH,
            false,
        ) {
            Ok(bytes) => bytes,
            Err(status) => return status,
        };
        if sealed.len() < SEAL_NONCE_LENGTH + SEAL_TAG_LENGTH {
            return STATUS_INVALID_MESSAGE;
        }
        let cipher = match XChaCha20Poly1305::new_from_slice(key_bytes) {
            Ok(cipher) => cipher,
            Err(_) => return STATUS_INVALID_ARGUMENT,
        };
        let (nonce, body) = sealed.split_at(SEAL_NONCE_LENGTH);
        let opened = match cipher.decrypt(
            XNonce::from_slice(nonce),
            Payload {
                msg: body,
                aad: associated,
            },
        ) {
            Ok(opened) => Zeroizing::new(opened),
            Err(_) => return STATUS_AUTH_FAILED,
        };
        match write_output(output, &opened) {
            Ok(()) => STATUS_OK,
            Err(status) => status,
        }
    })
}

#[unsafe(no_mangle)]
/// # Safety
/// `buffer` must be null or a writable buffer previously initialized by this library.
pub unsafe extern "C" fn la_crypto_buffer_free(buffer: *mut LaCryptoBuffer) {
    if buffer.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
        let data = (*buffer).data;
        let length = (*buffer).length;
        (*buffer).data = ptr::null_mut();
        (*buffer).length = 0;
        if data.is_null() || length == 0 {
            return;
        }
        let raw_slice = ptr::slice_from_raw_parts_mut(data, length);
        let mut storage = Box::from_raw(raw_slice);
        storage.zeroize();
        drop(storage);
    }));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn secret_clear_uses_zeroize() {
        let mut secret = b"temporary secret".to_vec();
        secret.zeroize();
        assert!(secret.iter().all(|value| *value == 0));
    }

    #[test]
    fn registration_accepts_zeroizing_password_storage() {
        let password = Zeroizing::new(b"1234-5678-ABCD".to_vec());
        let server = registration(&password, b"receiver-test").expect("registration");
        assert_eq!(server.server_identity, b"receiver-test");
    }

    #[test]
    fn returned_buffer_free_resets_the_c_struct() {
        let mut buffer = LaCryptoBuffer {
            data: ptr::null_mut(),
            length: 0,
        };
        unsafe {
            write_output(&mut buffer, b"sensitive output").expect("buffer allocation");
            assert!(!buffer.data.is_null());
            la_crypto_buffer_free(&mut buffer);
        }
        assert!(buffer.data.is_null());
        assert_eq!(buffer.length, 0);
    }

    fn empty_buffer() -> LaCryptoBuffer {
        LaCryptoBuffer {
            data: ptr::null_mut(),
            length: 0,
        }
    }

    unsafe fn taken(buffer: &mut LaCryptoBuffer) -> Vec<u8> {
        let bytes = unsafe { std::slice::from_raw_parts(buffer.data, buffer.length) }.to_vec();
        unsafe { la_crypto_buffer_free(buffer) };
        bytes
    }

    #[test]
    fn a_sealed_envelope_opens_under_the_same_key_and_associated_data() {
        let key = derive_subkey(b"shared session key material", b"netbird credential");
        let plaintext = b"61EA4C2B-9988-4A8B-9F81-09219D80D8D2";
        let aad = b"assistant-to-receiver";
        let mut sealed = empty_buffer();
        let mut opened = empty_buffer();
        unsafe {
            assert_eq!(
                la_seal(
                    key.as_ptr(),
                    key.len(),
                    aad.as_ptr(),
                    aad.len(),
                    plaintext.as_ptr(),
                    plaintext.len(),
                    &mut sealed
                ),
                STATUS_OK
            );
            let envelope = taken(&mut sealed);
            assert_eq!(
                envelope.len(),
                SEAL_NONCE_LENGTH + plaintext.len() + SEAL_TAG_LENGTH
            );
            assert_eq!(
                la_open(
                    key.as_ptr(),
                    key.len(),
                    aad.as_ptr(),
                    aad.len(),
                    envelope.as_ptr(),
                    envelope.len(),
                    &mut opened
                ),
                STATUS_OK
            );
            assert_eq!(taken(&mut opened), plaintext);
        }
    }

    #[test]
    fn a_sealed_envelope_refuses_another_key_a_change_or_other_associated_data() {
        let key = derive_subkey(b"shared session key material", b"netbird credential");
        let other = derive_subkey(b"shared session key material", b"something else");
        let plaintext = b"secret";
        let aad = b"assistant-to-receiver";
        let mut sealed = empty_buffer();
        let mut opened = empty_buffer();
        unsafe {
            assert_eq!(
                la_seal(
                    key.as_ptr(),
                    key.len(),
                    aad.as_ptr(),
                    aad.len(),
                    plaintext.as_ptr(),
                    plaintext.len(),
                    &mut sealed
                ),
                STATUS_OK
            );
            let envelope = taken(&mut sealed);
            assert_eq!(
                la_open(
                    other.as_ptr(),
                    other.len(),
                    aad.as_ptr(),
                    aad.len(),
                    envelope.as_ptr(),
                    envelope.len(),
                    &mut opened
                ),
                STATUS_AUTH_FAILED
            );
            let mut tampered = envelope.clone();
            tampered[SEAL_NONCE_LENGTH] ^= 1;
            assert_eq!(
                la_open(
                    key.as_ptr(),
                    key.len(),
                    aad.as_ptr(),
                    aad.len(),
                    tampered.as_ptr(),
                    tampered.len(),
                    &mut opened
                ),
                STATUS_AUTH_FAILED
            );
            let wrong_aad = b"receiver-to-assistant";
            assert_eq!(
                la_open(
                    key.as_ptr(),
                    key.len(),
                    wrong_aad.as_ptr(),
                    wrong_aad.len(),
                    envelope.as_ptr(),
                    envelope.len(),
                    &mut opened
                ),
                STATUS_AUTH_FAILED
            );
            assert!(opened.data.is_null());
        }
    }

    #[test]
    fn sealing_the_same_thing_twice_never_repeats_the_nonce() {
        let key = derive_subkey(b"material", b"label");
        let plaintext = b"same words";
        let mut first = empty_buffer();
        let mut second = empty_buffer();
        unsafe {
            assert_eq!(
                la_seal(
                    key.as_ptr(),
                    key.len(),
                    ptr::null(),
                    0,
                    plaintext.as_ptr(),
                    plaintext.len(),
                    &mut first
                ),
                STATUS_OK
            );
            assert_eq!(
                la_seal(
                    key.as_ptr(),
                    key.len(),
                    ptr::null(),
                    0,
                    plaintext.as_ptr(),
                    plaintext.len(),
                    &mut second
                ),
                STATUS_OK
            );
            let first = taken(&mut first);
            let second = taken(&mut second);
            assert_ne!(first[..SEAL_NONCE_LENGTH], second[..SEAL_NONCE_LENGTH]);
            assert_ne!(first, second);
        }
    }

    #[test]
    fn subkeys_are_deterministic_and_separated_by_label() {
        let again = derive_subkey(b"material", b"label");
        assert_eq!(
            derive_subkey(b"material", b"label").as_ref(),
            again.as_ref()
        );
        assert_ne!(
            derive_subkey(b"material", b"other").as_ref(),
            again.as_ref()
        );
        assert_ne!(
            derive_subkey(b"materia1", b"label").as_ref(),
            again.as_ref()
        );
    }

    #[test]
    fn operating_system_random_bytes_have_the_requested_length() {
        let mut buffer = LaCryptoBuffer {
            data: ptr::null_mut(),
            length: 0,
        };
        unsafe {
            assert_eq!(la_crypto_random_bytes(32, &mut buffer), STATUS_OK);
            assert_eq!(buffer.length, 32);
            assert!(!buffer.data.is_null());
            la_crypto_buffer_free(&mut buffer);
        }
    }
}
