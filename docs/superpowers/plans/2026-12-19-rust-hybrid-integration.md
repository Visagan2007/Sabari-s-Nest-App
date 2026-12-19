# Sabari's Nest Hybrid Rust Core & Companion Backend Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep the cross-platform Flutter UI intact while adding Rust in two high-impact subsystems: (A) an in-app `hostel_core` native library (`flutter_rust_bridge` v2 + Dart Native Assets for Android, iOS, Windows, macOS, with conditional Web/pure-Dart fallbacks) handling avatar image optimization, Ed25519 offline pass/ID verification, live gate barcode frame decoding, encrypted offline SQLite cache/sync, and bulk PDF generation; and (B) a standalone Rust `hostel_worker` backend (`axum` + `sqlx`) handling idempotent UPI payment webhooks, OneSignal lock-screen push dispatch via a Postgres transactional outbox, and rotating Ed25519 signing keys.

**Architecture:** All client-facing screens, state controllers, and platform plugins stay in Flutter/Dart (`lib/`), calling a single conditional-import facade in `lib/core/native/hostel_rust_bridge.dart` so the 8-layer import graph stays acyclic (`core/` has zero upward imports) and `flutter build web` continues compiling cleanly. Native Rust builds compile via Dart Native Assets (`hook/build.dart`) for `aarch64-apple-ios` / `aarch64-apple-ios-sim` (macOS CI / local Mac) and Android/Windows/Linux targets, while backend tables (`push_outbox`, `payment_webhook_events`, `signing_keys`) live strictly in the Postgres `private` schema so the Supabase Data API contract (`data_api_fresh_restore.sql`) exposes zero unintended public tables or views.

**Tech Stack:** Rust (`rustc 1.100.0`, `cargo 1.100.0`), `flutter_rust_bridge` v2 (`--integration-backend native-assets`), `image`, `oxipng`, `ed25519-dalek`, `rxing`, `rusqlite` (bundled SQLCipher), `printpdf`, `axum`, `tokio`, `sqlx`, `hmac`/`sha2`, `reqwest`, Flutter/Dart (`sdk: ^3.14.0`), PostgreSQL 17.

**Spec:** User-requested Rust integration covering every beneficial in-app and companion-backend opportunity identified for Sabari's Nest (`docs/superpowers/plans/2026-12-19-rust-hybrid-integration.md`).

---

## Global Constraints

- **8-Layer Acyclicity:** All client FFI wrappers live strictly under `lib/core/native/`. `lib/core/` MUST NOT import `shared/`, `features/`, `student/`, `admin/`, `auth/`, `app/`, or `main.dart`.
- **iOS + Android + Web Parity (`tooling/verify.ps1`):** `.\tooling\verify.ps1 -SkipBuilds` AND full `flutter build web --no-pub`, `flutter build apk --debug --no-pub`, and `flutter build windows --debug --no-pub` MUST continue passing. Because Web does not support `dart:ffi`, `HostelRustBridge` MUST use conditional exports (`hostel_rust_bridge_io.dart` vs `hostel_rust_bridge_web.dart`) with safe pure-Dart/disabled Web fallbacks (or explicit `UnsupportedError` on offline-only native gate frame decoding).
- **Windows Apostrophe Path Safety:** The workspace lives at `Sabari's Nest`. Build hooks (`hook/build.dart`) and Cargo manifests MUST resolve relative package paths (never shell out through unescaped strings with the workspace path), matching `tooling/verify.ps1`'s SUBST/junction verification model.
- **iOS Build Constraints:** Rust builds for physical iOS (`aarch64-apple-ios`) and Apple Silicon Simulator (`aarch64-apple-ios-sim`) require macOS + Xcode SDKs (`iPhoneOS.sdk`, `iPhoneSimulator.sdk`). Add a `macos-latest` verification job in `.github/workflows/ci.yml` compiling `hostel_core` for `aarch64-apple-ios` and `aarch64-apple-ios-sim` and running `flutter build ios --no-codesign` (never weaken Windows CI).
- **Supabase `storage.objects` & Fresh Restore Contract:**
  - `storage.objects` RLS strictly pins avatar filenames to `(auth.uid())::text || '_avatar.png'`. Therefore Task 2 keeps optimized output in **`.png`** format (`<= 512x512` downscaled RGBA + quantized/indexed + `oxipng` lossless compression) rather than changing bucket policies to `.webp`.
  - Keep `public` limited to the exact 4 views enforced by `supabase/tests/data_api_fresh_restore.sql` (`admin_active_outpasses`, `current_month_rent_summary`, `occupancy_summary`, `today_diner_summary`). Place worker tables inside `private` schema only.
- **Secret Isolation:** Never commit `ONESIGNAL_REST_API_KEY`, `RAZORPAY_WEBHOOK_SECRET`/`CASHFREE_WEBHOOK_SECRET`, `DATABASE_URL`, or Ed25519 private keys in Dart, Rust, or SQL migrations. Read exclusively from runtime environment variables on the Rust worker; bundle **only** Ed25519 public verification keys in the Flutter/Rust mobile binary.
- **TDD & Touch/UX Standards:** Every task writes failing tests first (`cargo test` and/or `flutter test` via temp junction), keeps interactive Flutter controls >= `48x48`, and uses bundled NotoSans fonts (`assets/fonts/NotoSans-Regular.ttf`, `NotoSans-Bold.ttf`) for rupee (`₹`) PDF rendering.

## Review Focus

1. **Corrupted / Oversized / Exif-Rotated Avatar Inputs:** Feeding truncated PNGs, 4K RGBA buffers, or 0x0 images into `compress_avatar_png` must return a typed `RustImageError` and never panic across FFI or crash iOS/Android memory limits; Dart caller falls back cleanly to original cropped PNG if native codec fails.
2. **Forged, Tampered, Clock-Skewed, or Revoked Outpass QR Tokens:** Scanning an unsigned legacy `SN-RES:<uid>` / plain JSON token, a future-dated token beyond clock skew tolerance (`> 120s`), an expired token, or a token signed by a retired/unknown key ID must deterministically fail offline verification with distinct reasons (`InvalidSignature`, `Expired`, `Revoked`, `UnsupportedFormat`).
3. **Zero-Network SQLite Cache Corruption & Partial Sync Replay:** Force-killing the app mid-queue or receiving duplicate server UUIDs during offline-to-online replay must never duplicate mess opt-ins or rent/ticket actions (idempotent client `operation_id` keys + SQLite transactions) and must wipe scoped tables on sign-out/user switch (`StudentReadCache.scopeFor` parity).
4. **Duplicate / Spoofed Payment Gateway Webhooks:** Replaying the same gateway webhook event ID (`x-webhook-id` / provider payment ID) or sending an invalid HMAC-SHA256 signature must return HTTP `200` (idempotent skip) or `401` (reject) without double-crediting `rent_ledger.amount_paid`.
5. **Cross-Compilation & Headless Test Loading (`flutter test` without prebuilt `.so`/`.dylib`):** Running `flutter test` inside CI or Windows junctions must either build the host Rust `cdylib` automatically via `hook/build.dart` OR allow tests to inject a fake `HostelRustApi` interface cleanly without requiring native OS drivers for pure-UI tests.

---

## Architecture & File Map

```text
Sabari's Nest/
├── rust/
│   ├── Cargo.toml                         # Workspace root (hostel_core + services/hostel_worker)
│   ├── rust-toolchain.toml                # Pinned stable channel + iOS/Android/Desktop targets
│   ├── hostel_core/                       # Mobile + desktop FFI crate (crate-type: staticlib, cdylib, rlib)
│   │   ├── Cargo.toml
│   │   └── src/
│   │       ├── lib.rs
│   │       ├── api/
│   │       │   ├── mod.rs
│   │       │   ├── imaging.rs             # Task 2: 512x512 Lanczos3 downscale + oxipng PNG optimizer
│   │       │   ├── qr_crypto.rs           # Task 3: Ed25519 signed pass/ID tokens & offline verification
│   │       │   ├── scanner.rs             # Task 4: Camera YUV/BGRA -> QR & Code-128 frame decoder
│   │       │   ├── offline_store.rs       # Task 5: Encrypted SQLCipher cache, FTS5 search, sync queue
│   │       │   └── bulk_pdf.rs            # Task 6: High-volume annual/batch rent ledger PDF generator
│   └── services/
│       └── hostel_worker/                 # Standalone backend service + CLI (Linux container deploy)
│           ├── Cargo.toml
│           ├── Dockerfile
│           └── src/
│               ├── main.rs                # Task 7: Axum server + outbox background loop + healthz
│               ├── signing.rs             # Task 7: Ed25519 outpass/ID token signer (calls DB RPC or signs)
│               ├── push_dispatcher.rs     # Task 8: Postgres LISTEN/NOTIFY + private.push_outbox -> OneSignal REST
│               ├── webhooks.rs            # Task 9: HMAC-verified Razorpay/UPI webhook -> record_rent_payment
│               └── cli.rs                 # Task 10: Admin audit, CSV export, key rotation CLI
├── hook/
│   └── build.dart                         # Task 1: Dart Native Assets build hook (Windows apostrophe safe)
├── lib/core/native/
│   ├── hostel_rust_bridge.dart            # Task 1: Abstract facade + singleton (zero upward imports)
│   ├── hostel_rust_bridge_io.dart         # Task 1: Native Assets / FRB implementation
│   ├── hostel_rust_bridge_web.dart        # Task 1: Safe pure-Dart/unsupported Web stub
│   └── frb_generated*.dart                # Task 1: Generated FRB v2 glue (code-generated)
└── supabase/migrations/
    └── 20261219000000_rust_worker_outbox_and_signatures.sql  # Tasks 7-9 DB extensions in `private` schema
```

---

## Phase A: In-App Rust Native Core (`hostel_core` via `flutter_rust_bridge` v2)

### Task 1: Scaffold `hostel_core` Workspace, Dart Native Assets Hook, and Conditional Web/IO Bridge

**Files:**
- Create: `rust/Cargo.toml`
- Create: `rust/rust-toolchain.toml`
- Create: `rust/hostel_core/Cargo.toml`
- Create: `rust/hostel_core/src/lib.rs`
- Create: `rust/hostel_core/src/api/mod.rs`
- Create: `hook/build.dart`
- Create: `lib/core/native/hostel_rust_bridge.dart`
- Create: `lib/core/native/hostel_rust_bridge_io.dart`
- Create: `lib/core/native/hostel_rust_bridge_web.dart`
- Modify: `pubspec.yaml` (add `flutter_rust_bridge`, `flutter_rust_bridge_hooks`, `hooks`)
- Modify: `.github/workflows/ci.yml` (add Rust toolchain + `macos-latest` iOS build check)
- Test: `rust/hostel_core/tests/health_test.rs`, `test/core/native/hostel_rust_bridge_test.dart`

**Interfaces:**
- Produces Rust FFI symbol: `pub fn core_health_ping() -> String` returning `"hostel_core:ok:<semver>"`.
- Produces Dart facade `abstract interface class HostelRustApi` + factory `HostelRustBridge.instance` (`bool get isNativeAvailable`, `Future<String> ping()`), plus `HostelRustBridge.overrideForTesting(HostelRustApi? fake)`.

- [ ] **Step 1: Add Rust workspace & failing health unit test**

Write `rust/hostel_core/tests/health_test.rs`:
```rust
#[test]
fn core_health_ping_returns_versioned_status() {
    let ping = hostel_core::api::core_health_ping();
    assert!(ping.starts_with("hostel_core:ok:"));
}
```
And write `test/core/native/hostel_rust_bridge_test.dart` asserting `HostelRustBridge.instance.ping()` returns `'hostel_core:ok:...'` on native host and falls back cleanly with a fake `HostelRustApi`.

- [ ] **Step 2: Run Rust and Flutter tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core`
Expected: FAIL (`hostel_core` crate not defined yet).

- [ ] **Step 3: Configure `rust/` workspace, `hook/build.dart`, `pubspec.yaml`, and conditional Dart bridge**

1. Pin `rust/rust-toolchain.toml` (`channel = "stable"`, targets `aarch64-apple-ios`, `aarch64-apple-ios-sim`, `x86_64-apple-ios`, `aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-pc-windows-msvc`).
2. Configure `rust/hostel_core/Cargo.toml` with `crate-type = ["staticlib", "cdylib", "rlib"]` and `flutter_rust_bridge = "2"`.
3. Add `flutter_rust_bridge`, `flutter_rust_bridge_hooks`, `native_toolchain_rust`, and `hooks` (putting hook dependencies under `dependencies` in `pubspec.yaml` so Dart build hooks resolve across platforms) and implement `hook/build.dart` pointing cleanly to `rust/hostel_core` via URI-safe path resolution (handling `tooling/verify.ps1`'s SUBST drive and avoiding raw apostrophe shell commands).
4. Run `flutter_rust_bridge_codegen generate` to produce `lib/core/native/frb_generated*.dart`.
5. Implement `lib/core/native/hostel_rust_bridge.dart` using `import 'hostel_rust_bridge_web.dart' if (dart.library.io) 'hostel_rust_bridge_io.dart';` so Web builds compile cleanly without `dart:ffi`.

- [ ] **Step 4: Run Rust tests, native-path verification, and iOS cross-compile dry run**

Run:
- `cargo test --manifest-path rust/Cargo.toml -p hostel_core`
- `.\tooling\verify.ps1 -SkipBuilds`
- Add `ios_rust_ci` job in `.github/workflows/ci.yml` (`runs-on: macos-latest`, installing `aarch64-apple-ios` & `aarch64-apple-ios-sim` and running `flutter build ios --no-codesign`).
Expected: `cargo test` passes, `verify.ps1 -SkipBuilds` passes (`0` analyzer issues, Web/Windows/Android checks intact).

- [ ] **Step 5: Commit Task 1**

```bash
git add rust/ hook/ lib/core/native/ pubspec.yaml pubspec.lock .github/workflows/ci.yml test/core/native/
git commit -m "chore: scaffold hostel_core Rust FFI workspace with Dart Native Assets and iOS CI"
```

---

### Task 2: Fast Avatar Downscaling & Optimized PNG Encoding in Rust (`imaging.rs`)

**Files:**
- Create: `rust/hostel_core/src/api/imaging.rs`
- Modify: `rust/hostel_core/Cargo.toml` (add `image`, `oxipng`, `color_quant`)
- Modify: `lib/core/native/hostel_rust_bridge.dart` (+ `_io.dart`, `_web.dart`)
- Modify: `lib/student/student_profile_screen.dart:330-356` (`_chooseAndUploadAvatar`)
- Modify: `lib/admin/dashboard/admin_profile_screen.dart` (avatar upload equivalent path)
- Test: `rust/hostel_core/tests/imaging_test.rs`, expand `test/student/profile/profile_components_test.dart`

**Interfaces:**
- Consumes: Task 1 `HostelRustApi`.
- Produces Rust: `pub fn optimize_avatar_png(raw_bytes: Vec<u8>, max_dimension: u32) -> Result<Vec<u8>, String>` (validates dimensions `64..=1024`, rejects corrupt/empty inputs, resizes preserving aspect ratio with Lanczos3, quantizes to 256-color indexed PNG + `oxipng` strip/optimize—output **must** stay valid PNG to satisfy existing `storage.objects` `*_avatar.png` RLS policies).
- Produces Dart: `Future<Uint8List> optimizeAvatarPng(Uint8List bytes, {int maxDimension = 512})`.

- [ ] **Step 1: Write failing Rust & Dart tests for valid, oversized, and corrupt images**

Write `rust/hostel_core/tests/imaging_test.rs`:
- Generate a synthetic `1080x1080` noisy RGBA PNG (> 500 KB), call `optimize_avatar_png(bytes, 512)`, assert valid PNG header (`\x89PNG\r\n\x1a\n`), decoded dimensions `<= 512x512`, and byte size strictly `< 250 KB` (`> 50%` smaller than raw `RgbaImage`).
- Assert `optimize_avatar_png(vec![1, 2, 3], 512).is_err()` and empty vector returns `Err` cleanly without panic (Review Focus #1).
Write Dart unit test verifying `optimizeAvatarPng` passes cropped PNG through Rust bridge and falls back cleanly to original `croppedBytes` if `HostelRustBridge` throws on unsupported/corrupted input.

- [ ] **Step 2: Run tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test imaging_test`
Expected: FAIL (`optimize_avatar_png` not defined).

- [ ] **Step 3: Implement `imaging.rs` and wire into both profile screens**

Implement `optimize_avatar_png` in `rust/hostel_core/src/api/imaging.rs`, regenerate FRB bindings (`flutter_rust_bridge_codegen generate`), expose `optimizeAvatarPng` on `HostelRustApi` (Web stub returns original bytes untouched), and wrap `croppedBytes` right before `.storage.from('avatars').uploadBinary('${user.id}_avatar.png', ...)` in both `StudentProfileScreen` and `AdminProfileScreen` with `try { ... } catch (_) { optimized = croppedBytes; }`.

- [ ] **Step 4: Run Rust and Flutter profile tests**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core` and targeted Flutter profile tests via temp junction (`student_profile_screen_test.dart`, `admin_dashboard_test.dart`, `student_safety_test.dart`).
Expected: All pass; storage filename stays `*_avatar.png` so Supabase RLS passes untouched.

- [ ] **Step 5: Commit Task 2**

```bash
git add rust/hostel_core/ lib/core/native/ lib/student/student_profile_screen.dart lib/admin/dashboard/admin_profile_screen.dart test/
git commit -m "perf(profile): optimize cropped avatar PNGs in Rust before Supabase upload"
```

---

### Task 3: Offline Ed25519 Signed Outpass & Digital ID Verification (`qr_crypto.rs`)

**Files:**
- Create: `rust/hostel_core/src/api/qr_crypto.rs`
- Modify: `rust/hostel_core/Cargo.toml` (add `ed25519-dalek`, `base64`, `serde`, `serde_json`, `sha2`)
- Modify: `lib/core/native/hostel_rust_bridge.dart` (+ `_io.dart`, `_web.dart`)
- Modify: `lib/student/profile/profile_digital_id_card.dart` (encode signed token when provided, backward-compatible fallback)
- Modify: `lib/features/outpass/outpass_active_pass_view.dart` & `outpass_request_form.dart` (embed signed `v2` pass envelope when server issues signature)
- Create: `lib/features/outpass/outpass_verifier_service.dart` (shared pure-UI-consumable service wrapping Rust verification + local revocation list)
- Test: `rust/hostel_core/tests/qr_crypto_test.rs`, `test/features/outpass/outpass_verifier_test.dart`

**Interfaces:**
- Consumes: Task 1 `HostelRustApi`.
- Produces Rust:
  - Token format: `SN2.<base64url(json_payload)>.<base64url(ed25519_signature_64_bytes)>` where `json_payload` contains `{ "v": 2, "kind": "outpass"|"id", "sub": "<uuid>", "pass_id": "<opt_uuid>", "kid": "<key_id>", "nbf": <unix_s>, "exp": <unix_s>, "name": "...", "room": "..." }`.
  - `pub struct PublicKeyEntry { pub kid: String, pub public_key_b64: String }`
  - `pub struct VerificationOutcome { pub valid: bool, pub reason: String, pub kind: Option<String>, pub subject_id: Option<String>, pub pass_id: Option<String>, pub expires_at_unix: Option<i64> }`
  - `pub fn verify_signed_qr(token: String, keys: Vec<PublicKeyEntry>, revoked_ids: Vec<String>, now_unix_s: i64, max_skew_s: i64) -> VerificationOutcome`
- Note: Private signing happens *only* in Supabase RPC or Task 7 Rust `hostel_worker`; mobile client ships public keys only! Test fixtures in Rust & Dart generate ephemeral test keypairs at test time.

- [ ] **Step 1: Write failing tests covering valid, expired, skewed, revoked, tampered, and legacy tokens**

In `rust/hostel_core/tests/qr_crypto_test.rs` & `test/features/outpass/outpass_verifier_test.dart`:
- Valid `SN2` outpass token within `[nbf - max_skew_s, exp + max_skew_s]` -> `valid == true, reason == "ok"`.
- Mutate 1 character in payload -> `valid == false, reason == "invalid_signature"`.
- Expired (`now_unix_s > exp + max_skew_s`) -> `reason == "expired"`.
- Unknown `kid` -> `reason == "unknown_key"`.
- `pass_id` or `sub` inside `revoked_ids` -> `reason == "revoked"`.
- Legacy `'SN-RES:<uid>'` or plain JSON -> `valid == false, reason == "legacy_unsigned"` (Review Focus #2).

- [ ] **Step 2: Run tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test qr_crypto_test`
Expected: FAIL (`qr_crypto` module missing).

- [ ] **Step 3: Implement `qr_crypto.rs`, FRB bindings, `outpass_verifier_service.dart`, and wire token display fallback**

Implement constant-time signature verification via `ed25519_dalek::VerifyingKey::verify_strict`, strict integer timestamp bounds (`max_skew_s` clamped to `<= 120`), and clean fallback formatting in `ProfileDigitalIdCard` (`signedToken ?? 'SN-RES:${userId.trim()}'`) and `OutpassActivePassView`.

- [ ] **Step 4: Run Rust + Flutter verifier tests**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core` and Flutter tests (`outpass_verifier_test.dart`, `barcode_painter_test.dart`, `profile_components_test.dart`).
Expected: PASS on all cases.

- [ ] **Step 5: Commit Task 3**

```bash
git add rust/hostel_core/ lib/core/native/ lib/features/outpass/ lib/student/profile/ test/
git commit -m "feat(security): add Rust Ed25519 offline QR token verification for outpasses and digital IDs"
```

---

### Task 4: Live Camera Barcode Frame Decoder & Staff Gate Scanner Screen (`scanner.rs`)

**Files:**
- Create: `rust/hostel_core/src/api/scanner.rs`
- Modify: `rust/hostel_core/Cargo.toml` (add `rxing` with `image` / `qrcode` / `code_128` decoders enabled)
- Modify: `lib/core/native/hostel_rust_bridge.dart` (+ `_io.dart`, `_web.dart`)
- Modify: `pubspec.yaml` (add `camera` plugin for mobile camera frame streaming, no third-party native ML Kit binary bloat!)
- Modify: `ios/Runner/Info.plist` (verify/add `NSCameraUsageDescription`) & `android/app/src/main/AndroidManifest.xml` (verify `CAMERA` permission)
- Create: `lib/features/outpass/gate_scanner_screen.dart` (warden/staff scan-to-verify UI reusing `OutpassVerifierService` + optional online Supabase lookup when online + `48x48` torch/close controls)
- Modify: `lib/features/outpass/student_outpass_screen.dart` (show `'Scan Gate Pass'` CTA button only when `_isAdmin` is true)
- Test: `rust/hostel_core/tests/scanner_test.rs`, `test/features/outpass/gate_scanner_screen_test.dart`

**Interfaces:**
- Consumes: Task 1 `HostelRustApi`, Task 3 `OutpassVerifierService`.
- Produces Rust:
  - `pub struct DecodedBarcodeFrame { pub format: String, pub raw_text: String }`
  - `pub fn decode_luma_frame(luma_bytes: Vec<u8>, width: u32, height: u32, row_stride: u32) -> Result<Option<DecodedBarcodeFrame>, String>` (decodes QR Code + Code-128 directly from camera Y-plane luma bytes—Android YUV420 / iOS BGRA-to-luma without RGB conversion overhead!).

- [ ] **Step 1: Write failing Rust & widget tests**

Write `rust/hostel_core/tests/scanner_test.rs` synthesizing a QR matrix and a Code-128 matrix as 8-bit grayscale (`luma_bytes` with non-packed `row_stride = width + 16` padding) -> assert `decode_luma_frame` returns `"qr"` and `"code_128"` with exact payload, and blank noise returns `Ok(None)` without panic.
Write widget test `test/features/outpass/gate_scanner_screen_test.dart` with injected `HostelRustApi` verifying valid verified pass badge, expired/revoked warning state, offline verification badge (`Verified Offline`), and `48x48` controls without real hardware camera.

- [ ] **Step 2: Run tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test scanner_test`
Expected: FAIL (`scanner` module missing).

- [ ] **Step 3: Implement `scanner.rs` (`rxing`) and `GateScannerScreen`**

Implement stride-safe luma cropping -> `rxing` multi-format reader scoped strictly to `BarcodeFormat::QR_CODE` and `BarcodeFormat::CODE_128` (`try_harder: true` toggle only every Nth frame). Build `GateScannerScreen` throttling frame dispatch (`inFlight` flag) so camera frames never queue up memory. Ensure `Info.plist` has `NSCameraUsageDescription` so iOS App Store / simulator camera prompt doesn't crash!

- [ ] **Step 4: Verify Rust + Flutter scanner tests + `verify.ps1 -SkipBuilds`**

Run Rust tests + `gate_scanner_screen_test.dart` via temp junction.
Expected: PASS; `AppFailure.from` handles camera permission denial cleanly (`FailureKind.devicePermission`).

- [ ] **Step 5: Commit Task 4**

```bash
git add rust/hostel_core/ lib/core/native/ lib/features/outpass/ ios/ android/ pubspec.yaml test/
git commit -m "feat(outpass): add Rust luma QR/Code-128 frame decoder and staff gate scanner"
```

---

### Task 5: Encrypted Offline SQLite Store, FTS5 Search & Sync Outbox Queue (`offline_store.rs`)

**Files:**
- Create: `rust/hostel_core/src/api/offline_store.rs`
- Modify: `rust/hostel_core/Cargo.toml` (add `rusqlite` with `bundled-sqlcipher` + `fts5` or `sqlcipher`)
- Modify: `lib/core/native/hostel_rust_bridge.dart` (+ `_io.dart`, `_web.dart`)
- Create: `lib/core/services/offline_sync_service.dart` (ties `StudentReadCache.scopeFor(session)` + `FlutterSecureStorage` per-user SQLite key + `RefreshCoordinator` connectivity recovery -> drains pending ops!)
- Modify: `lib/core/services/student_read_cache.dart` (clear Rust store alongside legacy secure storage cache on sign-out/scope change)
- Modify: `lib/features/mess/mess_management_screen.dart` & `lib/admin/rent_ledger_screen.dart` (optional local cached search index & read-through snapshot fallback)
- Test: `rust/hostel_core/tests/offline_store_test.rs`, `test/core/services/offline_sync_service_test.dart`

**Interfaces:**
- Consumes: Task 1 `HostelRustApi`.
- Produces Rust:
  - `init_store(db_path: String, hex_key: String, account_scope: String) -> Result<(), String>`
  - `upsert_records(scope: String, collection: String, rows_json: String) -> Result<u32, String>`
  - `search_records(scope: String, collection: String, query: String, limit: u32) -> Result<String, String>` (FTS5 prefix match)
  - `enqueue_mutation(scope: String, op_id: String, op_type: String, payload_json: String, created_at_ms: i64) -> Result<(), String>` (idempotent on `op_id`)
  - `peek_pending_mutations(scope: String, limit: u32) -> Result<String, String>`
  - `ack_mutation(scope: String, op_id: String) -> Result<(), String>`
  - `wipe_scope(scope: String) -> Result<(), String>`

- [ ] **Step 1: Write failing Rust & Dart tests covering encryption key gating, FTS5 search, idempotent enqueue, and scope wipe**

In `rust/hostel_core/tests/offline_store_test.rs`:
- Initialize temp SQLite DB with wrong key after writing rows -> assert open returns `Err`.
- Reopen with right key -> `search_records("scope-a", "residents", "kav", 20)` finds `"Kavya"` in room `"204"`.
- Call `enqueue_mutation` twice with identical `op_id` -> only 1 row exists in queue (Review Focus #3).
- `wipe_scope("scope-a")` deletes all cached rows & queued mutations for `"scope-a"` while leaving `"scope-b"` untouched.
Write `test/core/services/offline_sync_service_test.dart` verifying queue flush deduplicates retries and wipes cleanly on user sign-out.

- [ ] **Step 2: Run tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test offline_store_test`
Expected: FAIL (`offline_store` missing).

- [ ] **Step 3: Implement `offline_store.rs` and `OfflineSyncService`**

Implement parameterized WAL + SQLCipher pragmas (`PRAGMA cipher_compatibility = 4` / `PRAGMA key`), FTS5 virtual table for resident/ticket/invoice lookup, atomic transaction queue (`op_id PRIMARY KEY`), and `OfflineSyncService` generating 256-bit DB keys stored inside `FlutterSecureStorage` (iOS Keychain / Android Keystore). Update `StudentReadCache.clearAll()` / `clearScope()` to wipe the corresponding scope in Rust.

- [ ] **Step 4: Run Rust + Flutter sync tests**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core` and `offline_sync_service_test.dart`.
Expected: PASS; verify Android/iOS CI SQLCipher C-toolchain flags (`cc` crate + NDK clang + Xcode clang) work cleanly in `.github/workflows/ci.yml`.

- [ ] **Step 5: Commit Task 5**

```bash
git add rust/hostel_core/ lib/core/native/ lib/core/services/ test/ .github/workflows/ci.yml
git commit -m "feat(offline): add encrypted SQLite cache, FTS5 search, and idempotent sync queue in Rust"
```

---

### Task 6: High-Volume / Multi-Month Bulk PDF Export (`bulk_pdf.rs`)

**Files:**
- Create: `rust/hostel_core/src/api/bulk_pdf.rs`
- Modify: `rust/hostel_core/Cargo.toml` (add `printpdf` or `krilla` + `zip`)
- Modify: `lib/core/native/hostel_rust_bridge.dart` (+ `_io.dart`, `_web.dart`)
- Modify: `lib/admin/rent/rent_ledger_pdf_service.dart` (delegate to Rust when `residents.length > 100` or exporting multi-month annual audit bundle; keep bundled `NotoSans` bytes passed from `rootBundle.load` so `₹` glyph matches!)
- Test: `rust/hostel_core/tests/bulk_pdf_test.rs`, expand `test/admin/rent_ledger_pdf_service_test.dart`

**Interfaces:**
- Consumes: Task 1 `HostelRustApi`.
- Produces Rust: `pub fn build_bulk_rent_ledger_pdf(report_json: String, font_regular_bytes: Vec<u8>, font_bold_bytes: Vec<u8>) -> Result<Vec<u8>, String>` returning valid `%PDF-` bytes.

- [ ] **Step 1: Write failing Rust & Dart bulk PDF tests (500 residents + `₹` currency)**

Generate 500 synthetic resident ledger rows + pass `NotoSans-Regular.ttf` / `NotoSans-Bold.ttf` bytes from `assets/fonts/` in `rust/hostel_core/tests/bulk_pdf_test.rs`; assert output starts with `%PDF-`, ends with `%%EOF`, and builds cleanly with multi-page pagination. Add test in `test/admin/rent_ledger_pdf_service_test.dart` verifying `RentLedgerPdfService.build` delegates when row threshold triggers (or when `buildAnnualBundle` is called) with fallback on Web.

- [ ] **Step 2: Run tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test bulk_pdf_test`
Expected: FAIL (`bulk_pdf` missing).

- [ ] **Step 3: Implement `bulk_pdf.rs` and wire into `RentLedgerPdfService`**

Embed supplied TrueType font bytes, draw multi-page A4 header/KPI strip/table rows with `₹` amounts cleanly wrapped and paginated, and fall back to existing Dart `pw.Document` on Web (`!HostelRustBridge.instance.isNativeAvailable`).

- [ ] **Step 4: Run Rust + Flutter PDF tests**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core` and `rent_ledger_pdf_service_test.dart`.
Expected: PASS.

- [ ] **Step 5: Commit Task 6**

```bash
git add rust/hostel_core/ lib/core/native/ lib/admin/rent/rent_ledger_pdf_service.dart test/
git commit -m "perf(rent): add Rust bulk multi-page rent ledger PDF generator"
```

---

## Phase B: Companion Rust Backend (`services/hostel_worker`) + Postgres Outbox Schema

> Note: Phase B runs cleanly on any tiny Linux container (`Docker` / Fly.io / Railway / VPS, ~15–30 MB RAM) and never touches iOS/Android App Store binaries except updating the client's bundled Ed25519 public verification keys and consuming signed tokens.

### Task 7: Postgres `private` Signing Keys, Push Outbox, & Webhook Idempotency Schema Migration

**Files:**
- Create: `supabase/migrations/20261219000000_rust_worker_outbox_and_signatures.sql`
- Modify: `supabase/combined_schema_backup.sql`
- Modify: `supabase/tests/audit_regression.sql`
- Test: `supabase/tests/audit_regression.sql`, `supabase/tests/data_api_fresh_restore.sql`

**Interfaces:**
- Produces SQL tables strictly in `private` schema (not exposed to PostgREST/anon/authenticated):
  - `private.push_outbox(id uuid PK DEFAULT gen_random_uuid(), notification_id uuid, user_id uuid, title text, message text, status text DEFAULT 'pending' CHECK (status IN ('pending','sent','failed')), attempts int DEFAULT 0, next_attempt_at timestamptz DEFAULT now(), last_error text, created_at timestamptz DEFAULT now())`
  - `private.payment_webhook_events(provider text, event_id text, invoice_id uuid, amount numeric, received_at timestamptz DEFAULT now(), PRIMARY KEY (provider, event_id))`
  - `public.signing_keys(kid text PRIMARY KEY, algorithm text DEFAULT 'ed25519', public_key_b64 text NOT NULL, is_active boolean DEFAULT true, created_at timestamptz DEFAULT now())` — `RLS` enabled (`SELECT` allowed only to `authenticated` approved/staff via `private.is_approved_or_staff()`, writes strictly `service_role` only!)
  - Modify `public.outpasses` adding nullable `qr_signature text` and `signed_kid text` (nullable so legacy rows & existing tests continue untouched).
  - Add trigger on `public.notifications` (`AFTER INSERT`) enqueueing into `private.push_outbox` + `PERFORM pg_notify('push_outbox_wakeup', NEW.id::text);`.

- [ ] **Step 1: Extend `audit_regression.sql` with failing assertions for outbox trigger, `signing_keys` RLS, and `private` schema isolation**

Assert:
- Inserting into `public.notifications` automatically inserts a `'pending'` row in `private.push_outbox`.
- `authenticated` resident can `SELECT` active `public.signing_keys` (`is_active = true`), CANNOT `INSERT`/`UPDATE`/`DELETE` `public.signing_keys` (`42501`), and CANNOT query `private.push_outbox` or `private.payment_webhook_events` (`42501`).

- [ ] **Step 2: Author migration `20261219000000_rust_worker_outbox_and_signatures.sql` and sync `combined_schema_backup.sql`**

Ensure zero new `public` views and exact `REVOKE ALL ... FROM PUBLIC, anon, authenticated` on new `private` tables and trigger functions.

- [ ] **Step 3: Verify fresh restore & audit regression against PostgreSQL 17**

Run via local Docker Postgres 17 or CI (`postgres` job in `.github/workflows/ci.yml`):
- `audit_fixture.sql` + all migrations + `audit_regression.sql`
- `combined_schema_backup.sql` + `data_api_fresh_restore.sql` + `audit_regression.sql`
Expected: All assertions pass with `ON_ERROR_STOP=1`.

- [ ] **Step 4: Commit Task 7**

```bash
git add supabase/migrations/ supabase/combined_schema_backup.sql supabase/tests/audit_regression.sql
git commit -m "feat(db): add private push outbox, webhook idempotency log, and Ed25519 public key registry"
```

---

### Task 8: Scaffold `hostel_worker` Binary, Health Endpoint, & OneSignal Push Dispatcher (`push_dispatcher.rs`)

**Files:**
- Create: `rust/services/hostel_worker/Cargo.toml` (`axum`, `tokio`, `sqlx` (`postgres`, `runtime-tokio`, `tls-rustls`), `reqwest`, `hmac`, `sha2`, `ed25519-dalek`, `tracing`, `serde`, `serde_json`)
- Create: `rust/services/hostel_worker/src/main.rs`
- Create: `rust/services/hostel_worker/src/push_dispatcher.rs`
- Create: `rust/services/hostel_worker/Dockerfile` (distroless / minimal Debian static image)
- Test: `rust/services/hostel_worker/tests/push_dispatcher_test.rs`

**Interfaces:**
- Consumes: Task 7 `private.push_outbox` + `push_outbox_wakeup` channel.
- Produces:
  - HTTP `GET /healthz` returning `200 OK` JSON `{"status":"ok"}`.
  - Background worker draining `private.push_outbox` with `SELECT ... FOR UPDATE SKIP LOCKED`, posting OneSignal notification payloads (`include_aliases.external_id = [user_id]`, matching `OneSignalManager.syncUser(userId)` in `lib/core/services/onesignal_manager.dart`!), exponential backoff retries on `5xx`/`429`, marking `'sent'` or `'failed'` after 5 attempts.

- [ ] **Step 1: Write failing unit/integration tests for OneSignal payload shaping & retry state machine**

Use `wiremock` / `httptest` mock OneSignal HTTP endpoint:
- Assert request includes `Authorization: Key <api_key>`, `target_channel: "push"`, `include_aliases.external_id: [user_id]`, exact `headings.en` & `contents.en`.
- Simulate `503 Service Unavailable` -> verify `attempts` increments and `next_attempt_at` backs off without losing the outbox item.
- Simulate `200 OK` -> item marked `'sent'`.

- [ ] **Step 2: Run tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_worker --test push_dispatcher_test`
Expected: FAIL (`push_dispatcher` missing).

- [ ] **Step 3: Implement `push_dispatcher.rs`, `main.rs`, and `Dockerfile`**

Connect `PgListener::connect(&db_url)` listening on `'push_outbox_wakeup'` plus a fallback 30s ticker so queued events drain immediately *and* recover cleanly from dropped notifications. Ensure startup fails fast if required env vars (`DATABASE_URL`) are absent when HTTP/worker mode runs, while optionally skipping OneSignal HTTP if `ONESIGNAL_REST_API_KEY` is intentionally unset in staging (marking `'skipped'` / logging structured warning).

- [ ] **Step 4: Run `cargo test` & container build check**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_worker`
Expected: PASS.

- [ ] **Step 5: Commit Task 8**

```bash
git add rust/Cargo.toml rust/services/hostel_worker/
git commit -m "feat(worker): add Rust OneSignal transactional outbox dispatcher service"
```

---

### Task 9: Idempotent Payment Gateway Webhook Receiver & Outpass Signer (`webhooks.rs`, `signing.rs`)

**Files:**
- Create: `rust/services/hostel_worker/src/webhooks.rs`
- Create: `rust/services/hostel_worker/src/signing.rs`
- Modify: `rust/services/hostel_worker/src/main.rs` (mount `POST /webhooks/payments`, `POST /internal/outpasses/sign`)
- Test: `rust/services/hostel_worker/tests/webhooks_and_signing_test.rs`

**Interfaces:**
- Consumes: Task 7 `private.payment_webhook_events`, `public.record_rent_payment(...)`, Task 3 `SN2` format.
- Produces HTTP endpoints:
  - `POST /webhooks/payments`: Verifies raw request body HMAC-SHA256 header (`x-razorpay-signature` / configurable HMAC header) using constant-time equality (`hmac` + `subtle`), checks `INSERT INTO private.payment_webhook_events(...) ON CONFLICT DO NOTHING` (Review Focus #4: duplicate deliveries return `200 {"duplicate":true}` immediately!), then calls `SELECT public.record_rent_payment($1, $2, $3, $4)` inside the same Postgres transaction.
  - `POST /internal/outpasses/sign`: Authenticated internal service/Supabase-Edge-Webhook endpoint validating bearer secret (`WORKER_INTERNAL_SECRET`), issuing an `SN2.<payload>.<sig>` token signed with the active `OUTPASS_ED25519_PRIVATE_KEY_B64`, and updating `outpasses.qr_code_data` + `qr_signature` + `signed_kid`.

- [ ] **Step 1: Write failing tests for HMAC verification, duplicate webhook idempotency, and round-trip Ed25519 signing -> `hostel_core::verify_signed_qr`**

- Invalid HMAC signature -> HTTP `401 Unauthorized`, zero DB writes.
- Valid HMAC + valid payload -> records payment cleanly; **second identical delivery** -> HTTP `200`, `record_rent_payment` called **once** total!
- Sign a sample outpass payload via `signing::sign_token` and pass it directly into `hostel_core::api::qr_crypto::verify_signed_qr` -> assert `valid == true` end-to-end!

- [ ] **Step 2: Run tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_worker --test webhooks_and_signing_test`
Expected: FAIL (`webhooks` and `signing` missing).

- [ ] **Step 3: Implement `webhooks.rs` and `signing.rs`**

Use raw `axum::body::Bytes` extractor before JSON deserialization so HMAC verification hashes exact wire bytes (preventing whitespace/field-reordering bypasses), enforce body limit (`<= 256 KB`), and verify constant-time tag comparison.

- [ ] **Step 4: Run full workspace Rust tests & `audit_regression.sql`**

Run: `cargo test --manifest-path rust/Cargo.toml --workspace`
Expected: All `hostel_core` and `hostel_worker` tests pass.

- [ ] **Step 5: Commit Task 9**

```bash
git add rust/services/hostel_worker/
git commit -m "feat(worker): add HMAC payment webhook settlement and Ed25519 outpass token signing"
```

---

### Task 10: Admin Audit, CSV/Ledger Export, Key Rotation CLI (`cli.rs`) & End-to-End CI

**Files:**
- Create: `rust/services/hostel_worker/src/cli.rs`
- Modify: `rust/services/hostel_worker/src/main.rs` (subcommand dispatch: `serve`, `rotate-signing-key`, `export-ledger --month ...`, `reconcile-audit`)
- Modify: `.github/workflows/ci.yml` (add `cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo test --workspace`, plus `macos-latest` Rust iOS compilation verification)
- Test: `rust/services/hostel_worker/tests/cli_test.rs`

**Interfaces:**
- Produces CLI subcommands (`clap`):
  - `hostel-worker serve`
  - `hostel-worker rotate-signing-key --kid <id>` (generates new Ed25519 keypair, prints private key once to stdout/secret manager format, upserts public key into `public.signing_keys`)
  - `hostel-worker export-ledger --month "December 2026" --out ledger.csv`

- [ ] **Step 1: Write failing tests for CLI argument parsing, keypair formatting, and CSV escaping**

Verify CSV escaping neutralizes spreadsheet formula injection (`=`, `+`, `-`, `@` prefixed cleanly) and `rotate-signing-key` emits valid 32-byte base64 keypairs verified against `hostel_core::verify_signed_qr`.

- [ ] **Step 2: Implement `cli.rs` & finalize `.github/workflows/ci.yml`**

Wire `clap` subcommands cleanly into `hostel_worker`, add Rust formatting/clippy/test checks and macOS iOS compilation (`aarch64-apple-ios` + `aarch64-apple-ios-sim` + `flutter build ios --no-codesign`) to `.github/workflows/ci.yml`.

- [ ] **Step 3: Full end-to-end verification across Flutter + Rust + Postgres**

Run locally:
1. `cargo fmt --manifest-path rust/Cargo.toml --check`
2. `cargo clippy --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings`
3. `cargo test --manifest-path rust/Cargo.toml --workspace`
4. `.\tooling\verify.ps1 -SkipBuilds` (and `.\tooling\verify.ps1` without `-SkipBuilds` when Android SDK + Chrome/Edge Web + MSVC toolchains are configured)
5. Push branch to verify GitHub Actions `flutter`, `postgres`, `rust_worker`, and `ios_rust_ci` (`macos-latest`) jobs pass end-to-end.

- [ ] **Step 4: Commit Task 10**

```bash
git add rust/services/hostel_worker/ .github/workflows/ci.yml
git commit -m "chore(ci): add Rust admin CLI, workspace lints, and macOS iOS CI build pipeline"
```

---

## Owner Prerequisites & Phased Rollout Checkpoints

- **Safe to implement fully offline/without external accounts right now:** Tasks 1–6 (`hostel_core` + Flutter FFI/scanner/cache/PDF), Task 7 (SQL migration tested against Postgres 17), and Task 10 CLI/CI skeleton.
- **Needs real secrets before live production deploy:**
  - Task 8 live push delivery requires your **OneSignal REST API Key** + production iOS APNs `.p8` / Android FCM config in OneSignal dashboard.
  - Task 9 live UPI webhooks require your chosen **Payment Gateway account & Webhook Secret** (Razorpay / Cashfree / PhonePe) + hosting target (Docker on Fly.io / Railway / Render / VPS).
- **Real hardware iOS signing/App Store build:** Requires macOS + Xcode + Apple Developer enrollment (CI `macos-latest` verifies `flutter build ios --no-codesign` on every push even while you develop on Windows).
