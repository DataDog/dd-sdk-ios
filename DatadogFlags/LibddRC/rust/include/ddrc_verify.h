/*
 * Verify-only C API over libdd-rc rc-x509-trust (TrustStore::verify).
 * Hand-written. Keep in sync with rust/src/lib.rs.
 *
 * Thread safety: a ddrc_verifier can be used from many threads at the same
 * time. ddrc_verifier_free must not run at the same time as another call.
 */
#ifndef DDRC_VERIFY_H
#define DDRC_VERIFY_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define DDRC_ACCEPTED 0
#define DDRC_REJECTED 1
#define DDRC_INVALID_ARGUMENT (-1)
#define DDRC_PANIC (-2)

typedef struct ddrc_verifier ddrc_verifier;

/* Create a verifier with 1 to 4 trusted root certificates (DER) and the
 * endpoint hostname (the DC pin, for example "config.datadoghq.com").
 * Returns NULL on error, and writes a NUL-terminated message to err
 * (err can be NULL). */
ddrc_verifier *ddrc_verifier_new(const uint8_t *const *root_ders,
                                 const size_t *root_lens,
                                 size_t root_count,
                                 const uint8_t *hostname,
                                 size_t hostname_len,
                                 char *err,
                                 size_t err_cap);

/* Free a verifier. NULL is allowed. */
void ddrc_verifier_free(ddrc_verifier *v);

/* Add untrusted certificates (DER). Atomic: if one certificate does not
 * parse, no certificate is added. Returns DDRC_ACCEPTED (0) or
 * DDRC_INVALID_ARGUMENT. */
int32_t ddrc_verifier_add_certificates(const ddrc_verifier *v,
                                       const uint8_t *const *cert_ders,
                                       const size_t *cert_lens,
                                       size_t cert_count,
                                       char *err,
                                       size_t err_cap);

/* Verify payload with a serialized rc.x509.signature.v1.DetachedSignature.
 * Returns DDRC_ACCEPTED or DDRC_REJECTED. On reject, kind receives the
 * libdd-rc error kind (for example "ChainVerify:CertExpired") and msg the
 * error text. kind and msg can be NULL. Output is truncated to the
 * capacity, and is always NUL-terminated when the capacity is > 0. */
int32_t ddrc_verifier_verify(const ddrc_verifier *v,
                             const uint8_t *payload,
                             size_t payload_len,
                             const uint8_t *envelope,
                             size_t envelope_len,
                             char *kind,
                             size_t kind_cap,
                             char *msg,
                             size_t msg_cap);

#ifdef __cplusplus
}
#endif

#endif /* DDRC_VERIFY_H */
