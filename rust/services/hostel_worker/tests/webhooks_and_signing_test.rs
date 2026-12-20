use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex};

use axum::body::Body;
use axum::http::{Request, StatusCode};
use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use chrono::{Duration as ChronoDuration, Utc};
use hmac::{Hmac, Mac};
use hostel_core::api::qr_crypto::{verify_signed_qr, PublicKeyEntry};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use sha2::Sha256;
use tower::ServiceExt;
use uuid::Uuid;

use hostel_worker::signing::{
    sign_token, OutpassSigningKey, PostgresSigningStore, SignTokenPayload, SigningStore,
    SigningStoreError, TokenKind,
};
use hostel_worker::webhooks::{
    PaymentSettlement, PostgresWebhookStore, SettlementOutcome, WebhookSettlementStore,
    WebhookStoreError, MAX_WEBHOOK_BODY_BYTES,
};
use hostel_worker::{app_with_state, WorkerAppState, WorkerConfig};

type HmacSha256 = Hmac<Sha256>;

const TEST_WEBHOOK_SECRET: &str = "whsec_test_secret_123456";
const TEST_INTERNAL_SECRET: &str = "internal_bearer_secret_abcdef";
const TEST_KID: &str = "k-2026-test";
const TEST_SEED: [u8; 32] = [42_u8; 32];

fn test_signing_key() -> OutpassSigningKey {
    OutpassSigningKey::from_bytes(TEST_KID, TEST_SEED).expect("valid test signing key")
}

fn compute_hmac_hex(secret: &str, body: &[u8]) -> String {
    let mut mac = HmacSha256::new_from_slice(secret.as_bytes()).expect("hmac key");
    mac.update(body);
    let bytes = mac.finalize().into_bytes();
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        use std::fmt::Write as _;
        let _ = write!(out, "{b:02x}");
    }
    out
}

#[derive(Clone, Default)]
struct MockWebhookStore {
    state: Arc<Mutex<MockWebhookState>>,
}

#[derive(Default)]
struct MockWebhookState {
    seen_events: HashSet<(String, String)>,
    record_calls: Vec<PaymentSettlement>,
    settle_calls: usize,
    forced_error: Option<WebhookStoreError>,
}

impl MockWebhookStore {
    fn with_error(err: WebhookStoreError) -> Self {
        Self {
            state: Arc::new(Mutex::new(MockWebhookState {
                forced_error: Some(err),
                ..Default::default()
            })),
        }
    }

    fn settle_calls(&self) -> usize {
        self.state.lock().unwrap().settle_calls
    }

    fn record_calls(&self) -> usize {
        self.state.lock().unwrap().record_calls.len()
    }

    fn event_count(&self) -> usize {
        self.state.lock().unwrap().seen_events.len()
    }

    fn recorded_providers(&self) -> Vec<String> {
        self.state
            .lock()
            .unwrap()
            .record_calls
            .iter()
            .map(|item| item.provider.clone())
            .collect()
    }
}

impl WebhookSettlementStore for MockWebhookStore {
    async fn settle_payment(
        &self,
        settlement: &PaymentSettlement,
    ) -> Result<SettlementOutcome, WebhookStoreError> {
        let mut guard = self.state.lock().unwrap();
        guard.settle_calls += 1;
        if let Some(err) = guard.forced_error.clone() {
            return Err(err);
        }
        let key = (settlement.provider.clone(), settlement.event_id.clone());
        if !guard.seen_events.insert(key) {
            return Ok(SettlementOutcome::Duplicate);
        }
        guard.record_calls.push(settlement.clone());
        Ok(SettlementOutcome::Applied(json!({
            "id": settlement.invoice_id,
            "amount_paid": settlement.amount,
            "status": "partial",
        })))
    }
}

#[derive(Clone, Default)]
struct MockSigningStore {
    state: Arc<Mutex<MockSigningState>>,
}

struct MockOutpassRecord {
    student_id: Uuid,
    status: String,
    return_time: chrono::DateTime<Utc>,
}

#[derive(Default)]
struct MockSigningState {
    outpasses: HashMap<Uuid, MockOutpassRecord>,
    saved: HashMap<Uuid, (String, String, String)>,
    save_calls: usize,
}

impl MockSigningStore {
    fn with_outpass(id: Uuid, student_id: Uuid) -> Self {
        let mut outpasses = HashMap::new();
        outpasses.insert(
            id,
            MockOutpassRecord {
                student_id,
                status: "approved".to_owned(),
                return_time: Utc::now() + ChronoDuration::hours(2),
            },
        );
        Self {
            state: Arc::new(Mutex::new(MockSigningState {
                outpasses,
                ..Default::default()
            })),
        }
    }

    fn insert_outpass(
        &self,
        id: Uuid,
        student_id: Uuid,
        status: &str,
        return_time: chrono::DateTime<Utc>,
    ) {
        self.state.lock().unwrap().outpasses.insert(
            id,
            MockOutpassRecord {
                student_id,
                status: status.to_owned(),
                return_time,
            },
        );
    }

    fn save_calls(&self) -> usize {
        self.state.lock().unwrap().save_calls
    }

    fn saved_row(&self, id: Uuid) -> Option<(String, String, String)> {
        self.state.lock().unwrap().saved.get(&id).cloned()
    }
}

impl SigningStore for MockSigningStore {
    async fn save_signed_outpass(
        &self,
        outpass_id: Uuid,
        student_id: Uuid,
        qr_code_data: &str,
        qr_signature: &str,
        signed_kid: &str,
    ) -> Result<(), SigningStoreError> {
        let mut guard = self.state.lock().unwrap();
        guard.save_calls += 1;
        let Some(record) = guard.outpasses.get(&outpass_id) else {
            return Err(SigningStoreError::OutpassNotFound);
        };
        if record.student_id != student_id
            || !record.status.eq_ignore_ascii_case("approved")
            || record.return_time <= Utc::now()
        {
            return Err(SigningStoreError::OutpassNotEligible);
        }
        guard.saved.insert(
            outpass_id,
            (
                qr_code_data.to_owned(),
                qr_signature.to_owned(),
                signed_kid.to_owned(),
            ),
        );
        Ok(())
    }
}

fn base_config() -> WorkerConfig {
    WorkerConfig {
        database_url: "postgres://postgres:pw@127.0.0.1:5432/postgres".to_owned(),
        port: 8080,
        batch_size: 10,
        fallback_poll_interval: std::time::Duration::from_secs(30),
        onesignal: None,
        webhook_secret: Some(TEST_WEBHOOK_SECRET.to_owned()),
        webhook_signature_header: "x-razorpay-signature".to_owned(),
        internal_secret: Some(TEST_INTERNAL_SECRET.to_owned()),
        signing_key: Some(test_signing_key()),
    }
}

async fn read_json(response: axum::response::Response) -> Value {
    let bytes = response.into_body().collect().await.unwrap().to_bytes();
    serde_json::from_slice(&bytes).expect("valid JSON response")
}

#[tokio::test]
async fn webhook_returns_503_when_secret_unconfigured() {
    let mut cfg = base_config();
    cfg.webhook_secret = None;
    let webhook_store = MockWebhookStore::default();
    let app = app_with_state(WorkerAppState::new(
        cfg,
        webhook_store.clone(),
        MockSigningStore::default(),
    ));

    let body = serde_json::to_vec(&json!({
        "event_id": "evt_1",
        "invoice_id": Uuid::new_v4(),
        "amount": "500.00"
    }))
    .unwrap();
    let response = app
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header(
                    "x-razorpay-signature",
                    compute_hmac_hex(TEST_WEBHOOK_SECRET, &body),
                )
                .body(Body::from(body))
                .unwrap(),
        )
        .await
        .unwrap();

    assert_eq!(response.status(), StatusCode::SERVICE_UNAVAILABLE);
    assert_eq!(webhook_store.settle_calls(), 0);
}

#[tokio::test]
async fn webhook_rejects_missing_malformed_wrong_and_whitespace_mutated_hmac_with_401() {
    let webhook_store = MockWebhookStore::default();
    let app = app_with_state(WorkerAppState::new(
        base_config(),
        webhook_store.clone(),
        MockSigningStore::default(),
    ));

    let payload_bytes = serde_json::to_vec(&json!({
        "event_id": "evt_hmac_check",
        "invoice_id": Uuid::new_v4(),
        "amount": "1200.00"
    }))
    .unwrap();
    let valid_sig = compute_hmac_hex(TEST_WEBHOOK_SECRET, &payload_bytes);
    let wrong_secret_sig = compute_hmac_hex("wrong_secret", &payload_bytes);

    let mut mutated_bytes = payload_bytes.clone();
    mutated_bytes.push(b' ');

    let cases: Vec<(Option<&str>, Vec<u8>)> = vec![
        (None, payload_bytes.clone()),
        (Some(""), payload_bytes.clone()),
        (Some("not-hex"), payload_bytes.clone()),
        (Some("abcd"), payload_bytes.clone()),
        (Some(wrong_secret_sig.as_str()), payload_bytes.clone()),
        // Raw wire-byte HMAC check: appended whitespace must invalidate the signature.
        (Some(valid_sig.as_str()), mutated_bytes),
    ];

    for (sig, body) in cases {
        let mut builder = Request::builder()
            .method("POST")
            .uri("/webhooks/payments")
            .header("content-type", "application/json");
        if let Some(val) = sig {
            builder = builder.header("x-razorpay-signature", val);
        }
        let resp = app
            .clone()
            .oneshot(builder.body(Body::from(body)).unwrap())
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::UNAUTHORIZED, "sig={sig:?}");
    }

    assert_eq!(webhook_store.settle_calls(), 0);
    assert_eq!(webhook_store.record_calls(), 0);
}

#[tokio::test]
async fn webhook_settles_once_and_returns_duplicate_true_on_replay() {
    let webhook_store = MockWebhookStore::default();
    let app = app_with_state(WorkerAppState::new(
        base_config(),
        webhook_store.clone(),
        MockSigningStore::default(),
    ));

    let invoice_id = Uuid::new_v4();
    let body = serde_json::to_vec(&json!({
        "provider": "razorpay",
        "event_id": "evt_dup_1",
        "invoice_id": invoice_id,
        "amount": "2500.50",
        "payment_method": "upi",
        "reference": "pay_RZP123"
    }))
    .unwrap();
    let sig = compute_hmac_hex(TEST_WEBHOOK_SECRET, &body);

    let first = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header("x-razorpay-signature", &sig)
                .body(Body::from(body.clone()))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(first.status(), StatusCode::OK);
    let first_json = read_json(first).await;
    assert_eq!(first_json["status"], "ok");
    assert_eq!(first_json["duplicate"], false);
    assert_eq!(first_json["settlement"]["id"], invoice_id.to_string());

    let second = app
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header("x-razorpay-signature", &sig)
                .body(Body::from(body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(second.status(), StatusCode::OK);
    let second_json = read_json(second).await;
    assert_eq!(second_json, json!({ "status": "ok", "duplicate": true }));

    assert_eq!(webhook_store.settle_calls(), 2);
    assert_eq!(webhook_store.record_calls(), 1);
    assert_eq!(webhook_store.event_count(), 1);
}

#[tokio::test]
async fn webhook_normalizes_provider_case_before_deduplication() {
    let webhook_store = MockWebhookStore::default();
    let app = app_with_state(WorkerAppState::new(
        base_config(),
        webhook_store.clone(),
        MockSigningStore::default(),
    ));

    let invoice_id = Uuid::new_v4();
    let first_body = serde_json::to_vec(&json!({
        "provider": "Razorpay",
        "event_id": "evt_case_1",
        "invoice_id": invoice_id,
        "amount": "500.00"
    }))
    .unwrap();
    let second_body = serde_json::to_vec(&json!({
        "provider": "razorpay",
        "event_id": "evt_case_1",
        "invoice_id": invoice_id,
        "amount": "500.00"
    }))
    .unwrap();

    let first = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header(
                    "x-razorpay-signature",
                    compute_hmac_hex(TEST_WEBHOOK_SECRET, &first_body),
                )
                .body(Body::from(first_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(first.status(), StatusCode::OK);
    let first_json = read_json(first).await;
    assert_eq!(first_json["duplicate"], false);

    let second = app
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header(
                    "x-razorpay-signature",
                    compute_hmac_hex(TEST_WEBHOOK_SECRET, &second_body),
                )
                .body(Body::from(second_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(second.status(), StatusCode::OK);
    assert_eq!(
        read_json(second).await,
        json!({ "status": "ok", "duplicate": true })
    );
    assert_eq!(webhook_store.record_calls(), 1);
    assert_eq!(webhook_store.event_count(), 1);
    assert_eq!(
        webhook_store.recorded_providers(),
        vec!["razorpay".to_owned()]
    );
}

#[tokio::test]
async fn webhook_respects_configured_signature_header() {
    let mut cfg = base_config();
    cfg.webhook_signature_header = "x-custom-sig".to_owned();
    let webhook_store = MockWebhookStore::default();
    let app = app_with_state(WorkerAppState::new(
        cfg,
        webhook_store.clone(),
        MockSigningStore::default(),
    ));

    let body = serde_json::to_vec(&json!({
        "event_id": "evt_hdr",
        "invoice_id": Uuid::new_v4(),
        "amount": 100
    }))
    .unwrap();
    let sig = compute_hmac_hex(TEST_WEBHOOK_SECRET, &body);

    let wrong_hdr = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header("x-razorpay-signature", &sig)
                .body(Body::from(body.clone()))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(wrong_hdr.status(), StatusCode::UNAUTHORIZED);

    let right_hdr = app
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header("X-Custom-Sig", &sig)
                .body(Body::from(body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(right_hdr.status(), StatusCode::OK);
    assert_eq!(webhook_store.record_calls(), 1);
}

#[tokio::test]
async fn webhook_rejects_oversized_body_over_256kb_with_413() {
    let webhook_store = MockWebhookStore::default();
    let app = app_with_state(WorkerAppState::new(
        base_config(),
        webhook_store.clone(),
        MockSigningStore::default(),
    ));

    let oversized = vec![b'a'; MAX_WEBHOOK_BODY_BYTES + 1];
    let sig = compute_hmac_hex(TEST_WEBHOOK_SECRET, &oversized);
    let resp = app
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header("x-razorpay-signature", sig)
                .body(Body::from(oversized))
                .unwrap(),
        )
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::PAYLOAD_TOO_LARGE);
    assert_eq!(webhook_store.settle_calls(), 0);
}

#[tokio::test]
async fn webhook_validates_payload_and_maps_store_errors() {
    let webhook_store = MockWebhookStore::default();
    let app = app_with_state(WorkerAppState::new(
        base_config(),
        webhook_store.clone(),
        MockSigningStore::default(),
    ));

    let invoice_id = Uuid::new_v4();
    let invalid_bodies = vec![
        b"not-json".to_vec(),
        serde_json::to_vec(&json!({ "event_id": "   ", "invoice_id": invoice_id, "amount": "10" }))
            .unwrap(),
        serde_json::to_vec(&json!({ "provider": "   ", "event_id": "e1", "invoice_id": invoice_id, "amount": "10" }))
            .unwrap(),
        serde_json::to_vec(&json!({ "event_id": "e2", "invoice_id": invoice_id, "amount": "0.00" }))
            .unwrap(),
        serde_json::to_vec(&json!({ "event_id": "e3", "invoice_id": invoice_id, "amount": "-5" }))
            .unwrap(),
        serde_json::to_vec(&json!({ "event_id": "e4", "invoice_id": invoice_id, "amount": "1e4" }))
            .unwrap(),
        serde_json::to_vec(&json!({ "event_id": "e5", "invoice_id": invoice_id, "amount": true }))
            .unwrap(),
    ];

    for body in invalid_bodies {
        let sig = compute_hmac_hex(TEST_WEBHOOK_SECRET, &body);
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("POST")
                    .uri("/webhooks/payments")
                    .header("content-type", "application/json")
                    .header("x-razorpay-signature", sig)
                    .body(Body::from(body))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST);
    }
    assert_eq!(webhook_store.settle_calls(), 0);

    let ok_body = serde_json::to_vec(&json!({
        "event_id": "evt_err",
        "invoice_id": invoice_id,
        "amount": "50.00"
    }))
    .unwrap();
    let sig = compute_hmac_hex(TEST_WEBHOOK_SECRET, &ok_body);

    for (err, expected) in [
        (WebhookStoreError::InvoiceNotFound, StatusCode::NOT_FOUND),
        (WebhookStoreError::InvalidInput, StatusCode::BAD_REQUEST),
        (
            WebhookStoreError::Unavailable,
            StatusCode::INTERNAL_SERVER_ERROR,
        ),
    ] {
        let err_app = app_with_state(WorkerAppState::new(
            base_config(),
            MockWebhookStore::with_error(err),
            MockSigningStore::default(),
        ));
        let resp = err_app
            .oneshot(
                Request::builder()
                    .method("POST")
                    .uri("/webhooks/payments")
                    .header("content-type", "application/json")
                    .header("x-razorpay-signature", &sig)
                    .body(Body::from(ok_body.clone()))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), expected);
    }
}

#[tokio::test]
async fn sign_endpoint_returns_503_when_unconfigured_and_401_on_bad_bearer() {
    let outpass_id = Uuid::new_v4();
    let sub = Uuid::new_v4();
    let payload = serde_json::to_vec(&json!({
        "outpass_id": outpass_id,
        "sub": sub,
        "exp": Utc::now().timestamp() + 3600
    }))
    .unwrap();

    for (internal_secret, signing_key) in [
        (None, Some(test_signing_key())),
        (Some(TEST_INTERNAL_SECRET.to_owned()), None),
    ] {
        let mut cfg = base_config();
        cfg.internal_secret = internal_secret;
        cfg.signing_key = signing_key;
        let signing_store = MockSigningStore::with_outpass(outpass_id, sub);
        let app = app_with_state(WorkerAppState::new(
            cfg,
            MockWebhookStore::default(),
            signing_store.clone(),
        ));
        let resp = app
            .oneshot(
                Request::builder()
                    .method("POST")
                    .uri("/internal/outpasses/sign")
                    .header("content-type", "application/json")
                    .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                    .body(Body::from(payload.clone()))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::SERVICE_UNAVAILABLE);
        assert_eq!(signing_store.save_calls(), 0);
    }

    let signing_store = MockSigningStore::with_outpass(outpass_id, sub);
    let app = app_with_state(WorkerAppState::new(
        base_config(),
        MockWebhookStore::default(),
        signing_store.clone(),
    ));
    for auth in [
        None,
        Some("Basic abc"),
        Some("Bearer "),
        Some("Bearer wrong_secret"),
    ] {
        let mut builder = Request::builder()
            .method("POST")
            .uri("/internal/outpasses/sign")
            .header("content-type", "application/json");
        if let Some(val) = auth {
            builder = builder.header("authorization", val);
        }
        let resp = app
            .clone()
            .oneshot(builder.body(Body::from(payload.clone())).unwrap())
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::UNAUTHORIZED, "auth={auth:?}");
    }
    assert_eq!(signing_store.save_calls(), 0);
}

#[test]
fn sign_token_round_trips_into_hostel_core_verify_signed_qr() {
    let key = test_signing_key();
    let entry = PublicKeyEntry {
        kid: key.kid().to_owned(),
        public_key_b64: key.public_key_b64(),
    };
    let nbf = 1_760_000_000;
    let exp = nbf + 3600;
    let sub = Uuid::new_v4().to_string();
    let pass_id = Uuid::new_v4().to_string();

    let outpass_signed = sign_token(
        &key,
        &SignTokenPayload {
            kind: TokenKind::Outpass,
            sub: sub.clone(),
            pass_id: Some(pass_id.clone()),
            nbf,
            exp,
            name: Some("Ananya Rao".to_owned()),
            room: Some("204".to_owned()),
        },
    )
    .expect("sign outpass");

    let out = verify_signed_qr(
        outpass_signed.token.clone(),
        vec![entry.clone()],
        vec![],
        nbf + 60,
        30,
    );
    assert!(out.valid, "expected valid, got {:?}", out.reason);
    assert_eq!(out.reason, "ok");
    assert_eq!(out.kind.as_deref(), Some("outpass"));
    assert_eq!(out.subject_id.as_deref(), Some(sub.as_str()));
    assert_eq!(out.pass_id.as_deref(), Some(pass_id.as_str()));
    assert_eq!(out.expires_at_unix, Some(exp));

    // Confirm qr_signature matches the third dot-delimited segment.
    let segments: Vec<&str> = outpass_signed.token.split('.').collect();
    assert_eq!(segments.len(), 3);
    assert_eq!(segments[0], "SN2");
    assert_eq!(segments[2], outpass_signed.qr_signature);

    // Digital ID without pass_id also verifies cleanly.
    let id_signed = sign_token(
        &key,
        &SignTokenPayload {
            kind: TokenKind::Id,
            sub: sub.clone(),
            pass_id: None,
            nbf,
            exp,
            name: Some("Bala Kumar".to_owned()),
            room: Some("101".to_owned()),
        },
    )
    .expect("sign id");
    let id_out = verify_signed_qr(id_signed.token, vec![entry.clone()], vec![], nbf + 60, 30);
    assert!(id_out.valid);
    assert_eq!(id_out.reason, "ok");
    assert_eq!(id_out.kind.as_deref(), Some("id"));
    assert_eq!(id_out.pass_id, None);

    // Tampered token fails signature check (flip first signature char so base64url stays canonical).
    let mut sig_chars: Vec<char> = segments[2].chars().collect();
    sig_chars[0] = if sig_chars[0] == 'A' { 'B' } else { 'A' };
    let tampered_token = format!(
        "SN2.{}.{}",
        segments[1],
        sig_chars.into_iter().collect::<String>()
    );
    let tampered = verify_signed_qr(tampered_token, vec![entry], vec![], nbf + 60, 30);
    assert!(!tampered.valid);
    assert_eq!(tampered.reason, "invalid_signature");

    // Invalid claim combinations are rejected before signing.
    assert!(sign_token(
        &key,
        &SignTokenPayload {
            kind: TokenKind::Outpass,
            sub: sub.clone(),
            pass_id: None,
            nbf,
            exp,
            name: None,
            room: None,
        }
    )
    .is_err());
    assert!(sign_token(
        &key,
        &SignTokenPayload {
            kind: TokenKind::Outpass,
            sub,
            pass_id: Some(pass_id),
            nbf: exp + 1,
            exp,
            name: None,
            room: None,
        }
    )
    .is_err());
}

#[tokio::test]
async fn sign_endpoint_persists_outpass_handles_missing_row_and_id_kind() {
    let outpass_id = Uuid::new_v4();
    let sub = Uuid::new_v4();
    let nbf = Utc::now().timestamp();
    let exp = nbf + 3600;
    let signing_store = MockSigningStore::with_outpass(outpass_id, sub);
    let app = app_with_state(WorkerAppState::new(
        base_config(),
        MockWebhookStore::default(),
        signing_store.clone(),
    ));

    let body = serde_json::to_vec(&json!({
        "outpass_id": outpass_id,
        "kind": "outpass",
        "sub": sub,
        "nbf": nbf,
        "exp": exp,
        "name": "Priya Nair",
        "room": "305"
    }))
    .unwrap();
    let resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/internal/outpasses/sign")
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                .body(Body::from(body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    let json = read_json(resp).await;
    let token = json["token"].as_str().unwrap().to_owned();
    let kid = json["kid"].as_str().unwrap().to_owned();
    let qr_sig = json["qr_signature"].as_str().unwrap().to_owned();
    assert_eq!(kid, TEST_KID);
    assert_eq!(
        signing_store.saved_row(outpass_id),
        Some((token.clone(), qr_sig, kid.clone()))
    );

    let key = test_signing_key();
    let verified = verify_signed_qr(
        token,
        vec![PublicKeyEntry {
            kid,
            public_key_b64: key.public_key_b64(),
        }],
        vec![],
        nbf + 10,
        30,
    );
    assert!(verified.valid);
    assert_eq!(verified.reason, "ok");
    assert_eq!(
        verified.pass_id.as_deref(),
        Some(outpass_id.to_string().as_str())
    );

    // Missing outpass row returns 404.
    let missing_body = serde_json::to_vec(&json!({
        "outpass_id": Uuid::new_v4(),
        "sub": sub,
        "nbf": nbf,
        "exp": exp
    }))
    .unwrap();
    let missing_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/internal/outpasses/sign")
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                .body(Body::from(missing_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing_resp.status(), StatusCode::NOT_FOUND);

    // Mismatched outpass_id and pass_id returns 400 without DB write.
    let calls_before = signing_store.save_calls();
    let mismatch_body = serde_json::to_vec(&json!({
        "outpass_id": outpass_id,
        "pass_id": Uuid::new_v4(),
        "sub": sub,
        "nbf": nbf,
        "exp": exp
    }))
    .unwrap();
    let mismatch_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/internal/outpasses/sign")
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                .body(Body::from(mismatch_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(mismatch_resp.status(), StatusCode::BAD_REQUEST);
    assert_eq!(signing_store.save_calls(), calls_before);

    // kind == "id" returns signed token without updating outpasses table.
    let id_body = serde_json::to_vec(&json!({
        "kind": "id",
        "sub": sub,
        "nbf": nbf,
        "exp": exp,
        "name": "Priya Nair",
        "room": "305"
    }))
    .unwrap();
    let id_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/internal/outpasses/sign")
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                .body(Body::from(id_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(id_resp.status(), StatusCode::OK);
    assert_eq!(signing_store.save_calls(), calls_before);

    // kind == "id" rejects outpass_id.
    let bad_id_body = serde_json::to_vec(&json!({
        "kind": "id",
        "outpass_id": outpass_id,
        "sub": sub,
        "nbf": nbf,
        "exp": exp
    }))
    .unwrap();
    let bad_id_resp = app
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/internal/outpasses/sign")
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                .body(Body::from(bad_id_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(bad_id_resp.status(), StatusCode::BAD_REQUEST);
    assert_eq!(signing_store.save_calls(), calls_before);
}

#[tokio::test]
async fn sign_endpoint_rejects_already_expired_tokens_with_400() {
    let outpass_id = Uuid::new_v4();
    let sub = Uuid::new_v4();
    let now = Utc::now().timestamp();
    let signing_store = MockSigningStore::with_outpass(outpass_id, sub);
    let app = app_with_state(WorkerAppState::new(
        base_config(),
        MockWebhookStore::default(),
        signing_store.clone(),
    ));

    for (nbf, exp, label) in [
        (now - 600, now, "exp_equals_now"),
        (now - 600, now - 10, "exp_before_now"),
    ] {
        let body = serde_json::to_vec(&json!({
            "outpass_id": outpass_id,
            "kind": "outpass",
            "sub": sub,
            "nbf": nbf,
            "exp": exp
        }))
        .unwrap();
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("POST")
                    .uri("/internal/outpasses/sign")
                    .header("content-type", "application/json")
                    .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                    .body(Body::from(body))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST, "case={label}");
        assert_eq!(
            read_json(resp).await,
            json!({ "error": "token_already_expired" }),
            "case={label}"
        );
    }
    assert_eq!(signing_store.save_calls(), 0);
}

#[tokio::test]
async fn sign_endpoint_rejects_ineligible_and_mismatched_outpasses_with_409_and_allows_resign() {
    let sub = Uuid::new_v4();
    let other_sub = Uuid::new_v4();
    let nbf = Utc::now().timestamp();
    let exp = nbf + 3600;
    let future = Utc::now() + ChronoDuration::hours(2);
    let past = Utc::now() - ChronoDuration::minutes(5);

    let pending_id = Uuid::new_v4();
    let rejected_id = Uuid::new_v4();
    let expired_id = Uuid::new_v4();
    let overdue_id = Uuid::new_v4();
    let eligible_id = Uuid::new_v4();

    let signing_store = MockSigningStore::with_outpass(eligible_id, sub);
    signing_store.insert_outpass(pending_id, sub, "pending", future);
    signing_store.insert_outpass(rejected_id, sub, "rejected", future);
    signing_store.insert_outpass(expired_id, sub, "expired", future);
    signing_store.insert_outpass(overdue_id, sub, "approved", past);

    let app = app_with_state(WorkerAppState::new(
        base_config(),
        MockWebhookStore::default(),
        signing_store.clone(),
    ));

    for (id, req_sub, label) in [
        (pending_id, sub, "pending"),
        (rejected_id, sub, "rejected"),
        (expired_id, sub, "expired"),
        (overdue_id, sub, "overdue"),
        (eligible_id, other_sub, "mismatched_student"),
    ] {
        let body = serde_json::to_vec(&json!({
            "outpass_id": id,
            "sub": req_sub,
            "nbf": nbf,
            "exp": exp
        }))
        .unwrap();
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("POST")
                    .uri("/internal/outpasses/sign")
                    .header("content-type", "application/json")
                    .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                    .body(Body::from(body))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::CONFLICT, "case={label}");
        assert_eq!(
            read_json(resp).await,
            json!({ "error": "outpass_not_eligible" }),
            "case={label}"
        );
        assert_eq!(signing_store.saved_row(id), None, "case={label}");
    }

    // Eligible approved future outpass succeeds and supports idempotent re-signing.
    for exp_offset in [3600_i64, 7200_i64] {
        let body = serde_json::to_vec(&json!({
            "outpass_id": eligible_id,
            "sub": sub,
            "nbf": nbf,
            "exp": nbf + exp_offset
        }))
        .unwrap();
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("POST")
                    .uri("/internal/outpasses/sign")
                    .header("content-type", "application/json")
                    .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                    .body(Body::from(body))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        let parsed = read_json(resp).await;
        assert_eq!(
            signing_store.saved_row(eligible_id),
            Some((
                parsed["token"].as_str().unwrap().to_owned(),
                parsed["qr_signature"].as_str().unwrap().to_owned(),
                TEST_KID.to_owned(),
            ))
        );
    }
}

#[test]
fn config_parses_and_redacts_webhook_and_signing_secrets() {
    let seed_b64 = STANDARD.encode(TEST_SEED);
    let env = HashMap::from([
        ("DATABASE_URL", "postgres://user:dbsecret@localhost/db"),
        ("PAYMENT_WEBHOOK_SECRET", "whsec_very_secret"),
        ("WEBHOOK_SIGNATURE_HEADER", "X-Pay-Hmac"),
        ("WORKER_INTERNAL_SECRET", "internal_very_secret"),
        ("OUTPASS_ED25519_KID", "k-prod-1"),
        ("OUTPASS_ED25519_PRIVATE_KEY_B64", seed_b64.as_str()),
    ]);
    let cfg = WorkerConfig::from_lookup(|k| env.get(k).map(|v| (*v).to_owned())).unwrap();
    assert_eq!(cfg.webhook_signature_header, "x-pay-hmac");
    assert_eq!(cfg.signing_key.as_ref().unwrap().kid(), "k-prod-1");
    let dbg = format!("{cfg:?}");
    assert!(!dbg.contains("dbsecret"));
    assert!(!dbg.contains("whsec_very_secret"));
    assert!(!dbg.contains("internal_very_secret"));
    assert!(!dbg.contains(&seed_b64));

    // Half-configured signing key must fail fast.
    let half = HashMap::from([
        ("DATABASE_URL", "postgres://user:pw@localhost/db"),
        ("OUTPASS_ED25519_KID", "k-only"),
    ]);
    assert!(WorkerConfig::from_lookup(|k| half.get(k).map(|v| (*v).to_owned())).is_err());

    // Wrong key length / invalid base64 must fail fast without leaking key material.
    let bad_key = HashMap::from([
        ("DATABASE_URL", "postgres://user:pw@localhost/db"),
        ("OUTPASS_ED25519_KID", "k-bad"),
        ("OUTPASS_ED25519_PRIVATE_KEY_B64", "!!!bad-secret-b64!!!"),
    ]);
    let err = WorkerConfig::from_lookup(|k| bad_key.get(k).map(|v| (*v).to_owned())).unwrap_err();
    assert!(!format!("{err}").contains("bad-secret-b64"));

    // Invalid header name fails fast.
    let bad_hdr = HashMap::from([
        ("DATABASE_URL", "postgres://user:pw@localhost/db"),
        ("WEBHOOK_SIGNATURE_HEADER", "invalid header name"),
    ]);
    assert!(WorkerConfig::from_lookup(|k| bad_hdr.get(k).map(|v| (*v).to_owned())).is_err());
}

#[tokio::test]
async fn postgres_webhooks_and_signing_end_to_end_when_test_db_url_set() {
    let Ok(db_url) = std::env::var("TEST_DATABASE_URL") else {
        eprintln!(
            "skipping postgres_webhooks_and_signing_end_to_end_when_test_db_url_set: TEST_DATABASE_URL unset"
        );
        return;
    };

    let pool = sqlx::postgres::PgPoolOptions::new()
        .max_connections(4)
        .connect(&db_url)
        .await
        .expect("connect TEST_DATABASE_URL");

    let key = test_signing_key();
    let user_id = Uuid::new_v4();
    let event_id = format!("evt_pg_{}", Uuid::new_v4());
    let missing_invoice_id = Uuid::new_v4();
    let missing_event_id = format!("evt_pg_missing_{}", Uuid::new_v4());
    let kid = format!("k-pg-{}", Uuid::new_v4().simple());
    let pg_key = OutpassSigningKey::from_bytes(&kid, TEST_SEED).expect("pg key");

    sqlx::query("INSERT INTO auth.users (id, email) VALUES ($1, $2) ON CONFLICT (id) DO NOTHING")
        .bind(user_id)
        .bind(format!("webhook-test-{user_id}@example.test"))
        .execute(&pool)
        .await
        .expect("insert auth.users");

    sqlx::query(
        "INSERT INTO public.profiles (id, name, role, is_approved) \
         VALUES ($1, 'Test Resident', 'student', true) \
         ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, role = EXCLUDED.role, is_approved = true",
    )
    .bind(user_id)
    .execute(&pool)
    .await
    .expect("upsert profile");

    let invoice_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.rent_ledger (resident_id, month_year, amount_due, amount_paid, due_date, status) \
         VALUES ($1, '2026-12', 10000, 0, DATE '2026-12-31', 'pending') RETURNING id",
    )
    .bind(user_id)
    .fetch_one(&pool)
    .await
    .expect("insert invoice");

    let departure = Utc::now() + ChronoDuration::hours(2);
    let return_time = Utc::now() + ChronoDuration::hours(8);
    let outpass_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.outpasses (student_id, leave_type, destination, departure_time, return_time, status) \
         VALUES ($1, 'Day Out', 'City Center', $2, $3, 'approved') RETURNING id",
    )
    .bind(user_id)
    .bind(departure)
    .bind(return_time)
    .fetch_one(&pool)
    .await
    .expect("insert outpass");

    sqlx::query(
        "INSERT INTO public.signing_keys (kid, algorithm, public_key_b64, is_active) \
         VALUES ($1, 'ed25519', $2, true)",
    )
    .bind(&kid)
    .bind(pg_key.public_key_b64())
    .execute(&pool)
    .await
    .expect("insert signing key");

    let mut cfg = base_config();
    cfg.signing_key = Some(pg_key);
    let app = app_with_state(WorkerAppState::new(
        cfg,
        PostgresWebhookStore::new(pool.clone()),
        PostgresSigningStore::new(pool.clone()),
    ));

    // 1. Unknown invoice returns 404 and leaves zero webhook idempotency rows behind.
    let missing_body = serde_json::to_vec(&json!({
        "provider": "razorpay",
        "event_id": missing_event_id,
        "invoice_id": missing_invoice_id,
        "amount": "100.00"
    }))
    .unwrap();
    let missing_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header(
                    "x-razorpay-signature",
                    compute_hmac_hex(TEST_WEBHOOK_SECRET, &missing_body),
                )
                .body(Body::from(missing_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing_resp.status(), StatusCode::NOT_FOUND);
    let missing_count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM private.payment_webhook_events WHERE provider = 'razorpay' AND event_id = $1",
    )
    .bind(&missing_event_id)
    .fetch_one(&pool)
    .await
    .expect("check rollback count");
    assert_eq!(missing_count, 0);

    // 2. Valid webhook delivered twice settles rent_ledger exactly once.
    let webhook_body = serde_json::to_vec(&json!({
        "provider": "razorpay",
        "event_id": event_id,
        "invoice_id": invoice_id,
        "amount": "2500.50",
        "payment_method": "upi",
        "reference": "pay_PG_E2E"
    }))
    .unwrap();
    let webhook_sig = compute_hmac_hex(TEST_WEBHOOK_SECRET, &webhook_body);

    let first = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header("x-razorpay-signature", &webhook_sig)
                .body(Body::from(webhook_body.clone()))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(first.status(), StatusCode::OK);
    let first_json = read_json(first).await;
    assert_eq!(first_json["status"], "ok");
    assert_eq!(first_json["duplicate"], false);
    assert_eq!(first_json["settlement"]["status"], "partial");

    let second = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/webhooks/payments")
                .header("content-type", "application/json")
                .header("x-razorpay-signature", &webhook_sig)
                .body(Body::from(webhook_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(second.status(), StatusCode::OK);
    let second_json = read_json(second).await;
    assert_eq!(second_json, json!({ "status": "ok", "duplicate": true }));

    let event_count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM private.payment_webhook_events WHERE provider = 'razorpay' AND event_id = $1",
    )
    .bind(&event_id)
    .fetch_one(&pool)
    .await
    .expect("count webhook events");
    assert_eq!(event_count, 1);

    let ledger_row: (String, String, Option<String>, Option<String>) = sqlx::query_as(
        "SELECT amount_paid::text, status, payment_method, upi_reference FROM public.rent_ledger WHERE id = $1",
    )
    .bind(invoice_id)
    .fetch_one(&pool)
    .await
    .expect("read rent_ledger");
    assert_eq!(
        ledger_row,
        (
            "2500.50".to_owned(),
            "partial".to_owned(),
            Some("upi".to_owned()),
            Some("pay_PG_E2E".to_owned()),
        )
    );

    // 3. Ineligible or mismatched outpasses return 409 Conflict with zero DB mutations.
    // Separate residents are seeded for active rows to satisfy outpasses_one_active_per_resident.
    let other_user_id = Uuid::new_v4();
    let pending_user_id = Uuid::new_v4();
    let overdue_user_id = Uuid::new_v4();
    for extra_uid in [pending_user_id, overdue_user_id] {
        sqlx::query(
            "INSERT INTO auth.users (id, email) VALUES ($1, $2) ON CONFLICT (id) DO NOTHING",
        )
        .bind(extra_uid)
        .bind(format!("webhook-extra-{extra_uid}@example.test"))
        .execute(&pool)
        .await
        .expect("insert extra auth.users");
        sqlx::query(
            "INSERT INTO public.profiles (id, name, role, is_approved) \
             VALUES ($1, 'Extra Resident', 'student', true) \
             ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, role = EXCLUDED.role, is_approved = true",
        )
        .bind(extra_uid)
        .execute(&pool)
        .await
        .expect("upsert extra profile");
    }

    let pending_outpass_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.outpasses (student_id, leave_type, destination, departure_time, return_time, status) \
         VALUES ($1, 'Day Out', 'Library', $2, $3, 'pending') RETURNING id",
    )
    .bind(pending_user_id)
    .bind(departure)
    .bind(return_time)
    .fetch_one(&pool)
    .await
    .expect("insert pending outpass");

    let rejected_outpass_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.outpasses (student_id, leave_type, destination, departure_time, return_time, status) \
         VALUES ($1, 'Day Out', 'Mall', $2, $3, 'rejected') RETURNING id",
    )
    .bind(user_id)
    .bind(departure)
    .bind(return_time)
    .fetch_one(&pool)
    .await
    .expect("insert rejected outpass");

    let expired_outpass_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.outpasses (student_id, leave_type, destination, departure_time, return_time, status) \
         VALUES ($1, 'Day Out', 'Station', now() - interval '3 hours', now() - interval '1 hour', 'expired') RETURNING id",
    )
    .bind(user_id)
    .fetch_one(&pool)
    .await
    .expect("insert expired outpass");

    // Approved row whose return_time passes while status is still 'approved' in DB:
    // the signing endpoint must return 409 without triggering trg_outpass_auto_expire
    // or writing any signature columns.
    let overdue_approved_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.outpasses (student_id, leave_type, destination, departure_time, return_time, status) \
         VALUES ($1, 'Day Out', 'Park', now() - interval '2 hours', now() + interval '1 second', 'approved') RETURNING id",
    )
    .bind(overdue_user_id)
    .fetch_one(&pool)
    .await
    .expect("insert soon-overdue approved outpass");
    tokio::time::sleep(std::time::Duration::from_millis(1250)).await;

    let nbf = Utc::now().timestamp();
    let exp = return_time.timestamp();
    for (target_id, req_sub, expected_status, label) in [
        (pending_outpass_id, pending_user_id, "pending", "pending"),
        (rejected_outpass_id, user_id, "rejected", "rejected"),
        (expired_outpass_id, user_id, "expired", "expired"),
        (
            overdue_approved_id,
            overdue_user_id,
            "approved",
            "overdue_approved",
        ),
        (outpass_id, other_user_id, "approved", "mismatched_student"),
    ] {
        let body = serde_json::to_vec(&json!({
            "outpass_id": target_id,
            "sub": req_sub,
            "nbf": nbf,
            "exp": exp,
            "name": "Test Resident",
            "room": "101"
        }))
        .unwrap();
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("POST")
                    .uri("/internal/outpasses/sign")
                    .header("content-type", "application/json")
                    .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                    .body(Body::from(body))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::CONFLICT, "case={label}");
        assert_eq!(
            read_json(resp).await,
            json!({ "error": "outpass_not_eligible" }),
            "case={label}"
        );
        let row_state: (String, Option<String>, Option<String>, Option<String>) = sqlx::query_as(
            "SELECT status, qr_code_data, qr_signature, signed_kid FROM public.outpasses WHERE id = $1",
        )
        .bind(target_id)
        .fetch_one(&pool)
        .await
        .expect("verify ineligible outpass unmutated");
        assert_eq!(
            row_state,
            (expected_status.to_owned(), None, None, None),
            "case={label}"
        );
    }

    // 4. Sign eligible approved outpass via HTTP endpoint (and re-sign idempotently),
    // verify DB persistence + hostel_core verification.
    let sign_body = serde_json::to_vec(&json!({
        "outpass_id": outpass_id,
        "sub": user_id,
        "nbf": nbf,
        "exp": exp,
        "name": "Test Resident",
        "room": "101"
    }))
    .unwrap();
    let sign_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/internal/outpasses/sign")
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                .body(Body::from(sign_body.clone()))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(sign_resp.status(), StatusCode::OK);
    let _first_sign_json = read_json(sign_resp).await;

    let resign_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/internal/outpasses/sign")
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                .body(Body::from(sign_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resign_resp.status(), StatusCode::OK);
    let sign_json = read_json(resign_resp).await;

    let stored_outpass: (Option<String>, Option<String>, Option<String>) = sqlx::query_as(
        "SELECT qr_code_data, qr_signature, signed_kid FROM public.outpasses WHERE id = $1",
    )
    .bind(outpass_id)
    .fetch_one(&pool)
    .await
    .expect("read signed outpass");
    let db_token = stored_outpass.0.expect("qr_code_data stored");
    let db_sig = stored_outpass.1.expect("qr_signature stored");
    let db_kid = stored_outpass.2.expect("signed_kid stored");
    assert_eq!(db_token, sign_json["token"].as_str().unwrap());
    assert_eq!(db_sig, sign_json["qr_signature"].as_str().unwrap());
    assert_eq!(db_kid, kid);

    let db_pub_b64: String =
        sqlx::query_scalar("SELECT public_key_b64 FROM public.signing_keys WHERE kid = $1")
            .bind(&db_kid)
            .fetch_one(&pool)
            .await
            .expect("read signing_keys");
    assert_eq!(db_pub_b64, key.public_key_b64());

    let outcome = verify_signed_qr(
        db_token,
        vec![PublicKeyEntry {
            kid: db_kid,
            public_key_b64: db_pub_b64,
        }],
        vec![],
        nbf + 10,
        30,
    );
    assert!(outcome.valid, "expected valid, got {:?}", outcome.reason);
    assert_eq!(outcome.reason, "ok");
    assert_eq!(outcome.kind.as_deref(), Some("outpass"));
    assert_eq!(
        outcome.subject_id.as_deref(),
        Some(user_id.to_string().as_str())
    );
    assert_eq!(
        outcome.pass_id.as_deref(),
        Some(outpass_id.to_string().as_str())
    );

    // Missing outpass UUID returns 404.
    let missing_outpass_body = serde_json::to_vec(&json!({
        "outpass_id": Uuid::new_v4(),
        "sub": user_id,
        "nbf": nbf,
        "exp": exp
    }))
    .unwrap();
    let missing_outpass_resp = app
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/internal/outpasses/sign")
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {TEST_INTERNAL_SECRET}"))
                .body(Body::from(missing_outpass_body))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing_outpass_resp.status(), StatusCode::NOT_FOUND);

    // Clean up test rows.
    sqlx::query(
        "DELETE FROM private.payment_webhook_events WHERE provider = 'razorpay' AND event_id = $1",
    )
    .bind(&event_id)
    .execute(&pool)
    .await
    .expect("cleanup webhook event");
    sqlx::query("DELETE FROM public.signing_keys WHERE kid = $1")
        .bind(&kid)
        .execute(&pool)
        .await
        .expect("cleanup signing key");
    for uid in [user_id, pending_user_id, overdue_user_id] {
        sqlx::query("DELETE FROM auth.users WHERE id = $1")
            .bind(uid)
            .execute(&pool)
            .await
            .expect("cleanup auth.users");
    }
}
