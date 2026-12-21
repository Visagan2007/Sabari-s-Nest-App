use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use axum::body::Body;
use axum::http::header::{CACHE_CONTROL, CONTENT_DISPOSITION, CONTENT_TYPE};
use axum::http::{Request, StatusCode};
use chrono::{DateTime, Duration as ChronoDuration, TimeZone, Utc};
use hostel_shared::LEDGER_CSV_HEADER;
use http_body_util::BodyExt;
use jsonwebtoken::{encode, Algorithm, EncodingKey, Header};
use serde::Serialize;
use sqlx::postgres::PgPoolOptions;
use tower::ServiceExt;
use uuid::Uuid;

use hostel_worker::push_dispatcher::{DEFAULT_BATCH_SIZE, DEFAULT_FALLBACK_POLL_INTERVAL};
use hostel_worker::reports::{
    build_pdf_report_json, parse_rupees_to_paise, BoxFuture, PostgresReportsStore, ReportsStore,
    ReportsStoreError, StaffProfile,
};
use hostel_worker::scheduler::{
    ist_date, run_scheduler_tick, PostgresSchedulerStore, SchedulerStore, SweepSummary,
    OVERDUE_GRACE_MINUTES, RENT_REMINDER_WINDOW_DAYS,
};
use hostel_worker::signing::{
    PostgresSigningStore, ResidentIdProfile, SigningStore, SigningStoreError,
};
use hostel_worker::webhooks::{
    PostgresWebhookStore, SettlementOutcome, WebhookSettlementStore, WebhookStoreError,
    DEFAULT_WEBHOOK_SIGNATURE_HEADER,
};
use hostel_worker::{app_with_state, WorkerAppState, WorkerConfig};

const TEST_SUPABASE_JWT_SECRET: &str = "super_secret_supabase_jwt_signing_key_2026";

fn base_config() -> WorkerConfig {
    WorkerConfig {
        database_url: "postgres://postgres:postgres@localhost:5432/hostel_test".to_owned(),
        port: 8080,
        batch_size: DEFAULT_BATCH_SIZE,
        fallback_poll_interval: DEFAULT_FALLBACK_POLL_INTERVAL,
        onesignal: None,
        webhook_secret: None,
        webhook_signature_header: DEFAULT_WEBHOOK_SIGNATURE_HEADER.to_owned(),
        internal_secret: None,
        supabase_jwt_secret: Some(TEST_SUPABASE_JWT_SECRET.to_owned()),
        signing_key: None,
    }
}

#[derive(Default)]
struct NoopWebhookStore;

impl WebhookSettlementStore for NoopWebhookStore {
    async fn settle_payment(
        &self,
        _settlement: &hostel_worker::webhooks::PaymentSettlement,
    ) -> Result<SettlementOutcome, WebhookStoreError> {
        Err(WebhookStoreError::Unavailable)
    }
}

#[derive(Default)]
struct NoopSigningStore;

impl SigningStore for NoopSigningStore {
    async fn save_signed_outpass(
        &self,
        _outpass_id: Uuid,
        _student_id: Uuid,
        _qr_code_data: &str,
        _qr_signature: &str,
        _signed_kid: &str,
    ) -> Result<(), SigningStoreError> {
        Err(SigningStoreError::Unavailable)
    }

    async fn fetch_resident_id_profile(
        &self,
        _user_id: Uuid,
    ) -> Result<Option<ResidentIdProfile>, SigningStoreError> {
        Err(SigningStoreError::Unavailable)
    }

    async fn claim_pending_outpasses(
        &self,
        _batch_size: usize,
    ) -> Result<Vec<hostel_worker::signing::SigningQueueItem>, String> {
        Err("unavailable".to_owned())
    }

    async fn complete_signed_outpass(
        &self,
        _queue_id: Uuid,
        _outpass_id: Uuid,
        _student_id: Uuid,
        _leased_until: DateTime<Utc>,
        _qr_code_data: &str,
        _qr_signature: &str,
        _signed_kid: &str,
    ) -> Result<hostel_worker::signing::SigningPersistOutcome, String> {
        Err("unavailable".to_owned())
    }

    async fn mark_signing_terminal(
        &self,
        _queue_id: Uuid,
        _leased_until: DateTime<Utc>,
        _status: hostel_worker::signing::SigningTerminalStatus,
        _next_attempts: Option<i32>,
        _last_error: Option<&str>,
    ) -> Result<bool, String> {
        Err("unavailable".to_owned())
    }

    async fn mark_signing_retry(
        &self,
        _queue_id: Uuid,
        _leased_until: DateTime<Utc>,
        _next_attempts: i32,
        _backoff: Duration,
        _last_error: &str,
    ) -> Result<bool, String> {
        Err("unavailable".to_owned())
    }
}

#[derive(Clone)]
struct MockOutpass {
    #[allow(dead_code)]
    id: Uuid,
    student_id: Uuid,
    status: String,
    return_time: DateTime<Utc>,
}

#[derive(Clone)]
struct MockProfile {
    id: Uuid,
    role: String,
    is_approved: bool,
}

#[derive(Clone)]
struct MockInvoice {
    id: Uuid,
    resident_id: Uuid,
    month_year: String,
    status: String,
    amount_due_paise: i64,
    amount_paid_paise: i64,
    due_date: chrono::NaiveDate,
}

#[derive(Default)]
struct MockSchedulerState {
    allow_lock: bool,
    lock_currently_held: bool,
    acquire_attempts: usize,
    release_calls: usize,
    forced_rent_error: Option<String>,
    outpasses: Vec<MockOutpass>,
    profiles: Vec<MockProfile>,
    invoices: Vec<MockInvoice>,
    sent_markers: HashSet<String>,
    notifications: Vec<(Uuid, String, String)>,
}

#[derive(Clone)]
struct MockSchedulerStore {
    state: Arc<Mutex<MockSchedulerState>>,
}

impl MockSchedulerStore {
    fn new(allow_lock: bool) -> Self {
        Self {
            state: Arc::new(Mutex::new(MockSchedulerState {
                allow_lock,
                ..Default::default()
            })),
        }
    }
}

impl SchedulerStore for MockSchedulerStore {
    type LockGuard = ();

    async fn try_acquire_lock(&self) -> Result<Option<Self::LockGuard>, String> {
        let mut guard = self.state.lock().unwrap();
        guard.acquire_attempts += 1;
        if !guard.allow_lock || guard.lock_currently_held {
            return Ok(None);
        }
        guard.lock_currently_held = true;
        Ok(Some(()))
    }

    async fn release_lock(&self, _guard: Self::LockGuard) -> Result<(), String> {
        let mut guard = self.state.lock().unwrap();
        guard.release_calls += 1;
        guard.lock_currently_held = false;
        Ok(())
    }

    async fn expire_overdue_outpasses(
        &self,
        _guard: &mut Self::LockGuard,
        cutoff: DateTime<Utc>,
    ) -> Result<u64, String> {
        let mut guard = self.state.lock().unwrap();
        let mut expired = 0_u64;
        let mut resident_notes = Vec::new();
        for op in &mut guard.outpasses {
            if op.status.eq_ignore_ascii_case("approved") && op.return_time < cutoff {
                op.status = "expired".to_owned();
                expired += 1;
                resident_notes.push((
                    op.student_id,
                    "Outpass Expired".to_owned(),
                    "Your outpass is expired.".to_owned(),
                ));
            }
        }
        guard.notifications.extend(resident_notes);
        Ok(expired)
    }

    async fn notify_staff_overdue_outpasses(
        &self,
        _guard: &mut Self::LockGuard,
        expired_count: u64,
    ) -> Result<u64, String> {
        let mut guard = self.state.lock().unwrap();
        let staff_ids: Vec<Uuid> = guard
            .profiles
            .iter()
            .filter(|p| {
                p.is_approved
                    && matches!(
                        p.role.to_ascii_lowercase().as_str(),
                        "admin" | "warden" | "staff"
                    )
            })
            .map(|p| p.id)
            .collect();
        let count = staff_ids.len() as u64;
        for uid in staff_ids {
            guard.notifications.push((
                uid,
                "Overdue Outpasses Expired".to_owned(),
                format!(
                    "{expired_count} approved outpass(es) past return window were marked expired."
                ),
            ));
        }
        Ok(count)
    }

    async fn send_rent_due_reminders(
        &self,
        _guard: &mut Self::LockGuard,
        now: DateTime<Utc>,
    ) -> Result<u64, String> {
        let mut guard = self.state.lock().unwrap();
        if let Some(err) = guard.forced_rent_error.clone() {
            return Err(err);
        }
        let today_ist = ist_date(now);
        let horizon = today_ist + ChronoDuration::days(RENT_REMINDER_WINDOW_DAYS);
        let candidates: Vec<_> = guard
            .invoices
            .iter()
            .filter(|inv| {
                matches!(
                    inv.status.to_ascii_lowercase().as_str(),
                    "pending" | "partial"
                ) && inv.due_date <= horizon
                    && inv.amount_due_paise.saturating_sub(inv.amount_paid_paise) > 0
            })
            .cloned()
            .collect();

        let mut sent = 0_u64;
        for inv in candidates {
            let key = format!("rent_due:{}:{}", inv.id, today_ist.format("%Y-%m-%d"));
            if guard.sent_markers.insert(key) {
                guard.notifications.push((
                    inv.resident_id,
                    "Rent Payment Reminder".to_owned(),
                    format!("Rent for {} is due.", inv.month_year),
                ));
                sent += 1;
            }
        }
        Ok(sent)
    }
}

#[derive(Default)]
struct MockReportsState {
    profiles: HashMap<Uuid, StaffProfile>,
    rows_by_month: HashMap<String, Vec<hostel_shared::LedgerCsvRow>>,
}

#[derive(Clone, Default)]
struct MockReportsStore {
    state: Arc<Mutex<MockReportsState>>,
}

impl MockReportsStore {
    fn insert_profile(&self, uid: Uuid, role: Option<&str>, is_approved: bool) {
        self.state.lock().unwrap().profiles.insert(
            uid,
            StaffProfile {
                role: role.map(str::to_owned),
                is_approved,
            },
        );
    }

    fn set_rows(&self, month: &str, rows: Vec<hostel_shared::LedgerCsvRow>) {
        self.state
            .lock()
            .unwrap()
            .rows_by_month
            .insert(month.to_owned(), rows);
    }
}

impl ReportsStore for MockReportsStore {
    fn fetch_staff_profile(
        &self,
        user_id: Uuid,
    ) -> BoxFuture<'_, Result<Option<StaffProfile>, ReportsStoreError>> {
        let profile = self.state.lock().unwrap().profiles.get(&user_id).cloned();
        Box::pin(async move { Ok(profile) })
    }

    fn fetch_ledger_export_rows(
        &self,
        month_year: &str,
    ) -> BoxFuture<'_, Result<Vec<hostel_shared::LedgerCsvRow>, ReportsStoreError>> {
        let rows = self
            .state
            .lock()
            .unwrap()
            .rows_by_month
            .get(month_year)
            .cloned()
            .unwrap_or_default();
        Box::pin(async move { Ok(rows) })
    }
}

#[derive(Serialize)]
struct TestSupabaseJwtClaims<'a> {
    sub: &'a str,
    exp: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    aud: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    role: Option<&'a str>,
}

fn sign_test_supabase_jwt(
    secret: &str,
    sub: &str,
    exp: i64,
    aud: Option<&str>,
    role: Option<&str>,
) -> String {
    encode(
        &Header::new(Algorithm::HS256),
        &TestSupabaseJwtClaims {
            sub,
            exp,
            aud,
            role,
        },
        &EncodingKey::from_secret(secret.as_bytes()),
    )
    .expect("encode test jwt")
}

#[tokio::test]
async fn scheduler_tick_skips_cleanly_when_advisory_lock_not_acquired() {
    let store = MockSchedulerStore::new(false);
    let now = Utc.with_ymd_and_hms(2026, 12, 22, 10, 0, 0).unwrap();
    let overdue_id = Uuid::new_v4();
    let resident_id = Uuid::new_v4();
    {
        let mut guard = store.state.lock().unwrap();
        guard.outpasses.push(MockOutpass {
            id: overdue_id,
            student_id: resident_id,
            status: "approved".to_owned(),
            return_time: now - ChronoDuration::minutes(30),
        });
        guard.invoices.push(MockInvoice {
            id: Uuid::new_v4(),
            resident_id,
            month_year: "December 2026".to_owned(),
            status: "pending".to_owned(),
            amount_due_paise: 850_000,
            amount_paid_paise: 0,
            due_date: ist_date(now),
        });
    }

    let summary = run_scheduler_tick(&store, now)
        .await
        .expect("tick should skip cleanly");
    assert_eq!(
        summary,
        SweepSummary {
            lock_acquired: false,
            expired_outpasses: 0,
            overdue_staff_notifications: 0,
            rent_reminders_sent: 0,
        }
    );

    let guard = store.state.lock().unwrap();
    assert_eq!(guard.acquire_attempts, 1);
    assert_eq!(guard.release_calls, 0);
    assert_eq!(guard.outpasses[0].status, "approved");
    assert!(guard.notifications.is_empty());
    assert!(guard.sent_markers.is_empty());
}

#[tokio::test]
async fn scheduler_tick_expires_overdue_outpasses_and_deduplicates_daily_rent_reminders() {
    let store = MockSchedulerStore::new(true);
    let now = Utc.with_ymd_and_hms(2026, 12, 22, 10, 0, 0).unwrap();
    let today_ist = ist_date(now);

    let overdue_id = Uuid::new_v4();
    let grace_id = Uuid::new_v4();
    let pending_id = Uuid::new_v4();
    let student_a = Uuid::new_v4();
    let student_b = Uuid::new_v4();
    let staff_admin = Uuid::new_v4();
    let staff_warden = Uuid::new_v4();
    let staff_unapproved = Uuid::new_v4();

    let inv_due_today = Uuid::new_v4();
    let inv_partial_soon = Uuid::new_v4();
    let inv_paid = Uuid::new_v4();
    let inv_far_future = Uuid::new_v4();

    {
        let mut guard = store.state.lock().unwrap();
        guard.outpasses.extend([
            MockOutpass {
                id: overdue_id,
                student_id: student_a,
                status: "approved".to_owned(),
                return_time: now - ChronoDuration::minutes(OVERDUE_GRACE_MINUTES + 1),
            },
            MockOutpass {
                id: grace_id,
                student_id: student_b,
                status: "approved".to_owned(),
                return_time: now - ChronoDuration::minutes(OVERDUE_GRACE_MINUTES - 5),
            },
            MockOutpass {
                id: pending_id,
                student_id: student_b,
                status: "pending".to_owned(),
                return_time: now - ChronoDuration::hours(2),
            },
        ]);
        guard.profiles.extend([
            MockProfile {
                id: staff_admin,
                role: "admin".to_owned(),
                is_approved: true,
            },
            MockProfile {
                id: staff_warden,
                role: "warden".to_owned(),
                is_approved: true,
            },
            MockProfile {
                id: staff_unapproved,
                role: "staff".to_owned(),
                is_approved: false,
            },
            MockProfile {
                id: student_a,
                role: "student".to_owned(),
                is_approved: true,
            },
        ]);
        guard.invoices.extend([
            MockInvoice {
                id: inv_due_today,
                resident_id: student_a,
                month_year: "December 2026".to_owned(),
                status: "pending".to_owned(),
                amount_due_paise: 850_000,
                amount_paid_paise: 0,
                due_date: today_ist,
            },
            MockInvoice {
                id: inv_partial_soon,
                resident_id: student_b,
                month_year: "December 2026".to_owned(),
                status: "partial".to_owned(),
                amount_due_paise: 850_000,
                amount_paid_paise: 425_000,
                due_date: today_ist + ChronoDuration::days(2),
            },
            MockInvoice {
                id: inv_paid,
                resident_id: student_a,
                month_year: "November 2026".to_owned(),
                status: "paid".to_owned(),
                amount_due_paise: 850_000,
                amount_paid_paise: 850_000,
                due_date: today_ist,
            },
            MockInvoice {
                id: inv_far_future,
                resident_id: student_b,
                month_year: "January 2027".to_owned(),
                status: "pending".to_owned(),
                amount_due_paise: 850_000,
                amount_paid_paise: 0,
                due_date: today_ist + ChronoDuration::days(RENT_REMINDER_WINDOW_DAYS + 2),
            },
        ]);
    }

    let first = run_scheduler_tick(&store, now)
        .await
        .expect("first scheduler tick");
    assert_eq!(
        first,
        SweepSummary {
            lock_acquired: true,
            expired_outpasses: 1,
            overdue_staff_notifications: 2,
            rent_reminders_sent: 2,
        }
    );

    // Second tick on the same IST calendar day must be completely idempotent.
    let second = run_scheduler_tick(&store, now + ChronoDuration::minutes(5))
        .await
        .expect("second scheduler tick");
    assert_eq!(
        second,
        SweepSummary {
            lock_acquired: true,
            expired_outpasses: 0,
            overdue_staff_notifications: 0,
            rent_reminders_sent: 0,
        }
    );

    // Next IST calendar day (18:35 UTC == 00:05 IST next day) gets fresh daily marker
    // and expires the earlier grace-window outpass now well past return_time + 15m.
    let next_ist_day = Utc.with_ymd_and_hms(2026, 12, 22, 18, 35, 0).unwrap();
    let third = run_scheduler_tick(&store, next_ist_day)
        .await
        .expect("next IST day tick");
    assert_eq!(
        third,
        SweepSummary {
            lock_acquired: true,
            expired_outpasses: 1,
            overdue_staff_notifications: 2,
            rent_reminders_sent: 2,
        }
    );

    let guard = store.state.lock().unwrap();
    assert_eq!(guard.release_calls, 3);
    assert!(!guard.lock_currently_held);
    assert_eq!(guard.outpasses[0].status, "expired");
    assert_eq!(guard.outpasses[1].status, "expired");
    assert_eq!(guard.outpasses[2].status, "pending");
    assert!(guard
        .sent_markers
        .contains(&format!("rent_due:{inv_due_today}:2026-12-22")));
    assert!(guard
        .sent_markers
        .contains(&format!("rent_due:{inv_partial_soon}:2026-12-22")));
    assert!(guard
        .sent_markers
        .contains(&format!("rent_due:{inv_due_today}:2026-12-23")));
    assert!(!guard
        .sent_markers
        .contains(&format!("rent_due:{inv_paid}:2026-12-22")));
    assert!(!guard
        .sent_markers
        .contains(&format!("rent_due:{inv_far_future}:2026-12-22")));
}

#[tokio::test]
async fn scheduler_tick_releases_lock_when_sweep_errors() {
    let store = MockSchedulerStore::new(true);
    store.state.lock().unwrap().forced_rent_error = Some("db_error".to_owned());
    let now = Utc.with_ymd_and_hms(2026, 12, 22, 10, 0, 0).unwrap();

    let err = run_scheduler_tick(&store, now)
        .await
        .expect_err("tick should propagate sweep error");
    assert!(err.contains("db_error"));
    let guard = store.state.lock().unwrap();
    assert_eq!(guard.release_calls, 1);
    assert!(!guard.lock_currently_held);
}

#[tokio::test]
async fn admin_ledger_export_returns_503_when_jwt_secret_unset() {
    let mut cfg = base_config();
    cfg.supabase_jwt_secret = None;
    let app = app_with_state(WorkerAppState::new(cfg, NoopWebhookStore, NoopSigningStore));

    let resp = app
        .oneshot(
            Request::builder()
                .method("GET")
                .uri("/v1/admin/ledger/export?month=December%202026&format=csv")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::SERVICE_UNAVAILABLE);
    assert_eq!(
        resp.headers()
            .get(CACHE_CONTROL)
            .and_then(|v| v.to_str().ok()),
        Some("no-store")
    );
}

#[tokio::test]
async fn admin_ledger_export_rejects_invalid_jwts_with_401_and_non_staff_with_403() {
    let admin_id = Uuid::new_v4();
    let student_id = Uuid::new_v4();
    let unapproved_staff_id = Uuid::new_v4();
    let missing_id = Uuid::new_v4();
    let now = Utc::now().timestamp();

    let reports_store = MockReportsStore::default();
    reports_store.insert_profile(admin_id, Some("admin"), true);
    reports_store.insert_profile(student_id, Some("student"), true);
    reports_store.insert_profile(unapproved_staff_id, Some("admin"), false);

    let app = app_with_state(
        WorkerAppState::new(base_config(), NoopWebhookStore, NoopSigningStore)
            .with_reports_store(reports_store),
    );

    let expired_jwt = sign_test_supabase_jwt(
        TEST_SUPABASE_JWT_SECRET,
        &admin_id.to_string(),
        now - 1,
        Some("authenticated"),
        Some("authenticated"),
    );
    let wrong_secret_jwt = sign_test_supabase_jwt(
        "wrong_secret",
        &admin_id.to_string(),
        now + 300,
        Some("authenticated"),
        Some("authenticated"),
    );
    let wrong_aud_jwt = sign_test_supabase_jwt(
        TEST_SUPABASE_JWT_SECRET,
        &admin_id.to_string(),
        now + 300,
        Some("service_role"),
        Some("authenticated"),
    );
    let non_uuid_sub_jwt = sign_test_supabase_jwt(
        TEST_SUPABASE_JWT_SECRET,
        "not-a-uuid",
        now + 300,
        Some("authenticated"),
        Some("authenticated"),
    );

    for (auth, label) in [
        (None, "missing"),
        (Some("Basic abc".to_owned()), "basic"),
        (Some("Bearer ".to_owned()), "empty_bearer"),
        (Some("Bearer not.a.jwt".to_owned()), "malformed"),
        (Some(format!("Bearer {expired_jwt}")), "expired"),
        (Some(format!("Bearer {wrong_secret_jwt}")), "wrong_secret"),
        (Some(format!("Bearer {wrong_aud_jwt}")), "wrong_aud"),
        (Some(format!("Bearer {non_uuid_sub_jwt}")), "non_uuid_sub"),
    ] {
        let mut req = Request::builder()
            .method("GET")
            .uri("/v1/admin/ledger/export?month=December%202026&format=csv");
        if let Some(val) = auth {
            req = req.header("authorization", val);
        }
        let resp = app
            .clone()
            .oneshot(req.body(Body::empty()).unwrap())
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::UNAUTHORIZED, "case={label}");
        assert_eq!(
            resp.headers()
                .get(CACHE_CONTROL)
                .and_then(|v| v.to_str().ok()),
            Some("no-store"),
            "case={label}"
        );
    }

    let anon_role_jwt = sign_test_supabase_jwt(
        TEST_SUPABASE_JWT_SECRET,
        &admin_id.to_string(),
        now + 300,
        Some("authenticated"),
        Some("anon"),
    );
    let service_role_jwt = sign_test_supabase_jwt(
        TEST_SUPABASE_JWT_SECRET,
        &admin_id.to_string(),
        now + 300,
        Some("authenticated"),
        Some("service_role"),
    );

    for (jwt, label) in [
        (anon_role_jwt, "anon_role"),
        (service_role_jwt, "service_role"),
        (
            sign_test_supabase_jwt(
                TEST_SUPABASE_JWT_SECRET,
                &student_id.to_string(),
                now + 300,
                Some("authenticated"),
                Some("authenticated"),
            ),
            "student_resident",
        ),
        (
            sign_test_supabase_jwt(
                TEST_SUPABASE_JWT_SECRET,
                &unapproved_staff_id.to_string(),
                now + 300,
                Some("authenticated"),
                Some("authenticated"),
            ),
            "unapproved_staff",
        ),
        (
            sign_test_supabase_jwt(
                TEST_SUPABASE_JWT_SECRET,
                &missing_id.to_string(),
                now + 300,
                Some("authenticated"),
                Some("authenticated"),
            ),
            "missing_profile",
        ),
    ] {
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("GET")
                    .uri("/v1/admin/ledger/export?month=December%202026&format=csv")
                    .header("authorization", format!("Bearer {jwt}"))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::FORBIDDEN, "case={label}");
        assert_eq!(
            resp.headers()
                .get(CACHE_CONTROL)
                .and_then(|v| v.to_str().ok()),
            Some("no-store"),
            "case={label}"
        );
    }
}

#[tokio::test]
async fn admin_ledger_export_validates_query_params_and_streams_csv_and_pdf_for_staff() {
    let staff_id = Uuid::new_v4();
    let now = Utc::now().timestamp();
    let reports_store = MockReportsStore::default();
    reports_store.insert_profile(staff_id, Some("warden"), true);
    reports_store.set_rows(
        "December 2026",
        vec![
            hostel_shared::LedgerCsvRow {
                room_no: "101".to_owned(),
                bed_no: "1".to_owned(),
                resident_id: "11111111-1111-1111-1111-111111111111".to_owned(),
                resident_name: "=SUM(A1)".to_owned(),
                month_year: "December 2026".to_owned(),
                status: "partial".to_owned(),
                amount_due: "8500.00".to_owned(),
                amount_paid: "4250.50".to_owned(),
                due_date: "2026-12-08".to_owned(),
                payment_method: "upi".to_owned(),
                upi_reference: "+UTR123".to_owned(),
            },
            hostel_shared::LedgerCsvRow {
                room_no: "102".to_owned(),
                bed_no: "2".to_owned(),
                resident_id: "22222222-2222-2222-2222-222222222222".to_owned(),
                resident_name: "Ananya Rao".to_owned(),
                month_year: "December 2026".to_owned(),
                status: "paid".to_owned(),
                amount_due: "8500.00".to_owned(),
                amount_paid: "8500.00".to_owned(),
                due_date: "2026-12-08".to_owned(),
                payment_method: "cash".to_owned(),
                upi_reference: "REC-42".to_owned(),
            },
        ],
    );

    let app = app_with_state(
        WorkerAppState::new(base_config(), NoopWebhookStore, NoopSigningStore)
            .with_reports_store(reports_store),
    );
    let jwt = sign_test_supabase_jwt(
        TEST_SUPABASE_JWT_SECRET,
        &staff_id.to_string(),
        now + 300,
        Some("authenticated"),
        Some("authenticated"),
    );

    for bad_uri in [
        "/v1/admin/ledger/export",
        "/v1/admin/ledger/export?month=&format=csv",
        "/v1/admin/ledger/export?month=%20%20&format=pdf",
        "/v1/admin/ledger/export?month=December%202026&format=xlsx",
        "/v1/admin/ledger/export?month=December%202026",
    ] {
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("GET")
                    .uri(bad_uri)
                    .header("authorization", format!("Bearer {jwt}"))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST, "uri={bad_uri}");
    }

    let csv_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("GET")
                .uri("/v1/admin/ledger/export?month=December%202026&format=csv")
                .header("authorization", format!("Bearer {jwt}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(csv_resp.status(), StatusCode::OK);
    assert_eq!(
        csv_resp
            .headers()
            .get(CONTENT_TYPE)
            .and_then(|v| v.to_str().ok()),
        Some("text/csv; charset=utf-8")
    );
    assert_eq!(
        csv_resp
            .headers()
            .get(CONTENT_DISPOSITION)
            .and_then(|v| v.to_str().ok()),
        Some("attachment; filename=\"sabaris_nest_rent_ledger_december_2026.csv\"")
    );
    assert_eq!(
        csv_resp
            .headers()
            .get(CACHE_CONTROL)
            .and_then(|v| v.to_str().ok()),
        Some("no-store")
    );
    let csv_bytes = csv_resp.into_body().collect().await.unwrap().to_bytes();
    let csv_text = String::from_utf8(csv_bytes.to_vec()).expect("valid utf8 csv");
    assert!(csv_text.starts_with(&format!("{LEDGER_CSV_HEADER}\r\n")));
    assert!(csv_text.contains("'=SUM(A1)"));
    assert!(csv_text.contains("'+UTR123"));

    let pdf_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("GET")
                .uri("/v1/admin/ledger/export?month=December%202026&format=pdf")
                .header("authorization", format!("Bearer {jwt}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(pdf_resp.status(), StatusCode::OK);
    assert_eq!(
        pdf_resp
            .headers()
            .get(CONTENT_TYPE)
            .and_then(|v| v.to_str().ok()),
        Some("application/pdf")
    );
    assert_eq!(
        pdf_resp
            .headers()
            .get(CONTENT_DISPOSITION)
            .and_then(|v| v.to_str().ok()),
        Some("attachment; filename=\"sabaris_nest_rent_ledger_december_2026.pdf\"")
    );
    assert_eq!(
        pdf_resp
            .headers()
            .get(CACHE_CONTROL)
            .and_then(|v| v.to_str().ok()),
        Some("no-store")
    );
    let pdf_bytes = pdf_resp.into_body().collect().await.unwrap().to_bytes();
    assert!(pdf_bytes.starts_with(b"%PDF-"), "PDF must start with %PDF-");
    let tail = String::from_utf8_lossy(&pdf_bytes[pdf_bytes.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"), "PDF must end with %%EOF");

    // Hostile filename characters in month query must be neutralized in Content-Disposition.
    let sanitized_resp = app
        .oneshot(
            Request::builder()
                .method("GET")
                .uri("/v1/admin/ledger/export?month=..%2FDec%3B%202026&format=csv")
                .header("authorization", format!("Bearer {jwt}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(sanitized_resp.status(), StatusCode::OK);
    assert_eq!(
        sanitized_resp
            .headers()
            .get(CONTENT_DISPOSITION)
            .and_then(|v| v.to_str().ok()),
        Some("attachment; filename=\"sabaris_nest_rent_ledger_dec_2026.csv\"")
    );
}

#[test]
fn report_summary_parity_and_rupee_parsing() {
    assert_eq!(parse_rupees_to_paise("").unwrap(), 0);
    assert_eq!(parse_rupees_to_paise("8500").unwrap(), 850_000);
    assert_eq!(parse_rupees_to_paise("8500.000").unwrap(), 850_000);
    assert_eq!(parse_rupees_to_paise("4250.5").unwrap(), 425_050);
    assert_eq!(parse_rupees_to_paise("4250.50").unwrap(), 425_050);
    assert_eq!(parse_rupees_to_paise("4250.500").unwrap(), 425_050);
    assert_eq!(parse_rupees_to_paise("2833.3333").unwrap(), 283_333);
    assert_eq!(parse_rupees_to_paise("10.125").unwrap(), 1_013);
    assert_eq!(parse_rupees_to_paise("99.999").unwrap(), 10_000);
    assert_eq!(parse_rupees_to_paise("0.5").unwrap(), 50);
    assert_eq!(parse_rupees_to_paise(".5").unwrap(), 50);
    assert!(parse_rupees_to_paise("-10").is_err());
    assert!(parse_rupees_to_paise("100.").is_err());
    assert!(parse_rupees_to_paise("12a.34").is_err());
    assert!(parse_rupees_to_paise("10.1x5").is_err());
    assert!(parse_rupees_to_paise(".").is_err());

    let now = Utc.with_ymd_and_hms(2026, 12, 22, 10, 0, 0).unwrap();
    let rows = vec![
        hostel_shared::LedgerCsvRow {
            room_no: "101".to_owned(),
            bed_no: "1".to_owned(),
            resident_id: Uuid::new_v4().to_string(),
            resident_name: "Paid Over".to_owned(),
            month_year: "December 2026".to_owned(),
            status: "paid".to_owned(),
            amount_due: "5000.00".to_owned(),
            amount_paid: "7000.00".to_owned(),
            due_date: "2026-12-08".to_owned(),
            payment_method: "upi".to_owned(),
            upi_reference: "UTR1".to_owned(),
        },
        hostel_shared::LedgerCsvRow {
            room_no: "102".to_owned(),
            bed_no: "1".to_owned(),
            resident_id: Uuid::new_v4().to_string(),
            resident_name: "Marked Paid".to_owned(),
            month_year: "December 2026".to_owned(),
            status: "paid".to_owned(),
            amount_due: "5000.00".to_owned(),
            amount_paid: "4000.00".to_owned(),
            due_date: "2026-12-08".to_owned(),
            payment_method: "cash".to_owned(),
            upi_reference: "".to_owned(),
        },
    ];

    let report = build_pdf_report_json("December 2026", &rows, now).expect("valid report json");
    assert_eq!(report["summary"]["pending_display"], "₹0");
    assert_eq!(report["summary"]["pending_count"], 0);
    assert_eq!(report["summary"]["paid_count"], 2);
    assert_eq!(report["summary"]["collected_display"], "₹12,000");
    assert_eq!(report["summary"]["expected_display"], "₹10,000");
    assert_eq!(report["summary"]["recovery_pct"], "100.0");
    assert_eq!(report["rows"][1]["paid"], "₹5,000");
    assert_eq!(report["rows"][1]["balance"], "₹0");
}

#[tokio::test]
async fn postgres_scheduler_and_reports_end_to_end_when_test_db_url_set() {
    let Ok(database_url) = std::env::var("TEST_DATABASE_URL") else {
        return;
    };
    if database_url.trim().is_empty() {
        return;
    }

    let pool = PgPoolOptions::new()
        .max_connections(4)
        .connect(&database_url)
        .await
        .expect("connect to TEST_DATABASE_URL");

    let staff_id = Uuid::new_v4();
    let resident_id = Uuid::new_v4();
    let active_resident_id = Uuid::new_v4();
    let month_label = format!("TestMonth {}", Uuid::new_v4().simple());

    for (uid, role, name, room, bed) in [
        (staff_id, "admin", "Test Staff", None, None),
        (resident_id, "student", "=SUM(A1)", Some("T1"), Some("1")),
        (
            active_resident_id,
            "student",
            "Active Resident",
            Some("T2"),
            Some("1"),
        ),
    ] {
        sqlx::query(
            "INSERT INTO auth.users (id, email) VALUES ($1, $2) ON CONFLICT (id) DO NOTHING",
        )
        .bind(uid)
        .bind(format!("sched-{uid}@example.test"))
        .execute(&pool)
        .await
        .expect("insert auth.users");
        sqlx::query(
            "INSERT INTO public.profiles (id, name, role, room_no, bed_no, is_approved) \
             VALUES ($1, $2, $3, $4, $5, true) \
             ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, role = EXCLUDED.role, room_no = EXCLUDED.room_no, bed_no = EXCLUDED.bed_no, is_approved = true",
        )
        .bind(uid)
        .bind(name)
        .bind(role)
        .bind(room)
        .bind(bed)
        .execute(&pool)
        .await
        .expect("upsert profile");
    }

    let db_now: DateTime<Utc> = sqlx::query_scalar("SELECT now()")
        .fetch_one(&pool)
        .await
        .expect("read db now");
    let tick_now = db_now + ChronoDuration::minutes(25);
    let tick_today_ist = ist_date(tick_now);

    let overdue_outpass_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.outpasses (student_id, leave_type, destination, departure_time, return_time, status) \
         VALUES ($1, 'Day Out', 'Market', $2, $3, 'approved') RETURNING id",
    )
    .bind(resident_id)
    .bind(db_now - ChronoDuration::hours(1))
    .bind(db_now + ChronoDuration::minutes(5))
    .fetch_one(&pool)
    .await
    .expect("insert overdue approved outpass");

    let grace_outpass_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.outpasses (student_id, leave_type, destination, departure_time, return_time, status) \
         VALUES ($1, 'Day Out', 'Library', $2, $3, 'approved') RETURNING id",
    )
    .bind(active_resident_id)
    .bind(db_now - ChronoDuration::hours(1))
    .bind(db_now + ChronoDuration::minutes(15))
    .fetch_one(&pool)
    .await
    .expect("insert grace approved outpass");

    for (outpass_id, label) in [(overdue_outpass_id, "overdue"), (grace_outpass_id, "grace")] {
        let initial_status: String =
            sqlx::query_scalar("SELECT status FROM public.outpasses WHERE id = $1")
                .bind(outpass_id)
                .fetch_one(&pool)
                .await
                .expect("read initial seeded outpass status");
        assert_eq!(
            initial_status, "approved",
            "{label} outpass must stay approved on insert"
        );
    }

    let invoice_id: Uuid = sqlx::query_scalar(
        "INSERT INTO public.rent_ledger (resident_id, month_year, amount_due, amount_paid, due_date, status, payment_method, upi_reference) \
         VALUES ($1, $2, 8500, 2000, $3, 'partial', 'upi', '+UTR999') RETURNING id",
    )
    .bind(resident_id)
    .bind(&month_label)
    .bind(tick_today_ist)
    .fetch_one(&pool)
    .await
    .expect("insert rent invoice");

    let scheduler_store = PostgresSchedulerStore::new(pool.clone());

    // Simulate competing replica holding the advisory lock: tick must skip cleanly.
    let mut held_conn = pool.acquire().await.expect("acquire competing conn");
    let locked: bool = sqlx::query_scalar("SELECT pg_try_advisory_lock($1)")
        .bind(hostel_worker::scheduler::SCHEDULER_ADVISORY_LOCK_KEY)
        .fetch_one(&mut *held_conn)
        .await
        .expect("acquire competing advisory lock");
    assert!(locked);

    let skipped = run_scheduler_tick(&scheduler_store, tick_now)
        .await
        .expect("contended tick skips cleanly");
    assert!(!skipped.lock_acquired);

    let unlocked: bool = sqlx::query_scalar("SELECT pg_advisory_unlock($1)")
        .bind(hostel_worker::scheduler::SCHEDULER_ADVISORY_LOCK_KEY)
        .fetch_one(&mut *held_conn)
        .await
        .expect("release competing advisory lock");
    assert!(unlocked);
    drop(held_conn);

    let first = run_scheduler_tick(&scheduler_store, tick_now)
        .await
        .expect("first postgres scheduler tick");
    assert!(first.lock_acquired);
    assert!(first.expired_outpasses >= 1);
    assert!(first.overdue_staff_notifications >= 1);
    assert!(first.rent_reminders_sent >= 1);

    let overdue_status: String =
        sqlx::query_scalar("SELECT status FROM public.outpasses WHERE id = $1")
            .bind(overdue_outpass_id)
            .fetch_one(&pool)
            .await
            .expect("read overdue outpass status");
    assert_eq!(overdue_status, "expired");

    let grace_status: String =
        sqlx::query_scalar("SELECT status FROM public.outpasses WHERE id = $1")
            .bind(grace_outpass_id)
            .fetch_one(&pool)
            .await
            .expect("read grace outpass status");
    assert_eq!(grace_status, "approved");

    let second = run_scheduler_tick(&scheduler_store, tick_now)
        .await
        .expect("second postgres scheduler tick");
    assert!(second.lock_acquired);
    assert_eq!(second.rent_reminders_sent, 0);

    // Export endpoints backed by PostgresReportsStore.
    let app = app_with_state(
        WorkerAppState::new(
            base_config(),
            PostgresWebhookStore::new(pool.clone()),
            PostgresSigningStore::new(pool.clone()),
        )
        .with_reports_store(PostgresReportsStore::new(pool.clone())),
    );
    let staff_jwt = sign_test_supabase_jwt(
        TEST_SUPABASE_JWT_SECRET,
        &staff_id.to_string(),
        Utc::now().timestamp() + 300,
        Some("authenticated"),
        Some("authenticated"),
    );

    let encoded_month = month_label.replace(' ', "%20");
    let csv_resp = app
        .clone()
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(format!(
                    "/v1/admin/ledger/export?month={encoded_month}&format=csv"
                ))
                .header("authorization", format!("Bearer {staff_jwt}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(csv_resp.status(), StatusCode::OK);
    let csv_text = String::from_utf8(
        csv_resp
            .into_body()
            .collect()
            .await
            .unwrap()
            .to_bytes()
            .to_vec(),
    )
    .unwrap();
    assert!(csv_text.contains("'=SUM(A1)"));
    assert!(csv_text.contains("'+UTR999"));

    let pdf_resp = app
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(format!(
                    "/v1/admin/ledger/export?month={encoded_month}&format=pdf"
                ))
                .header("authorization", format!("Bearer {staff_jwt}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(pdf_resp.status(), StatusCode::OK);
    let pdf_bytes = pdf_resp.into_body().collect().await.unwrap().to_bytes();
    assert!(pdf_bytes.starts_with(b"%PDF-"));

    // Clean up test rows.
    let marker_key = format!(
        "rent_due:{invoice_id}:{}",
        tick_today_ist.format("%Y-%m-%d")
    );
    sqlx::query("DELETE FROM private.scheduler_sent_markers WHERE marker_key = $1")
        .bind(marker_key)
        .execute(&pool)
        .await
        .expect("cleanup marker");
    for uid in [staff_id, resident_id, active_resident_id] {
        sqlx::query("DELETE FROM auth.users WHERE id = $1")
            .bind(uid)
            .execute(&pool)
            .await
            .expect("cleanup auth.users");
    }
}
