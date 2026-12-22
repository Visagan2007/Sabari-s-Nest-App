# Sabari's Nest Performance Optimization, Dead-Code Cleanup & <=50 MB App Size Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reduce the release Android APK size from **94.65 MiB** down to **<= 50 MiB** (targeting **~34–39 MiB** universal 3-ABI APK and **~14–18 MiB** split-per-ABI / Play Store AAB), eliminate all verified dead/unused code, loops, and redundant wrappers across Dart and Rust, and resolve UI/GPU, `O(N^2)`, query, and FFI performance bottlenecks without losing a single user-facing feature.

**Architecture:** Execute in three independently verifiable phases: (1) **Build, Rust Native Core, Android Packaging & Asset Size Reduction** (`rust/Cargo.toml`, `rust/hostel_core/`, `android/app/`, `pubspec.yaml`, `assets/`, `tooling/`), (2) **Dead Code, Unused Symbols, Legacy Fallbacks & Forwarding Barrel Cleanup** (`lib/`, `rust/`, `test/`), and (3) **Runtime Performance Optimization** across shaders/glass rendering, `O(N^2)` widget/list loops, memoization, Supabase query bounds/round-trips, and Rust FFI hot paths. Every phase preserves the 8-layer dependency DAG (`lib/core/` has zero upward imports), Web WASM parity, offline SQLCipher security, and full test suite passes.

**Tech Stack:** Flutter/Dart (`sdk: ^3.14.0`, `material_ui ^1.13.0`, `supabase_flutter ^2.18.5`, `flutter_rust_bridge 2.13.0`, `camera ^0.12.1`, `crop_image ^1.0.17`), Rust (`hostel_core`, `hostel_shared`, `hostel_worker`: `krilla 0.8.2`, `rustybuzz 0.20.1`, `rxing 0.9.4`, `image 0.25.10`, `oxipng 10.2.1`, `sqlite3mc-src 208.0.0`), Android Gradle Plugin / R8, GLSL Fragment Shaders (`shaders/`).

**Spec:** Full codebase and binary audit conducted directly on commit `3fbccd5` (`build/app/outputs/flutter-apk/app-release.apk` ELF/ZIP forensics + all 158 Dart files in `lib/` and Rust crates under `rust/`).

---

## Baseline Measurements (`3fbccd5`)

| Component | Measured Current Size | Primary Cause |
|---|---|---|
| **Universal Release APK** (`app-release.apk`) | **94.65 MiB** | Uncompressed `.so` libs across 3 ABIs + unoptimized Rust + unminified DEX |
| `lib/arm64-v8a/` | **30.63 MiB** | `libapp.so` (11.63 MiB) + `libflutter.so` (10.82 MiB) + `libhostel_core.so` (8.02 MiB) + JNI (0.17 MiB) |
| `lib/armeabi-v7a/` | **27.15 MiB** | `libapp.so` (13.00 MiB) + `libflutter.so` (8.07 MiB) + `libhostel_core.so` (5.97 MiB) + JNI (0.11 MiB) |
| `lib/x86_64/` | **32.67 MiB** | `libapp.so` (11.81 MiB) + `libflutter.so` (11.89 MiB) + `libhostel_core.so` (8.80 MiB) + JNI (0.17 MiB) |
| `assets/` | **1.65 MiB** comp (`2.42 MiB` raw) | `startup_logo_artwork.png` (450 KB build-time asset), `NotoSans` (1.14 MB raw), `Roboto` (164 KB raw) |
| `classes.dex` | **1.64 MiB** comp (`3.50 MiB` raw) | `isMinifyEnabled` / R8 disabled in `android/app/build.gradle.kts` |
| `res/` + `resources.arsc` + meta | **~0.71 MiB** | `isShrinkResources` disabled |
| Existing `.so` deflate compressibility (measured) | `90.45 MiB` -> **41.76 MiB** | `useLegacyPackaging` defaults to `false` (STORED 0% compression) |

---

## Global Constraints

- **Zero Feature Loss:** Keep every user and staff feature intact — online/offline outpass `SN2.` QR & Code-128 scanning, digital ID, UPI/bank payments, NotoSans `₹` receipt & bulk rent ledger PDFs, CSV export, SQLCipher encrypted offline cache & outbox sync, avatar crop & upload, Liquid Glass navigation bar, Fluid auth background, push notifications, and Web WASM parity.
- **8-Layer Acyclicity:** `lib/core/` MUST NEVER import `shared/`, `features/`, `student/`, `admin/`, `auth/`, `app/`, or `main.dart`. `student/` and `admin/` MUST NEVER cross-import.
- **Rust Panic Safety (`pdf_layout.rs:79`):** `rust/hostel_shared/src/pdf_layout.rs` uses `std::panic::catch_unwind` around `krilla::text::Font::new` so corrupt fonts never crash the process. Do **not** set `panic = "abort"` in `[profile.release]` unless `Font::new` is first hardened/pre-validated without `catch_unwind` (verified in `bulk_pdf_test.rs` and `receipt_pdf_test.rs`).
- **Apostrophe-Safe Tooling (`Sabari's Nest`):** Run Flutter verification via `.\tooling\verify.ps1 -SkipBuilds` (or `.\tooling\verify.ps1` for full builds), Web WASM via `.\tooling\build_web_wasm.ps1`, and Android release builds via `.\tooling\build_android_release.ps1`.
- **SQLite Symbol Isolation (`build.rs:42`):** Keep `-fvisibility=hidden` on `sqlite3mc` on non-Windows targets so SQLite symbols never collide with Android/iOS system SQLite.
- **Verification Gate:** After any code modification: `flutter analyze --no-pub`, `.\tooling\verify.ps1 -SkipBuilds`, `cargo fmt --manifest-path rust/Cargo.toml --check`, `cargo clippy --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings`, `cargo test --manifest-path rust/Cargo.toml --workspace`, and `graphify update .` MUST pass.

---

## Review Focus

1. **Corrupt Font Handling Under Rust Release Optimizations (Task 1):** Setting `opt-level = "z"`, `lto = "fat"`, and `strip = "symbols"` MUST preserve `catch_unwind` safety in `rust/hostel_shared/src/pdf_layout.rs:79` (`panic` stays default `"unwind"`), verified by `bulk_pdf_test.rs` and `receipt_pdf_test.rs` corrupt-font tests.
2. **R8 Stripping Reflection/JNI Entrypoints Used by Plugins & FRB (Task 3):** Enabling `isMinifyEnabled = true` and `isShrinkResources = true` can strip JNI/reflection classes (`flutter_rust_bridge` / `jna` / `onesignal_flutter` / `camera_android_camerax` / `flutter_secure_storage`) unless explicit ProGuard keep rules are verified on a real release APK smoke run.
3. **APK vs Play Store AAB Packaging Trade-off (`useLegacyPackaging`) (Task 3):** `useLegacyPackaging = true` compresses `.so` libraries inside APKs (dropping the universal 3-ABI APK from ~65 MiB post-strip to **~34–39 MiB**), at the cost of extracting `.so` files to `/data/app` on install; for `.aab` or `--split-per-abi` (already ~14–18 MiB/ABI), keep `useLegacyPackaging` configurable via Gradle property (enabled for universal APKs, optional for split APKs/AAB).
4. **QR & Code-128 Scanner Behavior Without `encoding_rs` / Unused Readers (Task 2 & Task 9):** Removing `encoding_rs` and switching `scanner.rs` from `MultiFormatReader` to `QRCodeReader` + `Code128Reader` MUST still decode all `SN2.` tokens, legacy JSON tokens, and Code-128 outpass IDs (and pass `scanner_test.rs`), while iOS `ScanCropRect` passing in `GateScannerScreen` MUST compute crop coordinates in sensor/frame pixel space accurately (or fall back cleanly when rotated/mismatched).
5. **Dual-Theme `isBlackAndWhiteTheme` Listeners in Glass Widgets & Tests (Task 7):** `FrostedGlassCard` and `LiquidGlassNavigationBar` currently wrap `build()` in `ValueListenableBuilder(isBlackAndWhiteTheme)` in addition to reading `Theme.of(context)`; removing the extra listener must preserve widget tests in `liquid_glass_material_test.dart` and `liquid_glass_navigation_bar_test.dart` that may toggle `isBlackAndWhiteTheme` directly without rebuilding `MaterialApp`.

---

## Target App Size Budget (Universal 3-ABI Release APK)

| Artifact / Folder | Baseline | Target After Phase 1 | Reduction |
|---|---:|---:|---|
| `libhostel_core.so` (3 ABIs combined) | 22.79 MiB raw | ~10–13 MiB raw (~4.5–6.0 MiB deflate) | Rust `[profile.release]` LTO + `opt-level="z"` + `strip="symbols"`, `sqlite3mc` `-Os` & `SQLITE_OMIT_*`, drop `rxing` `encoding_rs` & unused readers, remove 4 dead FFI endpoints |
| `libapp.so` (3 ABIs combined) | 36.44 MiB raw | ~31–33 MiB raw (~12.5–13.5 MiB deflate) | `--obfuscate --split-debug-info`, remove `animations` & dead Dart/FRB code |
| `libflutter.so` + JNI libs (3 ABIs) | 31.22 MiB raw | ~31.22 MiB raw (~15.7 MiB deflate) | Compressed via `useLegacyPackaging = true` |
| `assets/` | 1.65 MiB comp | ~0.95 MiB comp | Move `startup_logo_artwork.png` (450 KB) out of runtime bundle + lossless PNG crush |
| `classes.dex` + `res/` + `resources.arsc` | 2.55 MiB comp | ~1.30 MiB comp | R8 `isMinifyEnabled = true` + `isShrinkResources = true` |
| **Total Universal 3-ABI APK (`app-release.apk`)** | **94.65 MiB** | **~35–38 MiB** | **~58–62% smaller (<= 50 MiB target met with >10 MiB margin)** |
| **Split-per-ABI APK (`arm64-v8a`) / AAB Download** | **~33 MiB** | **~14–18 MiB** | Already supported via `tooling/build_android_release.ps1` |

---

## Phase 1 — App Size Optimization (`<= 50 MiB` Target, Zero Feature Loss)

### Task 1: Add Rust Workspace Release Profile & Trim `sqlite3mc` C Build

**Files:**
- Modify: `rust/Cargo.toml:1-3`
- Modify: `rust/hostel_core/build.rs:11-45`

**Interfaces:**
- Preserves all C ABI exports in `rust/hostel_core/src/sqlite_mc.rs` (`sqlite3_*`, FTS5, SQLCipher v4 AES-256-CBC + HMAC-SHA512 + PBKDF2-SHA512, WAL, UTF-8).

- [ ] **Step 1: Add `[profile.release]` to `rust/Cargo.toml`**

Add workspace release size-optimization settings (keeping `panic = "unwind"` because `rust/hostel_shared/src/pdf_layout.rs:79` uses `catch_unwind`):

```toml
[profile.release]
opt-level = "z"
lto = "fat"
codegen-units = 1
strip = "symbols"
```

- [ ] **Step 2: Optimize C compilation flags & omit unused SQLite subsystems in `rust/hostel_core/build.rs`**

Add `.opt_level_str("s")` (or `"-Os"` on GCC/Clang/NDK) and safe `SQLITE_OMIT_*` preprocessor defines that `sqlite_mc.rs` and `offline_store.rs` do not use:
- Keep: `SQLITE_ENABLE_FTS5=1`, `SQLITE_THREADSAFE=1`, `SQLITE_TEMP_STORE=3`, `SQLITE_DQS=0`, `SQLITE_DEFAULT_FOREIGN_KEYS=1`, `SQLITE_ENABLE_API_ARMOR=1`, `SQLITE_OMIT_LOAD_EXTENSION=1`, `SQLITE_DEFAULT_MEMSTATUS=0`, `SQLITE_USE_URI=0`, and `HAVE_CIPHER_SQLCIPHER=1`.
- Add: `SQLITE_OMIT_UTF16=1`, `SQLITE_OMIT_PROGRESS_CALLBACK=1`, `SQLITE_OMIT_DEPRECATED=1`, `SQLITE_OMIT_SHARED_CACHE=1`, `SQLITE_OMIT_AUTHORIZATION=1`, `SQLITE_OMIT_TRACE=1`, `SQLITE_OMIT_COMPLETE=1`, `SQLITE_OMIT_DECLTYPE=1`, `SQLITE_OMIT_AUTOINIT=1`, `SQLITE_OMIT_TCL_VARIABLE=1`, `SQLITE_OMIT_EXPLAIN=1`, `SQLITE_OMIT_GET_TABLE=1`, `SQLITE_OMIT_BLOB_LITERAL=1`.
*(Do NOT omit JSON/WINDOWFUNC if `sqlite3mc` or FTS5 internals reference them; verify compilation and tests immediately.)*

- [ ] **Step 3: Verify Rust workspace build, clippy, and all tests**

Run:
`cargo test --manifest-path rust/Cargo.toml --workspace`
`cargo clippy --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings`
Expected: All Rust unit & integration tests pass (including `offline_store_test`, `bulk_pdf_test`, `receipt_pdf_test`) with 0 warnings.

---

### Task 2: Trim Heavy Rust Dependencies & Remove Unused FFI Endpoints

**Files:**
- Modify: `rust/hostel_core/Cargo.toml:10-32`
- Modify: `rust/hostel_core/src/api/scanner.rs:1-95`
- Modify: `rust/hostel_core/src/api/mod.rs:34-43`
- Modify: `rust/hostel_core/src/api/imaging.rs:247-265`
- Modify: `rust/hostel_core/src/api/offline_store.rs:44, 115-139, 263-286, 369-400, 657-755`
- Modify: `rust/hostel_core/src/api/qr_crypto.rs:64-68`
- Regenerate: `rust/hostel_core/src/frb_generated.rs`, `lib/core/native/frb_generated*.dart`, `lib/core/native/api*.dart`
- Modify: `lib/core/native/hostel_rust_bridge.dart`, `hostel_rust_bridge_io.dart`, `hostel_rust_bridge_web.dart`
- Update test fakes/tests: `test/core/native/hostel_rust_bridge_test.dart`, `test/core/services/offline_sync_service_test.dart`, `test/student/profile/profile_components_test.dart`, and the 12 test files implementing `HostelRustApi`

**Interfaces:**
- Retains in `HostelRustApi`: `isOfflineStoreAvailable`, `ensureComputeAvailable`, `optimizeAvatarRgba`, `optimizeAvatarPngPair`, `verifySignedQr`, `decodeLumaFrame`, `decodeBgraFrame`, `initOfflineStore`, `upsertOfflineRecordsTyped`, `getRecordExact`, `deleteOfflineRecord`, `searchOfflineRecordsTyped`, `enqueueOfflineMutation`, `replaceOfflineMutation`, `peekOfflineMutations`, `ackOfflineMutation`, `wipeOfflineScope`, `buildBulkRentLedgerPdf`, `buildReceiptPdf`, `exportRentLedgerCsv`.
- Removes 0-caller FFI APIs: `coreHealthPing`/`ping`, `optimizeAvatarPng`, `upsertRecords`/`upsertOfflineRecords`, `searchRecords`/`searchOfflineRecords`, `isNativeAvailable`, `isComputeAvailable`, `createWebHostelRustApiForTesting`.

- [ ] **Step 1: Strip `encoding_rs` (CJK Big5/GB2312/JIS tables, ~213 KiB/ABI) and unused `MultiFormatReader` decoders in `rxing`**

1. In `rust/hostel_core/Cargo.toml:18`: change
   `rxing = { version = "0.9.4", default-features = false, features = ["decoders", "encoders", "encoding_rs", "qrcode", "oned"] }`
   to
   `rxing = { version = "0.9.4", default-features = false, features = ["decoders", "encoders", "qrcode", "oned"] }`
   *(If `rxing` fails to compile without `encoding_rs`, check `no_character_set_support` feature or `rxing` decoder cfg in `rxing-0.9.4/src/common/character_set_eci.rs`; verify immediately with `cargo test`.)*
2. In `rust/hostel_core/src/api/scanner.rs:66-89`: replace `MultiFormatReader::default()` (which instantiates all 2D and 1D readers: Aztec, DataMatrix, MaxiCode, PDF417, EAN-8/13, UPC-A/E, Code39, Code93, Codabar, ITF, Telepen, RSS-14, RSS-Expanded) with targeted `rxing::qrcode::QRCodeReader::default().decode_with_hints(...)` followed (when missed) by `rxing::oned::Code128Reader::default().decode_with_hints(...)`, using a shared helper `decode_reader(&mut reader, bitmap, &hints)`. LTO then eliminates every unused barcode decoder/table from `.text` and `.rodata`.

- [ ] **Step 2: Remove dead Rust FFI functions and structs**

1. Remove `core_health_ping()` (`rust/hostel_core/src/api/mod.rs:39-43`).
2. Remove `optimize_avatar_png_sync()` and `optimize_avatar_png()` (`rust/hostel_core/src/api/imaging.rs:247-264`).
3. Remove `UpsertRecordInput`, `payload_value_to_json`, `upsert_records()`, `search_records()` (`rust/hostel_core/src/api/offline_store.rs`), and unused `StoreState._active_scope` (`L44`). *(Check `offline_store_test.rs` and migrate any tests still calling `upsert_records`/`search_records` to `upsert_records_typed`/`search_records_typed`.)*
4. Remove unused `#[allow(dead_code)] name` and `room` fields on `QrPayload` (`rust/hostel_core/src/api/qr_crypto.rs:64-68`) — `serde_json` ignores unknown JSON keys by default (unless `deny_unknown_fields` is set, which it is not).

- [ ] **Step 3: Regenerate FRB bindings and trim `HostelRustApi` + test fakes**

1. Run `flutter_rust_bridge_codegen generate` so `frb_generated.rs` and `lib/core/native/frb_generated*.dart` drop the deleted wire functions/codecs.
2. Remove `isNativeAvailable`, `isComputeAvailable`, `ping`, `optimizeAvatarPng`, `upsertOfflineRecords`, `searchOfflineRecords`, and `createWebHostelRustApiForTesting` from `hostel_rust_bridge.dart`, `hostel_rust_bridge_io.dart`, `hostel_rust_bridge_web.dart`, and all `implements HostelRustApi` fakes in `test/`.
3. Update `test/core/native/hostel_rust_bridge_test.dart` and `test/core/services/offline_sync_service_test.dart` to test `ensureComputeAvailable`, `optimizeAvatarPngPair`/`optimizeAvatarRgba`, and `upsertOfflineRecordsTyped`/`searchOfflineRecordsTyped`.

- [ ] **Step 4: Evaluate optional `oxipng` -> pure-Rust `png` encoder unification (if extra ~150 KiB/ABI needed)**

`rust/hostel_core/src/api/imaging.rs:171` already has `encode_indexed_png_pure_rust` (gated to `test`/`wasm32`) using `png 0.18.1` (already compiled via `image` & `krilla`). Benchmark PNG output size on sample 512x512 and 128x128 avatars; if pure-Rust `png::Compression::High` is within ~5–10% of `oxipng`, remove `oxipng` (`libdeflater` + `oxipng`) from `rust/hostel_core/Cargo.toml:23` and unify both native and WASM onto `encode_indexed_png_pure_rust`.

- [ ] **Step 5: Verify Rust + Flutter tests & measure `.so` size delta**

Run:
`cargo test --manifest-path rust/Cargo.toml --workspace`
`.\tooling\verify.ps1 -SkipBuilds`
Expected: 100% pass across Rust and Dart tests.

---

### Task 3: Enable Android R8 Shrinking, Legacy Native Packaging for APKs & `--obfuscate`

**Files:**
- Modify: `android/app/build.gradle.kts:47-53`
- Create: `android/app/proguard-rules.pro`
- Modify: `tooling/build_android_release.ps1:96-140`

- [ ] **Step 1: Add `android/app/proguard-rules.pro` with verified keep rules**

Create ProGuard/R8 rules protecting:
- Flutter embedding & `io.flutter.**` (`-keep class io.flutter.app.** { *; }`, `-keep class io.flutter.plugins.** { *; }`, `-keep class com.example.hostel_admin.** { *; }`)
- JNI / `flutter_rust_bridge` / `dartjni` (`-keepclasseswithmembernames class * { native <methods>; }`)
- `onesignal_flutter` / Firebase Messaging / Gson / Kotlin coroutines (`-dontwarn` only where safe, keep model/receiver classes referenced from `AndroidManifest.xml`)
- `camera_android_camerax` & `flutter_secure_storage` AndroidX/Tink reflection classes if needed.

- [ ] **Step 2: Configure R8 & APK native-lib compression in `android/app/build.gradle.kts`**

Update `android`:
1. In `buildTypes { release { ... } }`:
   ```kotlin
   isMinifyEnabled = true
   isShrinkResources = true
   proguardFiles(
       getDefaultProguardFile("proguard-android-optimize.txt"),
       "proguard-rules.pro"
   )
   ```
2. Add configurable `packaging { jniLibs { ... } }`:
   ```kotlin
   val compressNativeLibs = project.findProperty("compressNativeLibs")?.toString()?.toBoolean() ?: true
   packaging {
       jniLibs {
           useLegacyPackaging = compressNativeLibs
       }
   }
   ```
   *(Compresses `.so` files inside APKs by ~54%, dropping universal 3-ABI APK size well under 50 MiB; passing `-PcompressNativeLibs=false` remains available for Play Store `.aab` or uncompressed split APKs.)*

- [ ] **Step 3: Add `--obfuscate` and `-UniversalApk` option to `tooling/build_android_release.ps1`**

1. Append `'--obfuscate'` alongside `'--split-debug-info=' + $symbolDirectory` in `$buildArguments` (`tooling/build_android_release.ps1:135`) to strip Dart class/method name strings from `libapp.so`'s `.rodata` (4.19 MiB -> smaller, while retaining symbol maps in `artifacts/android-symbols/`).
2. Add `'UniversalApk'` to `[ValidateSet('Apk', 'UniversalApk', 'AppBundle')]` (passing `-PcompressNativeLibs=true` for universal/split APKs and `-PcompressNativeLibs=false` for `AppBundle`) so developers have one-command reproducible builds for both `<= 50 MiB` universal APK and `~14–18 MiB` split APKs / AAB.

- [ ] **Step 4: Build & verify APK size, R8 mapping, and launch smoke test**

Run:
`.\tooling\build_android_release.ps1 -Format UniversalApk -NoPub`
`.\tooling\build_android_release.ps1 -Format Apk -NoPub`
Inspect exact output byte sizes (verify Universal APK **<= 50.0 MiB** and each Split APK **<= 20.0 MiB**), and verify release APK launches and exercises login/QR scanner/PDF generation without R8 `ClassNotFoundException` or `UnsatisfiedLinkError`.

---

### Task 4: Move Build-Time Assets Out of Runtime Bundle & Remove `animations` Package

**Files:**
- Move: `assets/images/startup_logo_artwork.png` -> `tooling/icons/startup_logo_artwork.png`
- Optimize (lossless): `assets/images/startup_logo.png`, `assets/images/logo.png`, `assets/images/gpay.png`, `assets/images/phonepe.png`
- Modify: `pubspec.yaml:12-30, 51-78`
- Modify: `lib/core/theme/motion.dart:1-3, 400-424`
- Modify: `test/core/theme/motion_test.dart:3` (remove unused `package:animations/animations.dart` import if present)

- [ ] **Step 1: Exclude build-time icon artwork from Flutter runtime assets**

Move `assets/images/startup_logo_artwork.png` (449.98 KB, 1024x1024) to `tooling/icons/startup_logo_artwork.png` and update `flutter_launcher_icons.windows.image_path` and `flutter_launcher_icons.macos.image_path` in `pubspec.yaml:70-76`. Verify `startup_logo_artwork.png` has 0 runtime references in `lib/` and `test/`.

- [ ] **Step 2: Losslessly recompress runtime PNGs in `assets/images/`**

Run `oxipng -o 4 --strip safe assets/images/*.png` (or `pngquant` + `oxipng` preserving visual fidelity) on `startup_logo.png`, `logo.png`, `gpay.png`, `phonepe.png`. *(Keep `assets/fonts/NotoSans-Regular.ttf` and `NotoSans-Bold.ttf` — loaded at runtime via `rootBundle.load` for Rust PDF generation; keep `Roboto-Regular.ttf` for consistent typography across Android/desktop/Web unless explicitly dropping cross-platform font consistency.)*

- [ ] **Step 3: Replace single `SharedAxisTransition` call and drop `animations: ^3.0.0` + redundant direct `cupertino_ui` dep**

1. In `lib/core/theme/motion.dart:414-420`: replace `SharedAxisTransition(animation: ..., secondaryAnimation: ..., transitionType: SharedAxisTransitionType.horizontal, fillColor: ..., child: ...)` with a native horizontal shared-axis `SlideTransition` + `FadeTransition` (matching Material 30px incoming/outgoing slide & fade curves using `AppMotion.enter`/`AppMotion.exit` + `ColoredBox` fill), and remove `import 'package:animations/animations.dart';`.
2. In `pubspec.yaml`: remove `animations: ^3.0.0` (`L29`) and remove the redundant direct `cupertino_ui: ^1.1.8` (`L13`, already exposed/transitive via `material_ui: ^1.13.0` or keep explicit import in `motion.dart`/`admin_dashboard.dart`/`student_dashboard.dart` via `flutter/cupertino.dart`!). *(Note: switching `CupertinoIcons` in `admin_dashboard.dart` and `student_dashboard.dart` to `package:flutter/cupertino.dart` allows removing `cupertino_ui` from direct deps; keep `cupertino_icons` while those 12 `CupertinoIcons` glyphs are used, since Flutter tree-shakes it to 2.42 KB.)*
3. Update `test/core/theme/motion_test.dart` if it imports `package:animations/animations.dart`.

- [ ] **Step 4: Run `flutter pub get` and `.\tooling\verify.ps1 -SkipBuilds`**

Expected: `flutter analyze --no-pub` and all tests pass with 0 issues.

---

## Phase 2 — Unused Code, Loops, Fallbacks & Forwarding Barrels Cleanup

### Task 5: Clean Up Dead Theme, Barrel Files, Auth Props & Unused Core Hooks

**Files:**
- Modify: `lib/core/theme/app_theme.dart:137-138, 288-381`
- Delete: `lib/auth/input_validation.dart`, `lib/features/mess/meal_cutoff.dart`
- Modify: `lib/auth/login_screen.dart:12`, `lib/auth/password_recovery_sheet.dart:8`, `lib/auth/signup_screen.dart:12`, `lib/features/mess/mess_menu_card.dart:19`
- Modify: `lib/auth/auth_fluid_background.dart:13-29, 315-340, 579-600, 854-870`
- Modify: `lib/core/services/offline_sync_service.dart:19, 45-46, 807`, `lib/main.dart:500`, `lib/core/services/student_read_cache.dart:32`
- Modify: `lib/core/state/refresh_coordinator.dart:14, 35, 73-83`
- Modify: `lib/core/services/account_role.dart:82-116`
- Modify: `lib/student/student_profile_screen.dart:153-161`
- Modify: `lib/admin/approvals/admin_approvals_repository.dart:18-44`
- Update tests referencing `ThemeColors` or deleted barrels.

- [ ] **Step 1: Remove dead `ThemeColors` and prune unused `AppColors` constants**

1. Migrate any test references to `ThemeColors` in `test/` to `AppPalette.of(context)` / `AppPalette.light` / `AppPalette.dark`.
2. Delete `ThemeColors` (`lib/core/theme/app_theme.dart:345-381`) and `AppPalette.maybeOf` (`L137-138`).
3. Move the 21 constants in `AppColors` (`L289-319`) that are never referenced outside `app_theme.dart` into private `_LightPaletteTokens` (or inline into `AppPalette.light`), keeping `AppColors.brand700` (used in `auth_fluid_background.dart:883`, `active_tickets_tab.dart:774`, `raise_ticket_form.dart:364`).

- [ ] **Step 2: Delete 1-line forwarding barrel files**

1. Delete `lib/auth/input_validation.dart` and update `login_screen.dart`, `password_recovery_sheet.dart`, `signup_screen.dart` (plus any test imports) to import `../shared/utils/input_validation.dart` directly.
2. Delete `lib/features/mess/meal_cutoff.dart` and update `lib/features/mess/mess_menu_card.dart` (and any test imports) to import `../../core/services/meal_cutoff.dart` directly; replace the duplicated literal `16` dinner cutoff check at `mess_menu_card.dart:110` with `hasMealCutoffPassed`.

- [ ] **Step 3: Remove unused widget parameters in `lib/auth/auth_fluid_background.dart`**

Verify zero test callers pass these optional overrides; then remove:
- `FluidBackground.primaryColor`, `secondaryColor`, `accentColor`, `blushColor` (`L15-18, 24-27`)
- `FluidTextField.suffixWidget` (`L319, 336`)
- `FluidRoleToggle.firstBadge`, `secondBadge` (`L583-584, 595-596`)
- `FluidSubmitButton.gradientColors` (`L858, 866`)

- [ ] **Step 4: Clean up core service aliases, unused callback, and legacy `is_approved` schema fallbacks**

1. Remove `OfflineSyncService.wipeScopeIfInitialized` (`offline_sync_service.dart:807`) and point `main.dart:500` and `student_read_cache.dart:32` directly to `wipeScope`.
2. Remove unused `RefreshCoordinator.onConnectivityRecovered` (`refresh_coordinator.dart:14, 35, 73-83`).
3. Confirm `public.profiles.is_approved` is `NOT NULL DEFAULT false` across all active Supabase environments (`combined_schema_backup.sql:78`), then remove the dead `42703` fallback queries in `account_role.dart:82-116`, `student_profile_screen.dart:153-161`, and `admin_approvals_repository.dart:18-44` (updating any `test/` mock exercising `42703` fallback).

- [ ] **Step 5: Verify `.\tooling\verify.ps1 -SkipBuilds`**

---

### Task 6: Clean Up Dead Code in `lib/features/`, `lib/student/`, `lib/admin/` & `hostel_worker`

**Files:**
- Modify: `lib/features/outpass/gate_scanner_screen.dart:155-157`
- Modify: `lib/features/outpass/student_outpass_screen.dart:27-29, 386, 405`
- Modify: `lib/features/tickets/ticket_comments_repository.dart:18, 28, 47-51, 63`
- Modify: `lib/student/payments/widgets/payments_theme.dart:27, 60, 92, 122, 148`
- Modify: `lib/student/payments/widgets/payment_method_sheet.dart:24, 29, 36, 50, 69`
- Modify: `lib/admin/admin_tickets_screen.dart:58, 210, 816`
- Modify: `lib/admin/room_matrix_screen.dart:58, 198, 956`
- Modify: `lib/admin/rent/rent_ledger_csv_service.dart:15-24, 162-255` (and update `test/admin/rent/rent_ledger_csv_service_test.dart`)

- [ ] **Step 1: Remove dead helpers, exports, variables, and unused fields in `lib/features/` and `lib/student/`**

1. Delete `@Deprecated extractLumaFrameFromCameraImage` (`gate_scanner_screen.dart:155-157`).
2. Delete unused `export` block (`student_outpass_screen.dart:27-29`) and dead local `active` variable (`L386, 405`).
3. Remove unused `TicketComment.authorRole` field and drop `role` from the `profiles:user_id(name)` select (`ticket_comments_repository.dart:18, 28, 47-51, 63`).
4. Remove unused `PaymentsPalette.warning` (`payments_theme.dart:27, 60, 92, 122, 148`).
5. Remove unused `onSelect` callback from `PaymentMethodSheet.show` and `PaymentMethodSheet` (`payment_method_sheet.dart:24, 29, 36, 50, 69`).

- [ ] **Step 2: Remove dead `ScrollController`s & unused CSV/worker helpers**

1. Remove unread `_scrollController` (`admin_tickets_screen.dart:58, 210, 816`) and `_roomScrollController` (`room_matrix_screen.dart:58, 198, 956`).
2. In `lib/admin/rent/rent_ledger_csv_service.dart`: unify tests onto `prepareCsv` + `trySaveCsv` (which `rent_ledger_screen.dart:542, 549` already uses) and delete unused `RentLedgerCsvExportResult`, `buildCsv()`, and `exportAndSave()` (`L15-24, 162-255`) — OR mark `RentLedgerPdfService.buildAnnualBundle()` / `hostel_worker` `app()` / `drain_batch()` as `#[cfg(test)]` / test-only if intentionally retained for CLI/upcoming annual export.

- [ ] **Step 3: Verify `.\tooling\verify.ps1 -SkipBuilds`**

---

## Phase 3 — Runtime Performance, Rendering, Loops, Queries & Rust Hot Paths

### Task 7: Optimize Liquid Glass, Shaders, Painters & Continuous Animations

**Files:**
- Modify: `shaders/liquid_glass.frag:125-166`
- Modify: `lib/shared/glass/liquid_glass_navigation_bar.dart:50-85, 225-285, 297-560`
- Modify: `lib/shared/glass/liquid_glass_backdrop.dart:130-310`
- Modify: `lib/shared/glass/liquid_glass_bubble.dart:145-240`
- Modify: `lib/shared/glass/liquid_glass_surface.dart:70-352`
- Modify: `lib/shared/glass/frosted_glass_card.dart:45-137`
- Modify: `lib/shared/widgets/theme_mode_slider.dart:236-267, 384-463`
- Modify: `lib/shared/widgets/barcode_painter.dart:1-72`
- Modify: `lib/core/theme/motion.dart:1184-1212`
- Modify: `lib/auth/auth_fluid_background.dart:30-300, 440-465, 650-670, 910-930`
- Modify: `lib/auth/login_screen.dart:39-63, 145-177`, `lib/auth/pending_approval_screen.dart:38-88, 279-315`, `lib/app/animated_startup_splash.dart:20-48`
- Modify: `lib/features/outpass/student_outpass_screen.dart:136-140`, `lib/features/outpass/outpass_painters.dart:6-135`, `lib/student/tickets/raise_ticket_form.dart:1050-1080`
- Modify (pass `useBlur: false` to `FrostedGlassCard`): `lib/features/mess/mess_menu_card.dart:582`, `lib/student/home/home_cards.dart:123, 154, 417, 432`, `lib/student/student_profile_screen.dart:878`, `lib/student/profile/profile_cards.dart:125`, `lib/student/profile/profile_digital_id_card.dart:45`, `lib/admin/dashboard/admin_profile_screen.dart:629, 704, 766`
- Modify: `lib/main.dart:454-463`

- [ ] **Step 1: Eliminate per-frame drag `setState`, extra `BackdropFilter` allocations & double transform lookups in Liquid Glass**

1. In `lib/shared/glass/liquid_glass_navigation_bar.dart`:
   - Replace `_dragFraction` + `setState` in `_updateDrag` (`L233`) with a `ValueNotifier<double?>` merged into `_barAnimation` so horizontal dragging at 60–120 Hz repaints only the glass lens without rebuilding `LiquidGlassNavigationBar` and every `_GlassTab`.
   - Cache `_cachedPillBlurFilter` keyed by quantized `pillBlurSigma` (or eliminate the redundant pill `BackdropFilter` when `!_dragGlass.isAnimating && _dragFraction == null`, since the bar backdrop already blurs the scene behind the pill!).
   - Keep `isBlackAndWhiteTheme` fallback safe for widget tests that omit `MaterialApp` while removing redundant nested rebuilds where `Theme.of(context)` is present.
2. In `lib/shared/glass/liquid_glass_backdrop.dart` & `liquid_glass_bubble.dart`:
   - Avoid calling `getTransformTo(null)` twice per frame (once in `update()`, once in `paint()`): perform `markNeedsPaint()` when render inputs change and resolve transform once inside `paint()`.
3. In `shaders/liquid_glass.frag:145-163` (preserving exact uniform layout `0..34` for `liquid_glass_material_test.dart`):
   - Guard `uTouch` exponential with `if (uTouch.z > 0.0) { ... }` and guard `waterRefraction` + `glint` computation with `if (uRipple0.w > 0.0 || uRipple1.w > 0.0 || uRipple2.w > 0.0) { ... }`.

- [ ] **Step 2: Cache `Paint`, `Path`, `Shader` & `Barcode` geometry inside `CustomPainter`s**

Cache `Paint` instances as fields and cache `Shader`/`Path` by `(lastSize, lastPalette/color)` inside:
- `LiquidGlassShadowPainter`, `_GlassBodyPainter`, `_GlassBevelPainter` (`lib/shared/glass/liquid_glass_surface.dart`)
- `_ShimmerPainter` (`lib/core/theme/motion.dart`)
- `_FluidMeshPainter` (`lib/auth/auth_fluid_background.dart`)
- `DashedLinePainter`, `BarcodeCustomPainter` (`lib/features/outpass/outpass_painters.dart` — pre-compute/cache Code-128 bars in constructor or when `data` changes instead of calling `Barcode.code128()` on every `paint()`)
- `EncodedBarcodePainter` (`lib/shared/widgets/barcode_painter.dart` — compute `barcode.make(...)` lazily once per `(barcode, data)` instead of inside `paint()`)
- `_TooltipCaretPainter` (`lib/student/tickets/raise_ticket_form.dart`)
- `ThemeModeSlider._getIndicatorDecoration` (`lib/shared/widgets/theme_mode_slider.dart`)

- [ ] **Step 3: Disable redundant `BackdropFilter` blur on scrollable cards & pause off-screen/background tickers**

1. Pass `useBlur: false` on all 11 `FrostedGlassCard` call sites inside `SingleChildScrollView`s over solid flat backgrounds (`mess_menu_card.dart:582`, `home_cards.dart:123, 154, 417, 432`, `student_profile_screen.dart:878`, `profile_cards.dart:125`, `profile_digital_id_card.dart:45`, `admin_profile_screen.dart:629, 704, 766`).
2. Add `WidgetsBindingObserver` pause when `AppLifecycleState != resumed` and wrap `AnimatedBuilder` in `RepaintBoundary` in `login_screen.dart:39-63, 145` and `pending_approval_screen.dart:38-88, 279`; add `WidgetsBindingObserver` pause to `animated_startup_splash.dart:20-48`.
3. In `student_outpass_screen.dart:136-140`: gate the 1-minute countdown `_ticker` on `TabActivityScope.isActiveOf(context)` (in `didChangeDependencies`) so switching tabs in `LazyIndexedStack` stops background ticks and triggers an immediate refresh upon tab return.
4. In `lib/main.dart:454-463` (`_AuthGateState._syncSessionState`): return early without `setState(() {})` when `userId == _profileUserId && scope == _profileScope`.

- [ ] **Step 4: Verify glass/motion/screen tests via `.\tooling\verify.ps1 -SkipBuilds`**

---

### Task 8: Eliminate `O(N^2)` Loops, Build-Time Allocations & Non-Virtualized Lists

**Files:**
- Modify: `lib/core/theme/motion.dart:1043-1126`
- Modify: `lib/admin/admin_tickets_screen.dart:973-982`
- Modify: `lib/features/outpass/student_outpass_screen.dart:401, 409-417`
- Modify: `lib/student/student_room_screen.dart:574-581, 710-732, 765`
- Modify: `lib/admin/rooms/room_matrix_models.dart:201-219, 289, 328-329`
- Modify: `lib/admin/rooms/room_matrix_cards.dart:67-69, 709-715, 786-790`
- Modify: `lib/admin/room_matrix_screen.dart:833-895`
- Modify: `lib/admin/rooms/room_matrix_sheets.dart:440-455, 720-730, 1174-1198`
- Modify: `lib/admin/rent_ledger_screen.dart:74, 776-850, 1068, 1098-1155`
- Modify: `lib/admin/rent/rent_ledger_models.dart:49-50`
- Modify: `lib/admin/dashboard/admin_dashboard_widgets.dart:15-16`
- Modify: `lib/admin/admin_approvals_screen.dart:150-167, 495-496`
- Modify: `lib/admin/manage_users_screen.dart:396-421`
- Modify: `lib/features/mess/mess_management_screen.dart:226-234`
- Modify: `lib/core/network/external_uri.dart:6`, `lib/student/tickets/ticket_styles.dart:117, 124`, `lib/student/student_profile_screen.dart:727`, `lib/features/outpass/outpass_active_pass_view.dart:386, 395, 1373`, `lib/student/profile/profile_digital_id_card.dart:201`, `lib/student/payments/payment_config.dart:32`, `lib/student/payments/payments_models.dart:226`, `lib/shared/utils/csv_export_saver_io.dart:7-8`, `lib/core/services/time_service.dart:208-215`
- Modify: `lib/features/tickets/ticket_activity_panel.dart:205-215`, `lib/features/tickets/ticket_comments_panel.dart:280-291`, `lib/features/notifications/notifications_sheet.dart:89, 367-370`

- [ ] **Step 1: Fix `O(N^2)` collection operations and unmemoized view-models**

1. `MotionSliverList.didUpdateWidget` (`motion.dart:1043-1126`): track retained indices in a `Map<String, int>` and remove in reverse with batched index updates instead of repeated `indexWhere` + `removeAt` scans.
2. `admin_tickets_screen.dart:973-982`: prebuild `Map<String, int> ticketIndexById` once per build so `SliverGrid` `findChildIndexCallback` is `O(1)`.
3. `student_outpass_screen.dart:401, 409-417`: use `fetchedPast.add(archived)` instead of `insert(0, archived)` (`O(N*M)`), and pre-parse `created_at` timestamps once before sorting instead of twice per comparison.
4. `student_room_screen.dart:710-732, 765`: memoize `_resolveBedSlots()` when `_allOccupants`/`_beds`/`_room` change (and use a `Set`/`Queue` of unassigned slots instead of `indexWhere` per occupant); pre-parse bed numbers once before sorting.
5. `room_matrix_models.dart` & `room_matrix_screen.dart` & `room_matrix_sheets.dart`: compute `totalCapacity`, `occupiedBeds`, `vacantBeds`, and `occupantByBedId` once inside `buildRoomMatrixSnapshot` rather than scanning every floor/room/bed on every widget build; memoize `_buildVisibleItems()` when `(snapshot, searchQuery, selectedFloor)` changes.
6. `rent_ledger_screen.dart`, `admin_approvals_screen.dart`, `manage_users_screen.dart`, `mess_management_screen.dart`: memoize filtered/sorted lists when inputs/query/filter change, precompute lowercase search strings once per fetch rather than per rebuild/comparator call.

- [ ] **Step 2: Hoist all `RegExp`, `DateFormat`, and `Barcode.qrCode()` allocations to `static final`**

Move dynamic `RegExp(...)`, `DateFormat(...)`, and `Barcode.qrCode()` constructions out of getters, `build()`, and loops into `static final` constants across all 12 listed files (`external_uri.dart`, `ticket_styles.dart`, `student_profile_screen.dart`, `outpass_active_pass_view.dart`, `profile_digital_id_card.dart`, `payment_config.dart`, `payments_models.dart`, `rent_ledger_screen.dart`, `rent_ledger_models.dart`, `admin_dashboard_widgets.dart`, `room_matrix_models.dart`, `csv_export_saver_io.dart`, `time_service.dart`).

- [ ] **Step 3: Virtualize eager lists & add missing channel cleanup error guard**

1. Flatten `RentLedgerScreen`'s per-floor eager `Column` (`rent_ledger_screen.dart:1098-1155`) into a typed list of `_LedgerFloorHeaderItem` / `_LedgerRoomCardItem` items driven by `SliverList.builder`, so large hostels only instantiate visible rooms/rows.
2. Replace `shrinkWrap: true` in `notifications_sheet.dart:367` with `Expanded` inside the constrained sheet height and add `.catchError` to `removeChannel(ch)` at `L89`.
3. Convert `ticket_comments_panel.dart` and `ticket_activity_panel.dart` long-item loops to `ListView.builder` (with `shrinkWrap: false` inside bounded slivers/CustomScrollView or `SliverList.builder` where applicable).

- [ ] **Step 4: Verify `.\tooling\verify.ps1 -SkipBuilds`**

---

### Task 9: Bound Unbounded Supabase Queries, Eliminate Redundant Refetches & Optimize Rust Hot Paths

**Files:**
- Modify: `lib/features/mess/mess_management_screen.dart:176-183`
- Modify: `lib/admin/dashboard/admin_dashboard_repository.dart:102-147`
- Modify: `lib/student/student_tickets_screen.dart:251-255, 351-362, 436-445`
- Modify: `lib/student/payments/payments_repository.dart:206-210`
- Modify: `lib/features/outpass/outpass_verifier_service.dart:98-102`
- Modify: `lib/student/student_profile_screen.dart:178-210, 366, 488, 598`, `lib/student/student_room_screen.dart:548-571`
- Modify: `lib/admin/admin_approvals_screen.dart:222, 318`, `lib/admin/manage_users_screen.dart:349`
- Modify: `lib/features/outpass/gate_scanner_screen.dart:460-480, 523-549`
- Modify: `lib/student/payments/widgets/autopay_card.dart:56, 79-83`
- Modify: `rust/hostel_core/src/api/scanner.rs`, `imaging.rs`, `receipt_pdf.rs`, `offline_store.rs`
- Modify: `rust/hostel_shared/src/pdf_layout.rs`, `bulk_pdf.rs`

- [ ] **Step 1: Add `.limit()` bounds to all unbounded Supabase queries**

Add explicit bounded `.limit(...)` (and pagination where appropriate) to:
- `mess_management_screen.dart:176-183` (`profiles` & `mess_opt_ins`)
- `admin_dashboard_repository.dart:102-147` (`mess_opt_ins` & `rent_ledger` fallbacks)
- `student_tickets_screen.dart:251-255, 351-362, 436-445` (`categories`, active `tickets`, history `tickets`)
- `payments_repository.dart:206-210` (`rent_ledger` `_fetchDirect` fallback)
- `outpass_verifier_service.dart:98-102` (`signing_keys`)

- [ ] **Step 2: Eliminate sequential queries, redundant refetches & back-to-back `setState`s**

1. `student_profile_screen.dart:178-210`: skip `rent_ledger` query for staff roles, escape `.ilike` input or match canonical `room_number`, and update local state directly after profile/avatar saves (`L366, 488, 598`) instead of re-fetching the full profile round-trip.
2. `student_room_screen.dart:548-571`: fetch `rooms` with embedded `beds(...)` in 1 round-trip instead of 2 sequential queries.
3. `admin_approvals_screen.dart:222, 318` and `manage_users_screen.dart:349`: patch local lists/snapshots on approve/decline/delete instead of re-fetching and re-indexing up to 500 profiles into FTS5 immediately after mutation.
4. `autopay_card.dart:56, 79-83`: drop synchronous `setState` inside `_load()` when called from `initState()` (fields already match initial values).
5. `gate_scanner_screen.dart:523-549` & `student_tickets_screen.dart:849, 892`: coalesce back-to-back `setState()` calls into one state update per phase.

- [ ] **Step 3: Optimize Rust core CPU & allocation hot paths**

1. **Scanner (`gate_scanner_screen.dart:460-480` + `rust/hostel_core/src/api/scanner.rs`)**:
   - Pass center viewfinder `ScanCropRect` from `GateScannerScreen` on BGRA frames (skipping Rec.601 conversion on pixels outside the scan box).
   - Reuse static/pre-built `DecodeHints` and reader instances in `scanner.rs` instead of allocating a `HashSet` per frame.
2. **Imaging (`rust/hostel_core/src/api/imaging.rs`)**:
   - Resize `thumb_dimension` from the already-downscaled `512px` `full` image instead of decoding/downscaling from the `4096x4096` source image twice (`optimize_avatar_png_pair_sync` & `optimize_avatar_rgba_sync`).
   - Use `.into_rgba8()` instead of `.to_rgba8()` when ownership is held; avoid double `ImageReader::with_guessed_format()` in `decode_avatar_image`; defer `Vec::with_capacity(rgba.len() / 4)` in `try_exact_palette` until needed or only allocate indices after confirming `<= 256` unique colors.
3. **PDF & Fonts (`rust/hostel_shared/src/pdf_layout.rs`, `bulk_pdf.rs`, `rust/hostel_core/src/api/receipt_pdf.rs`)**:
   - Cache parsed font buffers (`Arc<Vec<u8>>` / `Font` / `Face`) keyed by `(len, sha256)` in `pdf_layout.rs` so repeated exports do not re-parse 1.11 MB of NotoSans OpenType tables on every call.
   - Measure word/glyph advances directly once in `wrap_and_shape` instead of shaping every word twice (`shape_line(word)` + `shape_line(line)`).
   - In `receipt_pdf.rs:622-644` (`draw_qr_matrix`): combine all dark QR modules into a single `krilla::geom::PathBuilder` + single `surface.draw_path` instead of hundreds of individual `fill_rect` paths.
4. **Offline Store (`rust/hostel_core/src/api/offline_store.rs`)**:
   - Build FTS prefix query in a single `String` buffer in `build_fts_prefix_query`; wipe/zeroize `key_pragma` buffer immediately after executing `PRAGMA key`.

- [ ] **Step 4: Full final verification, graphify update & APK size audit**

Run all checks after final edit:
1. `cargo fmt --manifest-path rust/Cargo.toml --check`
2. `cargo clippy --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings`
3. `cargo test --manifest-path rust/Cargo.toml --workspace`
4. `.\tooling\verify.ps1` (runs `pub get`, `dart format`, `flutter analyze`, full `flutter test`, Android debug APK, Web release, Windows debug)
5. `.\tooling\build_web_wasm.ps1`
6. `.\tooling\build_android_release.ps1 -Format UniversalApk -NoPub` (confirm universal APK **<= 50 MiB**) and `.\tooling\build_android_release.ps1 -Format Apk -NoPub` (confirm split APKs **~14–18 MiB**)
7. `graphify update .`

---

## Self-Review Check
- **Spec / Request Coverage:** Covers app size optimization (`94.65 MiB -> <= 50 MiB` universal APK and `~14–18 MiB` split/AAB), dead/unused code & loops & functions cleanup across Dart and Rust, and performance optimization (Glass/GPU, `O(N^2)` loops, allocations, virtualized lists, query limits/round-trips, Rust hot paths) with zero feature loss.
- **Safety / Zero-Mistake Checks Verified:** `catch_unwind` in `pdf_layout.rs:79` prevents unsafe `panic = "abort"`; `NotoSans-*.ttf` retained for Rust PDFs; `optimizeAvatarPngPair` retained for admin avatar upload; `LiquidGlassBackdrop` shader uniform layout preserved for `liquid_glass_material_test.dart`; `cupertino_icons` retained (or explicitly noted) for the 12 dashboard nav glyphs.
- **Scope & Execution Ready:** Every task identifies exact file paths, line ranges, interfaces, and verification commands.
