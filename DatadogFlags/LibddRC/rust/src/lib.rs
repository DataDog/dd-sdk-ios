//! Verify-only C API over `rc_x509_trust::TrustStore`.
//!
//! The API has one opaque handle (`ddrc_verifier`) and four functions. See
//! `include/ddrc_verify.h` for the C contract. The verification logic is the
//! same as `tools/pki-gen/src/check.rs`: this crate only adds the FFI layer
//! and a small decoder for the `DetachedSignature` protobuf envelope.

#![allow(unsafe_code)]

use std::{
    ffi::c_char,
    panic::{AssertUnwindSafe, catch_unwind},
    slice,
};

use rc_crypto::{Signature, certificate::Certificate, certificate::id::CertId};
use rc_x509_roots::RootCertificate;
use rc_x509_trust::{
    EndpointHostname,
    cert::UntrustedCert,
    trust_store::{MemoryCertCache, TrustStore, VerificationError},
};

/// Approximate byte limit for the in-memory certificate cache.
const CACHE_BYTES: u64 = 1 << 20;

/// Status codes. Keep in sync with `include/ddrc_verify.h`.
pub const DDRC_ACCEPTED: i32 = 0;
pub const DDRC_REJECTED: i32 = 1;
pub const DDRC_INVALID_ARGUMENT: i32 = -1;
pub const DDRC_PANIC: i32 = -2;

/// `TrustStore` takes the root count as a const generic. The FFI accepts 1 to
/// 4 roots, which is more than the real RC PKI needs.
enum Store {
    R1(TrustStore<1, MemoryCertCache>),
    R2(TrustStore<2, MemoryCertCache>),
    R3(TrustStore<3, MemoryCertCache>),
    R4(TrustStore<4, MemoryCertCache>),
}

macro_rules! with_store {
    ($store:expr, $s:ident => $body:expr) => {
        match $store {
            Store::R1($s) => $body,
            Store::R2($s) => $body,
            Store::R3($s) => $body,
            Store::R4($s) => $body,
        }
    };
}

/// Opaque verifier handle.
#[allow(non_camel_case_types)]
pub struct ddrc_verifier {
    store: Store,
    endpoint: EndpointHostname,
}

/// Copy `s` into a caller buffer as a NUL-terminated string. Truncates.
unsafe fn write_str(buf: *mut c_char, cap: usize, s: &str) {
    if buf.is_null() || cap == 0 {
        return;
    }
    let n = s.len().min(cap - 1);
    unsafe {
        std::ptr::copy_nonoverlapping(s.as_ptr(), buf.cast::<u8>(), n);
        *buf.add(n) = 0;
    }
}

unsafe fn bytes<'a>(ptr: *const u8, len: usize) -> Option<&'a [u8]> {
    if len == 0 {
        return Some(&[]);
    }
    if ptr.is_null() {
        return None;
    }
    Some(unsafe { slice::from_raw_parts(ptr, len) })
}

/// Read `n` (pointer, length) pairs into owned buffers.
unsafe fn byte_list(ptrs: *const *const u8, lens: *const usize, n: usize) -> Option<Vec<Vec<u8>>> {
    if n == 0 {
        return Some(Vec::new());
    }
    if ptrs.is_null() || lens.is_null() {
        return None;
    }
    let (ptrs, lens) = unsafe { (slice::from_raw_parts(ptrs, n), slice::from_raw_parts(lens, n)) };
    ptrs.iter()
        .zip(lens)
        .map(|(&p, &l)| unsafe { bytes(p, l) }.map(<[u8]>::to_vec))
        .collect()
}

/// Same error names as `vector-check` and `libdd_rc_error` in `vectors.json`.
fn error_kind(e: &VerificationError) -> String {
    match e {
        VerificationError::MissingLeafCert(_) => "MissingLeafCert".into(),
        VerificationError::ChainBuild(_) => "ChainBuild".into(),
        VerificationError::Signature(_) => "Signature".into(),
        VerificationError::ChainVerify { error, .. } => {
            let dbg = format!("{error:?}");
            let variant = dbg.split(|c: char| !c.is_alphanumeric()).next().unwrap_or("");
            format!("ChainVerify:{variant}")
        }
    }
}

/// Decode `rc.x509.signature.v1.DetachedSignature { bytes cert_id = 1; bytes
/// signature = 2; }`. Unknown fields are skipped. A later field with the same
/// number replaces the earlier one, as in protobuf.
fn decode_detached_signature(mut b: &[u8]) -> Result<(&[u8], &[u8]), &'static str> {
    fn varint(b: &mut &[u8]) -> Result<u64, &'static str> {
        let mut v = 0u64;
        for shift in (0..64).step_by(7) {
            let (&byte, rest) = b.split_first().ok_or("truncated varint")?;
            *b = rest;
            v |= u64::from(byte & 0x7f) << shift;
            if byte & 0x80 == 0 {
                return Ok(v);
            }
        }
        Err("varint too long")
    }
    let (mut cert_id, mut sig): (&[u8], &[u8]) = (&[], &[]);
    while !b.is_empty() {
        let key = varint(&mut b)?;
        match key & 7 {
            0 => {
                varint(&mut b)?;
            }
            1 => b = b.get(8..).ok_or("truncated fixed64")?,
            5 => b = b.get(4..).ok_or("truncated fixed32")?,
            2 => {
                let len = usize::try_from(varint(&mut b)?).map_err(|_| "length overflow")?;
                if len > b.len() {
                    return Err("truncated length-delimited field");
                }
                let (val, rest) = b.split_at(len);
                b = rest;
                match key >> 3 {
                    1 => cert_id = val,
                    2 => sig = val,
                    _ => {}
                }
            }
            _ => return Err("unsupported wire type"),
        }
    }
    Ok((cert_id, sig))
}

fn new_verifier(roots: Vec<Vec<u8>>, hostname: &str) -> Result<ddrc_verifier, String> {
    let roots = roots
        .into_iter()
        .map(|der| {
            Certificate::from_der(der)
                .map(RootCertificate::from_trusted_cert)
                .map_err(|e| format!("invalid root certificate: {e}"))
        })
        .collect::<Result<Vec<_>, _>>()?;
    let cache = || MemoryCertCache::new(CACHE_BYTES);
    let store = match <[RootCertificate; 4]>::try_from(roots) {
        Ok(r) => Store::R4(TrustStore::new(r, cache())),
        Err(roots) => match <[RootCertificate; 3]>::try_from(roots) {
            Ok(r) => Store::R3(TrustStore::new(r, cache())),
            Err(roots) => match <[RootCertificate; 2]>::try_from(roots) {
                Ok(r) => Store::R2(TrustStore::new(r, cache())),
                Err(roots) => match <[RootCertificate; 1]>::try_from(roots) {
                    Ok(r) => Store::R1(TrustStore::new(r, cache())),
                    Err(_) => return Err("between 1 and 4 trusted roots are required".into()),
                },
            },
        },
    };
    let endpoint = EndpointHostname::try_from(hostname.to_string())
        .map_err(|e| format!("invalid endpoint hostname: {e}"))?;
    Ok(ddrc_verifier { store, endpoint })
}

/// Create a verifier. Returns NULL on error and writes a message to `err`.
///
/// # Safety
/// All pointers must be valid for the given lengths. `err` may be NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ddrc_verifier_new(
    root_ders: *const *const u8,
    root_lens: *const usize,
    root_count: usize,
    hostname: *const u8,
    hostname_len: usize,
    err: *mut c_char,
    err_cap: usize,
) -> *mut ddrc_verifier {
    let r = catch_unwind(AssertUnwindSafe(|| {
        let roots = unsafe { byte_list(root_ders, root_lens, root_count) }
            .ok_or_else(|| "null root pointer".to_string())?;
        let host = unsafe { bytes(hostname, hostname_len) }
            .and_then(|b| std::str::from_utf8(b).ok())
            .ok_or_else(|| "hostname is null or not UTF-8".to_string())?;
        new_verifier(roots, host)
    }));
    match r {
        Ok(Ok(v)) => Box::into_raw(Box::new(v)),
        Ok(Err(msg)) => {
            unsafe { write_str(err, err_cap, &msg) };
            std::ptr::null_mut()
        }
        Err(_) => {
            unsafe { write_str(err, err_cap, "panic in ddrc_verifier_new") };
            std::ptr::null_mut()
        }
    }
}

/// Free a verifier. NULL is allowed.
///
/// # Safety
/// `v` must come from `ddrc_verifier_new` and must not be used after this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ddrc_verifier_free(v: *mut ddrc_verifier) {
    if !v.is_null() {
        drop(unsafe { Box::from_raw(v) });
    }
}

/// Add untrusted certificates (DER) to the cache. The call is atomic: if one
/// certificate does not parse, the function adds none and returns
/// `DDRC_INVALID_ARGUMENT`. Returns `DDRC_ACCEPTED` (0) on success.
///
/// # Safety
/// All pointers must be valid for the given lengths. `err` may be NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ddrc_verifier_add_certificates(
    v: *const ddrc_verifier,
    cert_ders: *const *const u8,
    cert_lens: *const usize,
    cert_count: usize,
    err: *mut c_char,
    err_cap: usize,
) -> i32 {
    let Some(v) = (unsafe { v.as_ref() }) else {
        return DDRC_INVALID_ARGUMENT;
    };
    let r = catch_unwind(AssertUnwindSafe(|| {
        let ders = unsafe { byte_list(cert_ders, cert_lens, cert_count) }
            .ok_or_else(|| "null certificate pointer".to_string())?;
        let certs = ders
            .into_iter()
            .enumerate()
            .map(|(i, d)| {
                UntrustedCert::from_der(d).map_err(|e| format!("certificate {i}: invalid DER: {e}"))
            })
            .collect::<Result<Vec<_>, _>>()?;
        with_store!(&v.store, s => s.add(certs.into_iter()));
        Ok::<_, String>(())
    }));
    match r {
        Ok(Ok(())) => DDRC_ACCEPTED,
        Ok(Err(msg)) => {
            unsafe { write_str(err, err_cap, &msg) };
            DDRC_INVALID_ARGUMENT
        }
        Err(_) => DDRC_PANIC,
    }
}

/// Verify `payload` against a serialized `DetachedSignature` envelope.
///
/// Returns `DDRC_ACCEPTED` (0) or `DDRC_REJECTED` (1). On reject, `kind`
/// receives the libdd-rc error kind (for example `ChainVerify:CertExpired`)
/// and `msg` receives the libdd-rc error text. Returns
/// `DDRC_INVALID_ARGUMENT` for a NULL handle or NULL buffers.
///
/// Reject kinds that this layer adds: `InvalidEnvelope` (the protobuf does not
/// decode) and `InvalidCertId` (`cert_id` has the wrong length).
///
/// # Safety
/// All pointers must be valid for the given lengths. `kind` and `msg` may be
/// NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ddrc_verifier_verify(
    v: *const ddrc_verifier,
    payload: *const u8,
    payload_len: usize,
    envelope: *const u8,
    envelope_len: usize,
    kind: *mut c_char,
    kind_cap: usize,
    msg: *mut c_char,
    msg_cap: usize,
) -> i32 {
    let Some(v) = (unsafe { v.as_ref() }) else {
        return DDRC_INVALID_ARGUMENT;
    };
    let (Some(payload), Some(envelope)) =
        (unsafe { bytes(payload, payload_len) }, unsafe { bytes(envelope, envelope_len) })
    else {
        return DDRC_INVALID_ARGUMENT;
    };
    let r = catch_unwind(AssertUnwindSafe(|| verify(v, payload, envelope)));
    match r {
        Ok(Ok(())) => DDRC_ACCEPTED,
        Ok(Err((k, m))) => {
            unsafe {
                write_str(kind, kind_cap, &k);
                write_str(msg, msg_cap, &m);
            }
            DDRC_REJECTED
        }
        Err(_) => DDRC_PANIC,
    }
}

fn verify(v: &ddrc_verifier, payload: &[u8], envelope: &[u8]) -> Result<(), (String, String)> {
    let (cert_id, sig) = decode_detached_signature(envelope)
        .map_err(|e| ("InvalidEnvelope".to_string(), e.to_string()))?;
    let cert_id = CertId::try_from(cert_id)
        .map_err(|e| ("InvalidCertId".to_string(), format!("invalid cert_id: {e}")))?;
    let sig = Signature::try_from(sig).map_err(|e| ("Signature".to_string(), e.to_string()))?;
    with_store!(&v.store, s => s.verify(&cert_id, &sig, payload, &v.endpoint))
        .map_err(|e| (error_kind(&e), e.to_string()))
}

#[cfg(test)]
mod tests {
    use super::decode_detached_signature;

    #[test]
    fn decodes_envelope() {
        let b = [0x0a, 2, 0xaa, 0xbb, 0x18, 5, 0x12, 1, 0xcc];
        assert_eq!(decode_detached_signature(&b).unwrap(), (&[0xaa, 0xbb][..], &[0xcc][..]));
        assert!(decode_detached_signature(&[0x0a, 5, 1]).is_err());
    }
}
