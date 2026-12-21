use std::future::Future;
use std::pin::Pin;

use axum::extract::{Query, RawQuery, State};
use axum::http::header::{CACHE_CONTROL, CONTENT_DISPOSITION, CONTENT_TYPE};
use axum::http::{HeaderMap, StatusCode, Uri};
use axum::response::{IntoResponse, Response};
use chrono::{DateTime, Duration as ChronoDuration, Utc};
use hostel_shared::{format_ledger_csv, LedgerCsvRow};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{PgPool, Row};
use uuid::Uuid;

use crate::cli::validate_month;
use crate::signing::{authorize_supabase_user_jwt, no_store_json};
use crate::WorkerAppState;

static NOTO_SANS_REGULAR: &[u8] =
    include_bytes!("../../../hostel_shared/assets/fonts/NotoSans-Regular.ttf");
static NOTO_SANS_BOLD: &[u8] =
    include_bytes!("../../../hostel_shared/assets/fonts/NotoSans-Bold.ttf");

const MAX_MONTH_PARAM_LEN: usize = 64;
const IST_OFFSET_MINUTES: i64 = 330;

pub type BoxFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

/// Staff authorization metadata fetched from `public.profiles`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StaffProfile {
    pub role: Option<String>,
    pub is_approved: bool,
}

/// Errors returned by [`ReportsStore`] implementations.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ReportsStoreError {
    Unavailable,
}

/// Object-safe persistence interface for staff authorization and ledger export queries.
pub trait ReportsStore: Send + Sync {
    fn fetch_staff_profile(
        &self,
        user_id: Uuid,
    ) -> BoxFuture<'_, Result<Option<StaffProfile>, ReportsStoreError>>;

    fn fetch_ledger_export_rows(
        &self,
        month_year: &str,
    ) -> BoxFuture<'_, Result<Vec<LedgerCsvRow>, ReportsStoreError>>;
}

/// Default no-op reports store used when no database store is wired (e.g. unit tests).
#[derive(Default)]
pub(crate) struct NoopReportsStore;

impl ReportsStore for NoopReportsStore {
    fn fetch_staff_profile(
        &self,
        _user_id: Uuid,
    ) -> BoxFuture<'_, Result<Option<StaffProfile>, ReportsStoreError>> {
        Box::pin(async { Err(ReportsStoreError::Unavailable) })
    }

    fn fetch_ledger_export_rows(
        &self,
        _month_year: &str,
    ) -> BoxFuture<'_, Result<Vec<LedgerCsvRow>, ReportsStoreError>> {
        Box::pin(async { Err(ReportsStoreError::Unavailable) })
    }
}

/// PostgreSQL implementation of [`ReportsStore`].
#[derive(Clone)]
pub struct PostgresReportsStore {
    pool: PgPool,
}

impl PostgresReportsStore {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl ReportsStore for PostgresReportsStore {
    fn fetch_staff_profile(
        &self,
        user_id: Uuid,
    ) -> BoxFuture<'_, Result<Option<StaffProfile>, ReportsStoreError>> {
        Box::pin(async move {
            let row = sqlx::query(
                "SELECT role, is_approved \
                 FROM public.profiles \
                 WHERE id = $1",
            )
            .bind(user_id)
            .fetch_optional(&self.pool)
            .await
            .map_err(|err| {
                tracing::warn!(
                    sqlstate = %sqlstate_of(&err),
                    "Failed to fetch staff profile for ledger export"
                );
                ReportsStoreError::Unavailable
            })?;

            Ok(row.map(|r| StaffProfile {
                role: r.get("role"),
                is_approved: r.get("is_approved"),
            }))
        })
    }

    fn fetch_ledger_export_rows(
        &self,
        month_year: &str,
    ) -> BoxFuture<'_, Result<Vec<LedgerCsvRow>, ReportsStoreError>> {
        let month_year = month_year.to_owned();
        Box::pin(async move {
            query_ledger_export_rows(&self.pool, &month_year)
                .await
                .map_err(|err| {
                    tracing::warn!(
                        sqlstate = %sqlstate_of(&err),
                        "Failed to query rent ledger export"
                    );
                    ReportsStoreError::Unavailable
                })
        })
    }
}

/// Shared PostgreSQL query returning deterministic billing-month rows for CLI and HTTP exports.
pub(crate) async fn query_ledger_export_rows(
    pool: &PgPool,
    month_year: &str,
) -> Result<Vec<LedgerCsvRow>, sqlx::Error> {
    let rows = sqlx::query(
        "SELECT \
           COALESCE(p.room_no, '') AS room_no, \
           COALESCE(p.bed_no, '') AS bed_no, \
           COALESCE(rl.resident_id::text, '') AS resident_id, \
           COALESCE(p.name, '') AS resident_name, \
           rl.month_year, \
           COALESCE(rl.status, '') AS status, \
           COALESCE(rl.amount_due::text, '') AS amount_due, \
           COALESCE(rl.amount_paid, 0)::text AS amount_paid, \
           COALESCE(rl.due_date::text, '') AS due_date, \
           COALESCE(rl.payment_method, '') AS payment_method, \
           COALESCE(rl.upi_reference, '') AS upi_reference \
         FROM public.rent_ledger rl \
         LEFT JOIN public.profiles p ON p.id = rl.resident_id \
         WHERE rl.month_year = $1 \
         ORDER BY COALESCE(p.room_no, ''), COALESCE(p.bed_no, ''), COALESCE(p.name, ''), rl.id::text",
    )
    .bind(month_year)
    .fetch_all(pool)
    .await?;

    rows.into_iter()
        .map(|row| {
            Ok(LedgerCsvRow {
                room_no: row.try_get("room_no")?,
                bed_no: row.try_get("bed_no")?,
                resident_id: row.try_get("resident_id")?,
                resident_name: row.try_get("resident_name")?,
                month_year: row.try_get("month_year")?,
                status: row.try_get("status")?,
                amount_due: row.try_get("amount_due")?,
                amount_paid: row.try_get("amount_paid")?,
                due_date: row.try_get("due_date")?,
                payment_method: row.try_get("payment_method")?,
                upi_reference: row.try_get("upi_reference")?,
            })
        })
        .collect()
}

#[derive(Debug, Deserialize)]
struct LedgerExportQuery {
    #[serde(default)]
    month: Option<String>,
    #[serde(default)]
    format: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ExportFormat {
    Csv,
    Pdf,
}

impl ExportFormat {
    fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "csv" => Some(Self::Csv),
            "pdf" => Some(Self::Pdf),
            _ => None,
        }
    }

    fn extension(self) -> &'static str {
        match self {
            Self::Csv => "csv",
            Self::Pdf => "pdf",
        }
    }
}

/// Authenticated staff-only endpoint streaming a billing-month rent ledger as CSV or PDF.
pub async fn handle_export_ledger<W, S>(
    State(state): State<WorkerAppState<W, S>>,
    headers: HeaderMap,
    RawQuery(raw_query): RawQuery,
) -> Response
where
    W: Send + Sync + 'static,
    S: Send + Sync + 'static,
{
    let user_id =
        match authorize_supabase_user_jwt(&headers, state.config.supabase_jwt_secret.as_deref()) {
            Ok(user_id) => user_id,
            Err((status, body)) => {
                return (status, [(CACHE_CONTROL, "no-store")], body).into_response()
            }
        };

    let profile = match state.reports_store.fetch_staff_profile(user_id).await {
        Ok(Some(profile)) => profile,
        Ok(None) => {
            return no_store_json(StatusCode::FORBIDDEN, json!({ "error": "staff_required" }));
        }
        Err(_) => {
            return no_store_json(
                StatusCode::INTERNAL_SERVER_ERROR,
                json!({ "error": "reports_store_unavailable" }),
            );
        }
    };

    let is_staff_role = profile
        .role
        .as_deref()
        .map(|role| {
            matches!(
                role.trim().to_ascii_lowercase().as_str(),
                "admin" | "warden" | "staff"
            )
        })
        .unwrap_or(false);
    if !profile.is_approved || !is_staff_role {
        return no_store_json(StatusCode::FORBIDDEN, json!({ "error": "staff_required" }));
    }

    let (month, format) = match parse_export_params(raw_query.as_deref()) {
        Ok(parsed) => parsed,
        Err(message) => {
            return no_store_json(
                StatusCode::BAD_REQUEST,
                json!({ "error": "invalid_query", "message": message }),
            );
        }
    };

    let rows = match state.reports_store.fetch_ledger_export_rows(&month).await {
        Ok(rows) => rows,
        Err(_) => {
            return no_store_json(
                StatusCode::INTERNAL_SERVER_ERROR,
                json!({ "error": "reports_store_unavailable" }),
            );
        }
    };

    let filename = export_filename(&month, format);
    let content_disposition = format!("attachment; filename=\"{filename}\"");

    match format {
        ExportFormat::Csv => {
            let csv = format_ledger_csv(&rows);
            (
                StatusCode::OK,
                [
                    (CONTENT_TYPE, "text/csv; charset=utf-8".to_owned()),
                    (CONTENT_DISPOSITION, content_disposition),
                    (CACHE_CONTROL, "no-store".to_owned()),
                ],
                csv,
            )
                .into_response()
        }
        ExportFormat::Pdf => {
            let report_json = match build_pdf_report_json(&month, &rows, Utc::now()) {
                Ok(value) => value.to_string(),
                Err(err) => {
                    tracing::error!(error = %err, "Invalid ledger numeric data for PDF export");
                    return no_store_json(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        json!({ "error": "invalid_ledger_data" }),
                    );
                }
            };
            let render_result = tokio::task::spawn_blocking(move || {
                hostel_shared::pdf::build_bulk_rent_ledger_pdf(
                    &report_json,
                    NOTO_SANS_REGULAR,
                    NOTO_SANS_BOLD,
                )
            })
            .await;

            match render_result {
                Ok(Ok(pdf_bytes)) => (
                    StatusCode::OK,
                    [
                        (CONTENT_TYPE, "application/pdf".to_owned()),
                        (CONTENT_DISPOSITION, content_disposition),
                        (CACHE_CONTROL, "no-store".to_owned()),
                    ],
                    pdf_bytes,
                )
                    .into_response(),
                Ok(Err(err)) => {
                    tracing::error!(error = %err, "Failed rendering ledger export PDF");
                    no_store_json(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        json!({ "error": "pdf_render_failed" }),
                    )
                }
                Err(err) => {
                    tracing::error!(error = %err, "Ledger export PDF task panicked");
                    no_store_json(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        json!({ "error": "pdf_render_failed" }),
                    )
                }
            }
        }
    }
}

fn parse_export_params(raw_query: Option<&str>) -> Result<(String, ExportFormat), &'static str> {
    let query_str = raw_query.unwrap_or("");
    let path_and_query = format!("/?{query_str}");
    let uri = path_and_query
        .parse::<Uri>()
        .map_err(|_| "malformed query string")?;
    let Query(params) =
        Query::<LedgerExportQuery>::try_from_uri(&uri).map_err(|_| "invalid query parameters")?;

    let raw_month = params.month.as_deref().ok_or("month is required")?;
    let month = validate_month(raw_month).map_err(|_| "month must be non-empty")?;
    if month.len() > MAX_MONTH_PARAM_LEN {
        return Err("month exceeds maximum length");
    }

    let raw_format = params.format.as_deref().ok_or("format is required")?;
    let format = ExportFormat::parse(raw_format).ok_or("format must be csv or pdf")?;

    Ok((month, format))
}

fn export_filename(month: &str, format: ExportFormat) -> String {
    let mut slug = String::with_capacity(month.len());
    let mut prev_underscore = true;
    for ch in month.chars() {
        if ch.is_ascii_alphanumeric() {
            slug.push(ch.to_ascii_lowercase());
            prev_underscore = false;
        } else if !prev_underscore {
            slug.push('_');
            prev_underscore = true;
        }
    }
    while slug.ends_with('_') {
        slug.pop();
    }
    if slug.is_empty() {
        slug.push_str("export");
    }
    format!("sabaris_nest_rent_ledger_{slug}.{}", format.extension())
}

pub fn build_pdf_report_json(
    month: &str,
    rows: &[LedgerCsvRow],
    now: DateTime<Utc>,
) -> Result<Value, String> {
    let generated_ist = (now + ChronoDuration::minutes(IST_OFFSET_MINUTES))
        .format("%d %b %Y, %I:%M %p IST")
        .to_string();

    let mut total_expected_paise = 0_i64;
    let mut total_collected_paise = 0_i64;
    let mut total_pending_paise = 0_i64;
    let mut paid_count = 0_u64;
    let mut pending_count = 0_u64;
    let mut pdf_rows = Vec::with_capacity(rows.len());

    for row in rows {
        let due_paise = parse_rupees_to_paise(&row.amount_due)?;
        let paid_paise = parse_rupees_to_paise(&row.amount_paid)?;

        let normalized_status = row.status.trim().to_ascii_lowercase();
        let is_paid = normalized_status == "paid" || (due_paise > 0 && paid_paise >= due_paise);
        let settled_paise = if is_paid {
            paid_paise.max(due_paise)
        } else {
            paid_paise.max(0)
        };
        let outstanding_paise = if is_paid {
            0
        } else {
            due_paise.saturating_sub(paid_paise)
        };

        total_expected_paise = total_expected_paise.saturating_add(due_paise);
        total_collected_paise = total_collected_paise.saturating_add(settled_paise);
        total_pending_paise = total_pending_paise.saturating_add(outstanding_paise);

        if is_paid {
            paid_count += 1;
        } else {
            pending_count += 1;
        }

        let status_label = match normalized_status.as_str() {
            "paid" => "Paid",
            "partial" => "Partial",
            "pending" => "Pending",
            "" => "Unbilled",
            other => other,
        };
        let status_owned = if matches!(
            normalized_status.as_str(),
            "paid" | "partial" | "pending" | ""
        ) {
            status_label.to_owned()
        } else {
            row.status.trim().to_owned()
        };

        let room = if row.room_no.trim().is_empty() {
            "Unassigned"
        } else {
            row.room_no.trim()
        };
        let bed = if row.bed_no.trim().is_empty() {
            "-"
        } else {
            row.bed_no.trim()
        };
        let resident = if row.resident_name.trim().is_empty() {
            "Unknown"
        } else {
            row.resident_name.trim()
        };

        let method = row.payment_method.trim();
        let reference = row.upi_reference.trim();
        let method_ref = match (method.is_empty(), reference.is_empty()) {
            (true, true) => "-".to_owned(),
            (false, true) => method.to_owned(),
            (true, false) => reference.to_owned(),
            (false, false) => format!("{method} · {reference}"),
        };

        pdf_rows.push(json!({
            "room_bed": format!("{room} / {bed}"),
            "resident": resident,
            "status": status_owned,
            "billed": format_inr_paise(due_paise),
            "paid": format_inr_paise(settled_paise),
            "balance": format_inr_paise(outstanding_paise),
            "method_ref": method_ref,
        }));
    }

    let recovery_pct = if total_expected_paise > 0 {
        let ratio = (total_collected_paise as f64 / total_expected_paise as f64).clamp(0.0, 1.0);
        format!("{:.1}", ratio * 100.0)
    } else {
        "0.0".to_owned()
    };

    Ok(json!({
        "title": "Sabari's Nest Hostel",
        "month_label": month,
        "generated_at": generated_ist,
        "summary": {
            "collected_display": format_inr_paise(total_collected_paise),
            "paid_count": paid_count,
            "pending_display": format_inr_paise(total_pending_paise),
            "pending_count": pending_count,
            "expected_display": format_inr_paise(total_expected_paise),
            "recovery_pct": recovery_pct,
            "residents_count": rows.len() as u64,
            "unbilled_count": 0_u64,
        },
        "rows": pdf_rows,
    }))
}

pub fn parse_rupees_to_paise(raw: &str) -> Result<i64, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(0);
    }
    if trimmed.starts_with('-') || trimmed.starts_with('+') {
        return Err(format!("invalid signed monetary amount: {trimmed}"));
    }
    let (whole_str, frac_opt) = match trimmed.split_once('.') {
        Some((w, f)) => (w, Some(f)),
        None => (trimmed, None),
    };
    if !whole_str.bytes().all(|b| b.is_ascii_digit()) {
        return Err(format!("invalid whole rupee digits: {trimmed}"));
    }
    let whole: i64 = if whole_str.is_empty() {
        0
    } else {
        whole_str
            .parse()
            .map_err(|_| format!("rupee amount overflow: {trimmed}"))?
    };

    let (frac, round_up): (i64, bool) = match frac_opt {
        None => (0, false),
        Some(frac_str) => {
            if frac_str.is_empty() || !frac_str.bytes().all(|b| b.is_ascii_digit()) {
                return Err(format!("invalid fractional rupee digits: {trimmed}"));
            }
            let frac_bytes = frac_str.as_bytes();
            let d0 = i64::from(frac_bytes[0] - b'0');
            if frac_bytes.len() == 1 {
                (d0 * 10, false)
            } else {
                let d1 = i64::from(frac_bytes[1] - b'0');
                let round_up = frac_bytes.get(2).is_some_and(|b| *b >= b'5');
                (d0 * 10 + d1, round_up)
            }
        }
    };

    whole
        .checked_mul(100)
        .and_then(|v| v.checked_add(frac))
        .and_then(|v| if round_up { v.checked_add(1) } else { Some(v) })
        .ok_or_else(|| format!("paise amount overflow: {trimmed}"))
}

fn format_inr_paise(paise: i64) -> String {
    let non_neg = paise.max(0);
    let whole = non_neg / 100;
    let rem = non_neg % 100;
    let grouped = format_indian_grouping(whole);
    if rem == 0 {
        format!("₹{grouped}")
    } else {
        format!("₹{grouped}.{rem:02}")
    }
}

fn format_indian_grouping(value: i64) -> String {
    let s = value.max(0).to_string();
    let len = s.len();
    if len <= 3 {
        return s;
    }
    let (head, tail) = s.split_at(len - 3);
    let mut out = String::with_capacity(len + len / 2);
    let head_len = head.len();
    let first_group = if head_len % 2 == 1 { 1 } else { 2 };
    out.push_str(&head[..first_group]);
    let mut idx = first_group;
    while idx < head_len {
        out.push(',');
        out.push_str(&head[idx..idx + 2]);
        idx += 2;
    }
    out.push(',');
    out.push_str(tail);
    out
}

fn sqlstate_of(err: &sqlx::Error) -> String {
    err.as_database_error()
        .and_then(|e| e.code())
        .map(|c| c.into_owned())
        .unwrap_or_default()
}
