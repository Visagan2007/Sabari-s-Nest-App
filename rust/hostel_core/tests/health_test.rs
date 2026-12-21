#[tokio::test]
async fn core_health_ping_returns_versioned_status() {
    let ping = hostel_core::api::core_health_ping().await;
    assert!(
        ping.starts_with("hostel_core:ok:"),
        "unexpected ping response: {ping}"
    );
}
