use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use ed25519_dalek::{Signer, SigningKey};
use hostel_core::api::qr_crypto::{verify_signed_qr, PublicKeyEntry};
use rand_core::OsRng;
use serde_json::{json, Value};

fn generate_key(kid: &str) -> (SigningKey, PublicKeyEntry) {
    let signing_key = SigningKey::generate(&mut OsRng);
    let public_key_b64 = STANDARD.encode(signing_key.verifying_key().to_bytes());
    (
        signing_key,
        PublicKeyEntry {
            kid: kid.to_string(),
            public_key_b64,
        },
    )
}

fn sign_payload(signing_key: &SigningKey, payload: &Value) -> String {
    let payload_json = serde_json::to_vec(payload).expect("serialize payload");
    let payload_b64 = URL_SAFE_NO_PAD.encode(payload_json);
    let signing_input = format!("SN2.{payload_b64}");
    let signature = signing_key.sign(signing_input.as_bytes());
    let sig_b64 = URL_SAFE_NO_PAD.encode(signature.to_bytes());
    format!("{signing_input}.{sig_b64}")
}

fn sample_outpass_payload(kid: &str, nbf: i64, exp: i64) -> Value {
    json!({
        "v": 2,
        "kind": "outpass",
        "sub": "11111111-1111-4111-8111-111111111111",
        "pass_id": "22222222-2222-4222-8222-222222222222",
        "kid": kid,
        "nbf": nbf,
        "exp": exp,
        "name": "Ananya Rao",
        "room": "204"
    })
}

#[tokio::test]
async fn valid_outpass_token_within_skew_window_succeeds() {
    let (sk, entry) = generate_key("k-2026-01");
    let nbf = 1_760_000_000;
    let exp = nbf + 3600;
    let token = sign_payload(&sk, &sample_outpass_payload("k-2026-01", nbf, exp));

    for now in [nbf - 60, nbf, nbf + 1800, exp, exp + 60] {
        let out = verify_signed_qr(token.clone(), vec![entry.clone()], vec![], now, 60).await;
        assert!(
            out.valid,
            "expected valid at now={now}, got {:?}",
            out.reason
        );
        assert_eq!(out.reason, "ok");
        assert_eq!(out.kind.as_deref(), Some("outpass"));
        assert_eq!(
            out.subject_id.as_deref(),
            Some("11111111-1111-4111-8111-111111111111")
        );
        assert_eq!(
            out.pass_id.as_deref(),
            Some("22222222-2222-4222-8222-222222222222")
        );
        assert_eq!(out.expires_at_unix, Some(exp));
    }
}

#[tokio::test]
async fn valid_digital_id_token_without_pass_id_succeeds() {
    let (sk, entry) = generate_key("k-id-1");
    let nbf = 1_760_000_000;
    let exp = nbf + 86_400;

    let omitted = json!({
        "v": 2,
        "kind": "id",
        "sub": "33333333-3333-4333-8333-333333333333",
        "kid": "k-id-1",
        "nbf": nbf,
        "exp": exp,
        "name": "Bala Kumar",
        "room": "101"
    });
    let out = verify_signed_qr(
        sign_payload(&sk, &omitted),
        vec![entry.clone()],
        vec![],
        nbf + 10,
        30,
    )
    .await;
    assert!(out.valid);
    assert_eq!(out.reason, "ok");
    assert_eq!(out.kind.as_deref(), Some("id"));
    assert_eq!(
        out.subject_id.as_deref(),
        Some("33333333-3333-4333-8333-333333333333")
    );
    assert_eq!(out.pass_id, None);
    assert_eq!(out.expires_at_unix, Some(exp));

    let null_pass = json!({
        "v": 2,
        "kind": "id",
        "sub": "33333333-3333-4333-8333-333333333333",
        "pass_id": Value::Null,
        "kid": "k-id-1",
        "nbf": nbf,
        "exp": exp,
        "name": "Bala Kumar",
        "room": ""
    });
    let out_null = verify_signed_qr(
        sign_payload(&sk, &null_pass),
        vec![entry],
        vec![],
        nbf + 10,
        30,
    )
    .await;
    assert!(out_null.valid);
    assert_eq!(out_null.pass_id, None);
}

#[tokio::test]
async fn rejects_payload_with_version_not_equal_2() {
    let (sk, entry) = generate_key("k-ver");
    for version in [0, 1, 3] {
        let mut payload = sample_outpass_payload("k-ver", 1000, 2000);
        payload["v"] = json!(version);
        let out = verify_signed_qr(
            sign_payload(&sk, &payload),
            vec![entry.clone()],
            vec![],
            1500,
            0,
        )
        .await;
        assert!(!out.valid);
        assert_eq!(out.reason, "malformed");
        assert_eq!(out.subject_id, None);
    }
}

#[tokio::test]
async fn tampered_payload_or_signature_returns_invalid_signature_before_expiry_or_revocation() {
    let (sk, entry) = generate_key("k-tamper");
    let nbf = 1_760_000_000;
    let exp = nbf + 600;
    let token = sign_payload(&sk, &sample_outpass_payload("k-tamper", nbf, exp));
    let parts: Vec<&str> = token.split('.').collect();

    // Tamper 1 payload field while keeping valid JSON and original signature,
    // AND make it appear expired AND revoked — must still return invalid_signature!
    let mut forged_payload = sample_outpass_payload("k-tamper", nbf, exp);
    forged_payload["name"] = json!("Ananya Pao");
    let forged_b64 = URL_SAFE_NO_PAD.encode(serde_json::to_vec(&forged_payload).unwrap());
    let forged_token = format!("SN2.{forged_b64}.{}", parts[2]);

    let out = verify_signed_qr(
        forged_token,
        vec![entry.clone()],
        vec![
            "11111111-1111-4111-8111-111111111111".to_string(),
            "22222222-2222-4222-8222-222222222222".to_string(),
        ],
        exp + 99_999,
        0,
    )
    .await;
    assert!(!out.valid);
    assert_eq!(out.reason, "invalid_signature");
    assert_eq!(out.kind, None);
    assert_eq!(out.subject_id, None);
    assert_eq!(out.pass_id, None);
    assert_eq!(out.expires_at_unix, None);

    // Tamper 1 character inside signature segment.
    let mut sig_chars: Vec<char> = parts[2].chars().collect();
    sig_chars[0] = if sig_chars[0] == 'A' { 'B' } else { 'A' };
    let bad_sig_token = format!(
        "SN2.{}.{}",
        parts[1],
        sig_chars.into_iter().collect::<String>()
    );
    let bad_sig_out = verify_signed_qr(bad_sig_token, vec![entry], vec![], nbf + 10, 60).await;
    assert!(!bad_sig_out.valid);
    assert_eq!(bad_sig_out.reason, "invalid_signature");
    assert_eq!(bad_sig_out.subject_id, None);

    // Domain separation: signature over raw JSON bytes (without "SN2." prefix) must fail.
    let (sk2, entry2) = generate_key("k-dom");
    let payload_b64 = URL_SAFE_NO_PAD
        .encode(serde_json::to_vec(&sample_outpass_payload("k-dom", nbf, exp)).unwrap());
    let wrong_domain_sig = URL_SAFE_NO_PAD.encode(sk2.sign(payload_b64.as_bytes()).to_bytes());
    let wrong_domain_token = format!("SN2.{payload_b64}.{wrong_domain_sig}");
    let wrong_domain_out =
        verify_signed_qr(wrong_domain_token, vec![entry2], vec![], nbf + 10, 60).await;
    assert!(!wrong_domain_out.valid);
    assert_eq!(wrong_domain_out.reason, "invalid_signature");
}

#[tokio::test]
async fn rejects_unknown_kid_and_invalid_public_keys() {
    let (sk, _) = generate_key("k-unknown");
    let (_, other_entry) = generate_key("k-known");
    let token = sign_payload(&sk, &sample_outpass_payload("k-unknown", 1000, 2000));

    let unknown_out = verify_signed_qr(token.clone(), vec![other_entry], vec![], 1500, 60).await;
    assert!(!unknown_out.valid);
    assert_eq!(unknown_out.reason, "unknown_key");
    assert_eq!(unknown_out.subject_id, None);

    let empty_keys_out = verify_signed_qr(token.clone(), vec![], vec![], 1500, 60).await;
    assert!(!empty_keys_out.valid);
    assert_eq!(empty_keys_out.reason, "unknown_key");

    let bad_b64_key = PublicKeyEntry {
        kid: "k-unknown".to_string(),
        public_key_b64: "!!!not-base64!!!".to_string(),
    };
    let bad_b64_out = verify_signed_qr(token.clone(), vec![bad_b64_key], vec![], 1500, 60).await;
    assert!(!bad_b64_out.valid);
    assert_eq!(bad_b64_out.reason, "invalid_key");

    let short_key = PublicKeyEntry {
        kid: "k-unknown".to_string(),
        public_key_b64: STANDARD.encode([7u8; 16]),
    };
    let short_out = verify_signed_qr(token, vec![short_key], vec![], 1500, 60).await;
    assert!(!short_out.valid);
    assert_eq!(short_out.reason, "invalid_key");
}

#[tokio::test]
async fn rejects_revoked_pass_id_and_subject_id_before_time_bounds() {
    let (sk, entry) = generate_key("k-rev");
    let nbf = 10_000;
    let exp = 20_000;
    let token = sign_payload(&sk, &sample_outpass_payload("k-rev", nbf, exp));

    // Revoked pass_id takes precedence even when expired.
    let rev_pass = verify_signed_qr(
        token.clone(),
        vec![entry.clone()],
        vec!["22222222-2222-4222-8222-222222222222".to_string()],
        exp + 5000,
        0,
    )
    .await;
    assert!(!rev_pass.valid);
    assert_eq!(rev_pass.reason, "revoked");
    assert_eq!(
        rev_pass.pass_id.as_deref(),
        Some("22222222-2222-4222-8222-222222222222")
    );

    // Revoked subject_id takes precedence even before nbf.
    let rev_sub = verify_signed_qr(
        token.clone(),
        vec![entry.clone()],
        vec!["11111111-1111-4111-8111-111111111111".to_string()],
        nbf - 5000,
        0,
    )
    .await;
    assert!(!rev_sub.valid);
    assert_eq!(rev_sub.reason, "revoked");

    // Empty string inside revoked_ids must not revoke valid tokens.
    let not_revoked = verify_signed_qr(token, vec![entry], vec!["".to_string()], 15_000, 0).await;
    assert!(not_revoked.valid);
    assert_eq!(not_revoked.reason, "ok");
}

#[tokio::test]
async fn enforces_time_bounds_and_clamps_max_skew_safely() {
    let (sk, entry) = generate_key("k-time");
    let nbf = 10_000;
    let exp = 20_000;
    let token = sign_payload(&sk, &sample_outpass_payload("k-time", nbf, exp));

    // Negative max_skew_s clamps to 0.
    assert_eq!(
        verify_signed_qr(token.clone(), vec![entry.clone()], vec![], nbf - 1, -50)
            .await
            .reason,
        "not_yet_valid"
    );
    assert!(
        verify_signed_qr(token.clone(), vec![entry.clone()], vec![], nbf, -50)
            .await
            .valid
    );
    assert!(
        verify_signed_qr(token.clone(), vec![entry.clone()], vec![], exp, -50)
            .await
            .valid
    );
    assert_eq!(
        verify_signed_qr(token.clone(), vec![entry.clone()], vec![], exp + 1, -50)
            .await
            .reason,
        "expired"
    );

    // Excessive max_skew_s clamps to 120.
    assert_eq!(
        verify_signed_qr(token.clone(), vec![entry.clone()], vec![], nbf - 121, 9999)
            .await
            .reason,
        "not_yet_valid"
    );
    assert!(
        verify_signed_qr(token.clone(), vec![entry.clone()], vec![], nbf - 120, 9999)
            .await
            .valid
    );
    assert!(
        verify_signed_qr(token.clone(), vec![entry.clone()], vec![], exp + 120, 9999)
            .await
            .valid
    );
    assert_eq!(
        verify_signed_qr(token, vec![entry.clone()], vec![], exp + 121, 9999)
            .await
            .reason,
        "expired"
    );

    // Extreme i64 boundaries must saturate without panicking.
    let extreme_token = sign_payload(&sk, &sample_outpass_payload("k-time", i64::MIN, i64::MAX));
    let extreme_out = verify_signed_qr(extreme_token, vec![entry], vec![], 0, 120).await;
    assert!(extreme_out.valid);
    assert_eq!(extreme_out.reason, "ok");
}

#[tokio::test]
async fn rejects_exp_before_nbf_and_missing_or_invalid_claims_as_malformed() {
    let (sk, entry) = generate_key("k-claims");

    let cases = vec![
        sample_outpass_payload("k-claims", 2000, 1000),
        json!({
            "v": 2,
            "kind": "badge",
            "sub": "11111111-1111-4111-8111-111111111111",
            "kid": "k-claims",
            "nbf": 1000,
            "exp": 2000
        }),
        json!({
            "v": 2,
            "kind": "outpass",
            "sub": "11111111-1111-4111-8111-111111111111",
            "kid": "k-claims",
            "nbf": 1000,
            "exp": 2000
        }),
        json!({
            "v": 2,
            "kind": "id",
            "sub": "   ",
            "kid": "k-claims",
            "nbf": 1000,
            "exp": 2000
        }),
        json!({
            "v": 2,
            "kind": "id",
            "sub": "abc",
            "pass_id": "   ",
            "kid": "k-claims",
            "nbf": 1000,
            "exp": 2000
        }),
        json!({
            "v": 2,
            "kind": "id",
            "sub": "abc",
            "kid": "",
            "nbf": 1000,
            "exp": 2000
        }),
    ];

    for payload in cases {
        let out = verify_signed_qr(
            sign_payload(&sk, &payload),
            vec![entry.clone()],
            vec![],
            1500,
            0,
        )
        .await;
        assert!(!out.valid, "expected invalid for {payload}");
        assert_eq!(out.reason, "malformed", "wrong reason for {payload}");
    }
}

#[tokio::test]
async fn rejects_legacy_unsigned_tokens_and_malformed_or_oversized_inputs() {
    let (_, entry) = generate_key("k-legacy");

    for legacy in [
        "SN-RES:abc-123",
        "{\"student_id\":\"abc\",\"destination\":\"Home\"}",
        "#OUT-ABCDEF12",
    ] {
        let out = verify_signed_qr(legacy.to_string(), vec![entry.clone()], vec![], 1500, 60).await;
        assert!(!out.valid);
        assert_eq!(out.reason, "legacy_unsigned", "token={legacy}");
    }

    let padded_sig = format!(
        "SN2.{}.{}=",
        URL_SAFE_NO_PAD.encode(b"{}"),
        URL_SAFE_NO_PAD.encode([0u8; 64])
    );
    let bad_json = format!(
        "SN2.{}.{}",
        URL_SAFE_NO_PAD.encode(b"not-json"),
        URL_SAFE_NO_PAD.encode([0u8; 64])
    );
    let short_sig = format!(
        "SN2.{}.{}",
        URL_SAFE_NO_PAD.encode(b"{}"),
        URL_SAFE_NO_PAD.encode([0u8; 32])
    );
    let oversized_sn2 = format!(
        "SN2.{}.{}",
        "A".repeat(9000),
        URL_SAFE_NO_PAD.encode([0u8; 64])
    );
    let oversized_raw = "X".repeat(9000);

    for bad in [
        "".to_string(),
        "   ".to_string(),
        "SN2.".to_string(),
        "SN2.onlyone".to_string(),
        "SN2.a.b.c".to_string(),
        "SN2.!!!.!!!".to_string(),
        padded_sig,
        bad_json,
        short_sig,
        oversized_sn2,
        oversized_raw,
    ] {
        let out = verify_signed_qr(bad.clone(), vec![entry.clone()], vec![], 1500, 60).await;
        assert!(!out.valid, "expected invalid for len={}", bad.len());
        assert_eq!(
            out.reason,
            "malformed",
            "wrong reason for len={}",
            bad.len()
        );
    }
}
