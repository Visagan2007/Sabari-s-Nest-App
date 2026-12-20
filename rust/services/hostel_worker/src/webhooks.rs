use std::future::Future;

use axum::body::Bytes;
use axum::extract::State;
use axum::http::{HeaderMap, HeaderName, StatusCode};
use axum::Json;
use hmac::{Hmac, Mac};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::Sha256;
use sqlx::PgPool;
use uuid::Uuid;

use crate::WorkerAppState;

pub const MAX_WEBHOOK_BODY_BYTES: usize = 256 * 1024;
pub const DEFAULT_WEBHOOK_SIGNATURE_HEADER: &str = "x-razorpay-signature";
pub const DEFAULT_WEBHOOK_PROVIDER: &str = "razorpay";

const MAX_PROVIDER_BYTES: usize = 64;
const MAX_EVENT_ID_BYTES: usize = 256;
const MAX_METHOD_BYTES: usize = 64;
const MAX_REFERENCE_BYTES: usize = 128;
const MAX_DECIMAL_LEN: usize = 32;

type HmacSha256 = Hmac<Sha256>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PaymentSettlement {
    pub provider: String,
    pub event_id: String,
    pub invoice_id: Uuid,
    pub amount: String,
    pub payment_method: Option<String>,
    pub reference: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub enum SettlementOutcome {
    Applied(Value),
    Duplicate,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WebhookStoreError {
    InvoiceNotFound,
    InvalidInput,
    Unavailable,
}

pub trait WebhookSettlementStore: Send + Sync {
    fn settle_payment(
        &self,
        settlement: &PaymentSettlement,
    ) -> impl Future<Output = Result<SettlementOutcome, WebhookStoreError>> + Send;
}

#[derive(Clone)]
pub struct PostgresWebhookStore {
    pool: PgPool,
}

impl PostgresWebhookStore {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl WebhookSettlementStore for PostgresWebhookStore {
    async fn settle_payment(
        &self,
        settlement: &PaymentSettlement,
    ) -> Result<SettlementOutcome, WebhookStoreError> {
        let mut tx = self.pool.begin().await.map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to begin webhook settlement transaction");
            WebhookStoreError::Unavailable
        })?;

        let inserted: Option<String> = sqlx::query_scalar(
            "INSERT INTO private.payment_webhook_events (provider, event_id, invoice_id, amount) \
             VALUES ($1, $2, $3, $4::text::numeric) \
             ON CONFLICT (provider, event_id) DO NOTHING \
             RETURNING event_id",
        )
        .bind(&settlement.provider)
        .bind(&settlement.event_id)
        .bind(settlement.invoice_id)
        .bind(&settlement.amount)
        .fetch_optional(&mut *tx)
        .await
        .map_err(|err| {
            let code = sqlstate_of(&err);
            tracing::warn!(sqlstate = %code, "Webhook idempotency insert failed");
            match code.as_str() {
                "23503" => WebhookStoreError::InvoiceNotFound,
                "22023" | "22P02" | "23514" => WebhookStoreError::InvalidInput,
                _ => WebhookStoreError::Unavailable,
            }
        })?;

        if inserted.is_none() {
            return Ok(SettlementOutcome::Duplicate);
        }

        let settlement_raw: String = sqlx::query_scalar(
            "SELECT public.record_rent_payment($1, $2::text::numeric, $3, $4)::text",
        )
        .bind(settlement.invoice_id)
        .bind(&settlement.amount)
        .bind(settlement.payment_method.as_deref())
        .bind(settlement.reference.as_deref())
        .fetch_one(&mut *tx)
        .await
        .map_err(|err| {
            let code = sqlstate_of(&err);
            tracing::warn!(sqlstate = %code, "record_rent_payment failed in webhook transaction");
            match code.as_str() {
                "P0002" => WebhookStoreError::InvoiceNotFound,
                "22023" | "22P02" => WebhookStoreError::InvalidInput,
                _ => WebhookStoreError::Unavailable,
            }
        })?;

        let settlement_json: Value = serde_json::from_str(&settlement_raw).map_err(|_| {
            tracing::warn!("Failed to parse record_rent_payment JSON response");
            WebhookStoreError::Unavailable
        })?;

        tx.commit().await.map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to commit webhook settlement transaction");
            WebhookStoreError::Unavailable
        })?;

        Ok(SettlementOutcome::Applied(settlement_json))
    }
}

#[derive(Debug, Deserialize)]
struct RawPaymentWebhook {
    #[serde(default)]
    provider: Option<String>,
    event_id: String,
    invoice_id: Uuid,
    amount: Value,
    #[serde(default)]
    payment_method: Option<String>,
    #[serde(default)]
    reference: Option<String>,
}

pub async fn handle_payment_webhook<W, S>(
    State(state): State<WorkerAppState<W, S>>,
    headers: HeaderMap,
    body: Bytes,
) -> (StatusCode, Json<Value>)
where
    W: WebhookSettlementStore + 'static,
    S: Send + Sync + 'static,
{
    let Some(secret) = state.config.webhook_secret.as_deref() else {
        return (
            StatusCode::SERVICE_UNAVAILABLE,
            Json(json!({ "error": "webhook_unconfigured" })),
        );
    };

    let Some(signature) = extract_single_header(&headers, &state.config.webhook_signature_header)
    else {
        return (
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "invalid_signature" })),
        );
    };

    if !verify_hmac_sha256(secret, &body, signature) {
        return (
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "invalid_signature" })),
        );
    }

    let raw: RawPaymentWebhook = match serde_json::from_slice(&body) {
        Ok(payload) => payload,
        Err(_) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": "invalid_payload" })),
            );
        }
    };

    let settlement = match validate_payload(raw) {
        Ok(settlement) => settlement,
        Err(_) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": "invalid_payload" })),
            );
        }
    };

    match state.webhook_store.settle_payment(&settlement).await {
        Ok(SettlementOutcome::Duplicate) => (
            StatusCode::OK,
            Json(json!({ "status": "ok", "duplicate": true })),
        ),
        Ok(SettlementOutcome::Applied(result)) => (
            StatusCode::OK,
            Json(json!({
                "status": "ok",
                "duplicate": false,
                "settlement": result,
            })),
        ),
        Err(WebhookStoreError::InvoiceNotFound) => (
            StatusCode::NOT_FOUND,
            Json(json!({ "error": "invoice_not_found" })),
        ),
        Err(WebhookStoreError::InvalidInput) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": "invalid_payload" })),
        ),
        Err(WebhookStoreError::Unavailable) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "error": "settlement_unavailable" })),
        ),
    }
}

pub fn verify_hmac_sha256(secret: &str, raw_body: &[u8], signature_hex: &str) -> bool {
    let Some(expected_tag) = decode_hmac_hex(signature_hex) else {
        return false;
    };
    let Ok(mut mac) = HmacSha256::new_from_slice(secret.as_bytes()) else {
        return false;
    };
    mac.update(raw_body);
    mac.verify_slice(&expected_tag).is_ok()
}

fn decode_hmac_hex(raw: &str) -> Option<[u8; 32]> {
    let bytes = raw.as_bytes();
    if bytes.len() != 64 || !bytes.is_ascii() {
        return None;
    }
    let mut out = [0_u8; 32];
    for (idx, chunk) in bytes.as_chunks::<2>().0.iter().enumerate() {
        let hi = hex_nibble(chunk[0])?;
        let lo = hex_nibble(chunk[1])?;
        out[idx] = (hi << 4) | lo;
    }
    Some(out)
}

fn hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn extract_single_header<'a>(headers: &'a HeaderMap, name: &str) -> Option<&'a str> {
    let header_name = HeaderName::from_bytes(name.as_bytes()).ok()?;
    let mut values = headers.get_all(header_name).iter();
    let first = values.next()?;
    if values.next().is_some() {
        return None;
    }
    first.to_str().ok()
}

fn validate_payload(raw: RawPaymentWebhook) -> Result<PaymentSettlement, &'static str> {
    let provider = match raw.provider {
        None => DEFAULT_WEBHOOK_PROVIDER.to_owned(),
        Some(value) => normalize_required(&value, MAX_PROVIDER_BYTES)?.to_ascii_lowercase(),
    };
    let event_id = normalize_required(&raw.event_id, MAX_EVENT_ID_BYTES)?;
    let amount = parse_positive_decimal(&raw.amount)?;
    let payment_method = normalize_optional(raw.payment_method, MAX_METHOD_BYTES)?;
    let reference = normalize_optional(raw.reference, MAX_REFERENCE_BYTES)?;

    Ok(PaymentSettlement {
        provider,
        event_id,
        invoice_id: raw.invoice_id,
        amount,
        payment_method,
        reference,
    })
}

fn normalize_required(value: &str, max_bytes: usize) -> Result<String, &'static str> {
    let trimmed = value.trim();
    if trimmed.is_empty() || trimmed.len() > max_bytes {
        return Err("invalid_text");
    }
    Ok(trimmed.to_owned())
}

fn normalize_optional(
    value: Option<String>,
    max_bytes: usize,
) -> Result<Option<String>, &'static str> {
    match value {
        None => Ok(None),
        Some(raw) => {
            let trimmed = raw.trim();
            if trimmed.is_empty() {
                Ok(None)
            } else if trimmed.len() > max_bytes {
                Err("text_too_long")
            } else {
                Ok(Some(trimmed.to_owned()))
            }
        }
    }
}

fn parse_positive_decimal(value: &Value) -> Result<String, &'static str> {
    let owned;
    let text = match value {
        Value::String(s) => s.trim(),
        Value::Number(n) => {
            owned = n.to_string();
            owned.as_str()
        }
        _ => return Err("invalid_amount"),
    };

    if text.is_empty() || text.len() > MAX_DECIMAL_LEN {
        return Err("invalid_amount");
    }

    let mut seen_dot = false;
    let mut seen_nonzero = false;
    let bytes = text.as_bytes();
    for (idx, &b) in bytes.iter().enumerate() {
        match b {
            b'0' => {}
            b'1'..=b'9' => seen_nonzero = true,
            b'.' if !seen_dot && idx > 0 && idx + 1 < bytes.len() => seen_dot = true,
            _ => return Err("invalid_amount"),
        }
    }

    if !seen_nonzero {
        return Err("non_positive_amount");
    }

    Ok(text.to_owned())
}

fn sqlstate_of(err: &sqlx::Error) -> String {
    err.as_database_error()
        .and_then(|db_err| db_err.code())
        .map(|code| code.into_owned())
        .unwrap_or_default()
}
