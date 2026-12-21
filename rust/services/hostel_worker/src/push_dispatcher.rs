use std::future::Future;
use std::time::Duration;

use chrono::{DateTime, Utc};
use reqwest::header::{HeaderValue, AUTHORIZATION};
use reqwest::redirect::Policy;
use reqwest::StatusCode;
use serde::Serialize;
use sqlx::postgres::PgListener;
use sqlx::{PgPool, Row};
use thiserror::Error;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

pub const PUSH_OUTBOX_CHANNEL: &str = "push_outbox_wakeup";
pub const DEFAULT_ONESIGNAL_API_URL: &str = "https://api.onesignal.com/notifications";
pub const DEFAULT_BATCH_SIZE: usize = 10;
pub const DEFAULT_FALLBACK_POLL_INTERVAL: Duration = Duration::from_secs(30);
pub const DEFAULT_HTTP_TIMEOUT: Duration = Duration::from_secs(10);
pub const LEASE_SECONDS: i64 = 300;
pub const MAX_ATTEMPTS: i32 = 5;
pub const MAX_TITLE_BYTES: usize = 200;
pub const MAX_MESSAGE_BYTES: usize = 1_000;
pub const MAX_ERROR_BYTES: usize = 500;
const MAX_ERROR_BODY_READ_BYTES: usize = 4_096;
const INITIAL_RECONNECT_BACKOFF: Duration = Duration::from_secs(1);
const MAX_RECONNECT_BACKOFF: Duration = Duration::from_secs(30);
const INITIAL_RETRY_BACKOFF_SECS: u64 = 15;
const MAX_RETRY_BACKOFF_SECS: u64 = 960;

#[derive(Clone)]
pub struct OneSignalConfig {
    pub app_id: String,
    pub api_key: String,
    pub api_url: String,
}

impl std::fmt::Debug for OneSignalConfig {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("OneSignalConfig")
            .field("app_id", &self.app_id)
            .field("api_key", &"[REDACTED]")
            .field("api_url", &self.api_url)
            .finish()
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OutboxItem {
    pub id: Uuid,
    pub notification_id: Option<Uuid>,
    pub user_id: Option<Uuid>,
    pub title: Option<String>,
    pub message: Option<String>,
    pub attempts: i32,
    pub leased_until: DateTime<Utc>,
}

#[derive(Debug, Error)]
pub enum DispatcherError {
    #[error("failed to build HTTP client")]
    HttpClientBuild(#[source] reqwest::Error),
    #[error("outbox store error: {0}")]
    Store(String),
}

pub trait PushOutboxStore: Send + Sync {
    fn claim_batch(
        &self,
        batch_size: usize,
    ) -> impl Future<Output = Result<Vec<OutboxItem>, String>> + Send;

    fn mark_sent(
        &self,
        id: Uuid,
        leased_until: DateTime<Utc>,
    ) -> impl Future<Output = Result<bool, String>> + Send;

    fn mark_retry(
        &self,
        id: Uuid,
        leased_until: DateTime<Utc>,
        next_attempts: i32,
        backoff: Duration,
        last_error: &str,
    ) -> impl Future<Output = Result<bool, String>> + Send;

    fn mark_failed(
        &self,
        id: Uuid,
        leased_until: DateTime<Utc>,
        next_attempts: Option<i32>,
        last_error: &str,
    ) -> impl Future<Output = Result<bool, String>> + Send;
}

#[derive(Clone)]
pub struct PostgresOutboxStore {
    pool: PgPool,
}

impl PostgresOutboxStore {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl PushOutboxStore for PostgresOutboxStore {
    async fn claim_batch(&self, batch_size: usize) -> Result<Vec<OutboxItem>, String> {
        let limit = i64::try_from(batch_size).unwrap_or(i64::MAX).max(1);
        let mut tx = self
            .pool
            .begin()
            .await
            .map_err(|_| "begin claim transaction failed".to_owned())?;

        // Release DB locks immediately after leasing so HTTP calls never block Postgres.
        let rows = sqlx::query(
            "WITH claimed AS ( \
               SELECT id \
               FROM private.push_outbox \
               WHERE status = 'pending' \
                 AND next_attempt_at <= now() \
               ORDER BY next_attempt_at ASC, created_at ASC \
               LIMIT $1 \
               FOR UPDATE SKIP LOCKED \
             ) \
             UPDATE private.push_outbox o \
             SET next_attempt_at = now() + make_interval(secs => $2) \
             FROM claimed \
             WHERE o.id = claimed.id \
             RETURNING o.id, o.notification_id, o.user_id, o.title, o.message, o.attempts, o.next_attempt_at AS leased_until",
        )
        .bind(limit)
        .bind(LEASE_SECONDS as f64)
        .fetch_all(&mut *tx)
        .await
        .map_err(|err| {
            format!(
                "claim query failed: {}",
                err.as_database_error()
                    .and_then(|e| e.code())
                    .unwrap_or_default()
            )
        })?;

        tx.commit()
            .await
            .map_err(|_| "commit claim transaction failed".to_owned())?;

        let items = rows
            .into_iter()
            .map(|row| OutboxItem {
                id: row.get("id"),
                notification_id: row.get("notification_id"),
                user_id: row.get("user_id"),
                title: row.get("title"),
                message: row.get("message"),
                attempts: row.get("attempts"),
                leased_until: row.get("leased_until"),
            })
            .collect();

        Ok(items)
    }

    async fn mark_sent(&self, id: Uuid, leased_until: DateTime<Utc>) -> Result<bool, String> {
        let result = sqlx::query(
            "UPDATE private.push_outbox \
             SET status = 'sent', last_error = NULL \
             WHERE id = $1 \
               AND status = 'pending' \
               AND next_attempt_at = $2",
        )
        .bind(id)
        .bind(leased_until)
        .execute(&self.pool)
        .await
        .map_err(|err| {
            format!(
                "mark_sent failed: {}",
                err.as_database_error()
                    .and_then(|e| e.code())
                    .unwrap_or_default()
            )
        })?;
        Ok(result.rows_affected() == 1)
    }

    async fn mark_retry(
        &self,
        id: Uuid,
        leased_until: DateTime<Utc>,
        next_attempts: i32,
        backoff: Duration,
        last_error: &str,
    ) -> Result<bool, String> {
        let result = sqlx::query(
            "UPDATE private.push_outbox \
             SET status = 'pending', \
                 attempts = $3, \
                 next_attempt_at = now() + make_interval(secs => $4), \
                 last_error = $5 \
             WHERE id = $1 \
               AND status = 'pending' \
               AND next_attempt_at = $2",
        )
        .bind(id)
        .bind(leased_until)
        .bind(next_attempts)
        .bind(backoff.as_secs_f64())
        .bind(last_error)
        .execute(&self.pool)
        .await
        .map_err(|err| {
            format!(
                "mark_retry failed: {}",
                err.as_database_error()
                    .and_then(|e| e.code())
                    .unwrap_or_default()
            )
        })?;
        Ok(result.rows_affected() == 1)
    }

    async fn mark_failed(
        &self,
        id: Uuid,
        leased_until: DateTime<Utc>,
        next_attempts: Option<i32>,
        last_error: &str,
    ) -> Result<bool, String> {
        let result = sqlx::query(
            "UPDATE private.push_outbox \
             SET status = 'failed', \
                 attempts = COALESCE($3, attempts), \
                 last_error = $4 \
             WHERE id = $1 \
               AND status = 'pending' \
               AND next_attempt_at = $2",
        )
        .bind(id)
        .bind(leased_until)
        .bind(next_attempts)
        .bind(last_error)
        .execute(&self.pool)
        .await
        .map_err(|err| {
            format!(
                "mark_failed failed: {}",
                err.as_database_error()
                    .and_then(|e| e.code())
                    .unwrap_or_default()
            )
        })?;
        Ok(result.rows_affected() == 1)
    }
}

#[derive(Serialize)]
struct OneSignalPayload<'a> {
    app_id: &'a str,
    target_channel: &'static str,
    include_aliases: IncludeAliases<'a>,
    headings: LocalizedText<'a>,
    contents: LocalizedText<'a>,
}

#[derive(Serialize)]
struct IncludeAliases<'a> {
    external_id: [&'a str; 1],
}

#[derive(Serialize)]
struct LocalizedText<'a> {
    en: &'a str,
}

#[derive(Debug)]
enum DeliveryOutcome {
    Sent,
    Retryable { error: String },
    Permanent { error: String },
}

#[derive(Clone)]
pub struct PushDispatcher {
    onesignal: Option<OneSignalConfig>,
    client: reqwest::Client,
    batch_size: usize,
}

impl PushDispatcher {
    pub fn new(
        onesignal: Option<OneSignalConfig>,
        batch_size: usize,
    ) -> Result<Self, DispatcherError> {
        let client = reqwest::Client::builder()
            .timeout(DEFAULT_HTTP_TIMEOUT)
            .redirect(Policy::none())
            .build()
            .map_err(DispatcherError::HttpClientBuild)?;

        Ok(Self {
            onesignal,
            client,
            batch_size: batch_size.max(1),
        })
    }

    pub fn batch_size(&self) -> usize {
        self.batch_size
    }

    pub async fn drain_batch<S: PushOutboxStore>(
        &self,
        store: &S,
    ) -> Result<usize, DispatcherError> {
        self.drain_batch_with_shutdown(store, &CancellationToken::new())
            .await
    }

    pub async fn drain_batch_with_shutdown<S: PushOutboxStore>(
        &self,
        store: &S,
        shutdown: &CancellationToken,
    ) -> Result<usize, DispatcherError> {
        if shutdown.is_cancelled() {
            return Ok(0);
        }

        let items = store
            .claim_batch(self.batch_size)
            .await
            .map_err(DispatcherError::Store)?;
        let mut processed = 0;

        for item in items {
            if shutdown.is_cancelled() {
                break;
            }
            self.process_item(store, item).await?;
            processed += 1;
        }

        Ok(processed)
    }

    async fn process_item<S: PushOutboxStore>(
        &self,
        store: &S,
        item: OutboxItem,
    ) -> Result<(), DispatcherError> {
        let Some(config) = self.onesignal.as_ref() else {
            // DB CHECK constraint permits only 'pending' | 'sent' | 'failed'.
            tracing::warn!(
                outbox_id = %item.id,
                notification_id = ?item.notification_id,
                "OneSignal credentials unset; marking push outbox item failed"
            );
            let applied = store
                .mark_failed(item.id, item.leased_until, None, "onesignal_unconfigured")
                .await
                .map_err(DispatcherError::Store)?;
            if !applied {
                log_fenced_skip(&item, "failed");
            }
            return Ok(());
        };

        let Some((user_id, title, message)) = validate_and_truncate(&item) else {
            tracing::warn!(
                outbox_id = %item.id,
                notification_id = ?item.notification_id,
                "Push outbox item missing user_id, title, or message"
            );
            let applied = store
                .mark_failed(
                    item.id,
                    item.leased_until,
                    None,
                    "missing_target_or_content",
                )
                .await
                .map_err(DispatcherError::Store)?;
            if !applied {
                log_fenced_skip(&item, "failed");
            }
            return Ok(());
        };

        match self.send_onesignal(config, user_id, title, message).await {
            DeliveryOutcome::Sent => {
                let applied = store
                    .mark_sent(item.id, item.leased_until)
                    .await
                    .map_err(DispatcherError::Store)?;
                if !applied {
                    log_fenced_skip(&item, "sent");
                }
            }
            DeliveryOutcome::Permanent { error } => {
                let next_attempts = item.attempts.saturating_add(1);
                tracing::warn!(
                    outbox_id = %item.id,
                    notification_id = ?item.notification_id,
                    attempts = next_attempts,
                    error = %error,
                    "OneSignal permanent failure"
                );
                let applied = store
                    .mark_failed(item.id, item.leased_until, Some(next_attempts), &error)
                    .await
                    .map_err(DispatcherError::Store)?;
                if !applied {
                    log_fenced_skip(&item, "failed");
                }
            }
            DeliveryOutcome::Retryable { error } => {
                let next_attempts = item.attempts.saturating_add(1);
                if next_attempts >= MAX_ATTEMPTS {
                    tracing::warn!(
                        outbox_id = %item.id,
                        notification_id = ?item.notification_id,
                        attempts = next_attempts,
                        error = %error,
                        "OneSignal max attempts reached; marking failed"
                    );
                    let applied = store
                        .mark_failed(item.id, item.leased_until, Some(next_attempts), &error)
                        .await
                        .map_err(DispatcherError::Store)?;
                    if !applied {
                        log_fenced_skip(&item, "failed");
                    }
                } else {
                    let backoff = retry_backoff(next_attempts);
                    tracing::warn!(
                        outbox_id = %item.id,
                        notification_id = ?item.notification_id,
                        attempts = next_attempts,
                        backoff_secs = backoff.as_secs(),
                        error = %error,
                        "OneSignal transient failure; scheduled retry"
                    );
                    let applied = store
                        .mark_retry(item.id, item.leased_until, next_attempts, backoff, &error)
                        .await
                        .map_err(DispatcherError::Store)?;
                    if !applied {
                        log_fenced_skip(&item, "retry");
                    }
                }
            }
        }

        Ok(())
    }

    async fn send_onesignal(
        &self,
        config: &OneSignalConfig,
        user_id: Uuid,
        title: &str,
        message: &str,
    ) -> DeliveryOutcome {
        let user_id_str = user_id.to_string();
        let payload = OneSignalPayload {
            app_id: &config.app_id,
            target_channel: "push",
            include_aliases: IncludeAliases {
                external_id: [&user_id_str],
            },
            headings: LocalizedText { en: title },
            contents: LocalizedText { en: message },
        };

        let mut auth_header = match HeaderValue::from_str(&format!("Key {}", config.api_key)) {
            Ok(val) => val,
            Err(_) => {
                return DeliveryOutcome::Permanent {
                    error: "onesignal_invalid_auth_header".to_owned(),
                };
            }
        };
        auth_header.set_sensitive(true);

        let response = match self
            .client
            .post(&config.api_url)
            .header(AUTHORIZATION, auth_header)
            .json(&payload)
            .send()
            .await
        {
            Ok(resp) => resp,
            Err(err) => {
                let code = if err.is_timeout() {
                    "onesignal_timeout"
                } else if err.is_connect() {
                    "onesignal_connect_error"
                } else {
                    "onesignal_transport_error"
                };
                return DeliveryOutcome::Retryable {
                    error: code.to_owned(),
                };
            }
        };

        let status = response.status();
        if status.is_success() {
            return DeliveryOutcome::Sent;
        }

        let body_snippet = read_bounded_body(response).await;
        let raw_error = if body_snippet.is_empty() {
            format!("onesignal_http_{}", status.as_u16())
        } else {
            format!("onesignal_http_{}: {}", status.as_u16(), body_snippet)
        };
        let sanitized = redact_and_truncate(&raw_error, Some(&config.api_key), MAX_ERROR_BYTES);

        if is_retryable_status(status) {
            DeliveryOutcome::Retryable { error: sanitized }
        } else {
            DeliveryOutcome::Permanent { error: sanitized }
        }
    }
}

pub fn retry_backoff(next_attempts: i32) -> Duration {
    let exponent = u32::try_from(next_attempts.saturating_sub(1).max(0)).unwrap_or(0);
    let secs = INITIAL_RETRY_BACKOFF_SECS
        .saturating_mul(4_u64.saturating_pow(exponent))
        .min(MAX_RETRY_BACKOFF_SECS);
    Duration::from_secs(secs)
}

fn is_retryable_status(status: StatusCode) -> bool {
    status == StatusCode::REQUEST_TIMEOUT
        || status == StatusCode::TOO_MANY_REQUESTS
        || status.is_server_error()
        || status.is_redirection()
        || !status.is_client_error()
}

fn validate_and_truncate(item: &OutboxItem) -> Option<(Uuid, &str, &str)> {
    let user_id = item.user_id?;
    let title = item.title.as_deref()?.trim();
    let message = item.message.as_deref()?.trim();
    if title.is_empty() || message.is_empty() {
        return None;
    }
    Some((
        user_id,
        truncate_utf8(title, MAX_TITLE_BYTES),
        truncate_utf8(message, MAX_MESSAGE_BYTES),
    ))
}

pub(crate) fn truncate_utf8(input: &str, max_bytes: usize) -> &str {
    if input.len() <= max_bytes {
        return input;
    }
    &input[..input.floor_char_boundary(max_bytes)]
}

fn redact_and_truncate(raw: &str, secret: Option<&str>, max_bytes: usize) -> String {
    let replaced = match secret.filter(|s| !s.is_empty()) {
        Some(key) => raw.replace(key, "[REDACTED]"),
        None => raw.to_owned(),
    };
    let single_line: String = replaced
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect();
    let trimmed = single_line.trim();
    truncate_utf8(trimmed, max_bytes).to_owned()
}

async fn read_bounded_body(mut response: reqwest::Response) -> String {
    let mut buf = Vec::with_capacity(MAX_ERROR_BODY_READ_BYTES);
    while let Ok(Some(chunk)) = response.chunk().await {
        let remaining = MAX_ERROR_BODY_READ_BYTES.saturating_sub(buf.len());
        if remaining == 0 {
            break;
        }
        let take = remaining.min(chunk.len());
        buf.extend_from_slice(&chunk[..take]);
        if buf.len() >= MAX_ERROR_BODY_READ_BYTES {
            break;
        }
    }
    String::from_utf8_lossy(&buf).into_owned()
}

fn log_fenced_skip(item: &OutboxItem, attempted_outcome: &'static str) {
    tracing::warn!(
        outbox_id = %item.id,
        notification_id = ?item.notification_id,
        attempted_outcome,
        "Outbox lease expired or superseded; skipped fenced status update"
    );
}

pub async fn drain_backlog<S: PushOutboxStore>(
    dispatcher: &PushDispatcher,
    store: &S,
    shutdown: &CancellationToken,
) {
    loop {
        if shutdown.is_cancelled() {
            return;
        }
        match dispatcher.drain_batch_with_shutdown(store, shutdown).await {
            Ok(_) if shutdown.is_cancelled() => return,
            Ok(processed) if processed < dispatcher.batch_size() => return,
            Ok(_) => continue,
            Err(err) => {
                tracing::warn!(error = %err, "Failed draining push outbox batch");
                return;
            }
        }
    }
}

pub async fn run_listener_loop<S: PushOutboxStore>(
    db_url: String,
    store: S,
    dispatcher: PushDispatcher,
    fallback_interval: Duration,
    shutdown: CancellationToken,
) {
    let drain_shutdown = shutdown.clone();
    run_pg_notify_listener_loop(
        db_url,
        PUSH_OUTBOX_CHANNEL,
        fallback_interval,
        shutdown,
        || drain_backlog(&dispatcher, &store, &drain_shutdown),
    )
    .await;
}

pub(crate) async fn run_pg_notify_listener_loop<F, Fut>(
    db_url: String,
    channel: &'static str,
    fallback_interval: Duration,
    shutdown: CancellationToken,
    mut drain: F,
) where
    F: FnMut() -> Fut,
    Fut: Future<Output = ()>,
{
    let mut reconnect_backoff = INITIAL_RECONNECT_BACKOFF;
    let mut ticker = tokio::time::interval(fallback_interval);
    ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

    // Drain any items already queued before starting the listener stream.
    drain().await;

    while !shutdown.is_cancelled() {
        let listener_res = tokio::select! {
            biased;
            _ = shutdown.cancelled() => return,
            res = connect_listener(&db_url, channel) => res,
        };
        let mut listener = match listener_res {
            Ok(listener) => {
                reconnect_backoff = INITIAL_RECONNECT_BACKOFF;
                tracing::info!(channel, "Connected PgListener");
                drain().await;
                listener
            }
            Err(()) => {
                tracing::warn!(
                    channel,
                    backoff_secs = reconnect_backoff.as_secs(),
                    "PgListener connect failed; retrying after backoff"
                );
                tokio::select! {
                    biased;
                    _ = shutdown.cancelled() => return,
                    _ = ticker.tick() => {
                        drain().await;
                    }
                    _ = tokio::time::sleep(reconnect_backoff) => {}
                }
                reconnect_backoff = (reconnect_backoff * 2).min(MAX_RECONNECT_BACKOFF);
                continue;
            }
        };

        loop {
            tokio::select! {
                biased;
                _ = shutdown.cancelled() => return,
                _ = ticker.tick() => {
                    drain().await;
                }
                notification = listener.recv() => {
                    match notification {
                        Ok(_) => {
                            drain().await;
                        }
                        Err(_) => {
                            tracing::warn!(
                                channel,
                                "PgListener stream interrupted; reconnecting"
                            );
                            break;
                        }
                    }
                }
            }
        }
    }
}

async fn connect_listener(db_url: &str, channel: &str) -> Result<PgListener, ()> {
    let mut listener = PgListener::connect(db_url).await.map_err(|_| ())?;
    listener.listen(channel).await.map_err(|_| ())?;
    Ok(listener)
}
