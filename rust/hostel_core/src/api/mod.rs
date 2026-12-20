pub mod bulk_pdf;
pub mod imaging;
pub mod offline_store;
pub mod qr_crypto;
pub mod scanner;

/// Initializes the `hostel_core` library's default FRB logging and utility hooks.
#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// Returns `"hostel_core:ok:<semver>"` to verify the Rust FFI bridge is active.
pub fn core_health_ping() -> String {
    format!("hostel_core:ok:{}", env!("CARGO_PKG_VERSION"))
}
