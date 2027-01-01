#ifndef MODIV_RUNTIME_H
#define MODIV_RUNTIME_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int sqlite3_key(void *, const void *, int);
int sqlite3_rekey(void *, const void *, int);
/* Opaque handle to a Modiv zero-trust WASM runtime instance. */
typedef struct ModivRuntimeHandle ModivRuntimeHandle;

/* Create a new runtime instance. Must be freed with modiv_runtime_destroy. */
ModivRuntimeHandle *modiv_runtime_create(void);

/* Destroy a runtime instance and unload all plugins. */
void modiv_runtime_destroy(ModivRuntimeHandle *handle);

/*
 * Load and instantiate a WASM plugin.
 * - manifest_json: UTF-8 JSON matching ModivManifest schema.
 * - wasm_bytes / wasm_len: raw .wasm binary bytes.
 * - expected_sha256_hex: optional lowercase hex SHA-256 pin (NULL or "" to skip).
 * Returns a heap-allocated UTF-8 JSON string:
 *   {"ok":true,"plugin_id":"...","sha256":"..."} or {"ok":false,"error":"..."}
 * Caller must free the returned string with modiv_runtime_free_string.
 */
char *modiv_runtime_load_plugin(
    ModivRuntimeHandle *handle,
    const char *manifest_json,
    const uint8_t *wasm_bytes,
    size_t wasm_len,
    const char *expected_sha256_hex
);

/*
 * Unload a loaded plugin by ID.
 * Returns UTF-8 JSON: {"ok":true,"plugin_id":"..."} or {"ok":false,"error":"..."}
 */
char *modiv_runtime_unload_plugin(
    ModivRuntimeHandle *handle,
    const char *plugin_id
);

/*
 * Render a plugin surface ("menubar_pill" | "command_bar" | "hub_card").
 * - context_json: optional UTF-8 JSON object (NULL treated as "{}").
 * Returns UTF-8 JSON:
 *   {"ok":true,"tree":{...},"patch":[...],"fuel_consumed":1234,"memory_bytes":65536}
 * or {"ok":false,"error":"..."}
 */
char *modiv_runtime_render(
    ModivRuntimeHandle *handle,
    const char *plugin_id,
    const char *surface,
    const char *context_json
);

/*
 * Dispatch a UI action to a plugin.
 * - action_json: UTF-8 JSON {"action_id":"...","payload":{...},"surface":"..."}
 * Returns UTF-8 JSON with updated tree, RFC 6902 patch, and resource metrics.
 */
char *modiv_runtime_dispatch_action(
    ModivRuntimeHandle *handle,
    const char *plugin_id,
    const char *action_json
);

/*
 * Push a host event (e.g., clipboard_changed) to a plugin.
 * - event_json: UTF-8 JSON {"kind":"clipboard_changed", ...}
 * Returns UTF-8 JSON with updated tree, RFC 6902 patch, and resource metrics.
 */
char *modiv_runtime_push_event(
    ModivRuntimeHandle *handle,
    const char *plugin_id,
    const char *event_json
);

/*
 * Query runtime metrics for a loaded plugin (or all plugins if plugin_id is NULL/"").
 * Returns UTF-8 JSON:
 *   {"ok":true,"metrics":{"plugin_id":"...","memory_bytes":...,"max_memory_bytes":...,"last_fuel_consumed":...,"max_fuel":...,"total_calls":...}}
 */
char *modiv_runtime_metrics(
    ModivRuntimeHandle *handle,
    const char *plugin_id
);

/* Compute lowercase SHA-256 hex digest of a byte buffer. */
char *modiv_runtime_sha256_hex(const uint8_t *data, size_t len);

/*
 * Compute RFC 6902 JSON Patch array transforming old_json into new_json.
 * Returns UTF-8 JSON: {"ok":true,"patch":[...]} or {"ok":false,"error":"..."}
 */
char *modiv_runtime_json_patch_diff(const char *old_json, const char *new_json);

/*
 * Generate a new Ed25519 keypair.
 * Returns UTF-8 JSON: {"ok":true,"public_key_hex":"...","secret_key_hex":"..."}
 */
char *modiv_runtime_ed25519_keypair(void);

/*
 * Sign arbitrary bytes with an Ed25519 32-byte secret key (64-char hex).
 * Returns UTF-8 JSON: {"ok":true,"signature_hex":"..."} or {"ok":false,"error":"..."}
 */
char *modiv_runtime_ed25519_sign(
    const char *secret_key_hex,
    const uint8_t *data,
    size_t len
);

/*
 * Verify an Ed25519 signature (128-char hex) against a 32-byte public key (64-char hex).
 * Returns UTF-8 JSON: {"ok":true,"valid":true|false} or {"ok":false,"error":"..."}
 */
char *modiv_runtime_ed25519_verify(
    const char *public_key_hex,
    const uint8_t *data,
    size_t len,
    const char *signature_hex
);

/* Free any C string returned by modiv_runtime_* functions. */
void modiv_runtime_free_string(char *ptr);

#ifdef __cplusplus
}
#endif

#endif /* MODIV_RUNTIME_H */
