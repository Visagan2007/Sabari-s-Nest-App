pub mod bulk_pdf;
pub mod csv_export;
pub mod imaging;
pub mod offline_store;
pub mod qr_crypto;
pub mod receipt_pdf;
pub mod scanner;

/// Runs CPU-bound work off the UI thread on native hosts (Tokio blocking pool)
/// and directly inside FRB's single-threaded `spawn_local` executor on Web so
/// WASM builds need neither `WorkerPool` nor COOP/COEP shared memory.
#[cfg(not(target_family = "wasm"))]
pub(crate) async fn run_cpu_task<F, R>(f: F) -> Result<R, String>
where
    F: FnOnce() -> R + Send + 'static,
    R: Send + 'static,
{
    flutter_rust_bridge::spawn_blocking_with(f, ())
        .await
        .map_err(|err| format!("task_join_failed:{err}"))
}

#[cfg(target_family = "wasm")]
pub(crate) async fn run_cpu_task<F, R>(f: F) -> Result<R, String>
where
    F: FnOnce() -> R + Send + 'static,
    R: Send + 'static,
{
    Ok(f())
}

/// Initializes the `hostel_core` library's default FRB logging and utility hooks.
#[flutter_rust_bridge::frb(init)]
pub async fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// Returns `"hostel_core:ok:<semver>"` to verify the Rust FFI/WASM bridge is active.
pub async fn core_health_ping() -> String {
    run_cpu_task(|| format!("hostel_core:ok:{}", env!("CARGO_PKG_VERSION")))
        .await
        .unwrap_or_else(|err| format!("hostel_core:error:{err}"))
}
