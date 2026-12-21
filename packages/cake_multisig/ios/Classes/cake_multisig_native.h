// The native entry point of the Rust library (rust/ffi/src/native.rs), for
// the Swift plugin. Everything else is reached from Dart through
// flutter_rust_bridge.
#ifndef CAKE_MULTISIG_NATIVE_H
#define CAKE_MULTISIG_NATIVE_H

#include <stddef.h>
#include <stdint.h>

/// Copies a 32-byte key, overwrites `key` with zeros and returns a positive
/// token for one `WrappingKeyHandle.claim`, or 0 if `key` is NULL or `len` is
/// not 32.
int64_t cake_multisig_deposit_wrapping_key(uint8_t *key, size_t len);

/// Wipes a key still waiting to be claimed (called when the keystore is
/// wiped).
void cake_multisig_purge_wrapping_key(void);

#endif
