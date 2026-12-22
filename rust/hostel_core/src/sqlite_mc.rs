use std::ffi::{c_char, c_int, c_uchar, c_void, CStr, CString};
use std::ptr;
use std::slice;

const SQLITE_OK: c_int = 0;
const SQLITE_ROW: c_int = 100;
const SQLITE_DONE: c_int = 101;

const SQLITE_OPEN_READWRITE: c_int = 0x0000_0002;
const SQLITE_OPEN_CREATE: c_int = 0x0000_0004;
const SQLITE_OPEN_FULLMUTEX: c_int = 0x0001_0000;

#[repr(C)]
struct sqlite3 {
    _private: [u8; 0],
}

#[repr(C)]
struct sqlite3_stmt {
    _private: [u8; 0],
}

type SqliteDestructor = Option<unsafe extern "C" fn(*mut c_void)>;

fn sqlite_transient() -> SqliteDestructor {
    // SQLite defines SQLITE_TRANSIENT as ((sqlite3_destructor_type)-1).
    unsafe { std::mem::transmute::<isize, SqliteDestructor>(-1) }
}

extern "C" {
    fn sqlite3_open_v2(
        filename: *const c_char,
        pp_db: *mut *mut sqlite3,
        flags: c_int,
        z_vfs: *const c_char,
    ) -> c_int;
    fn sqlite3_close_v2(db: *mut sqlite3) -> c_int;
    fn sqlite3_errmsg(db: *mut sqlite3) -> *const c_char;
    fn sqlite3_exec(
        db: *mut sqlite3,
        sql: *const c_char,
        callback: Option<
            unsafe extern "C" fn(*mut c_void, c_int, *mut *mut c_char, *mut *mut c_char) -> c_int,
        >,
        arg: *mut c_void,
        errmsg: *mut *mut c_char,
    ) -> c_int;
    fn sqlite3_free(ptr: *mut c_void);
    fn sqlite3_last_insert_rowid(db: *mut sqlite3) -> i64;
    fn sqlite3_prepare_v2(
        db: *mut sqlite3,
        z_sql: *const c_char,
        n_byte: c_int,
        pp_stmt: *mut *mut sqlite3_stmt,
        pz_tail: *mut *const c_char,
    ) -> c_int;
    fn sqlite3_finalize(stmt: *mut sqlite3_stmt) -> c_int;
    fn sqlite3_reset(stmt: *mut sqlite3_stmt) -> c_int;
    fn sqlite3_clear_bindings(stmt: *mut sqlite3_stmt) -> c_int;
    fn sqlite3_bind_text(
        stmt: *mut sqlite3_stmt,
        idx: c_int,
        value: *const c_char,
        n: c_int,
        destructor: SqliteDestructor,
    ) -> c_int;
    fn sqlite3_bind_int64(stmt: *mut sqlite3_stmt, idx: c_int, value: i64) -> c_int;
    fn sqlite3_step(stmt: *mut sqlite3_stmt) -> c_int;
    fn sqlite3_column_text(stmt: *mut sqlite3_stmt, col: c_int) -> *const c_uchar;
    fn sqlite3_column_bytes(stmt: *mut sqlite3_stmt, col: c_int) -> c_int;
    fn sqlite3_column_int64(stmt: *mut sqlite3_stmt, col: c_int) -> i64;
}

fn errmsg_string(db: *mut sqlite3) -> String {
    if db.is_null() {
        return "sqlite_error".to_string();
    }
    unsafe {
        let ptr = sqlite3_errmsg(db);
        if ptr.is_null() {
            "sqlite_error".to_string()
        } else {
            CStr::from_ptr(ptr).to_string_lossy().into_owned()
        }
    }
}

struct ZeroizingSqlBuffer(Vec<u8>);

impl ZeroizingSqlBuffer {
    fn from_sql(sql: &str) -> Result<Self, String> {
        let bytes = sql.as_bytes();
        if bytes.contains(&0) {
            return Err("invalid_sql".to_string());
        }
        let cap = bytes
            .len()
            .checked_add(1)
            .ok_or_else(|| "invalid_sql".to_string())?;
        let mut buf = Vec::with_capacity(cap);
        buf.extend_from_slice(bytes);
        buf.push(0);
        Ok(Self(buf))
    }

    fn as_ptr(&self) -> *const c_char {
        self.0.as_ptr().cast::<c_char>()
    }

    fn wipe(&mut self) {
        for b in &mut self.0 {
            // SAFETY: `b` points to an initialized element of `self.0` that must
            // be wiped before deallocation so sensitive SQL cannot linger on the heap.
            unsafe { std::ptr::write_volatile(b, 0) };
        }
        std::sync::atomic::compiler_fence(std::sync::atomic::Ordering::SeqCst);
    }
}

impl Drop for ZeroizingSqlBuffer {
    fn drop(&mut self) {
        self.wipe();
    }
}

pub(crate) struct Database {
    raw: *mut sqlite3,
}

// Access to Database is strictly serialized inside a process-wide Mutex.
unsafe impl Send for Database {}

impl Drop for Database {
    fn drop(&mut self) {
        if !self.raw.is_null() {
            unsafe {
                sqlite3_close_v2(self.raw);
            }
            self.raw = ptr::null_mut();
        }
    }
}

impl Database {
    pub(crate) fn open(path: &str) -> Result<Self, String> {
        let c_path = CString::new(path).map_err(|_| "invalid_db_path".to_string())?;
        let mut raw: *mut sqlite3 = ptr::null_mut();
        let rc = unsafe {
            sqlite3_open_v2(
                c_path.as_ptr(),
                &mut raw,
                SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                ptr::null(),
            )
        };
        if rc != SQLITE_OK {
            let msg = errmsg_string(raw);
            if !raw.is_null() {
                unsafe {
                    sqlite3_close_v2(raw);
                }
            }
            return Err(format!("sqlite_open_failed:{rc}:{msg}"));
        }
        if raw.is_null() {
            return Err("sqlite_open_null_handle".to_string());
        }
        Ok(Self { raw })
    }

    /// Executes a NUL-terminated SQL C string via `sqlite3_exec`.
    ///
    /// # Safety
    /// `c_sql` must point to a valid NUL-terminated C string for the duration
    /// of this call.
    unsafe fn exec_cstr_ptr(&self, c_sql: *const c_char) -> Result<(), String> {
        let mut err_ptr: *mut c_char = ptr::null_mut();
        let rc = unsafe { sqlite3_exec(self.raw, c_sql, None, ptr::null_mut(), &mut err_ptr) };
        if rc != SQLITE_OK {
            let msg = if !err_ptr.is_null() {
                let s = unsafe { CStr::from_ptr(err_ptr).to_string_lossy().into_owned() };
                unsafe {
                    sqlite3_free(err_ptr.cast());
                }
                s
            } else {
                errmsg_string(self.raw)
            };
            return Err(format!("sqlite_exec_failed:{rc}:{msg}"));
        }
        Ok(())
    }

    pub(crate) fn exec(&self, sql: &str) -> Result<(), String> {
        let c_sql = CString::new(sql).map_err(|_| "invalid_sql".to_string())?;
        // SAFETY: `c_sql` is an owned, NUL-terminated `CString` alive for the FFI call.
        unsafe { self.exec_cstr_ptr(c_sql.as_ptr()) }
    }

    pub(crate) fn exec_zeroized(&self, sql: &str) -> Result<(), String> {
        let buf = ZeroizingSqlBuffer::from_sql(sql)?;
        // SAFETY: `buf` holds `sql` bytes without interior NULs plus a trailing NUL byte,
        // and remains alive across the FFI call before `Drop` wipes its heap buffer.
        let res = unsafe { self.exec_cstr_ptr(buf.as_ptr()) };
        drop(buf);
        res
    }

    pub(crate) fn last_insert_rowid(&self) -> i64 {
        unsafe { sqlite3_last_insert_rowid(self.raw) }
    }

    pub(crate) fn prepare<'a>(&'a self, sql: &str) -> Result<Statement<'a>, String> {
        let c_len = c_int::try_from(sql.len()).map_err(|_| "sql_too_large".to_string())?;
        let mut stmt: *mut sqlite3_stmt = ptr::null_mut();
        let rc = unsafe {
            sqlite3_prepare_v2(
                self.raw,
                sql.as_ptr().cast::<c_char>(),
                c_len,
                &mut stmt,
                ptr::null_mut(),
            )
        };
        if rc != SQLITE_OK || stmt.is_null() {
            return Err(format!(
                "sqlite_prepare_failed:{rc}:{}",
                errmsg_string(self.raw)
            ));
        }
        Ok(Statement {
            db: self,
            raw: stmt,
        })
    }

    pub(crate) fn with_transaction<T>(
        &self,
        f: impl FnOnce(&Self) -> Result<T, String>,
    ) -> Result<T, String> {
        self.exec("BEGIN IMMEDIATE;")?;
        match f(self) {
            Ok(value) => {
                if let Err(commit_err) = self.exec("COMMIT;") {
                    let _ = self.exec("ROLLBACK;");
                    return Err(commit_err);
                }
                Ok(value)
            }
            Err(err) => {
                let _ = self.exec("ROLLBACK;");
                Err(err)
            }
        }
    }
}

pub(crate) struct Statement<'conn> {
    db: &'conn Database,
    raw: *mut sqlite3_stmt,
}

impl Drop for Statement<'_> {
    fn drop(&mut self) {
        if !self.raw.is_null() {
            unsafe {
                sqlite3_finalize(self.raw);
            }
            self.raw = ptr::null_mut();
        }
    }
}

impl Statement<'_> {
    pub(crate) fn reset(&mut self) {
        unsafe {
            sqlite3_reset(self.raw);
            sqlite3_clear_bindings(self.raw);
        }
    }

    pub(crate) fn bind_text(&mut self, idx: c_int, value: &str) -> Result<(), String> {
        let len = c_int::try_from(value.len()).map_err(|_| "bind_text_too_large".to_string())?;
        let rc = unsafe {
            sqlite3_bind_text(
                self.raw,
                idx,
                value.as_ptr().cast::<c_char>(),
                len,
                sqlite_transient(),
            )
        };
        if rc != SQLITE_OK {
            return Err(format!(
                "sqlite_bind_text_failed:{rc}:{}",
                errmsg_string(self.db.raw)
            ));
        }
        Ok(())
    }

    pub(crate) fn bind_i64(&mut self, idx: c_int, value: i64) -> Result<(), String> {
        let rc = unsafe { sqlite3_bind_int64(self.raw, idx, value) };
        if rc != SQLITE_OK {
            return Err(format!(
                "sqlite_bind_int64_failed:{rc}:{}",
                errmsg_string(self.db.raw)
            ));
        }
        Ok(())
    }

    pub(crate) fn step(&mut self) -> Result<bool, String> {
        let rc = unsafe { sqlite3_step(self.raw) };
        match rc {
            SQLITE_ROW => Ok(true),
            SQLITE_DONE => Ok(false),
            _ => Err(format!(
                "sqlite_step_failed:{rc}:{}",
                errmsg_string(self.db.raw)
            )),
        }
    }

    pub(crate) fn column_text(&self, col: c_int) -> Result<String, String> {
        let ptr = unsafe { sqlite3_column_text(self.raw, col) };
        let len = unsafe { sqlite3_column_bytes(self.raw, col) };
        if ptr.is_null() || len <= 0 {
            return Ok(String::new());
        }
        let usize_len = usize::try_from(len).map_err(|_| "column_len_overflow".to_string())?;
        let bytes = unsafe { slice::from_raw_parts(ptr, usize_len) };
        String::from_utf8(bytes.to_vec()).map_err(|_| "column_invalid_utf8".to_string())
    }

    pub(crate) fn column_i64(&self, col: c_int) -> i64 {
        unsafe { sqlite3_column_int64(self.raw, col) }
    }
}

#[cfg(test)]
mod tests {
    use super::{Database, ZeroizingSqlBuffer};

    #[test]
    fn exec_zeroized_executes_valid_sql() {
        let db = Database::open(":memory:").expect("open in-memory db");
        db.exec_zeroized("CREATE TABLE t (v INTEGER NOT NULL); INSERT INTO t (v) VALUES (42);")
            .expect("exec_zeroized should execute valid SQL");
        let mut stmt = db.prepare("SELECT v FROM t;").expect("prepare select");
        assert!(stmt.step().expect("step row"));
        assert_eq!(stmt.column_i64(0), 42);
    }

    #[test]
    fn exec_zeroized_rejects_interior_nul() {
        let db = Database::open(":memory:").expect("open in-memory db");
        let err = db
            .exec_zeroized("SELECT 1;\0SELECT 2;")
            .expect_err("interior NUL must be rejected");
        assert_eq!(err, "invalid_sql");
    }

    #[test]
    fn zeroizing_sql_buffer_wipes_heap_bytes() {
        let mut buf =
            ZeroizingSqlBuffer::from_sql("PRAGMA key = \"x'abcd'\";").expect("valid sql buffer");
        assert_eq!(buf.0.last().copied(), Some(0));
        assert!(buf.0.iter().any(|&b| b != 0));
        buf.wipe();
        assert!(buf.0.iter().all(|&b| b == 0));

        assert!(ZeroizingSqlBuffer::from_sql("SELECT\0 1;").is_err());
    }
}
