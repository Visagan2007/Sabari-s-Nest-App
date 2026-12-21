/// Input record for typed encrypted offline store batch upserts.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OfflineRecordInput {
    pub id: String,
    pub search_text: String,
    pub payload_json: String,
    pub updated_at_ms: i64,
}

/// Search or exact-key hit returned from the encrypted offline store.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize)]
pub struct OfflineRecordHit {
    pub id: String,
    pub payload_json: String,
    pub updated_at_ms: i64,
}

#[cfg(not(target_arch = "wasm32"))]
mod native {
    use std::fs;
    use std::path::Path;
    use std::sync::{Mutex, OnceLock};

    use serde::{Deserialize, Serialize};

    use super::{OfflineRecordHit, OfflineRecordInput};
    use crate::sqlite_mc::Database;

    const HEX_KEY_LEN: usize = 64;
    const MAX_SCOPE_BYTES: usize = 4096;
    const MAX_COLLECTION_BYTES: usize = 256;
    const MAX_RECORD_ID_BYTES: usize = 512;
    const MAX_OP_ID_BYTES: usize = 256;
    const MAX_OP_TYPE_BYTES: usize = 128;
    const MAX_ROWS_JSON_BYTES: usize = 16 * 1024 * 1024;
    const MAX_ROWS_PER_BATCH: usize = 10_000;
    const MAX_OUTBOX_PAYLOAD_BYTES: usize = 1024 * 1024;
    const MAX_SEARCH_TOKENS: usize = 16;
    const MAX_SEARCH_TOKEN_CHARS: usize = 64;
    const MAX_QUERY_LIMIT: u32 = 200;

    struct StoreState {
        db: Database,
        _active_scope: String,
    }

    static STORE: OnceLock<Mutex<Option<StoreState>>> = OnceLock::new();

    fn store_mutex() -> &'static Mutex<Option<StoreState>> {
        STORE.get_or_init(|| Mutex::new(None))
    }

    fn with_db<T>(f: impl FnOnce(&Database) -> Result<T, String>) -> Result<T, String> {
        let guard = store_mutex()
            .lock()
            .map_err(|_| "store_lock_poisoned".to_string())?;
        let state = guard
            .as_ref()
            .ok_or_else(|| "store_not_initialized".to_string())?;
        f(&state.db)
    }

    fn validate_non_blank(value: &str, max_bytes: usize, label: &str) -> Result<(), String> {
        if value.trim().is_empty() {
            return Err(format!("{label}_empty"));
        }
        if value.len() > max_bytes {
            return Err(format!("{label}_too_large"));
        }
        if value.contains('\0') {
            return Err(format!("{label}_invalid"));
        }
        Ok(())
    }

    fn validate_hex_key(hex_key: &str) -> Result<String, String> {
        if hex_key.len() != HEX_KEY_LEN || !hex_key.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err("invalid_encryption_key_format".to_string());
        }
        Ok(hex_key.to_ascii_lowercase())
    }

    fn clamp_limit(limit: u32) -> i64 {
        i64::from(limit.clamp(1, MAX_QUERY_LIMIT))
    }

    fn build_fts_prefix_query(raw: &str) -> Option<String> {
        let mut tokens = Vec::new();
        for part in raw.split(|c: char| !c.is_alphanumeric()) {
            if part.is_empty() {
                continue;
            }
            let cleaned: String = part
                .chars()
                .take(MAX_SEARCH_TOKEN_CHARS)
                .flat_map(|c| c.to_lowercase())
                .collect();
            if !cleaned.is_empty() {
                // Double-quoting prevents FTS5 keywords (OR/AND/NOT/NEAR) or syntax
                // characters from being interpreted as query operators.
                tokens.push(format!("\"{cleaned}\"*"));
            }
            if tokens.len() >= MAX_SEARCH_TOKENS {
                break;
            }
        }
        if tokens.is_empty() {
            None
        } else {
            Some(tokens.join(" "))
        }
    }

    #[derive(Deserialize)]
    struct UpsertRecordInput {
        id: String,
        #[serde(default)]
        search_text: String,
        payload_json: serde_json::Value,
        #[serde(default)]
        updated_at_ms: i64,
    }

    #[derive(Serialize)]
    struct PendingMutation {
        op_id: String,
        op_type: String,
        payload_json: String,
        created_at_ms: i64,
        attempts: i64,
    }

    fn payload_value_to_json(value: serde_json::Value) -> String {
        match value {
            serde_json::Value::String(s) => s,
            other => other.to_string(),
        }
    }

    fn validate_batch_inputs(
        scope: &str,
        collection: &str,
        rows: &[OfflineRecordInput],
    ) -> Result<(), String> {
        validate_non_blank(scope, MAX_SCOPE_BYTES, "scope")?;
        validate_non_blank(collection, MAX_COLLECTION_BYTES, "collection")?;
        if rows.len() > MAX_ROWS_PER_BATCH {
            return Err("rows_batch_too_large".to_string());
        }

        let mut total_bytes: usize = 0;
        for row in rows {
            validate_non_blank(&row.id, MAX_RECORD_ID_BYTES, "record_id")?;
            if row.search_text.contains('\0') || row.payload_json.contains('\0') {
                return Err("record_invalid".to_string());
            }
            total_bytes = total_bytes
                .saturating_add(row.id.len())
                .saturating_add(row.search_text.len())
                .saturating_add(row.payload_json.len());
            if total_bytes > MAX_ROWS_JSON_BYTES {
                return Err("rows_batch_too_large".to_string());
            }
        }
        Ok(())
    }

    fn ensure_schema(db: &Database) -> Result<(), String> {
        db.with_transaction(|tx| {
            tx.exec(
                "CREATE TABLE IF NOT EXISTS cached_records (\
                scope TEXT NOT NULL,\
                collection TEXT NOT NULL,\
                record_id TEXT NOT NULL,\
                search_text TEXT NOT NULL,\
                payload_json TEXT NOT NULL,\
                updated_at_ms INTEGER NOT NULL,\
                PRIMARY KEY (scope, collection, record_id)\
            );",
            )?;
            tx.exec(
                "CREATE VIRTUAL TABLE IF NOT EXISTS cached_records_fts USING fts5(\
                scope UNINDEXED,\
                collection UNINDEXED,\
                record_id UNINDEXED,\
                search_text,\
                tokenize='unicode61'\
            );",
            )?;
            tx.exec(
                "CREATE TABLE IF NOT EXISTS sync_outbox (\
                scope TEXT NOT NULL,\
                op_id TEXT NOT NULL,\
                op_type TEXT NOT NULL,\
                payload_json TEXT NOT NULL,\
                created_at_ms INTEGER NOT NULL,\
                attempts INTEGER NOT NULL DEFAULT 0,\
                PRIMARY KEY (scope, op_id)\
            );",
            )?;
            tx.exec(
                "CREATE INDEX IF NOT EXISTS idx_sync_outbox_scope_created \
             ON sync_outbox (scope, created_at_ms, op_id);",
            )?;
            Ok(())
        })
    }

    pub(super) fn init_store(
        db_path: String,
        hex_key: String,
        account_scope: String,
    ) -> Result<(), String> {
        validate_non_blank(&db_path, 4096, "db_path")?;
        let validated_key = validate_hex_key(&hex_key)?;
        validate_non_blank(&account_scope, MAX_SCOPE_BYTES, "account_scope")?;

        if let Some(parent) = Path::new(&db_path).parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent).map_err(|e| format!("create_db_dir_failed:{e}"))?;
            }
        }

        let db = Database::open(&db_path)?;
        db.exec("PRAGMA cipher = 'sqlcipher';")?;
        db.exec("PRAGMA legacy = 4;")?;
        let key_pragma = format!("PRAGMA key = \"x'{validated_key}'\";");
        db.exec(&key_pragma)?;

        // Verify decryption immediately before configuring WAL or swapping the active handle.
        let mut probe = db
            .prepare("SELECT count(*) FROM sqlite_master;")
            .map_err(|e| {
                if e.contains(":26:") {
                    "invalid_encryption_key_or_corrupt_db".to_string()
                } else {
                    e
                }
            })?;
        let _ = probe
            .step()
            .map_err(|_| "invalid_encryption_key_or_corrupt_db".to_string())?;
        drop(probe);

        db.exec("PRAGMA journal_mode = WAL;")?;
        db.exec("PRAGMA synchronous = NORMAL;")?;
        db.exec("PRAGMA busy_timeout = 5000;")?;
        db.exec("PRAGMA temp_store = MEMORY;")?;
        db.exec("PRAGMA secure_delete = ON;")?;

        ensure_schema(&db)?;

        let mut guard = store_mutex()
            .lock()
            .map_err(|_| "store_lock_poisoned".to_string())?;
        *guard = Some(StoreState {
            db,
            _active_scope: account_scope,
        });
        Ok(())
    }

    pub(super) fn upsert_records(
        scope: String,
        collection: String,
        rows_json: String,
    ) -> Result<u32, String> {
        validate_non_blank(&scope, MAX_SCOPE_BYTES, "scope")?;
        validate_non_blank(&collection, MAX_COLLECTION_BYTES, "collection")?;
        if rows_json.len() > MAX_ROWS_JSON_BYTES {
            return Err("rows_json_too_large".to_string());
        }

        let raw_rows: Vec<UpsertRecordInput> =
            serde_json::from_str(&rows_json).map_err(|_| "invalid_rows_json".to_string())?;
        let typed_rows: Vec<OfflineRecordInput> = raw_rows
            .into_iter()
            .map(|row| OfflineRecordInput {
                id: row.id,
                search_text: row.search_text,
                payload_json: payload_value_to_json(row.payload_json),
                updated_at_ms: row.updated_at_ms,
            })
            .collect();
        upsert_records_typed(scope, collection, typed_rows)
    }

    pub(super) fn upsert_records_typed(
        scope: String,
        collection: String,
        rows: Vec<OfflineRecordInput>,
    ) -> Result<u32, String> {
        validate_batch_inputs(&scope, &collection, &rows)?;

        with_db(|db| {
            db.with_transaction(|tx| {
                let mut find_rowid_stmt = tx.prepare(
                    "SELECT rowid FROM cached_records \
                 WHERE scope = ?1 AND collection = ?2 AND record_id = ?3;",
                )?;
                let mut update_stmt = tx.prepare(
                    "UPDATE cached_records \
                 SET search_text = ?1, payload_json = ?2, updated_at_ms = ?3 \
                 WHERE rowid = ?4;",
                )?;
                let mut insert_stmt = tx.prepare(
                    "INSERT INTO cached_records \
                    (scope, collection, record_id, search_text, payload_json, updated_at_ms) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6);",
                )?;
                let mut delete_fts_stmt =
                    tx.prepare("DELETE FROM cached_records_fts WHERE rowid = ?1;")?;
                let mut insert_fts_stmt = tx.prepare(
                "INSERT INTO cached_records_fts (rowid, scope, collection, record_id, search_text) \
                 VALUES (?1, ?2, ?3, ?4, ?5);",
            )?;

                let mut count: u32 = 0;
                for row in rows {
                    find_rowid_stmt.reset();
                    find_rowid_stmt.bind_text(1, &scope)?;
                    find_rowid_stmt.bind_text(2, &collection)?;
                    find_rowid_stmt.bind_text(3, &row.id)?;
                    let existing_rowid = if find_rowid_stmt.step()? {
                        Some(find_rowid_stmt.column_i64(0))
                    } else {
                        None
                    };

                    let rowid = if let Some(rid) = existing_rowid {
                        delete_fts_stmt.reset();
                        delete_fts_stmt.bind_i64(1, rid)?;
                        delete_fts_stmt.step()?;

                        update_stmt.reset();
                        update_stmt.bind_text(1, &row.search_text)?;
                        update_stmt.bind_text(2, &row.payload_json)?;
                        update_stmt.bind_i64(3, row.updated_at_ms)?;
                        update_stmt.bind_i64(4, rid)?;
                        update_stmt.step()?;
                        rid
                    } else {
                        insert_stmt.reset();
                        insert_stmt.bind_text(1, &scope)?;
                        insert_stmt.bind_text(2, &collection)?;
                        insert_stmt.bind_text(3, &row.id)?;
                        insert_stmt.bind_text(4, &row.search_text)?;
                        insert_stmt.bind_text(5, &row.payload_json)?;
                        insert_stmt.bind_i64(6, row.updated_at_ms)?;
                        insert_stmt.step()?;
                        tx.last_insert_rowid()
                    };

                    insert_fts_stmt.reset();
                    insert_fts_stmt.bind_i64(1, rowid)?;
                    insert_fts_stmt.bind_text(2, &scope)?;
                    insert_fts_stmt.bind_text(3, &collection)?;
                    insert_fts_stmt.bind_text(4, &row.id)?;
                    insert_fts_stmt.bind_text(5, &row.search_text)?;
                    insert_fts_stmt.step()?;

                    count = count.saturating_add(1);
                }
                Ok(count)
            })
        })
    }

    pub(super) fn search_records(
        scope: String,
        collection: String,
        query: String,
        limit: u32,
    ) -> Result<String, String> {
        let hits = search_records_typed(scope, collection, query, limit)?;
        serde_json::to_string(&hits).map_err(|_| "serialize_search_hits_failed".to_string())
    }

    pub(super) fn search_records_typed(
        scope: String,
        collection: String,
        query: String,
        limit: u32,
    ) -> Result<Vec<OfflineRecordHit>, String> {
        validate_non_blank(&scope, MAX_SCOPE_BYTES, "scope")?;
        validate_non_blank(&collection, MAX_COLLECTION_BYTES, "collection")?;

        let Some(match_expr) = build_fts_prefix_query(&query) else {
            return Ok(Vec::new());
        };
        let clamped = clamp_limit(limit);

        with_db(|db| {
            let mut stmt = db.prepare(
                "SELECT r.record_id, r.payload_json, r.updated_at_ms \
             FROM cached_records_fts \
             INNER JOIN cached_records r \
               ON r.rowid = cached_records_fts.rowid \
             WHERE r.scope = ?1 \
               AND r.collection = ?2 \
               AND cached_records_fts.scope = ?1 \
               AND cached_records_fts.collection = ?2 \
               AND cached_records_fts MATCH ?3 \
             ORDER BY bm25(cached_records_fts), r.updated_at_ms DESC, r.record_id ASC \
             LIMIT ?4;",
            )?;
            stmt.bind_text(1, &scope)?;
            stmt.bind_text(2, &collection)?;
            stmt.bind_text(3, &match_expr)?;
            stmt.bind_i64(4, clamped)?;

            let mut hits = Vec::new();
            while stmt.step()? {
                hits.push(OfflineRecordHit {
                    id: stmt.column_text(0)?,
                    payload_json: stmt.column_text(1)?,
                    updated_at_ms: stmt.column_i64(2),
                });
            }
            Ok(hits)
        })
    }

    pub(super) fn get_record_exact(
        scope: String,
        collection: String,
        record_id: String,
    ) -> Result<Option<OfflineRecordHit>, String> {
        validate_non_blank(&scope, MAX_SCOPE_BYTES, "scope")?;
        validate_non_blank(&collection, MAX_COLLECTION_BYTES, "collection")?;
        validate_non_blank(&record_id, MAX_RECORD_ID_BYTES, "record_id")?;

        with_db(|db| {
            let mut stmt = db.prepare(
                "SELECT record_id, payload_json, updated_at_ms \
             FROM cached_records \
             WHERE scope = ?1 AND collection = ?2 AND record_id = ?3 \
             LIMIT 1;",
            )?;
            stmt.bind_text(1, &scope)?;
            stmt.bind_text(2, &collection)?;
            stmt.bind_text(3, &record_id)?;
            if stmt.step()? {
                Ok(Some(OfflineRecordHit {
                    id: stmt.column_text(0)?,
                    payload_json: stmt.column_text(1)?,
                    updated_at_ms: stmt.column_i64(2),
                }))
            } else {
                Ok(None)
            }
        })
    }

    pub(super) fn delete_record(
        scope: String,
        collection: String,
        record_id: String,
    ) -> Result<(), String> {
        validate_non_blank(&scope, MAX_SCOPE_BYTES, "scope")?;
        validate_non_blank(&collection, MAX_COLLECTION_BYTES, "collection")?;
        validate_non_blank(&record_id, MAX_RECORD_ID_BYTES, "record_id")?;

        with_db(|db| {
            db.with_transaction(|tx| {
                let existing_rowid = {
                    let mut find_stmt = tx.prepare(
                        "SELECT rowid FROM cached_records \
                     WHERE scope = ?1 AND collection = ?2 AND record_id = ?3;",
                    )?;
                    find_stmt.bind_text(1, &scope)?;
                    find_stmt.bind_text(2, &collection)?;
                    find_stmt.bind_text(3, &record_id)?;
                    if find_stmt.step()? {
                        Some(find_stmt.column_i64(0))
                    } else {
                        None
                    }
                };
                if let Some(rowid) = existing_rowid {
                    let mut fts_stmt =
                        tx.prepare("DELETE FROM cached_records_fts WHERE rowid = ?1;")?;
                    fts_stmt.bind_i64(1, rowid)?;
                    fts_stmt.step()?;

                    let mut rec_stmt =
                        tx.prepare("DELETE FROM cached_records WHERE rowid = ?1;")?;
                    rec_stmt.bind_i64(1, rowid)?;
                    rec_stmt.step()?;
                }
                Ok(())
            })
        })
    }

    pub(super) fn write_mutation(
        scope: String,
        op_id: String,
        op_type: String,
        payload_json: String,
        created_at_ms: i64,
        replace: bool,
    ) -> Result<(), String> {
        validate_non_blank(&scope, MAX_SCOPE_BYTES, "scope")?;
        validate_non_blank(&op_id, MAX_OP_ID_BYTES, "op_id")?;
        validate_non_blank(&op_type, MAX_OP_TYPE_BYTES, "op_type")?;
        if payload_json.len() > MAX_OUTBOX_PAYLOAD_BYTES {
            return Err("payload_json_too_large".to_string());
        }
        let _: serde_json::Value =
            serde_json::from_str(&payload_json).map_err(|_| "invalid_payload_json".to_string())?;

        let sql = if replace {
            "INSERT INTO sync_outbox \
                (scope, op_id, op_type, payload_json, created_at_ms, attempts) \
             VALUES (?1, ?2, ?3, ?4, ?5, 0) \
             ON CONFLICT(scope, op_id) DO UPDATE SET \
               op_type = excluded.op_type, \
               payload_json = excluded.payload_json, \
               created_at_ms = excluded.created_at_ms, \
               attempts = 0;"
        } else {
            "INSERT OR IGNORE INTO sync_outbox \
                (scope, op_id, op_type, payload_json, created_at_ms, attempts) \
             VALUES (?1, ?2, ?3, ?4, ?5, 0);"
        };

        with_db(|db| {
            db.with_transaction(|tx| {
                let mut stmt = tx.prepare(sql)?;
                stmt.bind_text(1, &scope)?;
                stmt.bind_text(2, &op_id)?;
                stmt.bind_text(3, &op_type)?;
                stmt.bind_text(4, &payload_json)?;
                stmt.bind_i64(5, created_at_ms)?;
                stmt.step()?;
                Ok(())
            })
        })
    }

    #[cfg(test)]
    pub(super) fn bump_attempts_for_test(scope: &str, op_id: &str, attempts: i64) {
        with_db(|db| {
            db.with_transaction(|tx| {
                let mut stmt = tx.prepare(
                    "UPDATE sync_outbox SET attempts = ?1 WHERE scope = ?2 AND op_id = ?3;",
                )?;
                stmt.bind_i64(1, attempts)?;
                stmt.bind_text(2, scope)?;
                stmt.bind_text(3, op_id)?;
                stmt.step()?;
                Ok(())
            })
        })
        .expect("bump attempts");
    }

    #[cfg(test)]
    pub(super) fn reset_store_for_test() {
        if let Ok(mut guard) = store_mutex().lock() {
            *guard = None;
        }
    }

    pub(super) fn peek_pending_mutations(scope: String, limit: u32) -> Result<String, String> {
        validate_non_blank(&scope, MAX_SCOPE_BYTES, "scope")?;
        let clamped = clamp_limit(limit);

        with_db(|db| {
            let mut stmt = db.prepare(
                "SELECT op_id, op_type, payload_json, created_at_ms, attempts \
             FROM sync_outbox \
             WHERE scope = ?1 \
             ORDER BY created_at_ms ASC, op_id ASC \
             LIMIT ?2;",
            )?;
            stmt.bind_text(1, &scope)?;
            stmt.bind_i64(2, clamped)?;

            let mut out = Vec::new();
            while stmt.step()? {
                out.push(PendingMutation {
                    op_id: stmt.column_text(0)?,
                    op_type: stmt.column_text(1)?,
                    payload_json: stmt.column_text(2)?,
                    created_at_ms: stmt.column_i64(3),
                    attempts: stmt.column_i64(4),
                });
            }
            serde_json::to_string(&out)
                .map_err(|_| "serialize_pending_mutations_failed".to_string())
        })
    }

    pub(super) fn ack_mutation(scope: String, op_id: String) -> Result<(), String> {
        validate_non_blank(&scope, MAX_SCOPE_BYTES, "scope")?;
        validate_non_blank(&op_id, MAX_OP_ID_BYTES, "op_id")?;

        with_db(|db| {
            db.with_transaction(|tx| {
                let mut stmt =
                    tx.prepare("DELETE FROM sync_outbox WHERE scope = ?1 AND op_id = ?2;")?;
                stmt.bind_text(1, &scope)?;
                stmt.bind_text(2, &op_id)?;
                stmt.step()?;
                Ok(())
            })
        })
    }

    pub(super) fn wipe_scope(scope: String) -> Result<(), String> {
        validate_non_blank(&scope, MAX_SCOPE_BYTES, "scope")?;

        with_db(|db| {
            db.with_transaction(|tx| {
                let mut fts_stmt = tx.prepare(
                    "DELETE FROM cached_records_fts \
                 WHERE rowid IN (SELECT rowid FROM cached_records WHERE scope = ?1);",
                )?;
                fts_stmt.bind_text(1, &scope)?;
                fts_stmt.step()?;

                let mut rec_stmt = tx.prepare("DELETE FROM cached_records WHERE scope = ?1;")?;
                rec_stmt.bind_text(1, &scope)?;
                rec_stmt.step()?;

                let mut box_stmt = tx.prepare("DELETE FROM sync_outbox WHERE scope = ?1;")?;
                box_stmt.bind_text(1, &scope)?;
                box_stmt.step()?;
                Ok(())
            })
        })
    }
}

#[cfg(target_arch = "wasm32")]
const OFFLINE_STORE_UNSUPPORTED: &str = "offline_store_unsupported_on_web";

/// Opens and unlocks the encrypted SQLCipher v4 offline cache database,
/// creates the FTS5 and sync outbox schema if absent, and promotes it as the
/// active store only after verifying decryption against `sqlite_master`.
pub fn init_store(db_path: String, hex_key: String, account_scope: String) -> Result<(), String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::init_store(db_path, hex_key, account_scope)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (db_path, hex_key, account_scope);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Atomically upserts cached records and updates their FTS5 index entries
/// strictly partitioned by `scope` and `collection`.
pub fn upsert_records(scope: String, collection: String, rows_json: String) -> Result<u32, String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::upsert_records(scope, collection, rows_json)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, collection, rows_json);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Atomically upserts typed cached records and updates their FTS5 index entries
/// strictly partitioned by `scope` and `collection`.
pub fn upsert_records_typed(
    scope: String,
    collection: String,
    rows: Vec<OfflineRecordInput>,
) -> Result<u32, String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::upsert_records_typed(scope, collection, rows)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, collection, rows);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Runs a sanitized FTS5 prefix search scoped strictly to `scope` and `collection`,
/// returning typed hit structs without intermediate JSON array serialization.
pub fn search_records_typed(
    scope: String,
    collection: String,
    query: String,
    limit: u32,
) -> Result<Vec<OfflineRecordHit>, String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::search_records_typed(scope, collection, query, limit)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, collection, query, limit);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Reads a single cached record by exact `(scope, collection, record_id)` key.
pub fn get_record_exact(
    scope: String,
    collection: String,
    record_id: String,
) -> Result<Option<OfflineRecordHit>, String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::get_record_exact(scope, collection, record_id)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, collection, record_id);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Deletes a single cached record and its FTS5 index entry scoped strictly to
/// `(scope, collection, record_id)`.
pub fn delete_record(scope: String, collection: String, record_id: String) -> Result<(), String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::delete_record(scope, collection, record_id)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, collection, record_id);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Runs a sanitized FTS5 prefix search scoped strictly to `scope` and `collection`.
/// Empty or punctuation-only queries return `"[]"` safely without invoking `MATCH`.
pub fn search_records(
    scope: String,
    collection: String,
    query: String,
    limit: u32,
) -> Result<String, String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::search_records(scope, collection, query, limit)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, collection, query, limit);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Idempotently queues a pending offline mutation keyed by `(scope, op_id)`.
pub fn enqueue_mutation(
    scope: String,
    op_id: String,
    op_type: String,
    payload_json: String,
    created_at_ms: i64,
) -> Result<(), String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::write_mutation(scope, op_id, op_type, payload_json, created_at_ms, false)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, op_id, op_type, payload_json, created_at_ms);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Inserts or atomically replaces a pending offline mutation keyed by `(scope, op_id)`,
/// resetting `attempts` to `0` so latest-state toggles replay cleanly.
pub fn replace_mutation(
    scope: String,
    op_id: String,
    op_type: String,
    payload_json: String,
    created_at_ms: i64,
) -> Result<(), String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::write_mutation(scope, op_id, op_type, payload_json, created_at_ms, true)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, op_id, op_type, payload_json, created_at_ms);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Returns up to `limit` pending mutations in FIFO order for `scope`.
pub fn peek_pending_mutations(scope: String, limit: u32) -> Result<String, String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::peek_pending_mutations(scope, limit)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, limit);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Removes an acknowledged mutation strictly scoped to `(scope, op_id)`.
pub fn ack_mutation(scope: String, op_id: String) -> Result<(), String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::ack_mutation(scope, op_id)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (scope, op_id);
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

/// Atomically wipes all cached rows, FTS5 entries, and queued mutations for `scope`
/// without affecting any other scope.
pub fn wipe_scope(scope: String) -> Result<(), String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::wipe_scope(scope)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = scope;
        Err(OFFLINE_STORE_UNSUPPORTED.to_string())
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use std::fs;
    use std::time::{SystemTime, UNIX_EPOCH};

    use super::{enqueue_mutation, init_store, native, peek_pending_mutations, replace_mutation};

    #[test]
    fn replace_mutation_resets_attempts_to_zero() {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = std::env::temp_dir().join(format!(
            "hostel_core_replace_attempts_{}_{nanos}",
            std::process::id()
        ));
        fs::create_dir_all(&dir).expect("create temp dir");
        let db_path = dir.join("store.db").to_string_lossy().into_owned();
        let key = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff";

        init_store(db_path, key.into(), "scope-a".into()).expect("init store");
        enqueue_mutation(
            "scope-a".into(),
            "op-1".into(),
            "mess_opt_in_set".into(),
            "{\"attending\":true}".into(),
            100,
        )
        .expect("enqueue");
        native::bump_attempts_for_test("scope-a", "op-1", 4);

        replace_mutation(
            "scope-a".into(),
            "op-1".into(),
            "mess_opt_in_set".into(),
            "{\"attending\":false}".into(),
            250,
        )
        .expect("replace");

        let pending: serde_json::Value =
            serde_json::from_str(&peek_pending_mutations("scope-a".into(), 10).expect("peek"))
                .expect("json");
        let items = pending.as_array().expect("array");
        assert_eq!(items.len(), 1);
        assert_eq!(items[0]["attempts"], 0);
        assert_eq!(items[0]["payload_json"], "{\"attending\":false}");
        assert_eq!(items[0]["created_at_ms"], 250);

        native::reset_store_for_test();
        let _ = fs::remove_dir_all(&dir);
    }
}
