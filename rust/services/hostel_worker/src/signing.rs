use std::future::Future;
use std::time::Duration;

use axum::body::Bytes;
use axum::extract::State;
use axum::http::header::{AUTHORIZATION, CACHE_CONTROL};
use axum::http::{HeaderMap, StatusCode};
use axum::response::IntoResponse;
use axum::Json;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use chrono::{DateTime, Utc};
use ed25519_dalek::{Signer, SigningKey};
use jsonwebtoken::{decode, Algorithm, DecodingKey, Validation};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::{PgPool, Row};
use subtle::ConstantTimeEq;
use thiserror::Error;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

use crate::push_dispatcher::{retry_backoff, run_pg_notify_listener_loop, truncate_utf8};
use crate::WorkerAppState;

pub const MAX_SIGN_BODY_BYTES: usize = 64 * 1024;
pub const OUTPASS_SIGN_CHANNEL: &str = "outpass_sign_wakeup";
pub const RESIDENT_ID_TOKEN_TTL_SECS: i64 = 24 * 3600;
pub const SIGNING_LEASE_SECONDS: i64 = 300;
pub const MAX_SIGN_ATTEMPTS: i32 = 5;
pub const MAX_SIGN_ERROR_BYTES: usize = 500;
const UNCONFIGURED_BACKOFF: Duration = Duration::from_secs(60);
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

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResidentIdProfile {
    pub name: Option<String>,
    pub room_no: Option<String>,
    pub role: Option<String>,
    pub is_approved: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SigningQueueItem {
    pub queue_id: Uuid,
    pub outpass_id: Uuid,
    pub student_id: Uuid,
    pub status: String,
    pub departure_time: DateTime<Utc>,
    pub return_time: DateTime<Utc>,
    pub qr_signature: Option<String>,
    pub resident_name: Option<String>,
    pub room_no: Option<String>,
    pub attempts: i32,
    pub leased_until: DateTime<Utc>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SigningPersistOutcome {
    Signed,
    Ineligible,
    LeaseLost,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SigningTerminalStatus {
    Signed,
    Failed,
}

impl SigningTerminalStatus {
    fn as_str(self) -> &'static str {
        match self {
            Self::Signed => "signed",
            Self::Failed => "failed",
        }
    }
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

    fn fetch_resident_id_profile(
        &self,
        user_id: Uuid,
    ) -> impl Future<Output = Result<Option<ResidentIdProfile>, SigningStoreError>> + Send;

    fn claim_pending_outpasses(
        &self,
        batch_size: usize,
    ) -> impl Future<Output = Result<Vec<SigningQueueItem>, String>> + Send;

    #[allow(clippy::too_many_arguments)]
    fn complete_signed_outpass(
        &self,
        queue_id: Uuid,
        outpass_id: Uuid,
        student_id: Uuid,
        leased_until: DateTime<Utc>,
        qr_code_data: &str,
        qr_signature: &str,
        signed_kid: &str,
    ) -> impl Future<Output = Result<SigningPersistOutcome, String>> + Send;

    fn mark_signing_terminal(
        &self,
        queue_id: Uuid,
        leased_until: DateTime<Utc>,
        status: SigningTerminalStatus,
        next_attempts: Option<i32>,
        last_error: Option<&str>,
    ) -> impl Future<Output = Result<bool, String>> + Send;

    fn mark_signing_retry(
        &self,
        queue_id: Uuid,
        leased_until: DateTime<Utc>,
        next_attempts: i32,
        backoff: Duration,
        last_error: &str,
    ) -> impl Future<Output = Result<bool, String>> + Send;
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

    async fn fetch_resident_id_profile(
        &self,
        user_id: Uuid,
    ) -> Result<Option<ResidentIdProfile>, SigningStoreError> {
        let row = sqlx::query(
            "SELECT name, room_no, role, is_approved \
             FROM public.profiles \
             WHERE id = $1",
        )
        .bind(user_id)
        .fetch_optional(&self.pool)
        .await
        .map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to fetch resident profile for digital ID");
            SigningStoreError::Unavailable
        })?;

        Ok(row.map(|r| ResidentIdProfile {
            name: r.get("name"),
            room_no: r.get("room_no"),
            role: r.get("role"),
            is_approved: r.get("is_approved"),
        }))
    }

    async fn claim_pending_outpasses(
        &self,
        batch_size: usize,
    ) -> Result<Vec<SigningQueueItem>, String> {
        let limit = i64::try_from(batch_size).unwrap_or(i64::MAX).max(1);
        let mut tx = self
            .pool
            .begin()
            .await
            .map_err(|_| "begin signing claim transaction failed".to_owned())?;

        let rows = sqlx::query(
            "WITH claimed AS ( \
               SELECT q.id \
               FROM private.outpass_signing_queue q \
               WHERE q.status = 'pending' \
                 AND q.next_attempt_at <= now() \
                 AND (q.leased_until IS NULL OR q.leased_until <= now()) \
               ORDER BY q.next_attempt_at ASC, q.created_at ASC \
               LIMIT $1 \
               FOR UPDATE OF q SKIP LOCKED \
             ), \
             leased AS ( \
               UPDATE private.outpass_signing_queue q \
               SET leased_until = now() + make_interval(secs => $2), \
                   next_attempt_at = now() + make_interval(secs => $2) \
               FROM claimed \
               WHERE q.id = claimed.id \
               RETURNING q.id, q.outpass_id, q.attempts, q.leased_until \
             ) \
             SELECT l.id AS queue_id, \
                    l.outpass_id, \
                    o.student_id, \
                    o.status, \
                    o.departure_time, \
                    o.return_time, \
                    o.qr_signature, \
                    p.name AS resident_name, \
                    p.room_no, \
                    l.attempts, \
                    l.leased_until \
             FROM leased l \
             JOIN public.outpasses o ON o.id = l.outpass_id \
             LEFT JOIN public.profiles p ON p.id = o.student_id",
        )
        .bind(limit)
        .bind(SIGNING_LEASE_SECONDS as f64)
        .fetch_all(&mut *tx)
        .await
        .map_err(|err| format!("claim signing queue failed: {}", sqlstate_of(&err)))?;

        tx.commit()
            .await
            .map_err(|_| "commit signing claim transaction failed".to_owned())?;

        Ok(rows
            .into_iter()
            .map(|row| SigningQueueItem {
                queue_id: row.get("queue_id"),
                outpass_id: row.get("outpass_id"),
                student_id: row.get("student_id"),
                status: row.get("status"),
                departure_time: row.get("departure_time"),
                return_time: row.get("return_time"),
                qr_signature: row.get("qr_signature"),
                resident_name: row.get("resident_name"),
                room_no: row.get("room_no"),
                attempts: row.get("attempts"),
                leased_until: row.get("leased_until"),
            })
            .collect())
    }

    async fn complete_signed_outpass(
        &self,
        queue_id: Uuid,
        outpass_id: Uuid,
        student_id: Uuid,
        leased_until: DateTime<Utc>,
        qr_code_data: &str,
        qr_signature: &str,
        signed_kid: &str,
    ) -> Result<SigningPersistOutcome, String> {
        let mut tx = self
            .pool
            .begin()
            .await
            .map_err(|_| "begin complete signing transaction failed".to_owned())?;

        let leased: Option<i32> = sqlx::query_scalar(
            "SELECT 1 \
             FROM private.outpass_signing_queue \
             WHERE id = $1 AND status = 'pending' AND leased_until = $2 \
             FOR UPDATE",
        )
        .bind(queue_id)
        .bind(leased_until)
        .fetch_optional(&mut *tx)
        .await
        .map_err(|err| format!("verify signing lease failed: {}", sqlstate_of(&err)))?;

        if leased.is_none() {
            return Ok(SigningPersistOutcome::LeaseLost);
        }

        let updated: Option<Uuid> = sqlx::query_scalar(
            "UPDATE public.outpasses \
             SET qr_code_data = $2, qr_signature = $3, signed_kid = $4 \
             WHERE id = $1 \
               AND student_id = $5 \
               AND lower(status) = 'approved' \
               AND qr_signature IS NULL \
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
        .map_err(|err| format!("update outpass signature failed: {}", sqlstate_of(&err)))?;

        let outcome = if updated.is_some() {
            sqlx::query(
                "UPDATE private.outpass_signing_queue \
                 SET status = 'signed', leased_until = NULL, last_error = NULL \
                 WHERE id = $1 AND status = 'pending' AND leased_until = $2",
            )
            .bind(queue_id)
            .bind(leased_until)
            .execute(&mut *tx)
            .await
            .map_err(|err| format!("mark signing queue signed failed: {}", sqlstate_of(&err)))?;
            SigningPersistOutcome::Signed
        } else {
            let already_signed: Option<bool> = sqlx::query_scalar(
                "SELECT (qr_signature IS NOT NULL) FROM public.outpasses WHERE id = $1",
            )
            .bind(outpass_id)
            .fetch_optional(&mut *tx)
            .await
            .map_err(|err| format!("inspect outpass signature failed: {}", sqlstate_of(&err)))?;

            if already_signed == Some(true) {
                sqlx::query(
                    "UPDATE private.outpass_signing_queue \
                     SET status = 'signed', leased_until = NULL, last_error = NULL \
                     WHERE id = $1 AND status = 'pending' AND leased_until = $2",
                )
                .bind(queue_id)
                .bind(leased_until)
                .execute(&mut *tx)
                .await
                .map_err(|err| {
                    format!(
                        "mark signing queue already signed failed: {}",
                        sqlstate_of(&err)
                    )
                })?;
                SigningPersistOutcome::Signed
            } else {
                sqlx::query(
                    "UPDATE private.outpass_signing_queue \
                     SET status = 'failed', leased_until = NULL, last_error = 'outpass_not_eligible' \
                     WHERE id = $1 AND status = 'pending' AND leased_until = $2",
                )
                .bind(queue_id)
                .bind(leased_until)
                .execute(&mut *tx)
                .await
                .map_err(|err| {
                    format!("mark signing queue ineligible failed: {}", sqlstate_of(&err))
                })?;
                SigningPersistOutcome::Ineligible
            }
        };

        tx.commit()
            .await
            .map_err(|_| "commit complete signing transaction failed".to_owned())?;
        Ok(outcome)
    }

    async fn mark_signing_terminal(
        &self,
        queue_id: Uuid,
        leased_until: DateTime<Utc>,
        status: SigningTerminalStatus,
        next_attempts: Option<i32>,
        last_error: Option<&str>,
    ) -> Result<bool, String> {
        let result = sqlx::query(
            "UPDATE private.outpass_signing_queue \
             SET status = $3, \
                 attempts = COALESCE($4, attempts), \
                 leased_until = NULL, \
                 last_error = $5 \
             WHERE id = $1 \
               AND status = 'pending' \
               AND leased_until = $2",
        )
        .bind(queue_id)
        .bind(leased_until)
        .bind(status.as_str())
        .bind(next_attempts)
        .bind(last_error)
        .execute(&self.pool)
        .await
        .map_err(|err| format!("mark_signing_terminal failed: {}", sqlstate_of(&err)))?;
        Ok(result.rows_affected() == 1)
    }

    async fn mark_signing_retry(
        &self,
        queue_id: Uuid,
        leased_until: DateTime<Utc>,
        next_attempts: i32,
        backoff: Duration,
        last_error: &str,
    ) -> Result<bool, String> {
        let result = sqlx::query(
            "UPDATE private.outpass_signing_queue \
             SET status = 'pending', \
                 attempts = $3, \
                 next_attempt_at = now() + make_interval(secs => $4), \
                 leased_until = NULL, \
                 last_error = $5 \
             WHERE id = $1 \
               AND status = 'pending' \
               AND leased_until = $2",
        )
        .bind(queue_id)
        .bind(leased_until)
        .bind(next_attempts)
        .bind(backoff.as_secs_f64())
        .bind(last_error)
        .execute(&self.pool)
        .await
        .map_err(|err| format!("mark_signing_retry failed: {}", sqlstate_of(&err)))?;
        Ok(result.rows_affected() == 1)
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

fn extract_bearer_token(headers: &HeaderMap) -> Option<&str> {
    let mut values = headers.get_all(AUTHORIZATION).iter();
    let first = values.next()?;
    if values.next().is_some() {
        return None;
    }
    let raw = first.to_str().ok()?;
    let (scheme, token) = raw.split_once(' ')?;
    if !scheme.eq_ignore_ascii_case("bearer") || token.is_empty() || token.trim() != token {
        return None;
    }
    Some(token)
}

fn verify_bearer_secret(headers: &HeaderMap, expected_secret: &str) -> bool {
    let Some(token) = extract_bearer_token(headers) else {
        return false;
    };
    // Hash both secrets to fixed 32-byte digests so comparison does not leak secret length.
    let provided_digest = Sha256::digest(token.as_bytes());
    let expected_digest = Sha256::digest(expected_secret.as_bytes());
    provided_digest.ct_eq(&expected_digest).into()
}

#[derive(Debug, Deserialize)]
struct SupabaseAuthClaims {
    sub: String,
    #[serde(default)]
    aud: Option<Value>,
    #[serde(default)]
    role: Option<String>,
}

fn has_valid_authenticated_audience(aud: Option<&Value>) -> bool {
    match aud {
        None => true,
        Some(Value::String(s)) => s == "authenticated",
        Some(Value::Array(items)) => {
            !items.is_empty()
                && items
                    .iter()
                    .any(|item| matches!(item, Value::String(s) if s == "authenticated"))
        }
        Some(_) => false,
    }
}

fn normalize_optional_claim(value: Option<String>) -> Option<String> {
    value.map(|v| v.trim().to_owned()).filter(|v| !v.is_empty())
}

pub(crate) fn no_store_json(status: StatusCode, body: Value) -> axum::response::Response {
    (status, [(CACHE_CONTROL, "no-store")], Json(body)).into_response()
}

pub(crate) fn authorize_supabase_user_jwt(
    headers: &HeaderMap,
    jwt_secret: Option<&str>,
) -> Result<Uuid, (StatusCode, Json<Value>)> {
    let Some(jwt_secret) = jwt_secret else {
        return Err((
            StatusCode::SERVICE_UNAVAILABLE,
            Json(json!({ "error": "id_token_auth_unconfigured" })),
        ));
    };

    let Some(bearer_jwt) = extract_bearer_token(headers) else {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "unauthorized" })),
        ));
    };

    let mut validation = Validation::new(Algorithm::HS256);
    validation.validate_exp = true;
    validation.validate_nbf = true;
    validation.validate_aud = false;
    validation.leeway = 0;
    validation.set_required_spec_claims(&["exp", "sub"]);

    let Ok(token_data) = decode::<SupabaseAuthClaims>(
        bearer_jwt,
        &DecodingKey::from_secret(jwt_secret.as_bytes()),
        &validation,
    ) else {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "unauthorized" })),
        ));
    };

    let claims = token_data.claims;
    if !is_canonical_id(&claims.sub) {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "unauthorized" })),
        ));
    }
    let Ok(user_id) = Uuid::parse_str(&claims.sub) else {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "unauthorized" })),
        ));
    };
    if !has_valid_authenticated_audience(claims.aud.as_ref()) {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "unauthorized" })),
        ));
    }
    if let Some(role) = claims.role.as_deref() {
        if role.trim() != "authenticated" {
            return Err((StatusCode::FORBIDDEN, Json(json!({ "error": "forbidden" }))));
        }
    }

    Ok(user_id)
}

pub async fn handle_get_resident_id_token<W, S>(
    State(state): State<WorkerAppState<W, S>>,
    headers: HeaderMap,
) -> impl IntoResponse
where
    W: Send + Sync + 'static,
    S: SigningStore + 'static,
{
    let Some(signing_key) = state.config.signing_key.as_ref() else {
        return no_store_json(
            StatusCode::SERVICE_UNAVAILABLE,
            json!({ "error": "signing_unconfigured" }),
        );
    };

    let user_id =
        match authorize_supabase_user_jwt(&headers, state.config.supabase_jwt_secret.as_deref()) {
            Ok(user_id) => user_id,
            Err((status, body)) => {
                return (status, [(CACHE_CONTROL, "no-store")], body).into_response()
            }
        };

    let profile = match state.signing_store.fetch_resident_id_profile(user_id).await {
        Ok(Some(profile)) => profile,
        Ok(None) => {
            return no_store_json(
                StatusCode::FORBIDDEN,
                json!({ "error": "resident_not_approved" }),
            );
        }
        Err(_) => {
            return no_store_json(
                StatusCode::INTERNAL_SERVER_ERROR,
                json!({ "error": "signing_store_unavailable" }),
            );
        }
    };

    let is_resident_role = profile
        .role
        .as_deref()
        .map(|r| {
            matches!(
                r.trim().to_ascii_lowercase().as_str(),
                "student" | "professional"
            )
        })
        .unwrap_or(false);
    if !profile.is_approved || !is_resident_role {
        return no_store_json(
            StatusCode::FORBIDDEN,
            json!({ "error": "resident_not_approved" }),
        );
    }

    let now_unix_s = Utc::now().timestamp();
    let expires_at_unix = now_unix_s + RESIDENT_ID_TOKEN_TTL_SECS;
    let payload = SignTokenPayload {
        kind: TokenKind::Id,
        sub: user_id.to_string(),
        pass_id: None,
        nbf: now_unix_s,
        exp: expires_at_unix,
        name: normalize_optional_claim(profile.name),
        room: normalize_optional_claim(profile.room_no),
    };

    let signed = match sign_token(signing_key, &payload) {
        Ok(signed) => signed,
        Err(_) => {
            return no_store_json(
                StatusCode::INTERNAL_SERVER_ERROR,
                json!({ "error": "signing_failed" }),
            );
        }
    };

    no_store_json(
        StatusCode::OK,
        json!({
            "token": signed.token,
            "kid": signed.kid,
            "expires_at_unix": expires_at_unix,
        }),
    )
}

pub async fn drain_signing_queue<S: SigningStore>(
    store: &S,
    signing_key: Option<&OutpassSigningKey>,
    batch_size: usize,
    shutdown: &CancellationToken,
) -> Result<usize, String> {
    let effective_batch_size = batch_size.max(1);
    let mut total_processed = 0;

    loop {
        if shutdown.is_cancelled() {
            return Ok(total_processed);
        }
        let items = store.claim_pending_outpasses(effective_batch_size).await?;
        let count = items.len();
        if count == 0 {
            return Ok(total_processed);
        }

        for item in items {
            if shutdown.is_cancelled() {
                return Ok(total_processed);
            }
            process_signing_item(store, signing_key, item).await?;
            total_processed += 1;
        }

        if signing_key.is_none() || count < effective_batch_size {
            return Ok(total_processed);
        }
    }
}

async fn process_signing_item<S: SigningStore>(
    store: &S,
    signing_key: Option<&OutpassSigningKey>,
    item: SigningQueueItem,
) -> Result<(), String> {
    let Some(key) = signing_key else {
        tracing::warn!(
            queue_id = %item.queue_id,
            outpass_id = %item.outpass_id,
            "Outpass signing key unset; deferring signing queue item"
        );
        let applied = store
            .mark_signing_retry(
                item.queue_id,
                item.leased_until,
                item.attempts,
                UNCONFIGURED_BACKOFF,
                "signing_unconfigured",
            )
            .await?;
        if !applied {
            log_fenced_signing_skip(&item, "retry");
        }
        return Ok(());
    };

    if item.qr_signature.is_some() {
        let applied = store
            .mark_signing_terminal(
                item.queue_id,
                item.leased_until,
                SigningTerminalStatus::Signed,
                None,
                None,
            )
            .await?;
        if !applied {
            log_fenced_signing_skip(&item, "signed");
        }
        return Ok(());
    }

    let now = Utc::now();
    if !item.status.trim().eq_ignore_ascii_case("approved") || item.return_time <= now {
        let applied = store
            .mark_signing_terminal(
                item.queue_id,
                item.leased_until,
                SigningTerminalStatus::Failed,
                None,
                Some("outpass_not_eligible"),
            )
            .await?;
        if !applied {
            log_fenced_signing_skip(&item, "failed");
        }
        return Ok(());
    }

    let payload = SignTokenPayload {
        kind: TokenKind::Outpass,
        sub: item.student_id.to_string(),
        pass_id: Some(item.outpass_id.to_string()),
        nbf: now.timestamp().min(item.departure_time.timestamp()),
        exp: item.return_time.timestamp(),
        name: normalize_optional_claim(item.resident_name.clone()),
        room: normalize_optional_claim(item.room_no.clone()),
    };

    let signed = match sign_token(key, &payload) {
        Ok(signed) => signed,
        Err(_) => {
            let next_attempts = item.attempts.saturating_add(1);
            let applied = store
                .mark_signing_terminal(
                    item.queue_id,
                    item.leased_until,
                    SigningTerminalStatus::Failed,
                    Some(next_attempts),
                    Some("invalid_claims"),
                )
                .await?;
            if !applied {
                log_fenced_signing_skip(&item, "failed");
            }
            return Ok(());
        }
    };

    match store
        .complete_signed_outpass(
            item.queue_id,
            item.outpass_id,
            item.student_id,
            item.leased_until,
            &signed.token,
            &signed.qr_signature,
            &signed.kid,
        )
        .await
    {
        Ok(SigningPersistOutcome::Signed | SigningPersistOutcome::Ineligible) => {}
        Ok(SigningPersistOutcome::LeaseLost) => {
            log_fenced_signing_skip(&item, "complete");
        }
        Err(err) => {
            let sanitized = truncate_utf8(err.trim(), MAX_SIGN_ERROR_BYTES);
            let next_attempts = item.attempts.saturating_add(1);
            if next_attempts >= MAX_SIGN_ATTEMPTS {
                tracing::warn!(
                    queue_id = %item.queue_id,
                    outpass_id = %item.outpass_id,
                    attempts = next_attempts,
                    error = %sanitized,
                    "Outpass signing reached max attempts; marking failed"
                );
                let applied = store
                    .mark_signing_terminal(
                        item.queue_id,
                        item.leased_until,
                        SigningTerminalStatus::Failed,
                        Some(next_attempts),
                        Some(sanitized),
                    )
                    .await?;
                if !applied {
                    log_fenced_signing_skip(&item, "failed");
                }
            } else {
                let backoff = retry_backoff(next_attempts);
                tracing::warn!(
                    queue_id = %item.queue_id,
                    outpass_id = %item.outpass_id,
                    attempts = next_attempts,
                    backoff_secs = backoff.as_secs(),
                    error = %sanitized,
                    "Outpass signing failed transiently; scheduling retry"
                );
                let applied = store
                    .mark_signing_retry(
                        item.queue_id,
                        item.leased_until,
                        next_attempts,
                        backoff,
                        sanitized,
                    )
                    .await?;
                if !applied {
                    log_fenced_signing_skip(&item, "retry");
                }
            }
        }
    }

    Ok(())
}

fn log_fenced_signing_skip(item: &SigningQueueItem, attempted_outcome: &'static str) {
    tracing::warn!(
        queue_id = %item.queue_id,
        outpass_id = %item.outpass_id,
        attempted_outcome,
        "Outpass signing lease expired or superseded; skipped fenced status update"
    );
}

pub async fn run_signing_listener_loop<S: SigningStore>(
    db_url: String,
    store: S,
    signing_key: Option<OutpassSigningKey>,
    batch_size: usize,
    fallback_interval: Duration,
    shutdown: CancellationToken,
) {
    let drain_shutdown = shutdown.clone();
    run_pg_notify_listener_loop(
        db_url,
        OUTPASS_SIGN_CHANNEL,
        fallback_interval,
        shutdown,
        || async {
            if let Err(err) =
                drain_signing_queue(&store, signing_key.as_ref(), batch_size, &drain_shutdown).await
            {
                tracing::warn!(error = %err, "Failed draining outpass signing queue");
            }
        },
    )
    .await;
}

fn is_canonical_id(value: &str) -> bool {
    !value.is_empty() && value.trim() == value
}
