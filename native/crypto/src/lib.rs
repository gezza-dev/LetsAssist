use opaque_ke::argon2::Argon2;
use opaque_ke::rand::RngCore;
use opaque_ke::rand::rngs::OsRng;
use opaque_ke::{
    CipherSuite, ClientLogin, ClientLoginFinishParameters, ClientRegistration,
    ClientRegistrationFinishParameters, CredentialFinalization, CredentialRequest,
    CredentialResponse, Identifiers, ServerLogin, ServerLoginParameters, ServerRegistration,
    ServerSetup,
};
use sha2::Sha512;
use std::ffi::c_void;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;
use zeroize::{Zeroize, Zeroizing};

const ABI_VERSION: u32 = 2;
const MAX_RANDOM_LENGTH: usize = 1024;
const MAX_PASSWORD_LENGTH: usize = 1024;
const MAX_IDENTITY_LENGTH: usize = 4096;
const MAX_CONTEXT_LENGTH: usize = 65535;
const MAX_MESSAGE_LENGTH: usize = 65535;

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
