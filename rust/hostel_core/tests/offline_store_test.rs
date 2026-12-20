use std::fs;
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};
use std::time::{SystemTime, UNIX_EPOCH};

use hostel_core::api::offline_store::{
    ack_mutation, enqueue_mutation, init_store, peek_pending_mutations, search_records,
    upsert_records, wipe_scope,
};
use serde_json::Value;

static TEST_LOCK: Mutex<()> = Mutex::new(());

fn lock_store() -> MutexGuard<'static, ()> {
    TEST_LOCK
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

struct TempDbDir(PathBuf);

impl TempDbDir {
    fn new(label: &str) -> Self {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = std::env::temp_dir().join(format!(
            "hostel_core_offline_test_{label}_{}_{nanos}",
            std::process::id()
        ));
        let _ = fs::create_dir_all(&dir);
        Self(dir)
    }

    fn db_path(&self) -> String {
        self.0.join("store.db").to_string_lossy().into_owned()
    }
}

impl Drop for TempDbDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

const KEY_A: &str = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff";
const KEY_B: &str = "ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100";

fn assert_file_has_no_plaintext(path: &str, needles: &[&str]) {
    let bytes = match fs::read(path) {
        Ok(b) => b,
        Err(_) => return,
    };
    for needle in needles {
        let target = needle.as_bytes();
        let found = bytes.windows(target.len()).any(|w| w == target);
        assert!(
            !found,
            "expected encrypted file {path} not to contain {needle:?}"
        );
    }
}

#[test]
fn rejects_invalid_hex_keys_without_leaking_key_material() {
    let _guard = lock_store();
    let dir = TempDbDir::new("invalid_key");
    let short_secret = "abcd1234";
    let err = init_store(dir.db_path(), short_secret.into(), "scope-a".into())
        .expect_err("short key must fail");
    assert!(!err.contains(short_secret));

    let bad_hex = "z".repeat(64);
    let err = init_store(dir.db_path(), bad_hex.clone(), "scope-a".into())
        .expect_err("non-hex key must fail");
    assert!(!err.contains(&bad_hex));
}

#[test]
fn wrong_key_reopen_fails_and_right_key_supports_fts5_prefix_search() {
    let _guard = lock_store();
    let dir = TempDbDir::new("encrypt_fts");
    let db_path = dir.db_path();

    init_store(db_path.clone(), KEY_A.into(), "scope-a".into()).expect("init store with valid key");

    let rows = serde_json::json!([
        {
            "id": "res-1",
            "search_text": "Kavya Nair Room 204 Bed A",
            "payload_json": "{\"id\":\"res-1\",\"name\":\"Kavya\",\"room_no\":\"204\"}",
            "updated_at_ms": 1760000000000_i64
        },
        {
            "id": "res-2",
            "search_text": "Arjun Kumar Room 101 Bed B",
            "payload_json": "{\"id\":\"res-2\",\"name\":\"Arjun\",\"room_no\":\"101\"}",
            "updated_at_ms": 1760000001000_i64
        }
    ])
    .to_string();

    let count = upsert_records("scope-a".into(), "residents".into(), rows).expect("upsert records");
    assert_eq!(count, 2);

    // Ensure raw database and WAL files are encrypted at rest.
    assert_file_has_no_plaintext(&db_path, &["SQLite format 3", "Kavya", "Arjun"]);
    assert_file_has_no_plaintext(
        &format!("{db_path}-wal"),
        &["SQLite format 3", "Kavya", "Arjun"],
    );

    // Reopening with the wrong key must fail deterministically.
    assert!(
        init_store(db_path.clone(), KEY_B.into(), "scope-a".into()).is_err(),
        "reopening encrypted DB with wrong key must fail"
    );

    // Reopening with the right key restores full FTS5 prefix search.
    init_store(db_path, KEY_A.into(), "scope-a".into()).expect("reopen with right key");
    let hits_raw =
        search_records("scope-a".into(), "residents".into(), "kav".into(), 20).expect("search kav");
    let hits: Value = serde_json::from_str(&hits_raw).expect("valid JSON hits");
    let arr = hits.as_array().expect("JSON array");
    assert_eq!(arr.len(), 1);
    assert_eq!(arr[0]["id"], "res-1");
    let payload: Value = serde_json::from_str(
        arr[0]["payload_json"]
            .as_str()
            .expect("payload_json string"),
    )
    .expect("valid payload json");
    assert_eq!(payload["name"], "Kavya");
    assert_eq!(payload["room_no"], "204");

    // Punctuation and FTS5 operators must not crash or error.
    for hostile in ["", "   ", "-", "*", "(", "\"", "OR", "AND NOT", "***(((\""] {
        let res = search_records("scope-a".into(), "residents".into(), hostile.into(), 20)
            .expect("hostile query must not error");
        let parsed: Value = serde_json::from_str(&res).expect("valid JSON");
        assert!(parsed.is_array());
        if hostile.trim().is_empty()
            || hostile == "-"
            || hostile == "*"
            || hostile == "("
            || hostile == "\""
            || hostile == "***(((\""
        {
            assert_eq!(parsed.as_array().expect("array").len(), 0);
        }
    }
}

#[test]
fn outbox_is_idempotent_fifo_and_ack_scoped() {
    let _guard = lock_store();
    let dir = TempDbDir::new("outbox");
    init_store(dir.db_path(), KEY_A.into(), "scope-a".into()).expect("init store");

    enqueue_mutation(
        "scope-a".into(),
        "op-1".into(),
        "mess_opt_in".into(),
        "{\"meal\":\"lunch\"}".into(),
        200,
    )
    .expect("enqueue op-1");
    enqueue_mutation(
        "scope-a".into(),
        "op-1".into(),
        "mess_opt_in".into(),
        "{\"meal\":\"dinner\"}".into(),
        250,
    )
    .expect("duplicate op-1 should be ignored");
    enqueue_mutation(
        "scope-a".into(),
        "op-2".into(),
        "ticket_note".into(),
        "{\"note\":\"fixed\"}".into(),
        100,
    )
    .expect("enqueue op-2");

    let pending_raw = peek_pending_mutations("scope-a".into(), 10).expect("peek");
    let pending: Value = serde_json::from_str(&pending_raw).expect("valid json");
    let items = pending.as_array().expect("array");
    assert_eq!(items.len(), 2);
    // FIFO ordering by created_at_ms ascending.
    assert_eq!(items[0]["op_id"], "op-2");
    assert_eq!(items[1]["op_id"], "op-1");
    assert_eq!(items[1]["payload_json"], "{\"meal\":\"lunch\"}");

    // Acking wrong scope must not delete scope-a's item.
    ack_mutation("scope-b".into(), "op-2".into()).expect("ack wrong scope");
    let still_two: Value =
        serde_json::from_str(&peek_pending_mutations("scope-a".into(), 10).expect("peek"))
            .expect("json");
    assert_eq!(still_two.as_array().expect("array").len(), 2);

    ack_mutation("scope-a".into(), "op-2".into()).expect("ack op-2");
    let remaining: Value =
        serde_json::from_str(&peek_pending_mutations("scope-a".into(), 10).expect("peek"))
            .expect("json");
    let rem = remaining.as_array().expect("array");
    assert_eq!(rem.len(), 1);
    assert_eq!(rem[0]["op_id"], "op-1");
}

#[test]
fn wipe_scope_deletes_only_target_scope_cache_fts_and_outbox() {
    let _guard = lock_store();
    let dir = TempDbDir::new("wipe");
    init_store(dir.db_path(), KEY_A.into(), "scope-a".into()).expect("init store");

    let rows_a = serde_json::json!([{
        "id": "a-1",
        "search_text": "Kavya Room 204",
        "payload_json": "{\"name\":\"Kavya\"}",
        "updated_at_ms": 1000
    }])
    .to_string();
    let rows_b = serde_json::json!([{
        "id": "b-1",
        "search_text": "Kavya Room 305",
        "payload_json": "{\"name\":\"Kavya B\"}",
        "updated_at_ms": 2000
    }])
    .to_string();

    upsert_records("scope-a".into(), "residents".into(), rows_a).expect("upsert a");
    upsert_records("scope-b".into(), "residents".into(), rows_b).expect("upsert b");
    enqueue_mutation(
        "scope-a".into(),
        "op-a".into(),
        "sync".into(),
        "{}".into(),
        100,
    )
    .expect("enqueue a");
    enqueue_mutation(
        "scope-b".into(),
        "op-b".into(),
        "sync".into(),
        "{}".into(),
        100,
    )
    .expect("enqueue b");

    wipe_scope("scope-a".into()).expect("wipe scope-a");

    let hits_a: Value = serde_json::from_str(
        &search_records("scope-a".into(), "residents".into(), "kav".into(), 20).expect("search a"),
    )
    .expect("json");
    assert_eq!(hits_a.as_array().expect("array").len(), 0);
    let outbox_a: Value =
        serde_json::from_str(&peek_pending_mutations("scope-a".into(), 20).expect("peek a"))
            .expect("json");
    assert_eq!(outbox_a.as_array().expect("array").len(), 0);

    let hits_b: Value = serde_json::from_str(
        &search_records("scope-b".into(), "residents".into(), "kav".into(), 20).expect("search b"),
    )
    .expect("json");
    assert_eq!(hits_b.as_array().expect("array").len(), 1);
    assert_eq!(hits_b[0]["id"], "b-1");
    let outbox_b: Value =
        serde_json::from_str(&peek_pending_mutations("scope-b".into(), 20).expect("peek b"))
            .expect("json");
    assert_eq!(outbox_b.as_array().expect("array").len(), 1);
    assert_eq!(outbox_b[0]["op_id"], "op-b");
}

#[test]
fn updating_existing_record_replaces_fts_tokens_via_rowid() {
    let _guard = lock_store();
    let dir = TempDbDir::new("fts_update");
    init_store(dir.db_path(), KEY_A.into(), "scope-a".into()).expect("init store");

    let initial = serde_json::json!([{
        "id": "res-1",
        "search_text": "Kavya Nair Room 204",
        "payload_json": "{\"id\":\"res-1\",\"name\":\"Kavya\",\"room_no\":\"204\"}",
        "updated_at_ms": 1000
    }])
    .to_string();
    upsert_records("scope-a".into(), "residents".into(), initial).expect("insert initial");

    let updated = serde_json::json!([{
        "id": "res-1",
        "search_text": "Meera Iyer Room 302",
        "payload_json": "{\"id\":\"res-1\",\"name\":\"Meera\",\"room_no\":\"302\"}",
        "updated_at_ms": 2000
    }])
    .to_string();
    upsert_records("scope-a".into(), "residents".into(), updated).expect("update existing");

    let old_hits: Value = serde_json::from_str(
        &search_records("scope-a".into(), "residents".into(), "kav".into(), 20)
            .expect("search old"),
    )
    .expect("json");
    assert_eq!(old_hits.as_array().expect("array").len(), 0);

    let new_hits: Value = serde_json::from_str(
        &search_records("scope-a".into(), "residents".into(), "meer".into(), 20)
            .expect("search new"),
    )
    .expect("json");
    let arr = new_hits.as_array().expect("array");
    assert_eq!(arr.len(), 1);
    assert_eq!(arr[0]["id"], "res-1");
    let payload: Value = serde_json::from_str(
        arr[0]["payload_json"]
            .as_str()
            .expect("payload_json string"),
    )
    .expect("payload json");
    assert_eq!(payload["name"], "Meera");
    assert_eq!(payload["room_no"], "302");
}
