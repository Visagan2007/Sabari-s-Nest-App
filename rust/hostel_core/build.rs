fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("wasm32") {
        // Pure-Rust compute modules only on Web; SQLCipher/sqlite3mc C build is native-only.
        return;
    }

    let source_dir = sqlite3mc_src::source_dir();
    let source_file = source_dir.join(sqlite3mc_src::SOURCE_FILE);

    let mut build = cc::Build::new();
    build
        .file(&source_file)
        .include(source_dir)
        .opt_level_str("s")
        .warnings(false)
        .define("HAVE_STDINT_H", "1")
        .define("SQLITE_ENABLE_FTS5", "1")
        .define("SQLITE_THREADSAFE", "1")
        .define("SQLITE_TEMP_STORE", "3")
        .define("SQLITE_DQS", "0")
        .define("SQLITE_DEFAULT_FOREIGN_KEYS", "1")
        .define("SQLITE_ENABLE_API_ARMOR", "1")
        .define("SQLITE_OMIT_LOAD_EXTENSION", "1")
        .define("SQLITE_DEFAULT_MEMSTATUS", "0")
        .define("SQLITE_USE_URI", "0")
        .define("SQLITE_OMIT_UTF16", "1")
        .define("SQLITE_OMIT_PROGRESS_CALLBACK", "1")
        .define("SQLITE_OMIT_DEPRECATED", "1")
        .define("SQLITE_OMIT_SHARED_CACHE", "1")
        .define("SQLITE_OMIT_AUTHORIZATION", "1")
        .define("SQLITE_OMIT_TRACE", "1")
        .define("SQLITE_OMIT_COMPLETE", "1")
        .define("SQLITE_OMIT_DECLTYPE", "1")
        .define("SQLITE_OMIT_TCL_VARIABLE", "1")
        .define("SQLITE_OMIT_EXPLAIN", "1")
        .define("SQLITE_OMIT_GET_TABLE", "1")
        .define("SQLITE_OMIT_BLOB_LITERAL", "1")
        // Compile only SQLCipher v4 to minimize binary footprint while keeping
        // pure-C AES-256-CBC + HMAC-SHA512 + PBKDF2-SHA512 with zero OpenSSL/Perl/NASM.
        .define("HAVE_CIPHER_SQLCIPHER", "1")
        .define("HAVE_CIPHER_AES_128_CBC", "0")
        .define("HAVE_CIPHER_AES_256_CBC", "0")
        .define("HAVE_CIPHER_CHACHA20", "0")
        .define("HAVE_CIPHER_RC4", "0")
        .define("HAVE_CIPHER_ASCON128", "0")
        .define("HAVE_CIPHER_AEGIS", "0")
        .define("HAVE_CIPHER_AES256GCM", "0")
        .define("CODEC_TYPE", "4")
        .define("SQLCIPHER_VERSION_DEFAULT", "4");

    let target = std::env::var("TARGET").unwrap_or_default();
    if !target.contains("windows") {
        // Hide sqlite3_* C symbols so hostel_core cannot collide with system or
        // sibling-plugin SQLite symbols on Android, Linux, macOS, or iOS.
        build.flag_if_supported("-fvisibility=hidden");
    }

    let target_os = std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    if target_os == "windows" {
        println!("cargo:rustc-link-lib=advapi32");
        println!("cargo:rustc-link-lib=bcrypt");
    } else if target_os == "android" {
        println!("cargo:rustc-link-lib=dl");
        println!("cargo:rustc-link-lib=m");
        println!("cargo:rustc-link-lib=log");
    } else if target_os == "linux" {
        println!("cargo:rustc-link-lib=dl");
        println!("cargo:rustc-link-lib=m");
        println!("cargo:rustc-link-lib=pthread");
    }

    build.compile("sqlite3mc");
}
