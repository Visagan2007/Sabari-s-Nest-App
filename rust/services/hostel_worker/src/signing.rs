use std::future::Future;

use axum::body::Bytes;
use axum::extract::State;
use axum::http::header::AUTHORIZATION;
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use chrono::Utc;
use ed25519_dalek::{Signer, SigningKey};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::PgPool;
use subtle::ConstantTimeEq;
use thiserror::Error;
use uuid::Uuid;

use crate::WorkerAppState;

pub const MAX_SIGN_BODY_BYTES: usize = 64 * 1024;
const TOKEN_PREFIX: &str = "SN2.";
const MAX_TOKEN_BYTES: usize = 8192;

#[derive(Clone)]
pub struct OutpassSigningKey {
    kid: String,
    signing_key: SigningKey,
}

impl std::fmt::Debug for OutpassSigningKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("OutpassSigningKey")
            .field("kid", &self.kid)
            .field("public_key_b64", &self.public_key_b64())
            .field("private_key", &"[REDACTED]")
            .finish()
    }
}

#[derive(Debug, Error, Clone, PartialEq, Eq)]
pub enum SigningError {
    #[error("key id must be non-empty without surrounding whitespace")]
    InvalidKid,
    #[error("signing key must be standard base64 encoding a 32-byte Ed25519 seed")]
    InvalidPrivateKey,
    #[error("token subject id must be non-empty without surrounding whitespace")]
    InvalidSubject,
    #[error("outpass pass_id must be non-empty without surrounding whitespace")]
    InvalidPassId,
    #[error("token expiration must be greater than or equal to nbf")]
    InvalidTimeWindow,
    #[error("failed to serialize token payload")]
    Serialize,
    #[error("signed token exceeds maximum allowed size")]
    TokenTooLarge,
}

impl OutpassSigningKey {
    pub fn from_bytes(kid: impl Into<String>, seed: [u8; 32]) -> Result<Self, SigningError> {
        let kid = kid.into();
        if !is_canonical_id(&kid) {
            return Err(SigningError::InvalidKid);
        }
        Ok(Self {
            kid,
            signing_key: SigningKey::from_bytes(&seed),
        })
    }

    pub fn from_seed_b64(kid: impl Into<String>, seed_b64: &str) -> Result<Self, SigningError> {
        let decoded = STANDARD
            .decode(seed_b64.trim().as_bytes())
            .map_err(|_| SigningError::InvalidPrivateKey)?;
        let seed: [u8; 32] = decoded
            .try_into()
            .map_err(|_| SigningError::InvalidPrivateKey)?;
        Self::from_bytes(kid, seed)
    }

    pub fn kid(&self) -> &str {
        &self.kid
    }

    pub fn public_key_b64(&self) -> String {
        STANDARD.encode(self.signing_key.verifying_key().to_bytes())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum TokenKind {
    Outpass,
    Id,
}

impl TokenKind {
    fn as_str(self) -> &'static str {
        match self {
            Self::Outpass => "outpass",
            Self::Id => "id",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SignTokenPayload {
    pub kind: TokenKind,
    pub sub: String,
    pub pass_id: Option<String>,
    pub nbf: i64,
    pub exp: i64,
    pub name: Option<String>,
    pub room: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SignedOutpassToken {
    pub token: String,
    pub kid: String,
    pub qr_signature: String,
}

#[derive(Serialize)]
struct QrPayload<'a> {
    v: u32,
    kind: &'static str,
    sub: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pass_id: Option<&'a str>,
    kid: &'a str,
    nbf: i64,
    exp: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    name: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    room: Option<&'a str>,
}

pub fn sign_token(
    key: &OutpassSigningKey,
    payload: &SignTokenPayload,
) -> Result<SignedOutpassToken, SigningError> {
    if !is_canonical_id(&key.kid) {
        return Err(SigningError::InvalidKid);
    }
    if !is_canonical_id(&payload.sub) {
        return Err(SigningError::InvalidSubject);
    }
    if payload.exp < payload.nbf {
        return Err(SigningError::InvalidTimeWindow);
    }
    match payload.kind {
        TokenKind::Outpass => match payload.pass_id.as_deref() {
            Some(id) if is_canonical_id(id) => {}
            _ => return Err(SigningError::InvalidPassId),
        },
        TokenKind::Id => {
            if matches!(payload.pass_id.as_deref(), Some(id) if !is_canonical_id(id)) {
                return Err(SigningError::InvalidPassId);
            }
        }
    }

    let wire = QrPayload {
        v: 2,
        kind: payload.kind.as_str(),
        sub: &payload.sub,
        pass_id: payload.pass_id.as_deref(),
        kid: &key.kid,
        nbf: payload.nbf,
        exp: payload.exp,
        name: payload.name.as_deref(),
        room: payload.room.as_deref(),
    };

    let payload_bytes = serde_json::to_vec(&wire).map_err(|_| SigningError::Serialize)?;
    let payload_b64 = URL_SAFE_NO_PAD.encode(payload_bytes);
    let signing_input = format!("{TOKEN_PREFIX}{payload_b64}");
    let signature = key.signing_key.sign(signing_input.as_bytes());
    let qr_signature = URL_SAFE_NO_PAD.encode(signature.to_bytes());
    let token = format!("{signing_input}.{qr_signature}");

    if token.len() > MAX_TOKEN_BYTES {
        return Err(SigningError::TokenTooLarge);
    }

    Ok(SignedOutpassToken {
        token,
        kid: key.kid.clone(),
        qr_signature,
    })
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SigningStoreError {
    OutpassNotFound,
    OutpassNotEligible,
    Unavailable,
}

pub trait SigningStore: Send + Sync {
    fn save_signed_outpass(
        &self,
        outpass_id: Uuid,
        student_id: Uuid,
        qr_code_data: &str,
        qr_signature: &str,
        signed_kid: &str,
    ) -> impl Future<Output = Result<(), SigningStoreError>> + Send;
}

#[derive(Clone)]
pub struct PostgresSigningStore {
    pool: PgPool,
}

impl PostgresSigningStore {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl SigningStore for PostgresSigningStore {
    async fn save_signed_outpass(
        &self,
        outpass_id: Uuid,
        student_id: Uuid,
        qr_code_data: &str,
        qr_signature: &str,
        signed_kid: &str,
    ) -> Result<(), SigningStoreError> {
        let mut tx = self.pool.begin().await.map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to begin signing transaction");
            SigningStoreError::Unavailable
        })?;

        let updated: Option<Uuid> = sqlx::query_scalar(
            "UPDATE public.outpasses \
             SET qr_code_data = $2, qr_signature = $3, signed_kid = $4 \
             WHERE id = $1 \
               AND student_id = $5 \
               AND lower(status) = 'approved' \
               AND return_time > now() \
             RETURNING id",
        )
        .bind(outpass_id)
        .bind(qr_code_data)
        .bind(qr_signature)
        .bind(signed_kid)
        .bind(student_id)
        .fetch_optional(&mut *tx)
        .await
        .map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to persist signed outpass token");
            SigningStoreError::Unavailable
        })?;

        if updated.is_some() {
            tx.commit().await.map_err(|err| {
                tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to commit signing transaction");
                SigningStoreError::Unavailable
            })?;
            return Ok(());
        }

        let exists: Option<i32> = sqlx::query_scalar(
            "SELECT 1 FROM public.outpasses WHERE id = $1",
        )
        .bind(outpass_id)
        .fetch_optional(&mut *tx)
        .await
        .map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to inspect outpass existence");
            SigningStoreError::Unavailable
        })?;

        if exists.is_some() {
            Err(SigningStoreError::OutpassNotEligible)
        } else {
            Err(SigningStoreError::OutpassNotFound)
        }
    }
}

fn sqlstate_of(err: &sqlx::Error) -> String {
    err.as_database_error()
        .and_then(|e| e.code())
        .map(|c| c.into_owned())
        .unwrap_or_default()
}

#[derive(Debug, Deserialize)]
struct SignOutpassRequest {
    #[serde(default)]
    outpass_id: Option<Uuid>,
    #[serde(default)]
    kind: Option<TokenKind>,
    sub: Uuid,
    #[serde(default)]
    pass_id: Option<Uuid>,
    #[serde(default)]
    nbf: Option<i64>,
    exp: i64,
    #[serde(default)]
    name: Option<String>,
    #[serde(default)]
    room: Option<String>,
}

pub async fn handle_sign_outpass<W, S>(
    State(state): State<WorkerAppState<W, S>>,
    headers: HeaderMap,
    body: Bytes,
) -> (StatusCode, Json<Value>)
where
    W: Send + Sync + 'static,
    S: SigningStore + 'static,
{
    let (Some(internal_secret), Some(signing_key)) = (
        state.config.internal_secret.as_deref(),
        state.config.signing_key.as_ref(),
    ) else {
        return (
            StatusCode::SERVICE_UNAVAILABLE,
            Json(json!({ "error": "signing_unconfigured" })),
        );
    };

    if !verify_bearer_secret(&headers, internal_secret) {
        return (
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "unauthorized" })),
        );
    }

    let request: SignOutpassRequest = match serde_json::from_slice(&body) {
        Ok(req) => req,
        Err(_) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": "invalid_payload" })),
            );
        }
    };

    let kind = request.kind.unwrap_or(TokenKind::Outpass);
    let now_unix_s = Utc::now().timestamp();
    if request.exp <= now_unix_s {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": "token_already_expired" })),
        );
    }
    let nbf = request.nbf.unwrap_or(now_unix_s);

    let (pass_id, persist_outpass_id) = match kind {
        TokenKind::Outpass => match (request.outpass_id, request.pass_id) {
            (Some(o), Some(p)) if o == p => (Some(o.to_string()), Some(o)),
            (Some(o), None) => (Some(o.to_string()), Some(o)),
            (None, Some(p)) => (Some(p.to_string()), Some(p)),
            _ => {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "error": "invalid_outpass_id" })),
                );
            }
        },
        TokenKind::Id => {
            if request.outpass_id.is_some() {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "error": "invalid_outpass_id" })),
                );
            }
            (request.pass_id.map(|id| id.to_string()), None)
        }
    };

    let payload = SignTokenPayload {
        kind,
        sub: request.sub.to_string(),
        pass_id,
        nbf,
        exp: request.exp,
        name: request.name,
        room: request.room,
    };

    let signed = match sign_token(signing_key, &payload) {
        Ok(signed) => signed,
        Err(_) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": "invalid_claims" })),
            );
        }
    };

    if let Some(outpass_id) = persist_outpass_id {
        match state
            .signing_store
            .save_signed_outpass(
                outpass_id,
                request.sub,
                &signed.token,
                &signed.qr_signature,
                &signed.kid,
            )
            .await
        {
            Ok(()) => {}
            Err(SigningStoreError::OutpassNotFound) => {
                return (
                    StatusCode::NOT_FOUND,
                    Json(json!({ "error": "outpass_not_found" })),
                );
            }
            Err(SigningStoreError::OutpassNotEligible) => {
                return (
                    StatusCode::CONFLICT,
                    Json(json!({ "error": "outpass_not_eligible" })),
                );
            }
            Err(SigningStoreError::Unavailable) => {
                return (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    Json(json!({ "error": "signing_store_unavailable" })),
                );
            }
        }
    }

    (
        StatusCode::OK,
        Json(json!({
            "token": signed.token,
            "kid": signed.kid,
            "qr_signature": signed.qr_signature,
        })),
    )
}

fn verify_bearer_secret(headers: &HeaderMap, expected_secret: &str) -> bool {
    let mut values = headers.get_all(AUTHORIZATION).iter();
    let Some(first) = values.next() else {
        return false;
    };
    if values.next().is_some() {
        return false;
    }
    let Ok(raw) = first.to_str() else {
        return false;
    };
    let Some((scheme, token)) = raw.split_once(' ') else {
        return false;
    };
    if !scheme.eq_ignore_ascii_case("bearer") || token.is_empty() || token.trim() != token {
        return false;
    }
    // Hash both secrets to fixed 32-byte digests so comparison does not leak secret length.
    let provided_digest = Sha256::digest(token.as_bytes());
    let expected_digest = Sha256::digest(expected_secret.as_bytes());
    provided_digest.ct_eq(&expected_digest).into()
}

fn is_canonical_id(value: &str) -> bool {
    !value.is_empty() && value.trim() == value
}
