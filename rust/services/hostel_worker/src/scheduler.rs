use std::future::Future;
use std::time::Duration;

use chrono::{DateTime, Duration as ChronoDuration, NaiveDate, Utc};
use sqlx::pool::PoolConnection;
use sqlx::{Connection, PgPool, Postgres, Row};
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

pub const DEFAULT_SCHEDULER_INTERVAL: Duration = Duration::from_secs(300);
pub const OVERDUE_GRACE_MINUTES: i64 = 15;
pub const RENT_REMINDER_WINDOW_DAYS: i64 = 3;
pub const SCHEDULER_ADVISORY_LOCK_KEY: i64 = 0x534E_5343_4845_4431;
const IST_OFFSET_MINUTES: i64 = 330;

/// Converts a UTC timestamp into the corresponding IST (`UTC+05:30`) calendar date.
pub fn ist_date(now: DateTime<Utc>) -> NaiveDate {
    (now + ChronoDuration::minutes(IST_OFFSET_MINUTES)).date_naive()
}

/// Summary of work performed during a single advisory-locked maintenance tick.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct SweepSummary {
    pub lock_acquired: bool,
    pub expired_outpasses: u64,
    pub overdue_staff_notifications: u64,
    pub rent_reminders_sent: u64,
}

/// Persistence abstraction for advisory-locked maintenance sweeps.
pub trait SchedulerStore: Send + Sync {
    type LockGuard: Send;

    fn try_acquire_lock(
        &self,
    ) -> impl Future<Output = Result<Option<Self::LockGuard>, String>> + Send;

    fn release_lock(
        &self,
        guard: Self::LockGuard,
    ) -> impl Future<Output = Result<(), String>> + Send;

    fn expire_overdue_outpasses(
        &self,
        guard: &mut Self::LockGuard,
        cutoff: DateTime<Utc>,
    ) -> impl Future<Output = Result<u64, String>> + Send;

    fn notify_staff_overdue_outpasses(
        &self,
        guard: &mut Self::LockGuard,
        expired_count: u64,
    ) -> impl Future<Output = Result<u64, String>> + Send;

    fn send_rent_due_reminders(
        &self,
        guard: &mut Self::LockGuard,
        now: DateTime<Utc>,
    ) -> impl Future<Output = Result<u64, String>> + Send;
}

/// Dedicated PostgreSQL connection holding the session-scoped advisory lock.
///
/// Detaches and closes the underlying connection on drop if `release_lock` was
/// not cleanly completed so a cancelled or failed sweep never returns a still-locked
/// session back to the pool.
pub struct PostgresLockGuard {
    conn: Option<PoolConnection<Postgres>>,
    released: bool,
}

impl PostgresLockGuard {
    fn conn_mut(&mut self) -> Result<&mut PoolConnection<Postgres>, String> {
        self.conn
            .as_mut()
            .ok_or_else(|| "scheduler lock connection already consumed".to_owned())
    }
}

impl Drop for PostgresLockGuard {
    fn drop(&mut self) {
        if !self.released {
            if let Some(conn) = self.conn.take() {
                drop(conn.detach());
            }
        }
    }
}

/// PostgreSQL implementation of [`SchedulerStore`] using session advisory locks
/// and `private.scheduler_sent_markers` deduplication.
#[derive(Clone)]
pub struct PostgresSchedulerStore {
    pool: PgPool,
}

impl PostgresSchedulerStore {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl SchedulerStore for PostgresSchedulerStore {
    type LockGuard = PostgresLockGuard;

    async fn try_acquire_lock(&self) -> Result<Option<Self::LockGuard>, String> {
        let mut conn = self.pool.acquire().await.map_err(|err| {
            format!(
                "acquire scheduler lock connection failed: {}",
                sqlstate_of(&err)
            )
        })?;

        let acquired: bool = sqlx::query_scalar("SELECT pg_try_advisory_lock($1)")
            .bind(SCHEDULER_ADVISORY_LOCK_KEY)
            .fetch_one(&mut *conn)
            .await
            .map_err(|err| format!("pg_try_advisory_lock failed: {}", sqlstate_of(&err)))?;

        if acquired {
            Ok(Some(PostgresLockGuard {
                conn: Some(conn),
                released: false,
            }))
        } else {
            Ok(None)
        }
    }

    async fn release_lock(&self, mut guard: Self::LockGuard) -> Result<(), String> {
        let Some(mut conn) = guard.conn.take() else {
            guard.released = true;
            return Ok(());
        };
        let unlocked = sqlx::query_scalar::<_, bool>("SELECT pg_advisory_unlock($1)")
            .bind(SCHEDULER_ADVISORY_LOCK_KEY)
            .fetch_one(&mut *conn)
            .await;
        match unlocked {
            Ok(true) => {
                guard.released = true;
                Ok(())
            }
            Ok(false) => {
                drop(conn.detach());
                Err("pg_advisory_unlock returned false".to_owned())
            }
            Err(err) => {
                drop(conn.detach());
                Err(format!("pg_advisory_unlock failed: {}", sqlstate_of(&err)))
            }
        }
    }

    async fn expire_overdue_outpasses(
        &self,
        guard: &mut Self::LockGuard,
        cutoff: DateTime<Utc>,
    ) -> Result<u64, String> {
        let conn = guard.conn_mut()?;
        let result = sqlx::query(
            "UPDATE public.outpasses \
             SET status = 'expired', updated_at = now() \
             WHERE lower(status) = 'approved' \
               AND return_time < $1",
        )
        .bind(cutoff)
        .execute(&mut **conn)
        .await
        .map_err(|err| format!("expire_overdue_outpasses failed: {}", sqlstate_of(&err)))?;

        Ok(result.rows_affected())
    }

    async fn notify_staff_overdue_outpasses(
        &self,
        guard: &mut Self::LockGuard,
        expired_count: u64,
    ) -> Result<u64, String> {
        let conn = guard.conn_mut()?;
        let title = "Overdue Outpasses Expired";
        let message =
            format!("{expired_count} approved outpass(es) past return window were marked expired.");
        let result = sqlx::query(
            "INSERT INTO public.notifications (user_id, title, message) \
             SELECT p.id, $1, $2 \
             FROM public.profiles p \
             WHERE lower(trim(COALESCE(p.role, ''))) IN ('admin', 'warden', 'staff') \
               AND p.is_approved = true",
        )
        .bind(title)
        .bind(message)
        .execute(&mut **conn)
        .await
        .map_err(|err| {
            format!(
                "notify_staff_overdue_outpasses failed: {}",
                sqlstate_of(&err)
            )
        })?;

        Ok(result.rows_affected())
    }

    async fn send_rent_due_reminders(
        &self,
        guard: &mut Self::LockGuard,
        now: DateTime<Utc>,
    ) -> Result<u64, String> {
        let today_ist = ist_date(now);
        let horizon = today_ist + ChronoDuration::days(RENT_REMINDER_WINDOW_DAYS);
        let conn = guard.conn_mut()?;

        let mut tx = conn
            .begin()
            .await
            .map_err(|err| format!("begin rent reminder tx failed: {}", sqlstate_of(&err)))?;

        let rows = sqlx::query(
            "SELECT id, resident_id, month_year, due_date, \
                    ROUND(GREATEST(COALESCE(amount_due, 0) - COALESCE(amount_paid, 0), 0) * 100)::bigint AS balance_paise \
             FROM public.rent_ledger \
             WHERE lower(trim(COALESCE(status, ''))) IN ('pending', 'partial') \
               AND due_date IS NOT NULL \
               AND due_date <= $1 \
               AND COALESCE(amount_due, 0) - COALESCE(amount_paid, 0) > 0 \
               AND resident_id IS NOT NULL \
             ORDER BY due_date ASC, id ASC",
        )
        .bind(horizon)
        .fetch_all(&mut *tx)
        .await
        .map_err(|err| format!("query rent reminder candidates failed: {}", sqlstate_of(&err)))?;

        let date_suffix = today_ist.format("%Y-%m-%d").to_string();
        let mut sent = 0_u64;

        for row in rows {
            let invoice_id: Uuid = row
                .try_get("id")
                .map_err(|_| "decode invoice id failed".to_owned())?;
            let resident_id: Uuid = row
                .try_get("resident_id")
                .map_err(|_| "decode resident id failed".to_owned())?;
            let month_year: String = row
                .try_get("month_year")
                .map_err(|_| "decode month_year failed".to_owned())?;
            let due_date: NaiveDate = row
                .try_get("due_date")
                .map_err(|_| "decode due_date failed".to_owned())?;
            let balance_paise: i64 = row
                .try_get("balance_paise")
                .map_err(|_| "decode balance_paise failed".to_owned())?;

            let marker_key = format!("rent_due:{invoice_id}:{date_suffix}");
            let claimed: Option<String> = sqlx::query_scalar(
                "INSERT INTO private.scheduler_sent_markers (marker_key) \
                 VALUES ($1) \
                 ON CONFLICT (marker_key) DO NOTHING \
                 RETURNING marker_key",
            )
            .bind(&marker_key)
            .fetch_optional(&mut *tx)
            .await
            .map_err(|err| format!("claim rent reminder marker failed: {}", sqlstate_of(&err)))?;

            if claimed.is_none() {
                continue;
            }

            let balance_display = format_plain_rupees(balance_paise);
            let message = if due_date < today_ist {
                format!(
                    "Rent for {} (Rs. {} remaining) was due on {}. Please complete payment.",
                    month_year,
                    balance_display,
                    due_date.format("%d %b %Y")
                )
            } else {
                format!(
                    "Rent for {} (Rs. {} remaining) is due on {}.",
                    month_year,
                    balance_display,
                    due_date.format("%d %b %Y")
                )
            };

            sqlx::query(
                "INSERT INTO public.notifications (user_id, title, message) \
                 VALUES ($1, 'Rent Payment Reminder', $2)",
            )
            .bind(resident_id)
            .bind(message)
            .execute(&mut *tx)
            .await
            .map_err(|err| {
                format!(
                    "insert rent reminder notification failed: {}",
                    sqlstate_of(&err)
                )
            })?;

            sent += 1;
        }

        tx.commit()
            .await
            .map_err(|err| format!("commit rent reminder tx failed: {}", sqlstate_of(&err)))?;

        Ok(sent)
    }
}

/// Executes one advisory-locked scheduler sweep and always releases the lock before returning.
pub async fn run_scheduler_tick(
    store: &impl SchedulerStore,
    now: DateTime<Utc>,
) -> Result<SweepSummary, String> {
    let Some(mut guard) = store.try_acquire_lock().await? else {
        return Ok(SweepSummary::default());
    };

    let sweep_result = run_locked_sweeps(store, &mut guard, now).await;
    let release_result = store.release_lock(guard).await;

    match (sweep_result, release_result) {
        (Ok(summary), Ok(())) => Ok(summary),
        (Ok(_), Err(release_err)) => Err(release_err),
        (Err(sweep_err), Ok(())) => Err(sweep_err),
        (Err(sweep_err), Err(release_err)) => {
            tracing::warn!(error = %release_err, "Failed releasing scheduler advisory lock after sweep error");
            Err(sweep_err)
        }
    }
}

async fn run_locked_sweeps<S: SchedulerStore>(
    store: &S,
    guard: &mut S::LockGuard,
    now: DateTime<Utc>,
) -> Result<SweepSummary, String> {
    let cutoff = now - ChronoDuration::minutes(OVERDUE_GRACE_MINUTES);
    let expired_outpasses = store.expire_overdue_outpasses(guard, cutoff).await?;
    let overdue_staff_notifications = if expired_outpasses > 0 {
        store
            .notify_staff_overdue_outpasses(guard, expired_outpasses)
            .await?
    } else {
        0
    };
    let rent_reminders_sent = store.send_rent_due_reminders(guard, now).await?;

    Ok(SweepSummary {
        lock_acquired: true,
        expired_outpasses,
        overdue_staff_notifications,
        rent_reminders_sent,
    })
}

/// Runs periodic maintenance sweeps until `shutdown` is cancelled.
pub async fn run_scheduler_loop<S: SchedulerStore>(
    store: S,
    interval: Duration,
    shutdown: CancellationToken,
) {
    let mut ticker = tokio::time::interval(interval);
    ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

    loop {
        tokio::select! {
            _ = shutdown.cancelled() => break,
            _ = ticker.tick() => {
                if shutdown.is_cancelled() {
                    break;
                }
                match run_scheduler_tick(&store, Utc::now()).await {
                    Ok(summary) => {
                        if summary.lock_acquired {
                            tracing::info!(
                                expired_outpasses = summary.expired_outpasses,
                                overdue_staff_notifications = summary.overdue_staff_notifications,
                                rent_reminders_sent = summary.rent_reminders_sent,
                                "Scheduler sweep completed"
                            );
                        } else {
                            tracing::debug!("Scheduler sweep skipped; advisory lock held by another replica");
                        }
                    }
                    Err(err) => {
                        tracing::warn!(error = %err, "Scheduler sweep failed");
                    }
                }
            }
        }
    }
}

fn format_plain_rupees(paise: i64) -> String {
    let non_neg = paise.max(0);
    if non_neg % 100 == 0 {
        (non_neg / 100).to_string()
    } else {
        format!("{}.{:02}", non_neg / 100, non_neg % 100)
    }
}

fn sqlstate_of(err: &sqlx::Error) -> String {
    err.as_database_error()
        .and_then(|e| e.code())
        .map(|c| c.into_owned())
        .unwrap_or_default()
}
