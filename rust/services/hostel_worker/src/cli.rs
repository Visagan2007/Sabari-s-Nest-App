use std::fmt::Write as _;
use std::future::Future;
use std::path::PathBuf;

use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use clap::{Parser, Subcommand};
use ed25519_dalek::SigningKey;
use rand_core::OsRng;
use serde::{Deserialize, Serialize};
use sqlx::PgPool;
use thiserror::Error;

pub use hostel_shared::{
    escape_csv_field as escape_csv_cell, format_ledger_csv as render_ledger_csv,
    LedgerCsvRow as LedgerExportRow, LEDGER_CSV_HEADER,
};

use crate::reports::query_ledger_export_rows;
use crate::signing::OutpassSigningKey;

pub const MAX_KID_LEN: usize = 128;

#[derive(Debug, Parser)]
#[command(
    name = "hostel-worker",
    version,
    about = "Sabari's Nest background worker, webhook/signing server, and admin CLI"
)]
pub struct Cli {
    #[command(subcommand)]
    pub command: Option<Command>,
}

impl Cli {
    pub fn resolved_command(self) -> Command {
        self.command.unwrap_or(Command::Serve)
    }
}

#[derive(Debug, Subcommand, PartialEq, Eq)]
pub enum Command {
    /// Start the HTTP webhook/signing server and push outbox dispatcher (default).
    Serve,
    /// Generate a new Ed25519 signing keypair and upsert the public key into public.signing_keys.
    RotateSigningKey {
        #[arg(long)]
        kid: String,
        #[arg(long, default_value_t = false)]
        deactivate_others: bool,
        #[arg(long, default_value_t = false)]
        dry_run: bool,
        #[arg(long, default_value_t = false)]
        force: bool,
    },
    /// Export rent ledger rows for a billing month as formula-safe RFC 4180 CSV.
    ExportLedger {
        #[arg(long)]
        month: String,
        #[arg(long)]
        out: Option<PathBuf>,
    },
    /// Check operational database invariants across outbox, outpasses, signing keys, ledger, and beds.
    ReconcileAudit {
        #[arg(long, default_value_t = false)]
        json: bool,
    },
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum CliError {
    #[error("key id must be 1..=128 printable ASCII characters without whitespace or dots")]
    InvalidKid,
    #[error("month must be non-empty and must not contain NUL bytes")]
    InvalidMonth,
    #[error("output path must be non-empty")]
    InvalidOutputPath,
    #[error("failed to construct Ed25519 signing key")]
    KeyGeneration,
    #[error("database operation failed")]
    Store(#[from] CliStoreError),
    #[error("failed to serialize CLI output")]
    Serialize,
    #[error("failed to write output: {0}")]
    Io(String),
}

#[derive(Debug, Error, Clone, PartialEq, Eq)]
pub enum CliStoreError {
    #[error("signing key id already exists; pass --force to overwrite")]
    KidAlreadyExists,
    #[error("database unavailable")]
    Unavailable,
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct RotateKeyOutput {
    pub kid: String,
    pub algorithm: String,
    pub public_key_b64: String,
    pub private_key_b64: String,
    pub persisted: bool,
    pub deactivated_others: bool,
}

impl std::fmt::Debug for RotateKeyOutput {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("RotateKeyOutput")
            .field("kid", &self.kid)
            .field("algorithm", &self.algorithm)
            .field("public_key_b64", &self.public_key_b64)
            .field("private_key_b64", &"[REDACTED]")
            .field("persisted", &self.persisted)
            .field("deactivated_others", &self.deactivated_others)
            .finish()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct AuditReport {
    pub outbox_pending: i64,
    pub outbox_failed: i64,
    pub overdue_approved_outpasses: i64,
    pub unsigned_approved_outpasses: i64,
    pub active_signing_keys: i64,
    pub ledger_overpaid_or_mismatch: i64,
    pub bed_occupancy_mismatches: i64,
}

pub trait SigningKeyStore: Send + Sync {
    fn upsert_signing_key(
        &self,
        kid: &str,
        public_key_b64: &str,
        deactivate_others: bool,
        force: bool,
    ) -> impl Future<Output = Result<(), CliStoreError>> + Send;
}

pub trait LedgerExportStore: Send + Sync {
    fn fetch_ledger_rows(
        &self,
        month_year: &str,
    ) -> impl Future<Output = Result<Vec<LedgerExportRow>, CliStoreError>> + Send;
}

pub trait AuditStore: Send + Sync {
    fn collect_audit_report(
        &self,
    ) -> impl Future<Output = Result<AuditReport, CliStoreError>> + Send;
}

#[derive(Clone)]
pub struct PostgresSigningKeyStore {
    pool: PgPool,
}

impl PostgresSigningKeyStore {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl SigningKeyStore for PostgresSigningKeyStore {
    async fn upsert_signing_key(
        &self,
        kid: &str,
        public_key_b64: &str,
        deactivate_others: bool,
        force: bool,
    ) -> Result<(), CliStoreError> {
        let mut tx = self.pool.begin().await.map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to begin signing key rotation tx");
            CliStoreError::Unavailable
        })?;

        if force {
            sqlx::query(
                "INSERT INTO public.signing_keys (kid, algorithm, public_key_b64, is_active) \
                 VALUES ($1, 'ed25519', $2, true) \
                 ON CONFLICT (kid) DO UPDATE \
                 SET public_key_b64 = EXCLUDED.public_key_b64, is_active = true",
            )
            .bind(kid)
            .bind(public_key_b64)
            .execute(&mut *tx)
            .await
            .map_err(|err| {
                tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to overwrite signing key");
                CliStoreError::Unavailable
            })?;
        } else {
            let inserted = sqlx::query(
                "INSERT INTO public.signing_keys (kid, algorithm, public_key_b64, is_active) \
                 VALUES ($1, 'ed25519', $2, true) \
                 ON CONFLICT (kid) DO NOTHING",
            )
            .bind(kid)
            .bind(public_key_b64)
            .execute(&mut *tx)
            .await
            .map_err(|err| {
                tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to insert signing key");
                CliStoreError::Unavailable
            })?;

            if inserted.rows_affected() == 0 {
                return Err(CliStoreError::KidAlreadyExists);
            }
        }

        if deactivate_others {
            sqlx::query(
                "UPDATE public.signing_keys \
                 SET is_active = false \
                 WHERE kid <> $1 AND is_active = true",
            )
            .bind(kid)
            .execute(&mut *tx)
            .await
            .map_err(|err| {
                tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to deactivate previous signing keys");
                CliStoreError::Unavailable
            })?;
        }

        tx.commit().await.map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to commit signing key rotation tx");
            CliStoreError::Unavailable
        })?;

        Ok(())
    }
}

#[derive(Clone)]
pub struct PostgresLedgerExportStore {
    pool: PgPool,
}

impl PostgresLedgerExportStore {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl LedgerExportStore for PostgresLedgerExportStore {
    async fn fetch_ledger_rows(
        &self,
        month_year: &str,
    ) -> Result<Vec<LedgerExportRow>, CliStoreError> {
        query_ledger_export_rows(&self.pool, month_year)
            .await
            .map_err(|err| {
                tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to query rent ledger export");
                CliStoreError::Unavailable
            })
    }
}

#[derive(Clone)]
pub struct PostgresAuditStore {
    pool: PgPool,
}

impl PostgresAuditStore {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl AuditStore for PostgresAuditStore {
    async fn collect_audit_report(&self) -> Result<AuditReport, CliStoreError> {
        let (outbox_pending, outbox_failed): (i64, i64) = sqlx::query_as(
            "SELECT \
               COUNT(*) FILTER (WHERE status = 'pending'), \
               COUNT(*) FILTER (WHERE status = 'failed') \
             FROM private.push_outbox",
        )
        .fetch_one(&self.pool)
        .await
        .map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to audit private.push_outbox");
            CliStoreError::Unavailable
        })?;

        let (overdue_approved_outpasses, unsigned_approved_outpasses): (i64, i64) = sqlx::query_as(
            "SELECT \
               COUNT(*) FILTER (WHERE lower(status) = 'approved' AND return_time <= now()), \
               COUNT(*) FILTER (WHERE lower(status) = 'approved' AND (qr_signature IS NULL OR signed_kid IS NULL)) \
             FROM public.outpasses",
        )
        .fetch_one(&self.pool)
        .await
        .map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to audit public.outpasses");
            CliStoreError::Unavailable
        })?;

        let active_signing_keys: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM public.signing_keys WHERE is_active = true",
        )
        .fetch_one(&self.pool)
        .await
        .map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to audit public.signing_keys");
            CliStoreError::Unavailable
        })?;

        let ledger_overpaid_or_mismatch: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) \
             FROM public.rent_ledger \
             WHERE COALESCE(amount_paid, 0) > amount_due \
                OR (lower(trim(COALESCE(status, ''))) = 'paid' AND COALESCE(amount_paid, 0) < amount_due)",
        )
        .fetch_one(&self.pool)
        .await
        .map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to audit public.rent_ledger");
            CliStoreError::Unavailable
        })?;

        let bed_occupancy_mismatches: i64 = sqlx::query_scalar(
            "SELECT \
               (SELECT COUNT(*) \
                FROM public.beds b \
                LEFT JOIN public.rooms r ON r.id = b.room_id \
                LEFT JOIN public.profiles p ON p.id = b.resident_id \
                WHERE (b.resident_id IS NOT NULL) <> COALESCE(b.is_occupied, false) \
                   OR (b.resident_id IS NOT NULL AND ( \
                        r.id IS NULL \
                        OR p.id IS NULL \
                        OR lower(trim(r.room_number)) IS DISTINCT FROM lower(trim(p.room_no)) \
                        OR private.canonical_bed_key(b.bed_identifier) IS DISTINCT FROM private.canonical_bed_key(p.bed_no) \
                      ))) \
               + \
               (SELECT COUNT(*) \
                FROM public.profiles p \
                WHERE (p.room_no IS NOT NULL OR p.bed_no IS NOT NULL) \
                  AND NOT EXISTS ( \
                    SELECT 1 \
                    FROM public.beds b \
                    WHERE b.resident_id = p.id \
                  ))",
        )
        .fetch_one(&self.pool)
        .await
        .map_err(|err| {
            tracing::warn!(sqlstate = %sqlstate_of(&err), "Failed to audit bed occupancy");
            CliStoreError::Unavailable
        })?;

        Ok(AuditReport {
            outbox_pending,
            outbox_failed,
            overdue_approved_outpasses,
            unsigned_approved_outpasses,
            active_signing_keys,
            ledger_overpaid_or_mismatch,
            bed_occupancy_mismatches,
        })
    }
}

pub fn validate_kid(raw: &str) -> Result<String, CliError> {
    if raw.is_empty()
        || raw.len() > MAX_KID_LEN
        || raw.trim() != raw
        || !raw.bytes().all(|b| b.is_ascii_graphic() && b != b'.')
    {
        return Err(CliError::InvalidKid);
    }
    Ok(raw.to_owned())
}

pub fn validate_month(raw: &str) -> Result<String, CliError> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return Err(CliError::InvalidMonth);
    }
    Ok(trimmed.to_owned())
}

pub fn generate_signing_keypair(
    kid: &str,
    deactivate_others: bool,
    persisted: bool,
) -> Result<RotateKeyOutput, CliError> {
    let kid = validate_kid(kid)?;
    let generated = SigningKey::generate(&mut OsRng);
    let mut seed = generated.to_bytes();
    let private_key_b64 = STANDARD.encode(seed);
    let signing_key =
        OutpassSigningKey::from_bytes(kid.clone(), seed).map_err(|_| CliError::KeyGeneration)?;
    seed.fill(0);
    let public_key_b64 = signing_key.public_key_b64();

    Ok(RotateKeyOutput {
        kid,
        algorithm: "ed25519".to_owned(),
        public_key_b64,
        private_key_b64,
        persisted,
        deactivated_others: deactivate_others,
    })
}

pub async fn run_rotate_signing_key<S: SigningKeyStore>(
    store: &S,
    kid: &str,
    deactivate_others: bool,
    dry_run: bool,
    force: bool,
) -> Result<RotateKeyOutput, CliError> {
    let output = generate_signing_keypair(kid, deactivate_others, !dry_run)?;
    if !dry_run {
        store
            .upsert_signing_key(
                &output.kid,
                &output.public_key_b64,
                deactivate_others,
                force,
            )
            .await?;
    }
    Ok(output)
}

pub async fn run_export_ledger<S: LedgerExportStore>(
    store: &S,
    month: &str,
) -> Result<String, CliError> {
    let month = validate_month(month)?;
    let rows = store.fetch_ledger_rows(&month).await?;
    Ok(render_ledger_csv(&rows))
}

pub fn validate_output_path(out: Option<PathBuf>) -> Result<Option<PathBuf>, CliError> {
    match out {
        None => Ok(None),
        Some(path) if path.as_os_str() == "-" => Ok(None),
        Some(path) if path.to_string_lossy().trim().is_empty() => Err(CliError::InvalidOutputPath),
        Some(path) => Ok(Some(path)),
    }
}

pub fn write_ledger_csv(csv: &str, out: Option<PathBuf>) -> Result<(), CliError> {
    match validate_output_path(out)? {
        None => {
            print!("{csv}");
            Ok(())
        }
        Some(path) => {
            std::fs::write(path, csv.as_bytes()).map_err(|err| CliError::Io(err.to_string()))
        }
    }
}

pub async fn run_reconcile_audit<S: AuditStore>(store: &S) -> Result<AuditReport, CliError> {
    Ok(store.collect_audit_report().await?)
}

pub fn format_audit_report(report: &AuditReport, json: bool) -> Result<String, CliError> {
    if json {
        serde_json::to_string_pretty(report).map_err(|_| CliError::Serialize)
    } else {
        let mut out = String::new();
        let _ = writeln!(out, "outbox_pending: {}", report.outbox_pending);
        let _ = writeln!(out, "outbox_failed: {}", report.outbox_failed);
        let _ = writeln!(
            out,
            "overdue_approved_outpasses: {}",
            report.overdue_approved_outpasses
        );
        let _ = writeln!(
            out,
            "unsigned_approved_outpasses: {}",
            report.unsigned_approved_outpasses
        );
        let _ = writeln!(out, "active_signing_keys: {}", report.active_signing_keys);
        let _ = writeln!(
            out,
            "ledger_overpaid_or_mismatch: {}",
            report.ledger_overpaid_or_mismatch
        );
        let _ = write!(
            out,
            "bed_occupancy_mismatches: {}",
            report.bed_occupancy_mismatches
        );
        Ok(out)
    }
}

fn sqlstate_of(err: &sqlx::Error) -> String {
    err.as_database_error()
        .and_then(|e| e.code())
        .map(|c| c.into_owned())
        .unwrap_or_default()
}
