use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use ed25519_dalek::{Signature, VerifyingKey};
use serde::Deserialize;

const TOKEN_PREFIX: &str = "SN2.";
const MAX_TOKEN_BYTES: usize = 8192;
const MAX_ALLOWED_SKEW_S: i64 = 120;

/// Public Ed25519 verification key entry bundled or synced to the client.
///
/// Private signing keys never leave the server/worker.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PublicKeyEntry {
    pub kid: String,
    /// Standard Base64 (RFC 4648) encoded 32-byte Ed25519 verifying key.
    pub public_key_b64: String,
}

/// Result of offline verification for an `SN2.` outpass or digital ID token.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerificationOutcome {
    pub valid: bool,
    pub reason: String,
    pub kind: Option<String>,
    pub subject_id: Option<String>,
    pub pass_id: Option<String>,
    pub expires_at_unix: Option<i64>,
}

impl VerificationOutcome {
    fn rejected(reason: &str) -> Self {
        Self {
            valid: false,
            reason: reason.to_string(),
            kind: None,
            subject_id: None,
            pass_id: None,
            expires_at_unix: None,
        }
    }

    fn rejected_verified(reason: &str, payload: &QrPayload) -> Self {
        Self {
            valid: false,
            reason: reason.to_string(),
            kind: Some(payload.kind.clone()),
            subject_id: Some(payload.sub.clone()),
            pass_id: payload.pass_id.clone(),
            expires_at_unix: Some(payload.exp),
        }
    }
}

#[derive(Debug, Deserialize)]
struct QrPayload {
    v: u32,
    kind: String,
    sub: String,
    #[serde(default)]
    pass_id: Option<String>,
    kid: String,
    nbf: i64,
    exp: i64,
    #[allow(dead_code)]
    #[serde(default)]
    name: Option<String>,
    #[allow(dead_code)]
    #[serde(default)]
    room: Option<String>,
}

fn is_canonical_id(value: &str) -> bool {
    !value.is_empty() && value.trim() == value
}

fn verify_signed_qr_sync(
    token: String,
    keys: Vec<PublicKeyEntry>,
    revoked_ids: Vec<String>,
    now_unix_s: i64,
    max_skew_s: i64,
) -> VerificationOutcome {
    if token.len() > MAX_TOKEN_BYTES || token.trim().is_empty() {
        return VerificationOutcome::rejected("malformed");
    }

    let Some(rest) = token.strip_prefix(TOKEN_PREFIX) else {
        return VerificationOutcome::rejected("legacy_unsigned");
    };

    let Some((payload_b64, sig_b64)) = rest.split_once('.') else {
        return VerificationOutcome::rejected("malformed");
    };
    if sig_b64.contains('.') || payload_b64.is_empty() || sig_b64.is_empty() {
        return VerificationOutcome::rejected("malformed");
    }

    let Ok(sig_bytes) = URL_SAFE_NO_PAD.decode(sig_b64.as_bytes()) else {
        return VerificationOutcome::rejected("malformed");
    };
    let Ok(sig_array): Result<[u8; 64], _> = sig_bytes.try_into() else {
        return VerificationOutcome::rejected("malformed");
    };

    let Ok(payload_bytes) = URL_SAFE_NO_PAD.decode(payload_b64.as_bytes()) else {
        return VerificationOutcome::rejected("malformed");
    };
    let Ok(payload) = serde_json::from_slice::<QrPayload>(&payload_bytes) else {
        return VerificationOutcome::rejected("malformed");
    };

    if payload.v != 2 || payload.exp < payload.nbf {
        return VerificationOutcome::rejected("malformed");
    }
    if !is_canonical_id(&payload.sub) || !is_canonical_id(&payload.kid) {
        return VerificationOutcome::rejected("malformed");
    }
    match payload.kind.as_str() {
        "outpass" => match payload.pass_id.as_deref() {
            Some(id) if is_canonical_id(id) => {}
            _ => return VerificationOutcome::rejected("malformed"),
        },
        "id" => {
            if matches!(payload.pass_id.as_deref(), Some(id) if !is_canonical_id(id)) {
                return VerificationOutcome::rejected("malformed");
            }
        }
        _ => return VerificationOutcome::rejected("malformed"),
    }

    let Some(entry) = keys.iter().find(|entry| entry.kid == payload.kid) else {
        return VerificationOutcome::rejected("unknown_key");
    };
    let Ok(key_bytes) = STANDARD.decode(entry.public_key_b64.trim().as_bytes()) else {
        return VerificationOutcome::rejected("invalid_key");
    };
    let Ok(key_array): Result<[u8; 32], _> = key_bytes.try_into() else {
        return VerificationOutcome::rejected("invalid_key");
    };
    let Ok(verifying_key) = VerifyingKey::from_bytes(&key_array) else {
        return VerificationOutcome::rejected("invalid_key");
    };

    let signed_len = TOKEN_PREFIX.len() + payload_b64.len();
    let signed_bytes = &token.as_bytes()[..signed_len];
    let signature = Signature::from_bytes(&sig_array);
    if verifying_key
        .verify_strict(signed_bytes, &signature)
        .is_err()
    {
        return VerificationOutcome::rejected("invalid_signature");
    }

    let is_revoked = revoked_ids.iter().any(|raw| {
        let id = raw.trim();
        !id.is_empty() && (id == payload.sub || payload.pass_id.as_deref() == Some(id))
    });
    if is_revoked {
        return VerificationOutcome::rejected_verified("revoked", &payload);
    }

    let skew = max_skew_s.clamp(0, MAX_ALLOWED_SKEW_S);
    if now_unix_s < payload.nbf.saturating_sub(skew) {
        return VerificationOutcome::rejected_verified("not_yet_valid", &payload);
    }
    if now_unix_s > payload.exp.saturating_add(skew) {
        return VerificationOutcome::rejected_verified("expired", &payload);
    }

    VerificationOutcome {
        valid: true,
        reason: "ok".to_string(),
        kind: Some(payload.kind),
        subject_id: Some(payload.sub),
        pass_id: payload.pass_id,
        expires_at_unix: Some(payload.exp),
    }
}

/// Verifies an offline Ed25519-signed `SN2.<payload_b64url>.<sig_b64url>` token.
///
/// The signed message bytes are strictly the ASCII bytes of `"SN2.<payload_b64url>"`.
/// Signature verification via [`VerifyingKey::verify_strict`] runs before revocation
/// and timestamp checks so forged payloads cannot masquerade as `"revoked"` or `"expired"`.
pub async fn verify_signed_qr(
    token: String,
    keys: Vec<PublicKeyEntry>,
    revoked_ids: Vec<String>,
    now_unix_s: i64,
    max_skew_s: i64,
) -> VerificationOutcome {
    crate::api::run_cpu_task(move || {
        verify_signed_qr_sync(token, keys, revoked_ids, now_unix_s, max_skew_s)
    })
    .await
    .unwrap_or_else(|_| VerificationOutcome::rejected("internal_error"))
}
