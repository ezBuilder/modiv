extern crate libsqlite3_sys;
pub mod crypto;
pub mod ffi;
pub mod protocol;
pub mod sandbox;

#[cfg(test)]
mod tests {
    use crate::crypto::{
        sha256_hex, vault_decrypt_aes256_gcm, vault_encrypt_aes256_gcm, verify_ed25519_signature,
        verify_sha256_pin,
    };
    use crate::protocol::compute_json_patch;
    use crate::sandbox::{ModivRuntime, SandboxError};
    use ed25519_dalek::{Signer, SigningKey};
    use serde_json::json;
    use std::path::PathBuf;

    fn clipboard_wasm_path() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../target/wasm32-unknown-unknown/release/modiv_clipboard.wasm")
    }

    fn clipboard_manifest() -> String {
        std::fs::read_to_string(
            PathBuf::from(env!("CARGO_MANIFEST_DIR"))
                .join("../plugins/modiv-clipboard/modiv.manifest.json"),
        )
        .expect("read modiv.manifest.json")
    }

    #[test]
    fn test_json_patch_rfc6902() {
        let old = json!({
            "title": "Old",
            "items": ["a", "b"],
            "obsolete": true
        });
        let new = json!({
            "title": "New",
            "items": ["a", "b", "c"],
            "added": 42
        });
        let patch = compute_json_patch(&old, &new);
        assert!(patch.iter().any(|op| op.op == "replace" && op.path == "/title"));
        assert!(patch.iter().any(|op| op.op == "remove" && op.path == "/obsolete"));
        assert!(patch.iter().any(|op| op.op == "add" && op.path == "/added"));
        assert!(patch.iter().any(|op| op.op == "add" && op.path == "/items/2"));
    }

    #[test]
    fn test_crypto_sha256_ed25519_aes_gcm() {
        let data = b"modiv-zero-trust";
        let digest = sha256_hex(data);
        assert_eq!(digest.len(), 64);
        assert!(verify_sha256_pin(data, &digest).is_ok());
        assert!(verify_sha256_pin(data, "deadbeef").is_err());

        let signing_key = SigningKey::from_bytes(&[7u8; 32]);
        let sig = signing_key.sign(data);
        assert!(verify_ed25519_signature(
            signing_key.verifying_key().as_bytes(),
            data,
            &sig.to_bytes()
        )
        .is_ok());

        let key = [9u8; 32];
        let enc = vault_encrypt_aes256_gcm(&key, b"secret-token", b"plugin:clipboard").unwrap();
        let dec = vault_decrypt_aes256_gcm(&key, &enc, b"plugin:clipboard").unwrap();
        assert_eq!(dec, b"secret-token");
        assert!(vault_decrypt_aes256_gcm(&key, &enc, b"wrong-aad").is_err());
    }

    #[test]
    fn test_undeclared_capability_import_rejected() {
        let wat_src = r#"
        (module
            (import "modiv_host" "vault_set" (func $vault_set (param i32 i32 i32 i32) (result i32)))
            (memory (export "memory") 1)
            (func (export "modiv_alloc") (param i32) (result i32) i32.const 0)
            (func (export "modiv_free") (param i32 i32))
            (func (export "modiv_handle") (param i32 i32) (result i64) i64.const 0)
        )
        "#;
        let wasm = wat::parse_str(wat_src).expect("parse wat");
        let manifest = json!({
            "id": "test.unauth",
            "capabilities": [],
            "resource_limits": { "max_memory_mb": 16, "max_fuel": 100000, "timeout_ms": 500 }
        })
        .to_string();

        let mut rt = ModivRuntime::new();
        let err = rt.load_plugin(&manifest, &wasm, None).unwrap_err();
        assert!(matches!(err, SandboxError::InstantiateFailed(_)));
    }

    #[test]
    fn test_memory_limit_exceeded_traps() {
        let wat_src = r#"
        (module
            (memory (export "memory") 1)
            (func (export "modiv_alloc") (param i32) (result i32)
                ;; Try to grow by 400 pages (25 MiB) when limit is 1 MiB
                (drop (memory.grow (i32.const 400)))
                ;; Force trap if grow returned -1
                (if (i32.eq (memory.grow (i32.const 400)) (i32.const -1))
                    (then unreachable)
                )
                i32.const 0
            )
            (func (export "modiv_free") (param i32 i32))
            (func (export "modiv_handle") (param i32 i32) (result i64) i64.const 0)
        )
        "#;
        let wasm = wat::parse_str(wat_src).expect("parse wat");
        let manifest = json!({
            "id": "test.memlimit",
            "capabilities": [],
            "resource_limits": { "max_memory_mb": 1, "max_fuel": 500000, "timeout_ms": 500 }
        })
        .to_string();

        let mut rt = ModivRuntime::new();
        rt.load_plugin(&manifest, &wasm, None).expect("load");
        let err = rt.render("test.memlimit", "command_bar", "{}").unwrap_err();
        assert!(matches!(err, SandboxError::Trap(_)));
    }

    #[test]
    fn test_fuel_limit_exceeded_traps() {
        let wat_src = r#"
        (module
            (memory (export "memory") 1)
            (func (export "modiv_alloc") (param i32) (result i32) i32.const 1024)
            (func (export "modiv_free") (param i32 i32))
            (func (export "modiv_handle") (param i32 i32) (result i64)
                (loop $spin
                    br $spin
                )
                i64.const 0
            )
        )
        "#;
        let wasm = wat::parse_str(wat_src).expect("parse wat");
        let manifest = json!({
            "id": "test.fuellimit",
            "capabilities": [],
            "resource_limits": { "max_memory_mb": 16, "max_fuel": 5000, "timeout_ms": 500 }
        })
        .to_string();

        let mut rt = ModivRuntime::new();
        rt.load_plugin(&manifest, &wasm, None).expect("load");
        let err = rt.render("test.fuellimit", "command_bar", "{}").unwrap_err();
        assert!(matches!(err, SandboxError::Trap(_)));
    }

    #[test]
    fn test_clipboard_plugin_end_to_end() {
        let wasm_path = clipboard_wasm_path();
        let wasm_bytes = std::fs::read(&wasm_path)
            .expect("build modiv-clipboard for wasm32-unknown-unknown before running tests");
        let pin = sha256_hex(&wasm_bytes);
        let manifest = clipboard_manifest();

        let mut rt = ModivRuntime::new();
        let (plugin_id, actual_sha) = rt
            .load_plugin(&manifest, &wasm_bytes, Some(&pin))
            .expect("load modiv.clipboard");
        assert_eq!(plugin_id, "modiv.clipboard");
        assert_eq!(actual_sha, pin);

        // 1. ConcealedType must be blocked
        let concealed_evt = json!({
            "kind": "clipboard_changed",
            "text": "SuperSecretPassword!",
            "source_app": "Safari",
            "pasteboard_types": ["org.nspasteboard.ConcealedType", "public.utf8-plain-text"],
            "timestamp_ms": 1000,
            "surface": "command_bar"
        })
        .to_string();
        let res = rt.push_event("modiv.clipboard", &concealed_evt).unwrap();
        assert_eq!(res.raw_response["accepted"], json!(false));
        assert_eq!(res.raw_response["blocked_count"], json!(1));

        // 2. Password manager app must be blocked
        let pm_evt = json!({
            "kind": "clipboard_changed",
            "text": "AnotherSecret",
            "source_app": "1Password 8",
            "pasteboard_types": ["public.utf8-plain-text"],
            "timestamp_ms": 1001,
            "surface": "command_bar"
        })
        .to_string();
        let res = rt.push_event("modiv.clipboard", &pm_evt).unwrap();
        assert_eq!(res.raw_response["accepted"], json!(false));
        assert_eq!(res.raw_response["blocked_count"], json!(2));

        // 3. Pure Paste uses the supplied plain-text representation of rich content
        let rich_evt = json!({
            "kind": "clipboard_changed",
            "text": "<b>Hello</b> <i>Modiv</i>",
            "plain_text": "Hello Modiv",
            "source_app": "Notes",
            "pasteboard_types": ["public.html", "public.utf8-plain-text"],
            "timestamp_ms": 1002,
            "surface": "command_bar"
        })
        .to_string();
        let res = rt.push_event("modiv.clipboard", &rich_evt).unwrap();
        assert_eq!(res.raw_response["accepted"], json!(true));
        let tree_str = res.tree.as_ref().unwrap().to_string();
        assert!(tree_str.contains("Hello Modiv"));
        assert!(!tree_str.contains("<b>"));

        // 4. HEX color detection emits swatch primitive
        let color_evt = json!({
            "kind": "clipboard_changed",
            "text": "#3B82F6",
            "source_app": "Figma",
            "pasteboard_types": ["public.utf8-plain-text"],
            "timestamp_ms": 1003,
            "surface": "command_bar"
        })
        .to_string();
        let res = rt.push_event("modiv.clipboard", &color_evt).unwrap();
        assert_eq!(res.raw_response["accepted"], json!(true));
        assert!(!res.patch.is_empty());
        let tree_str = res.tree.as_ref().unwrap().to_string();
        assert!(tree_str.contains("\"type\":\"swatch\""));
        assert!(tree_str.contains("#3B82F6"));

        // 5. Copy action invokes capability-gated host clipboard_write with pure_paste=true
        let copy_act = json!({
            "action_id": "copy_item",
            "payload": { "id": "clip-1" },
            "surface": "command_bar"
        })
        .to_string();
        rt.dispatch_action("modiv.clipboard", &copy_act).unwrap();
        let written = rt.last_clipboard_write("modiv.clipboard").unwrap();
        assert_eq!(written.0, "Hello Modiv");
        assert!(written.1);

        // Literal markup copied as plain text must remain intact.
        let literal_evt = json!({
            "kind": "clipboard_changed",
            "text": "<b>Literal</b>",
            "source_app": "Notes",
            "pasteboard_types": ["public.utf8-plain-text"],
            "timestamp_ms": 1004,
            "surface": "command_bar"
        }).to_string();
        let literal = rt.push_event("modiv.clipboard", &literal_evt).unwrap();
        assert_eq!(literal.raw_response["accepted"], json!(true));
        assert!(literal.tree.as_ref().unwrap().to_string().contains("<b>Literal</b>"));
        let literal_copy = json!({"action_id": "copy_item", "payload": {"id": "clip-3"}, "surface": "command_bar"}).to_string();
        rt.dispatch_action("modiv.clipboard", &literal_copy).unwrap();
        assert_eq!(rt.last_clipboard_write("modiv.clipboard").unwrap().0, "<b>Literal</b>");

        // 6. Korean UI strings check
        assert!(tree_str.contains("클립보드 기록 검색..."));
        assert!(tree_str.contains("순수 복사"));
        assert!(tree_str.contains("전체 비우기"));
        assert!(tree_str.contains("색상"));

        // 7. export_state / import_state round-trip
        let export_act = json!({
            "action_id": "export_state",
            "payload": {},
            "surface": "command_bar"
        })
        .to_string();
        let exported = rt.dispatch_action("modiv.clipboard", &export_act).unwrap();
        let state_json = exported.raw_response["state_json"]
            .as_str()
            .expect("state_json")
            .to_string();
        assert!(state_json.contains("#3B82F6"));

        let clear_act = json!({
            "action_id": "clear_history",
            "payload": {},
            "surface": "command_bar"
        })
        .to_string();
        let cleared = rt.dispatch_action("modiv.clipboard", &clear_act).unwrap();
        assert!(!cleared.tree.as_ref().unwrap().to_string().contains("#3B82F6"));

        let import_act = json!({
            "action_id": "import_state",
            "payload": { "state_json": state_json },
            "surface": "command_bar"
        })
        .to_string();
        let imported = rt.dispatch_action("modiv.clipboard", &import_act).unwrap();
        assert_eq!(imported.raw_response["imported"], json!(true));
        assert!(imported.tree.as_ref().unwrap().to_string().contains("#3B82F6"));

        // 8. Locale switching (en via set_locale, ko via render context)
        let en_act = json!({
            "action_id": "set_locale",
            "payload": { "lang": "en" },
            "surface": "command_bar"
        })
        .to_string();
        let en_res = rt.dispatch_action("modiv.clipboard", &en_act).unwrap();
        let en_tree = en_res.tree.as_ref().unwrap().to_string();
        assert!(en_tree.contains("Search clipboard..."));
        assert!(en_tree.contains("Pure Paste"));
        assert!(en_tree.contains("Clear"));
        assert!(en_tree.contains("Color"));
        assert!(en_tree.contains("Copy"));

        let ko_res = rt
            .render("modiv.clipboard", "command_bar", "{\"lang\":\"ko\"}")
            .unwrap();
        let ko_tree = ko_res.tree.as_ref().unwrap().to_string();
        assert!(ko_tree.contains("클립보드 기록 검색..."));
        assert!(ko_tree.contains("순수 복사"));
        assert!(ko_tree.contains("전체 비우기"));
    }

    #[test]
    fn test_ed25519_ffi_roundtrip() {
        use crate::ffi::{
            modiv_runtime_ed25519_keypair, modiv_runtime_ed25519_sign,
            modiv_runtime_ed25519_verify, modiv_runtime_free_string,
        };
        use std::ffi::{CStr, CString};

        unsafe {
            let kp_ptr = modiv_runtime_ed25519_keypair();
            let kp_json: serde_json::Value =
                serde_json::from_str(CStr::from_ptr(kp_ptr).to_str().unwrap()).unwrap();
            modiv_runtime_free_string(kp_ptr);
            assert_eq!(kp_json["ok"], json!(true));
            let pk = kp_json["public_key_hex"].as_str().unwrap();
            let sk = kp_json["secret_key_hex"].as_str().unwrap();

            let sk_c = CString::new(sk).unwrap();
            let pk_c = CString::new(pk).unwrap();
            let msg = b"modiv-v2-signed-manifest";

            let sig_ptr = modiv_runtime_ed25519_sign(sk_c.as_ptr(), msg.as_ptr(), msg.len());
            let sig_json: serde_json::Value =
                serde_json::from_str(CStr::from_ptr(sig_ptr).to_str().unwrap()).unwrap();
            modiv_runtime_free_string(sig_ptr);
            assert_eq!(sig_json["ok"], json!(true));
            let sig_hex = sig_json["signature_hex"].as_str().unwrap();

            let sig_c = CString::new(sig_hex).unwrap();
            let ver_ptr = modiv_runtime_ed25519_verify(
                pk_c.as_ptr(),
                msg.as_ptr(),
                msg.len(),
                sig_c.as_ptr(),
            );
            let ver_json: serde_json::Value =
                serde_json::from_str(CStr::from_ptr(ver_ptr).to_str().unwrap()).unwrap();
            modiv_runtime_free_string(ver_ptr);
            assert_eq!(ver_json["ok"], json!(true));
            assert_eq!(ver_json["valid"], json!(true));
        }
    }
}
