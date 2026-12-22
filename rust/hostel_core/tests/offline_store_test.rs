use std::fs;
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};
use std::time::{SystemTime, UNIX_EPOCH};

use hostel_core::api::offline_store::{
    ack_mutation, delete_record, enqueue_mutation, get_record_exact, init_store,
    peek_pending_mutations, replace_mutation, search_records_typed, upsert_records_typed,
    wipe_scope, OfflineRecordInput,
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

    let rows = vec![
        OfflineRecordInput {
            id: "res-1".into(),
            search_text: "Kavya Nair Room 204 Bed A".into(),
            payload_json: "{\"id\":\"res-1\",\"name\":\"Kavya\",\"room_no\":\"204\"}".into(),
            updated_at_ms: 1760000000000_i64,
        },
        OfflineRecordInput {
            id: "res-2".into(),
            search_text: "Arjun Kumar Room 101 Bed B".into(),
            payload_json: "{\"id\":\"res-2\",\"name\":\"Arjun\",\"room_no\":\"101\"}".into(),
            updated_at_ms: 1760000001000_i64,
        },
    ];

    let count =
        upsert_records_typed("scope-a".into(), "residents".into(), rows).expect("upsert records");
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
    let hits = search_records_typed("scope-a".into(), "residents".into(), "kav".into(), 20)
        .expect("search kav");
    assert_eq!(hits.len(), 1);
    assert_eq!(hits[0].id, "res-1");
    let payload: Value = serde_json::from_str(&hits[0].payload_json).expect("valid payload json");
    assert_eq!(payload["name"], "Kavya");
    assert_eq!(payload["room_no"], "204");

    // Punctuation and FTS5 operators must not crash or error.
    for hostile in ["", "   ", "-", "*", "(", "\"", "OR", "AND NOT", "***(((\""] {
        let res = search_records_typed("scope-a".into(), "residents".into(), hostile.into(), 20)
            .expect("hostile query must not error");
        if hostile.trim().is_empty()
            || hostile == "-"
            || hostile == "*"
            || hostile == "("
            || hostile == "\""
            || hostile == "***(((\""
        {
            assert_eq!(res.len(), 0);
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

    let rows_a = vec![OfflineRecordInput {
        id: "a-1".into(),
        search_text: "Kavya Room 204".into(),
        payload_json: "{\"name\":\"Kavya\"}".into(),
        updated_at_ms: 1000,
    }];
    let rows_b = vec![OfflineRecordInput {
        id: "b-1".into(),
        search_text: "Kavya Room 305".into(),
        payload_json: "{\"name\":\"Kavya B\"}".into(),
        updated_at_ms: 2000,
    }];

    upsert_records_typed("scope-a".into(), "residents".into(), rows_a).expect("upsert a");
    upsert_records_typed("scope-b".into(), "residents".into(), rows_b).expect("upsert b");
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

    let hits_a = search_records_typed("scope-a".into(), "residents".into(), "kav".into(), 20)
        .expect("search a");
    assert_eq!(hits_a.len(), 0);
    let outbox_a: Value =
        serde_json::from_str(&peek_pending_mutations("scope-a".into(), 20).expect("peek a"))
            .expect("json");
    assert_eq!(outbox_a.as_array().expect("array").len(), 0);

    let hits_b = search_records_typed("scope-b".into(), "residents".into(), "kav".into(), 20)
        .expect("search b");
    assert_eq!(hits_b.len(), 1);
    assert_eq!(hits_b[0].id, "b-1");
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

    let initial = vec![OfflineRecordInput {
        id: "res-1".into(),
        search_text: "Kavya Nair Room 204".into(),
        payload_json: "{\"id\":\"res-1\",\"name\":\"Kavya\",\"room_no\":\"204\"}".into(),
        updated_at_ms: 1000,
    }];
    upsert_records_typed("scope-a".into(), "residents".into(), initial).expect("insert initial");

    let updated = vec![OfflineRecordInput {
        id: "res-1".into(),
        search_text: "Meera Iyer Room 302".into(),
        payload_json: "{\"id\":\"res-1\",\"name\":\"Meera\",\"room_no\":\"302\"}".into(),
        updated_at_ms: 2000,
    }];
    upsert_records_typed("scope-a".into(), "residents".into(), updated).expect("update existing");

    let old_hits = search_records_typed("scope-a".into(), "residents".into(), "kav".into(), 20)
        .expect("search old");
    assert_eq!(old_hits.len(), 0);

    let new_hits = search_records_typed("scope-a".into(), "residents".into(), "meer".into(), 20)
        .expect("search new");
    assert_eq!(new_hits.len(), 1);
    assert_eq!(new_hits[0].id, "res-1");
    let payload: Value = serde_json::from_str(&new_hits[0].payload_json).expect("payload json");
    assert_eq!(payload["name"], "Meera");
    assert_eq!(payload["room_no"], "302");
}

#[test]
fn typed_batch_upsert_exact_lookup_search_and_delete_are_strictly_scoped() {
    let _guard = lock_store();
    let dir = TempDbDir::new("typed_exact_delete");
    init_store(dir.db_path(), KEY_A.into(), "scope-a".into()).expect("init store");

    let large_notes = "x".repeat(80 * 1024);
    let large_payload_a = serde_json::json!({
        "id": "res-1",
        "name": "Kavya",
        "notes": large_notes,
    })
    .to_string();
    let payload_b = serde_json::json!({
        "id": "res-1",
        "name": "Kavya Scope B",
    })
    .to_string();

    let count_a = upsert_records_typed(
        "scope-a".into(),
        "student_read_cache".into(),
        vec![
            OfflineRecordInput {
                id: "res-1".into(),
                search_text: "Kavya Room 204".into(),
                payload_json: large_payload_a.clone(),
                updated_at_ms: 1760000000100,
            },
            OfflineRecordInput {
                id: "res-2".into(),
                search_text: "Arjun Room 101".into(),
                payload_json: "{\"name\":\"Arjun\"}".into(),
                updated_at_ms: 1760000000200,
            },
        ],
    )
    .expect("typed upsert scope-a");
    assert_eq!(count_a, 2);

    let count_b = upsert_records_typed(
        "scope-b".into(),
        "student_read_cache".into(),
        vec![OfflineRecordInput {
            id: "res-1".into(),
            search_text: "Kavya Room 305".into(),
            payload_json: payload_b.clone(),
            updated_at_ms: 1760000000300,
        }],
    )
    .expect("typed upsert scope-b");
    assert_eq!(count_b, 1);

    let hit_a = get_record_exact(
        "scope-a".into(),
        "student_read_cache".into(),
        "res-1".into(),
    )
    .expect("get scope-a res-1")
    .expect("scope-a res-1 exists");
    assert_eq!(hit_a.id, "res-1");
    assert_eq!(hit_a.payload_json, large_payload_a);
    assert!(hit_a.payload_json.len() > 64 * 1024);
    assert_eq!(hit_a.updated_at_ms, 1760000000100);

    let hit_b = get_record_exact(
        "scope-b".into(),
        "student_read_cache".into(),
        "res-1".into(),
    )
    .expect("get scope-b res-1")
    .expect("scope-b res-1 exists");
    assert_eq!(hit_b.payload_json, payload_b);

    assert!(
        get_record_exact("scope-a".into(), "other_collection".into(), "res-1".into(),)
            .expect("get other collection")
            .is_none()
    );
    assert!(get_record_exact(
        "scope-c".into(),
        "student_read_cache".into(),
        "res-1".into(),
    )
    .expect("get scope-c")
    .is_none());

    let typed_hits = search_records_typed(
        "scope-a".into(),
        "student_read_cache".into(),
        "kav".into(),
        10,
    )
    .expect("typed search scope-a");
    assert_eq!(typed_hits.len(), 1);
    assert_eq!(typed_hits[0].id, "res-1");

    // Deleting in scope-b for non-existent record or deleting scope-a must not affect scope-b's res-1.
    delete_record(
        "scope-a".into(),
        "student_read_cache".into(),
        "res-1".into(),
    )
    .expect("delete scope-a res-1");

    assert!(get_record_exact(
        "scope-a".into(),
        "student_read_cache".into(),
        "res-1".into(),
    )
    .expect("get deleted scope-a res-1")
    .is_none());
    assert!(search_records_typed(
        "scope-a".into(),
        "student_read_cache".into(),
        "kav".into(),
        10,
    )
    .expect("search deleted scope-a")
    .is_empty());

    let still_b = get_record_exact(
        "scope-b".into(),
        "student_read_cache".into(),
        "res-1".into(),
    )
    .expect("get scope-b after scope-a delete")
    .expect("scope-b res-1 preserved");
    assert_eq!(still_b.payload_json, payload_b);
}

#[test]
fn replace_mutation_overwrites_existing_row_while_enqueue_preserves_insert_or_ignore() {
    let _guard = lock_store();
    let dir = TempDbDir::new("replace_mutation");
    init_store(dir.db_path(), KEY_A.into(), "scope-a".into()).expect("init store");

    enqueue_mutation(
        "scope-a".into(),
        "mess:2026-10-12:dinner".into(),
        "mess_opt_in_set".into(),
        "{\"attending\":true}".into(),
        100,
    )
    .expect("enqueue initial");

    // enqueue_mutation preserves INSERT OR IGNORE semantics.
    enqueue_mutation(
        "scope-a".into(),
        "mess:2026-10-12:dinner".into(),
        "mess_opt_in_set_ignored".into(),
        "{\"attending\":false}".into(),
        200,
    )
    .expect("duplicate enqueue ignored");

    let after_enqueue: Value =
        serde_json::from_str(&peek_pending_mutations("scope-a".into(), 10).expect("peek"))
            .expect("json");
    let items_before = after_enqueue.as_array().expect("array");
    assert_eq!(items_before.len(), 1);
    assert_eq!(items_before[0]["op_type"], "mess_opt_in_set");
    assert_eq!(items_before[0]["payload_json"], "{\"attending\":true}");
    assert_eq!(items_before[0]["created_at_ms"], 100);

    // Verify replace_mutation overwrites op_type, payload_json, and created_at_ms while keeping
    // attempts at 0 (the unit test in offline_store::tests verifies resetting non-zero attempts).
    replace_mutation(
        "scope-a".into(),
        "mess:2026-10-12:dinner".into(),
        "mess_opt_in_set_v2".into(),
        "{\"attending\":false}".into(),
        350,
    )
    .expect("replace existing mutation");

    // Scoped strictly to (scope, op_id): scope-b gets its own independent row.
    replace_mutation(
        "scope-b".into(),
        "mess:2026-10-12:dinner".into(),
        "mess_opt_in_set".into(),
        "{\"attending\":true}".into(),
        400,
    )
    .expect("replace in scope-b");

    let after_replace_a: Value =
        serde_json::from_str(&peek_pending_mutations("scope-a".into(), 10).expect("peek a"))
            .expect("json");
    let items_a = after_replace_a.as_array().expect("array");
    assert_eq!(items_a.len(), 1);
    assert_eq!(items_a[0]["op_id"], "mess:2026-10-12:dinner");
    assert_eq!(items_a[0]["op_type"], "mess_opt_in_set_v2");
    assert_eq!(items_a[0]["payload_json"], "{\"attending\":false}");
    assert_eq!(items_a[0]["created_at_ms"], 350);
    assert_eq!(items_a[0]["attempts"], 0);

    let after_replace_b: Value =
        serde_json::from_str(&peek_pending_mutations("scope-b".into(), 10).expect("peek b"))
            .expect("json");
    let items_b = after_replace_b.as_array().expect("array");
    assert_eq!(items_b.len(), 1);
    assert_eq!(items_b[0]["payload_json"], "{\"attending\":true}");
}

#[test]
fn fts_prefix_query_handles_mixed_case_punctuation_and_token_limits() {
    let _guard = lock_store();
    let dir = TempDbDir::new("fts_prefix_limits");
    init_store(dir.db_path(), KEY_A.into(), "scope-a".into()).expect("init store");

    let long_token = "a".repeat(80);
    upsert_records_typed(
        "scope-a".into(),
        "residents".into(),
        vec![OfflineRecordInput {
            id: "res-long".into(),
            search_text: format!("{long_token} BetaGamma Room402"),
            payload_json: "{\"id\":\"res-long\"}".into(),
            updated_at_ms: 1000,
        }],
    )
    .expect("upsert long token record");

    // Token truncation at 64 chars + lowercase folding + punctuation splitting.
    let query = format!("---{}... BETAGAMMA!!!", "A".repeat(72));
    let hits = search_records_typed("scope-a".into(), "residents".into(), query, 10)
        .expect("mixed case and long token search");
    assert_eq!(hits.len(), 1);
    assert_eq!(hits[0].id, "res-long");

    // More than 16 tokens ignores trailing unmatched tokens instead of failing.
    let over_16 = (0..20)
        .map(|i| {
            if i == 0 {
                "BetaGamma".to_string()
            } else {
                format!("w{i}")
            }
        })
        .collect::<Vec<_>>()
        .join(" ");
    let bounded = search_records_typed("scope-a".into(), "residents".into(), over_16, 10)
        .expect("over-16-token search should not error");
    assert!(bounded.is_empty());
}
