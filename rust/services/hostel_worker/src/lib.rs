pub mod cli;
pub mod push_dispatcher;
pub mod reports;
pub mod scheduler;
pub mod signing;
pub mod webhooks;

use std::sync::Arc;
use std::time::Duration;

use axum::extract::DefaultBodyLimit;
use axum::http::header::HeaderName;
use axum::http::StatusCode;
use axum::routing::{get, post};
use axum::{Json, Router};
use serde_json::{json, Value};
use thiserror::Error;

use crate::push_dispatcher::{
    OneSignalConfig, DEFAULT_BATCH_SIZE, DEFAULT_FALLBACK_POLL_INTERVAL, DEFAULT_ONESIGNAL_API_URL,
};
use crate::reports::{NoopReportsStore, ReportsStore};
use crate::signing::{
    OutpassSigningKey, ResidentIdProfile, SigningPersistOutcome, SigningQueueItem, SigningStore,
    SigningStoreError, SigningTerminalStatus, MAX_SIGN_BODY_BYTES,
};
use crate::webhooks::{
    PaymentSettlement, SettlementOutcome, WebhookSettlementStore, WebhookStoreError,
    DEFAULT_WEBHOOK_SIGNATURE_HEADER, MAX_WEBHOOK_BODY_BYTES,
};

pub const DEFAULT_PORT: u16 = 8080;

#[derive(Clone)]
pub struct WorkerConfig {
    pub database_url: String,
    pub port: u16,
    pub batch_size: usize,
    pub fallback_poll_interval: Duration,
    pub onesignal: Option<OneSignalConfig>,
    pub webhook_secret: Option<String>,
    pub webhook_signature_header: String,
    pub internal_secret: Option<String>,
    pub supabase_jwt_secret: Option<String>,
    pub signing_key: Option<OutpassSigningKey>,
}

impl std::fmt::Debug for WorkerConfig {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("WorkerConfig")
            .field("database_url", &"[REDACTED]")
            .field("port", &self.port)
            .field("batch_size", &self.batch_size)
            .field("fallback_poll_interval", &self.fallback_poll_interval)
            .field("onesignal_configured", &self.onesignal.is_some())
            .field("webhook_secret_configured", &self.webhook_secret.is_some())
            .field("webhook_signature_header", &self.webhook_signature_header)
            .field(
                "internal_secret_configured",
                &self.internal_secret.is_some(),
            )
            .field(
                "supabase_jwt_secret_configured",
                &self.supabase_jwt_secret.is_some(),
            )
            .field(
                "signing_kid",
                &self.signing_key.as_ref().map(OutpassSigningKey::kid),
            )
            .finish()
    }
}

#[derive(Debug, Error)]
pub enum ConfigError {
    #[error("DATABASE_URL must be set and non-empty")]
    MissingDatabaseUrl,
    #[error("PORT must be a valid integer between 1 and 65535")]
    InvalidPort,
    #[error("WEBHOOK_SIGNATURE_HEADER must be a valid HTTP header name")]
    InvalidWebhookSignatureHeader,
    #[error("OUTPASS_ED25519_KID and OUTPASS_ED25519_PRIVATE_KEY_B64 must both be set together")]
    IncompleteSigningKey,
    #[error("OUTPASS_ED25519_KID or OUTPASS_ED25519_PRIVATE_KEY_B64 is invalid")]
    InvalidSigningKey,
}

impl WorkerConfig {
    pub fn from_env() -> Result<Self, ConfigError> {
        Self::from_lookup(|key| std::env::var(key).ok())
    }

    pub fn from_lookup<F>(lookup: F) -> Result<Self, ConfigError>
    where
        F: Fn(&str) -> Option<String>,
    {
        let database_url = lookup("DATABASE_URL")
            .map(|v| v.trim().to_owned())
            .filter(|v| !v.is_empty())
            .ok_or(ConfigError::MissingDatabaseUrl)?;

        let port = match lookup("PORT").map(|v| v.trim().to_owned()) {
            None => DEFAULT_PORT,
            Some(raw) if raw.is_empty() => DEFAULT_PORT,
            Some(raw) => {
                let parsed: u16 = raw.parse().map_err(|_| ConfigError::InvalidPort)?;
                if parsed == 0 {
                    return Err(ConfigError::InvalidPort);
                }
                parsed
            }
        };

        let app_id = trim_non_empty(lookup("ONESIGNAL_APP_ID"));
        let api_key = trim_non_empty(lookup("ONESIGNAL_REST_API_KEY"));
        let api_url = trim_non_empty(lookup("ONESIGNAL_API_URL"))
            .unwrap_or_else(|| DEFAULT_ONESIGNAL_API_URL.to_owned());

        let onesignal = match (app_id, api_key) {
            (Some(app_id), Some(api_key)) => Some(OneSignalConfig {
                app_id,
                api_key,
                api_url,
            }),
            _ => None,
        };

        let webhook_secret = trim_non_empty(lookup("PAYMENT_WEBHOOK_SECRET"));
        let webhook_signature_header = trim_non_empty(lookup("WEBHOOK_SIGNATURE_HEADER"))
            .map(|v| v.to_ascii_lowercase())
            .unwrap_or_else(|| DEFAULT_WEBHOOK_SIGNATURE_HEADER.to_owned());
        HeaderName::from_bytes(webhook_signature_header.as_bytes())
            .map_err(|_| ConfigError::InvalidWebhookSignatureHeader)?;

        let internal_secret = trim_non_empty(lookup("WORKER_INTERNAL_SECRET"));
        let supabase_jwt_secret = trim_non_empty(lookup("SUPABASE_JWT_SECRET"));
        let signing_kid = trim_non_empty(lookup("OUTPASS_ED25519_KID"));
        let signing_seed_b64 = trim_non_empty(lookup("OUTPASS_ED25519_PRIVATE_KEY_B64"));
        let signing_key = match (signing_kid, signing_seed_b64) {
            (None, None) => None,
            (Some(kid), Some(seed_b64)) => Some(
                OutpassSigningKey::from_seed_b64(kid, &seed_b64)
                    .map_err(|_| ConfigError::InvalidSigningKey)?,
            ),
            _ => return Err(ConfigError::IncompleteSigningKey),
        };

        Ok(Self {
            database_url,
            port,
            batch_size: DEFAULT_BATCH_SIZE,
            fallback_poll_interval: DEFAULT_FALLBACK_POLL_INTERVAL,
            onesignal,
            webhook_secret,
            webhook_signature_header,
            internal_secret,
            supabase_jwt_secret,
            signing_key,
        })
    }
}

fn trim_non_empty(value: Option<String>) -> Option<String> {
    value.map(|v| v.trim().to_owned()).filter(|v| !v.is_empty())
}

pub struct WorkerAppState<W, S> {
    pub config: Arc<WorkerConfig>,
    pub webhook_store: Arc<W>,
    pub signing_store: Arc<S>,
    pub reports_store: Arc<dyn ReportsStore>,
}

impl<W, S> Clone for WorkerAppState<W, S> {
    fn clone(&self) -> Self {
        Self {
            config: Arc::clone(&self.config),
            webhook_store: Arc::clone(&self.webhook_store),
            signing_store: Arc::clone(&self.signing_store),
            reports_store: Arc::clone(&self.reports_store),
        }
    }
}

impl<W, S> WorkerAppState<W, S> {
    pub fn new(config: WorkerConfig, webhook_store: W, signing_store: S) -> Self {
        Self {
            config: Arc::new(config),
            webhook_store: Arc::new(webhook_store),
            signing_store: Arc::new(signing_store),
            reports_store: Arc::new(NoopReportsStore),
        }
    }

    pub fn with_reports_store<R: ReportsStore + 'static>(mut self, reports_store: R) -> Self {
        self.reports_store = Arc::new(reports_store);
        self
    }
}

struct NoopWebhookStore;

impl WebhookSettlementStore for NoopWebhookStore {
    async fn settle_payment(
        &self,
        _settlement: &PaymentSettlement,
    ) -> Result<SettlementOutcome, WebhookStoreError> {
        Err(WebhookStoreError::Unavailable)
    }
}

struct NoopSigningStore;

impl SigningStore for NoopSigningStore {
    async fn save_signed_outpass(
        &self,
        _outpass_id: uuid::Uuid,
        _student_id: uuid::Uuid,
        _qr_code_data: &str,
        _qr_signature: &str,
        _signed_kid: &str,
    ) -> Result<(), SigningStoreError> {
        Err(SigningStoreError::Unavailable)
    }

    async fn fetch_resident_id_profile(
        &self,
        _user_id: uuid::Uuid,
    ) -> Result<Option<ResidentIdProfile>, SigningStoreError> {
        Err(SigningStoreError::Unavailable)
    }

    async fn claim_pending_outpasses(
        &self,
        _batch_size: usize,
    ) -> Result<Vec<SigningQueueItem>, String> {
        Err("signing store unavailable".to_owned())
    }

    async fn complete_signed_outpass(
        &self,
        _queue_id: uuid::Uuid,
        _outpass_id: uuid::Uuid,
        _student_id: uuid::Uuid,
        _leased_until: chrono::DateTime<chrono::Utc>,
        _qr_code_data: &str,
        _qr_signature: &str,
        _signed_kid: &str,
    ) -> Result<SigningPersistOutcome, String> {
        Err("signing store unavailable".to_owned())
    }

    async fn mark_signing_terminal(
        &self,
        _queue_id: uuid::Uuid,
        _leased_until: chrono::DateTime<chrono::Utc>,
        _status: SigningTerminalStatus,
        _next_attempts: Option<i32>,
        _last_error: Option<&str>,
    ) -> Result<bool, String> {
        Err("signing store unavailable".to_owned())
    }

    async fn mark_signing_retry(
        &self,
        _queue_id: uuid::Uuid,
        _leased_until: chrono::DateTime<chrono::Utc>,
        _next_attempts: i32,
        _backoff: Duration,
        _last_error: &str,
    ) -> Result<bool, String> {
        Err("signing store unavailable".to_owned())
    }
}

pub fn app() -> Router {
    let config = WorkerConfig {
        database_url: String::new(),
        port: DEFAULT_PORT,
        batch_size: DEFAULT_BATCH_SIZE,
        fallback_poll_interval: DEFAULT_FALLBACK_POLL_INTERVAL,
        onesignal: None,
        webhook_secret: None,
        webhook_signature_header: DEFAULT_WEBHOOK_SIGNATURE_HEADER.to_owned(),
        internal_secret: None,
        supabase_jwt_secret: None,
        signing_key: None,
    };
    app_with_state(WorkerAppState::new(
        config,
        NoopWebhookStore,
        NoopSigningStore,
    ))
}

pub fn app_with_state<W, S>(state: WorkerAppState<W, S>) -> Router
where
    W: WebhookSettlementStore + 'static,
    S: SigningStore + 'static,
{
    let webhook_route = Router::new()
        .route(
            "/webhooks/payments",
            post(webhooks::handle_payment_webhook::<W, S>),
        )
        .layer(DefaultBodyLimit::max(MAX_WEBHOOK_BODY_BYTES));

    let sign_route = Router::new()
        .route(
            "/internal/outpasses/sign",
            post(signing::handle_sign_outpass::<W, S>),
        )
        .layer(DefaultBodyLimit::max(MAX_SIGN_BODY_BYTES));

    Router::new()
        .route("/healthz", get(healthz))
        .route(
            "/v1/resident/id-token",
            get(signing::handle_get_resident_id_token::<W, S>),
        )
        .route(
            "/v1/admin/ledger/export",
            get(reports::handle_export_ledger::<W, S>),
        )
        .merge(webhook_route)
        .merge(sign_route)
        .with_state(state)
}

async fn healthz() -> (StatusCode, Json<Value>) {
    (StatusCode::OK, Json(json!({ "status": "ok" })))
}
