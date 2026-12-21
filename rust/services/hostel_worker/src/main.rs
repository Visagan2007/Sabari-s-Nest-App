use std::net::{Ipv4Addr, SocketAddr};
use std::path::PathBuf;
use std::process::ExitCode;
use std::str::FromStr;

use clap::Parser;
use sqlx::postgres::{PgConnectOptions, PgPoolOptions};
use sqlx::PgPool;
use tokio::net::TcpListener;
use tokio_util::sync::CancellationToken;
use tracing_subscriber::EnvFilter;

use hostel_worker::cli::{
    format_audit_report, generate_signing_keypair, run_export_ledger, run_reconcile_audit,
    run_rotate_signing_key, validate_month, validate_output_path, write_ledger_csv, Cli, Command,
    PostgresAuditStore, PostgresLedgerExportStore, PostgresSigningKeyStore,
};
use hostel_worker::push_dispatcher::{run_listener_loop, PostgresOutboxStore, PushDispatcher};
use hostel_worker::reports::PostgresReportsStore;
use hostel_worker::scheduler::{
    run_scheduler_loop, PostgresSchedulerStore, DEFAULT_SCHEDULER_INTERVAL,
};
use hostel_worker::signing::{run_signing_listener_loop, PostgresSigningStore};
use hostel_worker::webhooks::PostgresWebhookStore;
use hostel_worker::{app_with_state, WorkerAppState, WorkerConfig};

#[tokio::main]
async fn main() -> ExitCode {
    tracing_subscriber::fmt()
        .with_writer(std::io::stderr)
        .with_env_filter(
            EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info")),
        )
        .init();

    let cli = Cli::parse();
    match cli.resolved_command() {
        Command::Serve => run_serve().await,
        Command::RotateSigningKey {
            kid,
            deactivate_others,
            dry_run,
            force,
        } => run_rotate_cmd(&kid, deactivate_others, dry_run, force).await,
        Command::ExportLedger { month, out } => run_export_cmd(&month, out).await,
        Command::ReconcileAudit { json } => run_audit_cmd(json).await,
    }
}

async fn connect_cli_pool() -> Result<PgPool, ExitCode> {
    let database_url = match std::env::var("DATABASE_URL")
        .ok()
        .map(|v| v.trim().to_owned())
        .filter(|v| !v.is_empty())
    {
        Some(url) => url,
        None => {
            tracing::error!("DATABASE_URL must be set and non-empty");
            return Err(ExitCode::FAILURE);
        }
    };

    let connect_options = match PgConnectOptions::from_str(&database_url) {
        Ok(opts) => opts,
        Err(_) => {
            tracing::error!("Invalid DATABASE_URL format");
            return Err(ExitCode::FAILURE);
        }
    };

    PgPoolOptions::new()
        .max_connections(2)
        .connect_with(connect_options)
        .await
        .map_err(|_| {
            tracing::error!("Failed to connect to PostgreSQL");
            ExitCode::FAILURE
        })
}

async fn run_rotate_cmd(
    kid: &str,
    deactivate_others: bool,
    dry_run: bool,
    force: bool,
) -> ExitCode {
    let output = if dry_run {
        match generate_signing_keypair(kid, deactivate_others, false) {
            Ok(output) => output,
            Err(err) => {
                tracing::error!(error = %err, "Signing key dry-run failed");
                return ExitCode::FAILURE;
            }
        }
    } else {
        let pool = match connect_cli_pool().await {
            Ok(pool) => pool,
            Err(code) => return code,
        };
        let store = PostgresSigningKeyStore::new(pool);
        match run_rotate_signing_key(&store, kid, deactivate_others, false, force).await {
            Ok(output) => output,
            Err(err) => {
                tracing::error!(error = %err, "Signing key rotation failed");
                return ExitCode::FAILURE;
            }
        }
    };

    // Emit the newly generated private seed once to stdout only; never log it via tracing.
    match serde_json::to_string_pretty(&output) {
        Ok(json) => {
            println!("{json}");
            ExitCode::SUCCESS
        }
        Err(_) => {
            tracing::error!("Failed to serialize signing key output");
            ExitCode::FAILURE
        }
    }
}

async fn run_export_cmd(month: &str, out: Option<PathBuf>) -> ExitCode {
    let month = match validate_month(month) {
        Ok(month) => month,
        Err(err) => {
            tracing::error!(error = %err, "Invalid ledger export month");
            return ExitCode::FAILURE;
        }
    };
    let out = match validate_output_path(out) {
        Ok(out) => out,
        Err(err) => {
            tracing::error!(error = %err, "Invalid ledger export output path");
            return ExitCode::FAILURE;
        }
    };

    let pool = match connect_cli_pool().await {
        Ok(pool) => pool,
        Err(code) => return code,
    };
    let store = PostgresLedgerExportStore::new(pool);
    let csv = match run_export_ledger(&store, &month).await {
        Ok(csv) => csv,
        Err(err) => {
            tracing::error!(error = %err, "Ledger export failed");
            return ExitCode::FAILURE;
        }
    };

    if let Err(err) = write_ledger_csv(&csv, out) {
        tracing::error!(error = %err, "Failed to write ledger CSV");
        return ExitCode::FAILURE;
    }

    ExitCode::SUCCESS
}

async fn run_audit_cmd(json: bool) -> ExitCode {
    let pool = match connect_cli_pool().await {
        Ok(pool) => pool,
        Err(code) => return code,
    };
    let store = PostgresAuditStore::new(pool);
    let report = match run_reconcile_audit(&store).await {
        Ok(report) => report,
        Err(err) => {
            tracing::error!(error = %err, "Audit reconciliation failed");
            return ExitCode::FAILURE;
        }
    };

    match format_audit_report(&report, json) {
        Ok(rendered) => {
            println!("{rendered}");
            ExitCode::SUCCESS
        }
        Err(err) => {
            tracing::error!(error = %err, "Failed to format audit report");
            ExitCode::FAILURE
        }
    }
}

async fn run_serve() -> ExitCode {
    let config = match WorkerConfig::from_env() {
        Ok(cfg) => cfg,
        Err(err) => {
            tracing::error!(error = %err, "Invalid worker configuration");
            return ExitCode::FAILURE;
        }
    };

    let connect_options = match PgConnectOptions::from_str(&config.database_url) {
        Ok(opts) => opts,
        Err(_) => {
            tracing::error!("Invalid DATABASE_URL format");
            return ExitCode::FAILURE;
        }
    };

    let pool = PgPoolOptions::new()
        .max_connections(5)
        .connect_lazy_with(connect_options);

    let dispatcher = match PushDispatcher::new(config.onesignal.clone(), config.batch_size) {
        Ok(dispatcher) => dispatcher,
        Err(err) => {
            tracing::error!(error = %err, "Failed to initialize push dispatcher");
            return ExitCode::FAILURE;
        }
    };

    if config.onesignal.is_none() {
        tracing::warn!(
            "OneSignal credentials incomplete or unset; queued notifications will be marked failed with onesignal_unconfigured"
        );
    }
    if config.webhook_secret.is_none() {
        tracing::warn!(
            "PAYMENT_WEBHOOK_SECRET unset; POST /webhooks/payments will respond 503 Service Unavailable"
        );
    }
    if config.internal_secret.is_none() || config.signing_key.is_none() {
        tracing::warn!(
            "WORKER_INTERNAL_SECRET or OUTPASS_ED25519_* unset; POST /internal/outpasses/sign will respond 503 Service Unavailable"
        );
    }
    if config.supabase_jwt_secret.is_none() || config.signing_key.is_none() {
        tracing::warn!(
            "SUPABASE_JWT_SECRET or OUTPASS_ED25519_* unset; GET /v1/resident/id-token will respond 503 Service Unavailable"
        );
    }
    if config.supabase_jwt_secret.is_none() {
        tracing::warn!(
            "SUPABASE_JWT_SECRET unset; GET /v1/admin/ledger/export will respond 503 Service Unavailable"
        );
    }

    let addr = SocketAddr::from((Ipv4Addr::UNSPECIFIED, config.port));
    let listener = match TcpListener::bind(addr).await {
        Ok(listener) => listener,
        Err(err) => {
            tracing::error!(port = config.port, error = %err, "Failed to bind HTTP listener");
            return ExitCode::FAILURE;
        }
    };

    let shutdown = CancellationToken::new();
    let shutdown_worker = shutdown.clone();
    let shutdown_signing = shutdown.clone();
    let shutdown_scheduler = shutdown.clone();
    let db_url = config.database_url.clone();
    let signing_db_url = config.database_url.clone();
    let store = PostgresOutboxStore::new(pool.clone());
    let webhook_store = PostgresWebhookStore::new(pool.clone());
    let signing_store = PostgresSigningStore::new(pool.clone());
    let reports_store = PostgresReportsStore::new(pool.clone());
    let scheduler_store = PostgresSchedulerStore::new(pool);
    let fallback_interval = config.fallback_poll_interval;
    let router_state = WorkerAppState::new(config.clone(), webhook_store, signing_store.clone())
        .with_reports_store(reports_store);

    let worker_handle = tokio::spawn(async move {
        run_listener_loop(
            db_url,
            store,
            dispatcher,
            fallback_interval,
            shutdown_worker,
        )
        .await;
    });

    let signing_key = config.signing_key.clone();
    let signing_batch_size = config.batch_size;
    let signing_handle = tokio::spawn(async move {
        run_signing_listener_loop(
            signing_db_url,
            signing_store,
            signing_key,
            signing_batch_size,
            fallback_interval,
            shutdown_signing,
        )
        .await;
    });

    let scheduler_handle = tokio::spawn(async move {
        run_scheduler_loop(
            scheduler_store,
            DEFAULT_SCHEDULER_INTERVAL,
            shutdown_scheduler,
        )
        .await;
    });

    let shutdown_signals = shutdown.clone();
    tokio::spawn(async move {
        wait_for_shutdown_signal().await;
        tracing::info!("Shutdown signal received; draining active tasks");
        shutdown_signals.cancel();
    });

    tracing::info!(
        port = config.port,
        onesignal_configured = config.onesignal.is_some(),
        webhook_configured = config.webhook_secret.is_some(),
        signing_configured = config.internal_secret.is_some() && config.signing_key.is_some(),
        id_token_auth_configured =
            config.supabase_jwt_secret.is_some() && config.signing_key.is_some(),
        "hostel_worker started"
    );

    let serve_result = axum::serve(listener, app_with_state(router_state))
        .with_graceful_shutdown(shutdown.clone().cancelled_owned())
        .await;

    shutdown.cancel();
    if let Err(err) = worker_handle.await {
        tracing::error!(error = %err, "Push dispatcher task panicked");
        return ExitCode::FAILURE;
    }
    if let Err(err) = signing_handle.await {
        tracing::error!(error = %err, "Outpass signing listener task panicked");
        return ExitCode::FAILURE;
    }
    if let Err(err) = scheduler_handle.await {
        tracing::error!(error = %err, "Maintenance scheduler task panicked");
        return ExitCode::FAILURE;
    }

    if let Err(err) = serve_result {
        tracing::error!(error = %err, "HTTP server exited with error");
        return ExitCode::FAILURE;
    }

    tracing::info!("hostel_worker stopped cleanly");
    ExitCode::SUCCESS
}

async fn wait_for_shutdown_signal() {
    let ctrl_c = async {
        if let Err(err) = tokio::signal::ctrl_c().await {
            tracing::error!(error = %err, "Failed to listen for Ctrl+C signal");
        }
    };

    #[cfg(unix)]
    let terminate = async {
        match tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
            Ok(mut stream) => {
                stream.recv().await;
            }
            Err(err) => {
                tracing::error!(error = %err, "Failed to install SIGTERM handler");
                std::future::pending::<()>().await;
            }
        }
    };

    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();

    tokio::select! {
        _ = ctrl_c => {}
        _ = terminate => {}
    }
}
