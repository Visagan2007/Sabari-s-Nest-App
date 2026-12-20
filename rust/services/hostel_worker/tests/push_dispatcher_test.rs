use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use axum::body::Body;
use axum::http::{Request, StatusCode};
use chrono::{DateTime, Utc};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use tower::ServiceExt;
use uuid::Uuid;
use wiremock::matchers::{header, method, path};
use wiremock::{Mock, MockServer, ResponseTemplate};

use hostel_worker::push_dispatcher::{
    run_listener_loop, OneSignalConfig, OutboxItem, PostgresOutboxStore, PushDispatcher,
    PushOutboxStore, DEFAULT_BATCH_SIZE, DEFAULT_HTTP_TIMEOUT, LEASE_SECONDS, MAX_ATTEMPTS,
    MAX_ERROR_BYTES, MAX_MESSAGE_BYTES, MAX_TITLE_BYTES, PUSH_OUTBOX_CHANNEL,
};
use hostel_worker::{app, WorkerConfig};

#[derive(Debug, Clone, PartialEq, Eq)]
enum RecordedOutcome {
    Sent,
    Retry {
        next_attempts: i32,
        backoff: Duration,
        last_error: String,
    },
    Failed {
        next_attempts: Option<i32>,
        last_error: String,
    },
}

#[derive(Clone, Default)]
struct MockOutboxStore {
    state: Arc<Mutex<MockState>>,
}

#[derive(Default)]
struct MockState {
    pending: Vec<OutboxItem>,
    active_leases: HashMap<Uuid, DateTime<Utc>>,
    outcomes: HashMap<Uuid, RecordedOutcome>,
}

impl MockOutboxStore {
    fn with_items(items: Vec<OutboxItem>) -> Self {
        Self {
            state: Arc::new(Mutex::new(MockState {
                pending: items,
                active_leases: HashMap::new(),
                outcomes: HashMap::new(),
            })),
        }
    }

    fn outcome(&self, id: Uuid) -> Option<RecordedOutcome> {
        self.state.lock().unwrap().outcomes.get(&id).cloned()
    }

    fn override_lease(&self, id: Uuid, new_lease: DateTime<Utc>) {
        self.state
            .lock()
            .unwrap()
            .active_leases
            .insert(id, new_lease);
    }

    fn force_sent(&self, id: Uuid) {
        let mut guard = self.state.lock().unwrap();
        guard.active_leases.remove(&id);
        guard.outcomes.insert(id, RecordedOutcome::Sent);
    }
}

impl PushOutboxStore for MockOutboxStore {
    async fn claim_batch(&self, batch_size: usize) -> Result<Vec<OutboxItem>, String> {
        let mut guard = self.state.lock().unwrap();
        let take = batch_size.min(guard.pending.len());
        let claimed: Vec<OutboxItem> = guard.pending.drain(..take).collect();
        for item in &claimed {
            guard.active_leases.insert(item.id, item.leased_until);
        }
        Ok(claimed)
    }

    async fn mark_sent(&self, id: Uuid, leased_until: DateTime<Utc>) -> Result<bool, String> {
        let mut guard = self.state.lock().unwrap();
        if guard.active_leases.get(&id) != Some(&leased_until) {
            return Ok(false);
        }
        guard.active_leases.remove(&id);
        guard.outcomes.insert(id, RecordedOutcome::Sent);
        Ok(true)
    }

    async fn mark_retry(
        &self,
        id: Uuid,
        leased_until: DateTime<Utc>,
        next_attempts: i32,
        backoff: Duration,
        last_error: &str,
    ) -> Result<bool, String> {
        let mut guard = self.state.lock().unwrap();
        if guard.active_leases.get(&id) != Some(&leased_until) {
            return Ok(false);
        }
        guard.active_leases.remove(&id);
        guard.outcomes.insert(
            id,
            RecordedOutcome::Retry {
                next_attempts,
                backoff,
                last_error: last_error.to_owned(),
            },
        );
        Ok(true)
    }

    async fn mark_failed(
        &self,
        id: Uuid,
        leased_until: DateTime<Utc>,
        next_attempts: Option<i32>,
        last_error: &str,
    ) -> Result<bool, String> {
        let mut guard = self.state.lock().unwrap();
        if guard.active_leases.get(&id) != Some(&leased_until) {
            return Ok(false);
        }
        guard.active_leases.remove(&id);
        guard.outcomes.insert(
            id,
            RecordedOutcome::Failed {
                next_attempts,
                last_error: last_error.to_owned(),
            },
        );
        Ok(true)
    }
}

fn sample_item(attempts: i32) -> OutboxItem {
    OutboxItem {
        id: Uuid::new_v4(),
        notification_id: Some(Uuid::new_v4()),
        user_id: Some(Uuid::new_v4()),
        title: Some("Outpass Approved".to_owned()),
        message: Some("Your weekend outpass is ready.".to_owned()),
        attempts,
        leased_until: Utc::now() + chrono::Duration::seconds(LEASE_SECONDS),
    }
}

fn test_onesignal(mock_server: &MockServer) -> OneSignalConfig {
    OneSignalConfig {
        app_id: "test-app-id".to_owned(),
        api_key: "test-secret-api-key".to_owned(),
        api_url: format!("{}/notifications", mock_server.uri()),
    }
}

#[tokio::test]
async fn healthz_returns_ok_json() {
    let response = app()
        .oneshot(
            Request::builder()
                .uri("/healthz")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();

    assert_eq!(response.status(), StatusCode::OK);
    let content_type = response
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .unwrap_or_default();
    assert!(content_type.contains("application/json"));

    let body = response.into_body().collect().await.unwrap().to_bytes();
    let parsed: Value = serde_json::from_slice(&body).unwrap();
    assert_eq!(parsed, json!({ "status": "ok" }));
}

#[test]
fn config_requires_non_blank_database_url_and_redacts_secrets() {
    let empty_env = HashMap::<&str, &str>::new();
    assert!(WorkerConfig::from_lookup(|k| empty_env.get(k).map(|v| (*v).to_owned())).is_err());

    let blank_env = HashMap::from([("DATABASE_URL", "   ")]);
    assert!(WorkerConfig::from_lookup(|k| blank_env.get(k).map(|v| (*v).to_owned())).is_err());

    let valid_min = HashMap::from([
        ("DATABASE_URL", "postgres://user:supersecret@localhost/db"),
        ("ONESIGNAL_REST_API_KEY", "   "),
        ("ONESIGNAL_APP_ID", "app-123"),
    ]);
    let cfg = WorkerConfig::from_lookup(|k| valid_min.get(k).map(|v| (*v).to_owned())).unwrap();
    assert_eq!(cfg.port, 8080);
    assert!(cfg.onesignal.is_none());
    let dbg = format!("{cfg:?}");
    assert!(!dbg.contains("supersecret"));

    let valid_full = HashMap::from([
        ("DATABASE_URL", "postgres://user:supersecret@localhost/db"),
        ("PORT", "9091"),
        ("ONESIGNAL_APP_ID", "app-123"),
        ("ONESIGNAL_REST_API_KEY", "os_v2_secret_key"),
    ]);
    let cfg_full =
        WorkerConfig::from_lookup(|k| valid_full.get(k).map(|v| (*v).to_owned())).unwrap();
    assert_eq!(cfg_full.port, 9091);
    let os = cfg_full.onesignal.as_ref().unwrap();
    assert_eq!(os.api_url, "https://api.onesignal.com/notifications");
    let dbg_full = format!("{cfg_full:?}");
    assert!(!dbg_full.contains("os_v2_secret_key"));
    assert!(!dbg_full.contains("supersecret"));
}

#[tokio::test]
async fn drain_sends_exact_onesignal_payload_and_marks_sent() {
    let server = MockServer::start().await;
    let item = sample_item(0);
    let user_id_str = item.user_id.unwrap().to_string();

    Mock::given(method("POST"))
        .and(path("/notifications"))
        .and(header("authorization", "Key test-secret-api-key"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({ "id": "os-msg-1" })))
        .expect(1)
        .mount(&server)
        .await;

    let store = MockOutboxStore::with_items(vec![item.clone()]);
    let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

    let claimed = dispatcher.drain_batch(&store).await.unwrap();
    assert_eq!(claimed, 1);
    assert_eq!(store.outcome(item.id), Some(RecordedOutcome::Sent));

    let requests = server.received_requests().await.unwrap();
    assert_eq!(requests.len(), 1);
    let body: Value = serde_json::from_slice(&requests[0].body).unwrap();
    assert_eq!(
        body,
        json!({
            "app_id": "test-app-id",
            "target_channel": "push",
            "include_aliases": { "external_id": [user_id_str] },
            "headings": { "en": "Outpass Approved" },
            "contents": { "en": "Your weekend outpass is ready." }
        })
    );
}

#[tokio::test]
async fn drain_retries_on_503_with_exponential_backoff() {
    let expected_backoffs = [
        (0, Duration::from_secs(15)),
        (1, Duration::from_secs(60)),
        (2, Duration::from_secs(240)),
        (3, Duration::from_secs(960)),
    ];

    for (initial_attempts, expected_backoff) in expected_backoffs {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/notifications"))
            .respond_with(ResponseTemplate::new(503).set_body_string("temporarily unavailable"))
            .expect(1)
            .mount(&server)
            .await;

        let item = sample_item(initial_attempts);
        let store = MockOutboxStore::with_items(vec![item.clone()]);
        let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

        dispatcher.drain_batch(&store).await.unwrap();

        match store.outcome(item.id) {
            Some(RecordedOutcome::Retry {
                next_attempts,
                backoff,
                last_error,
            }) => {
                assert_eq!(next_attempts, initial_attempts + 1);
                assert_eq!(backoff, expected_backoff);
                assert!(last_error.contains("503"));
            }
            other => panic!("expected Retry for attempt {initial_attempts}, got {other:?}"),
        }
    }
}

#[tokio::test]
async fn drain_retries_on_429_and_408() {
    for status in [429_u16, 408_u16] {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/notifications"))
            .respond_with(ResponseTemplate::new(status).set_body_string("slow down"))
            .expect(1)
            .mount(&server)
            .await;

        let item = sample_item(0);
        let store = MockOutboxStore::with_items(vec![item.clone()]);
        let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

        dispatcher.drain_batch(&store).await.unwrap();

        match store.outcome(item.id) {
            Some(RecordedOutcome::Retry {
                next_attempts,
                backoff,
                last_error,
            }) => {
                assert_eq!(next_attempts, 1);
                assert_eq!(backoff, Duration::from_secs(15));
                assert!(last_error.contains(&status.to_string()));
            }
            other => panic!("expected Retry for HTTP {status}, got {other:?}"),
        }
    }
}

#[tokio::test]
async fn drain_marks_failed_on_5th_retryable_attempt() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/notifications"))
        .respond_with(ResponseTemplate::new(503).set_body_string("still down"))
        .expect(1)
        .mount(&server)
        .await;

    let item = sample_item(MAX_ATTEMPTS - 1);
    let store = MockOutboxStore::with_items(vec![item.clone()]);
    let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

    dispatcher.drain_batch(&store).await.unwrap();

    match store.outcome(item.id) {
        Some(RecordedOutcome::Failed {
            next_attempts,
            last_error,
        }) => {
            assert_eq!(next_attempts, Some(MAX_ATTEMPTS));
            assert!(last_error.contains("503"));
        }
        other => panic!("expected terminal Failed on 5th attempt, got {other:?}"),
    }
}

#[tokio::test]
async fn drain_marks_failed_permanently_on_4xx_and_redacts_api_key_and_truncates_error() {
    for status in [400_u16, 401_u16, 403_u16, 404_u16, 422_u16] {
        let server = MockServer::start().await;
        let leaked_body = format!(
            "invalid request echoed test-secret-api-key {}",
            "😀".repeat(250)
        );
        Mock::given(method("POST"))
            .and(path("/notifications"))
            .respond_with(ResponseTemplate::new(status).set_body_string(leaked_body))
            .expect(1)
            .mount(&server)
            .await;

        let item = sample_item(0);
        let store = MockOutboxStore::with_items(vec![item.clone()]);
        let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

        dispatcher.drain_batch(&store).await.unwrap();

        match store.outcome(item.id) {
            Some(RecordedOutcome::Failed {
                next_attempts,
                last_error,
            }) => {
                assert_eq!(next_attempts, Some(1));
                assert!(last_error.contains(&status.to_string()));
                assert!(!last_error.contains("test-secret-api-key"));
                assert!(last_error.contains("[REDACTED]"));
                assert!(last_error.len() <= MAX_ERROR_BYTES);
            }
            other => panic!("expected permanent Failed for HTTP {status}, got {other:?}"),
        }
    }
}

#[tokio::test]
async fn drain_marks_failed_when_onesignal_unconfigured() {
    let item = sample_item(0);
    let store = MockOutboxStore::with_items(vec![item.clone()]);
    let dispatcher = PushDispatcher::new(None, 10).unwrap();

    let claimed = dispatcher.drain_batch(&store).await.unwrap();
    assert_eq!(claimed, 1);
    assert_eq!(
        store.outcome(item.id),
        Some(RecordedOutcome::Failed {
            next_attempts: None,
            last_error: "onesignal_unconfigured".to_owned(),
        })
    );
}

#[tokio::test]
async fn drain_marks_failed_when_target_or_content_missing() {
    let server = MockServer::start().await;
    let items = vec![
        OutboxItem {
            user_id: None,
            ..sample_item(0)
        },
        OutboxItem {
            title: None,
            ..sample_item(0)
        },
        OutboxItem {
            title: Some("   ".to_owned()),
            ..sample_item(0)
        },
        OutboxItem {
            message: Some(String::new()),
            ..sample_item(0)
        },
    ];
    let ids: Vec<Uuid> = items.iter().map(|i| i.id).collect();
    let store = MockOutboxStore::with_items(items);
    let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

    dispatcher.drain_batch(&store).await.unwrap();

    for id in ids {
        assert_eq!(
            store.outcome(id),
            Some(RecordedOutcome::Failed {
                next_attempts: None,
                last_error: "missing_target_or_content".to_owned(),
            })
        );
    }
    assert!(server.received_requests().await.unwrap().is_empty());
}

#[tokio::test]
async fn drain_truncates_title_and_message_on_utf8_char_boundaries() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/notifications"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({ "id": "os-utf8" })))
        .expect(1)
        .mount(&server)
        .await;

    let title = format!("{}😀extra", "a".repeat(MAX_TITLE_BYTES - 2));
    let message = format!("{}😀extra", "b".repeat(MAX_MESSAGE_BYTES - 2));
    let item = OutboxItem {
        title: Some(title),
        message: Some(message),
        ..sample_item(0)
    };
    let store = MockOutboxStore::with_items(vec![item.clone()]);
    let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

    dispatcher.drain_batch(&store).await.unwrap();
    assert_eq!(store.outcome(item.id), Some(RecordedOutcome::Sent));

    let requests = server.received_requests().await.unwrap();
    let body: Value = serde_json::from_slice(&requests[0].body).unwrap();
    let sent_title = body["headings"]["en"].as_str().unwrap();
    let sent_message = body["contents"]["en"].as_str().unwrap();
    assert_eq!(sent_title.len(), MAX_TITLE_BYTES - 2);
    assert_eq!(sent_message.len(), MAX_MESSAGE_BYTES - 2);
    assert!(sent_title.chars().all(|c| c == 'a'));
    assert!(sent_message.chars().all(|c| c == 'b'));
}

#[tokio::test]
async fn drain_does_not_follow_redirects() {
    let redirect_target = MockServer::start().await;
    Mock::given(method("POST"))
        .respond_with(ResponseTemplate::new(200))
        .expect(0)
        .mount(&redirect_target)
        .await;

    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/notifications"))
        .respond_with(ResponseTemplate::new(302).insert_header(
            "location",
            format!("{}/notifications", redirect_target.uri()),
        ))
        .expect(1)
        .mount(&server)
        .await;

    let item = sample_item(0);
    let store = MockOutboxStore::with_items(vec![item.clone()]);
    let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

    dispatcher.drain_batch(&store).await.unwrap();

    match store.outcome(item.id) {
        Some(RecordedOutcome::Retry {
            next_attempts,
            last_error,
            ..
        }) => {
            assert_eq!(next_attempts, 1);
            assert!(last_error.contains("302"));
        }
        other => panic!("expected Retry on 302 without following redirect, got {other:?}"),
    }
    assert!(redirect_target
        .received_requests()
        .await
        .unwrap()
        .is_empty());
}

#[tokio::test]
async fn drain_retries_on_transport_error_without_leaking_url() {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = listener.local_addr().unwrap();
    drop(listener);
    let url = format!("http://{addr}/notifications");
    let server_host = addr.to_string();

    let item = sample_item(0);
    let store = MockOutboxStore::with_items(vec![item.clone()]);
    let dispatcher = PushDispatcher::new(
        Some(OneSignalConfig {
            app_id: "test-app-id".to_owned(),
            api_key: "test-secret-api-key".to_owned(),
            api_url: url,
        }),
        10,
    )
    .unwrap();

    dispatcher.drain_batch(&store).await.unwrap();

    match store.outcome(item.id) {
        Some(RecordedOutcome::Retry {
            next_attempts,
            backoff,
            last_error,
        }) => {
            assert_eq!(next_attempts, 1);
            assert_eq!(backoff, Duration::from_secs(15));
            assert!(!last_error.contains(&server_host));
            assert!(last_error.starts_with("onesignal_"));
        }
        other => panic!("expected Retry on transport error, got {other:?}"),
    }
}

#[test]
fn lease_duration_exceeds_sequential_batch_worst_case_by_3x() {
    let worst_case_secs = (DEFAULT_BATCH_SIZE as i64) * (DEFAULT_HTTP_TIMEOUT.as_secs() as i64);
    assert!(
        LEASE_SECONDS >= worst_case_secs * 3,
        "LEASE_SECONDS ({LEASE_SECONDS}s) must be >= 3x worst-case batch runtime ({worst_case_secs}s)"
    );
}

#[tokio::test]
async fn fenced_store_prevents_stale_worker_from_overwriting_sent_or_new_lease() {
    let item_sent = sample_item(0);
    let item_renewed = sample_item(0);
    let stale_lease_sent = item_sent.leased_until;
    let stale_lease_renewed = item_renewed.leased_until;
    let store = MockOutboxStore::with_items(vec![item_sent.clone(), item_renewed.clone()]);
    let _claimed = store.claim_batch(10).await.unwrap();

    // Worker 2 supersedes both items before Worker 1 writes back.
    store.force_sent(item_sent.id);
    let new_lease = Utc::now() + chrono::Duration::seconds(LEASE_SECONDS + 120);
    store.override_lease(item_renewed.id, new_lease);

    assert!(!store
        .mark_retry(
            item_sent.id,
            stale_lease_sent,
            1,
            Duration::from_secs(15),
            "onesignal_http_503"
        )
        .await
        .unwrap());
    assert!(!store
        .mark_failed(
            item_sent.id,
            stale_lease_sent,
            Some(1),
            "onesignal_http_400"
        )
        .await
        .unwrap());
    assert_eq!(store.outcome(item_sent.id), Some(RecordedOutcome::Sent));

    assert!(!store
        .mark_retry(
            item_renewed.id,
            stale_lease_renewed,
            1,
            Duration::from_secs(15),
            "onesignal_http_503"
        )
        .await
        .unwrap());
    assert_eq!(store.outcome(item_renewed.id), None);
    assert!(store.mark_sent(item_renewed.id, new_lease).await.unwrap());
    assert_eq!(store.outcome(item_renewed.id), Some(RecordedOutcome::Sent));
}

#[tokio::test]
async fn drain_batch_with_shutdown_stops_before_remaining_items() {
    struct CancelAfterFirstRespond {
        shutdown: tokio_util::sync::CancellationToken,
    }

    impl wiremock::Respond for CancelAfterFirstRespond {
        fn respond(&self, _request: &wiremock::Request) -> ResponseTemplate {
            self.shutdown.cancel();
            ResponseTemplate::new(200).set_body_json(json!({ "id": "first-ok" }))
        }
    }

    let shutdown = tokio_util::sync::CancellationToken::new();
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/notifications"))
        .respond_with(CancelAfterFirstRespond {
            shutdown: shutdown.clone(),
        })
        .expect(1)
        .mount(&server)
        .await;

    let item_one = sample_item(0);
    let item_two = sample_item(0);
    let store = MockOutboxStore::with_items(vec![item_one.clone(), item_two.clone()]);
    let dispatcher = PushDispatcher::new(Some(test_onesignal(&server)), 10).unwrap();

    let processed = dispatcher
        .drain_batch_with_shutdown(&store, &shutdown)
        .await
        .unwrap();
    assert_eq!(processed, 1);
    assert_eq!(store.outcome(item_one.id), Some(RecordedOutcome::Sent));
    assert_eq!(store.outcome(item_two.id), None);
    assert_eq!(server.received_requests().await.unwrap().len(), 1);
}

#[tokio::test]
async fn run_listener_loop_cancels_promptly_during_hung_reconnect() {
    // Accept TCP connections and hold them open without speaking Postgres wire protocol,
    // simulating a hung/blackholed Postgres connect handshake.
    let blackhole = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = blackhole.local_addr().unwrap();
    let accept_task = tokio::spawn(async move {
        let mut sockets = Vec::new();
        while let Ok((sock, _)) = blackhole.accept().await {
            sockets.push(sock);
        }
    });

    let shutdown = tokio_util::sync::CancellationToken::new();
    let store = MockOutboxStore::default();
    let dispatcher = PushDispatcher::new(None, 10).unwrap();
    let db_url = format!("postgres://postgres@{addr}/postgres");

    let loop_handle = tokio::spawn(run_listener_loop(
        db_url,
        store,
        dispatcher,
        Duration::from_secs(60),
        shutdown.clone(),
    ));

    tokio::time::sleep(Duration::from_millis(200)).await;
    let cancel_started = tokio::time::Instant::now();
    shutdown.cancel();

    tokio::time::timeout(Duration::from_secs(1), loop_handle)
        .await
        .expect("run_listener_loop must cancel promptly during hung connect_listener")
        .expect("listener task must not panic");
    assert!(cancel_started.elapsed() < Duration::from_secs(1));

    accept_task.abort();
}

#[tokio::test]
async fn postgres_outbox_store_end_to_end_when_test_db_url_set() {
    let Ok(db_url) = std::env::var("TEST_DATABASE_URL") else {
        eprintln!("skipping postgres_outbox_store_end_to_end_when_test_db_url_set: TEST_DATABASE_URL unset");
        return;
    };

    let pool = sqlx::postgres::PgPoolOptions::new()
        .max_connections(4)
        .connect(&db_url)
        .await
        .expect("connect TEST_DATABASE_URL");

    let mut listener = sqlx::postgres::PgListener::connect(&db_url)
        .await
        .expect("connect PgListener");
    listener
        .listen(PUSH_OUTBOX_CHANNEL)
        .await
        .expect("listen push_outbox_wakeup");

    let user_id = Uuid::new_v4();
    sqlx::query("INSERT INTO auth.users (id, email) VALUES ($1, $2) ON CONFLICT (id) DO NOTHING")
        .bind(user_id)
        .bind(format!("worker-test-{user_id}@example.test"))
        .execute(&pool)
        .await
        .expect("insert auth.users");

    let notif_sent: Uuid = sqlx::query_scalar(
        "INSERT INTO public.notifications (user_id, title, message) VALUES ($1, $2, $3) RETURNING id",
    )
    .bind(user_id)
    .bind("Rent Confirmed")
    .bind("Payment received.")
    .fetch_one(&pool)
    .await
    .expect("insert notification 1");

    // Trigger emits NOTIFY push_outbox_wakeup with notification UUID.
    let pg_note = tokio::time::timeout(Duration::from_secs(5), listener.recv())
        .await
        .expect("receive wakeup in time")
        .expect("wakeup ok");
    assert_eq!(pg_note.channel(), PUSH_OUTBOX_CHANNEL);
    assert_eq!(pg_note.payload(), notif_sent.to_string());

    let store = PostgresOutboxStore::new(pool.clone());

    // First claim acquires a ~300s lease; a second claim immediately sees 0 due rows.
    let claimed = store.claim_batch(10).await.expect("claim batch");
    let leased_sent = claimed
        .iter()
        .find(|r| r.notification_id == Some(notif_sent))
        .expect("claimed notif_sent");
    assert!(
        leased_sent.leased_until > Utc::now() + chrono::Duration::seconds(LEASE_SECONDS - 10),
        "lease should extend ~{LEASE_SECONDS}s ahead"
    );
    let claimed_again = store.claim_batch(10).await.expect("second claim");
    assert!(
        !claimed_again
            .iter()
            .any(|r| r.notification_id == Some(notif_sent)),
        "leased row must not be double-claimed"
    );

    // Stale lease fencing: if another worker supersedes next_attempt_at, stale writes return Ok(false)
    // and leave the row untouched.
    let stale_lease = leased_sent.leased_until;
    sqlx::query(
        "UPDATE private.push_outbox SET next_attempt_at = now() + interval '10 minutes' WHERE id = $1",
    )
    .bind(leased_sent.id)
    .execute(&pool)
    .await
    .expect("simulate lease takeover");

    assert!(!store
        .mark_sent(leased_sent.id, stale_lease)
        .await
        .expect("stale mark_sent"));
    assert!(!store
        .mark_retry(
            leased_sent.id,
            stale_lease,
            1,
            Duration::from_secs(15),
            "stale_503"
        )
        .await
        .expect("stale mark_retry"));
    assert!(!store
        .mark_failed(leased_sent.id, stale_lease, Some(1), "stale_400")
        .await
        .expect("stale mark_failed"));

    let still_pending: (String, i32, Option<String>) = sqlx::query_as(
        "SELECT status, attempts, last_error FROM private.push_outbox WHERE id = $1",
    )
    .bind(leased_sent.id)
    .fetch_one(&pool)
    .await
    .expect("verify unfenced row preserved");
    assert_eq!(still_pending, ("pending".to_owned(), 0, None));

    // Release lease by resetting next_attempt_at so drain_batch handles it end-to-end via wiremock.
    sqlx::query("UPDATE private.push_outbox SET next_attempt_at = now() - interval '1 second' WHERE notification_id = $1")
        .bind(notif_sent)
        .execute(&pool)
        .await
        .expect("reset lease");

    let server_ok = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/notifications"))
        .and(header("authorization", "Key test-secret-api-key"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({ "id": "ok-1" })))
        .expect(1)
        .mount(&server_ok)
        .await;

    let dispatcher_ok = PushDispatcher::new(Some(test_onesignal(&server_ok)), 10).unwrap();
    dispatcher_ok.drain_batch(&store).await.expect("drain ok");

    let row_ok: (String, i32, Option<String>) = sqlx::query_as(
        "SELECT status, attempts, last_error FROM private.push_outbox WHERE notification_id = $1",
    )
    .bind(notif_sent)
    .fetch_one(&pool)
    .await
    .expect("fetch sent row");
    assert_eq!(row_ok, ("sent".to_owned(), 0, None));

    let sent_ts: DateTime<Utc> = sqlx::query_scalar(
        "SELECT next_attempt_at FROM private.push_outbox WHERE notification_id = $1",
    )
    .bind(notif_sent)
    .fetch_one(&pool)
    .await
    .expect("fetch sent next_attempt_at");
    assert!(!store
        .mark_retry(
            leased_sent.id,
            sent_ts,
            1,
            Duration::from_secs(15),
            "should_not_overwrite_sent"
        )
        .await
        .expect("fenced mark_retry on sent row"));
    assert!(!store
        .mark_failed(
            leased_sent.id,
            sent_ts,
            Some(1),
            "should_not_overwrite_sent"
        )
        .await
        .expect("fenced mark_failed on sent row"));

    // Retryable 503 updates attempts = 1, keeps 'pending', and pushes next_attempt_at forward.
    let notif_retry: Uuid = sqlx::query_scalar(
        "INSERT INTO public.notifications (user_id, title, message) VALUES ($1, $2, $3) RETURNING id",
    )
    .bind(user_id)
    .bind("Retry Test")
    .bind("Should back off.")
    .fetch_one(&pool)
    .await
    .expect("insert notification 2");

    let server_503 = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/notifications"))
        .respond_with(ResponseTemplate::new(503).set_body_string("backend unavailable"))
        .expect(1)
        .mount(&server_503)
        .await;

    let dispatcher_503 = PushDispatcher::new(Some(test_onesignal(&server_503)), 10).unwrap();
    dispatcher_503.drain_batch(&store).await.expect("drain 503");

    let row_retry: (String, i32, Option<String>, bool) = sqlx::query_as(
        "SELECT status, attempts, last_error, next_attempt_at > now() + interval '10 seconds' \
         FROM private.push_outbox WHERE notification_id = $1",
    )
    .bind(notif_retry)
    .fetch_one(&pool)
    .await
    .expect("fetch retry row");
    assert_eq!(row_retry.0, "pending");
    assert_eq!(row_retry.1, 1);
    assert!(row_retry.2.as_deref().unwrap_or_default().contains("503"));
    assert!(row_retry.3, "next_attempt_at should back off > 10s");

    // Unconfigured OneSignal marks 'failed' with 'onesignal_unconfigured' (honors CHECK constraint).
    let notif_unconf: Uuid = sqlx::query_scalar(
        "INSERT INTO public.notifications (user_id, title, message) VALUES ($1, $2, $3) RETURNING id",
    )
    .bind(user_id)
    .bind("Staging Test")
    .bind("No API key set.")
    .fetch_one(&pool)
    .await
    .expect("insert notification 3");

    sqlx::query("UPDATE private.push_outbox SET next_attempt_at = now() + interval '1 hour' WHERE notification_id = $1")
        .bind(notif_retry)
        .execute(&pool)
        .await
        .expect("park retry row");

    let dispatcher_unconf = PushDispatcher::new(None, 10).unwrap();
    dispatcher_unconf
        .drain_batch(&store)
        .await
        .expect("drain unconfigured");

    let row_unconf: (String, Option<String>) = sqlx::query_as(
        "SELECT status, last_error FROM private.push_outbox WHERE notification_id = $1",
    )
    .bind(notif_unconf)
    .fetch_one(&pool)
    .await
    .expect("fetch unconfigured row");
    assert_eq!(
        row_unconf,
        (
            "failed".to_owned(),
            Some("onesignal_unconfigured".to_owned())
        )
    );

    // Live run_listener_loop wakes via PgListener (far faster than the 60s fallback ticker)
    // and exits cleanly when cancelled.
    let server_live = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/notifications"))
        .and(header("authorization", "Key test-secret-api-key"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({ "id": "live-1" })))
        .expect(1)
        .mount(&server_live)
        .await;

    let shutdown = tokio_util::sync::CancellationToken::new();
    let loop_dispatcher = PushDispatcher::new(Some(test_onesignal(&server_live)), 10).unwrap();
    let loop_handle = tokio::spawn(run_listener_loop(
        db_url.clone(),
        store.clone(),
        loop_dispatcher,
        Duration::from_secs(60),
        shutdown.clone(),
    ));

    // Give PgListener a moment to subscribe before inserting.
    tokio::time::sleep(Duration::from_millis(250)).await;

    let notif_live: Uuid = sqlx::query_scalar(
        "INSERT INTO public.notifications (user_id, title, message) VALUES ($1, $2, $3) RETURNING id",
    )
    .bind(user_id)
    .bind("Live Wakeup")
    .bind("Delivered via PgListener.")
    .fetch_one(&pool)
    .await
    .expect("insert notification 4");

    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    loop {
        let status: String =
            sqlx::query_scalar("SELECT status FROM private.push_outbox WHERE notification_id = $1")
                .bind(notif_live)
                .fetch_one(&pool)
                .await
                .expect("poll live status");
        if status == "sent" {
            break;
        }
        assert!(
            tokio::time::Instant::now() < deadline,
            "run_listener_loop did not drain via PgListener wakeup within 5s (status={status})"
        );
        tokio::time::sleep(Duration::from_millis(50)).await;
    }

    shutdown.cancel();
    tokio::time::timeout(Duration::from_secs(5), loop_handle)
        .await
        .expect("listener loop exits cleanly after cancel")
        .expect("listener task did not panic");

    // Clean up test user (cascades notifications -> push_outbox).
    sqlx::query("DELETE FROM auth.users WHERE id = $1")
        .bind(user_id)
        .execute(&pool)
        .await
        .expect("cleanup auth.users");
}
