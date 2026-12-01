//! Host-side check: run every case in `fixtures/vectors.json` through the C API.

use std::{fs, path::PathBuf};

use base64::{Engine, engine::general_purpose::STANDARD as B64};
use ddrc_verify::*;
use serde_json::Value;

#[test]
fn all_vectors_match() {
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../Tests/Fixtures/libdd-rc-vectors");
    let v: Value = serde_json::from_slice(&fs::read(dir.join("vectors.json")).unwrap()).unwrap();
    let read = |p: &Value| fs::read(dir.join(p.as_str().unwrap())).unwrap();
    let roots: Vec<Vec<u8>> = v["trusted_roots"].as_array().unwrap().iter().map(read).collect();
    let (rp, rl): (Vec<_>, Vec<_>) = roots.iter().map(|r| (r.as_ptr(), r.len())).unzip();

    let mut failures = 0;
    for case in v["cases"].as_array().unwrap() {
        let name = case["name"].as_str().unwrap();
        let host = case["endpoint_hostname"].as_str().unwrap();
        let mut err = [0i8; 256];
        let h = unsafe {
            ddrc_verifier_new(rp.as_ptr(), rl.as_ptr(), rp.len(), host.as_ptr(), host.len(), err.as_mut_ptr(), err.len())
        };
        assert!(!h.is_null());
        let certs: Vec<Vec<u8>> = case["certs"].as_array().unwrap().iter().map(read).collect();
        let (cp, cl): (Vec<_>, Vec<_>) = certs.iter().map(|c| (c.as_ptr(), c.len())).unzip();
        let rc = unsafe { ddrc_verifier_add_certificates(h, cp.as_ptr(), cl.as_ptr(), cp.len(), err.as_mut_ptr(), err.len()) };
        assert_eq!(rc, DDRC_ACCEPTED);

        let payload = read(&case["payload_file"]);
        let env = B64.decode(case["envelope"]["detached_signature_proto_b64"].as_str().unwrap()).unwrap();
        let (mut kind, mut msg) = ([0u8; 128], [0u8; 512]);
        let rc = unsafe {
            ddrc_verifier_verify(h, payload.as_ptr(), payload.len(), env.as_ptr(), env.len(),
                kind.as_mut_ptr().cast(), kind.len(), msg.as_mut_ptr().cast(), msg.len())
        };
        unsafe { ddrc_verifier_free(h) };
        let got = match rc {
            DDRC_ACCEPTED => None,
            DDRC_REJECTED => Some(std::ffi::CStr::from_bytes_until_nul(&kind).unwrap().to_str().unwrap().to_string()),
            other => panic!("{name}: status {other}"),
        };
        let want = case["libdd_rc_error"].as_str().map(str::to_string);
        if got != want { failures += 1; }
        println!("{} {name}: want={want:?} got={got:?}", if got == want { "PASS" } else { "FAIL" });
    }
    assert_eq!(failures, 0);
}
