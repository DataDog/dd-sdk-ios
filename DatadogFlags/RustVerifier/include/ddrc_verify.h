/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

// EXPERIMENTAL. The C entry point of the libdd-rc no_std verify core (`lib/rc-x509-thin/size/webpki/src/lib.rs`).
// DatadogFlags finds `dd_verify` at run time (`dlsym`). An app that links `DDRCVerify.xcframework` must keep the
// symbol: link with `-Wl,-u,_dd_verify`.

#ifndef DDRC_VERIFY_H
#define DDRC_VERIFY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// The host crypto callback: ECDSA P-256 with SHA-256. `key` is an uncompressed SEC1 point.
/// Returns true when `signature` is valid for `message`.
typedef bool (*dd_verify_fn)(void *ctx, int32_t algorithm,
                             const uint8_t *key, size_t key_len,
                             const uint8_t *message, size_t message_len,
                             const uint8_t *signature, size_t signature_len);

/// Verifies `payload` with the `DetachedSignature` envelope. `roots` and `certs` are lists of
/// (u32 little-endian length, DER). Returns a `Kind` number of `ddrc-thin`: 0 is accepted.
int32_t dd_verify(const uint8_t *roots, size_t roots_len,
                  const uint8_t *certs, size_t certs_len,
                  const uint8_t *host, size_t host_len,
                  int64_t now,
                  const uint8_t *payload, size_t payload_len,
                  const uint8_t *envelope, size_t envelope_len,
                  dd_verify_fn callback, void *ctx);

#endif
