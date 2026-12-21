# Sabari's Nest Rust Expansion (Phase 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Eliminate the remaining Dart pixel/PNG/PDF/JSON round-trips in front of `hostel_core`, compile the pure-Rust modules to WebAssembly for Web PWA parity, unify native encrypted caching onto SQLCipher with active `sync_outbox` replay, and close the server-side `SN2.` signing, CSV export, and scheduled maintenance loops in `hostel_worker`.

**Architecture:** All UI rendering, GLSL liquid-glass shaders, Flutter widgets, auth guards, and Supabase REST/Realtime queries stay in Dart (`lib/`) and PostgreSQL (`supabase/`). Native/WASM compute lives under `rust/hostel_core` (with `sqlite3mc` gated via `#[cfg(not(target_arch = "wasm32"))]`) and `rust/hostel_shared`, exposed solely through `lib/core/native/hostel_rust_bridge.dart` so `lib/core/` keeps zero upward imports, while `rust/services/hostel_worker` consumes Postgres `LISTEN/NOTIFY` queues and advisory-locked scheduled sweeps inside the `private` schema.

**Tech Stack:** Rust `1.100.0`, `flutter_rust_bridge` `2.13.0`, `wasm-pack` / `wasm32-unknown-unknown`, `rxing` (`decoders` + `encoders`), `image` + `color_quant` + `oxipng`, `krilla` + `rustybuzz`, `sqlite3mc-src` (SQLCipher v4 + FTS5), `axum`, `sqlx`, `jsonwebtoken` (`9`, HS256/JWKS verification for Supabase JWTs), Flutter/Dart (`sdk: ^3.14.0`), PostgreSQL 17.

**Spec:** Deep architectural research audit completed in this workspace on 2026-12-20 identifying all remaining high- and medium-ROI Rust candidates built on top of `docs/superpowers/plans/2026-12-19-rust-hybrid-integration.md`.

---

## Global Constraints

- **8-Layer Acyclicity:** All FFI/WASM glue stays strictly inside `lib/core/native/`. `lib/core/` MUST NOT import `shared/`, `features/`, `student/`, `admin/`, `auth/`, `app/`, or `main.dart`.
- **Verification & Cross-Platform Parity:** `.\tooling\verify.ps1 -SkipBuilds`, `flutter build web --no-pub`, `cargo fmt --manifest-path rust/Cargo.toml --check`, `cargo clippy --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings`, and `cargo test --manifest-path rust/Cargo.toml --workspace` MUST pass after every completed phase.
- **Apostrophe-Safe Workspace Paths (`Sabari's Nest`):** Never pass unquoted workspace paths through shell strings in `hook/build.dart`, Cargo scripts, or CI commands; resolve relative workspace paths cleanly.
- **Strict Supabase Public Schema Contract (`supabase/tests/data_api_fresh_restore.sql`):** Expose zero new `public` tables or views. Place all new queues/leases strictly inside `private` schema with `REVOKE ALL ... FROM PUBLIC, anon, authenticated`. Every new migration MUST be idempotent (runnable twice with `ON_ERROR_STOP=1`) and mirrored into `supabase/combined_schema_backup.sql`.
- **Avatar Storage RLS Contract (`storage.objects`):** Existing `avatars` bucket RLS restricts filenames to `(SELECT auth.uid())::text || '_avatar.png'`. Task 2 updates those 4 policies cleanly to allow both `*_avatar.png` and `*_avatar_thumb.png` for the owning user only, and preserves `?has_thumb=1` gating so legacy avatars never 404.
- **Receipt PDF Verification Invariants (`test/student/payments/receipt_pdf_service_test.dart`):** Normal receipt builds MUST embed NotoSans Regular + Bold with `<20B9>` (`₹`) glyph mappings; offline font-load failure (`fontBytes == null`) MUST continue falling back cleanly to Helvetica + `Rs.`.
- **Non-Targets (Explicitly Kept Out of Rust):** Do NOT migrate `shaders/*.frag`, `FluidBackground`, `LiquidGlassBackdrop`, `EncodedBarcodePainter`, `AccountWriteGuard`, `SecureAuthStorage`, or Postgres ACID RPCs/RLS into Rust.

## Review Focus

1. **Corrupt / Stride-Padded `BGRA8888` Camera Frames & Invalid Crop ROIs (Task 1):** Passing iOS `BGRA8888` frames where `row_stride > width * 4`, zero/out-of-bounds crop ROIs, or truncated byte arrays into `decode_bgra_frame` must return `Err(...)` or crop cleanly inside Rust without panics or out-of-bounds slices.
2. **Oversized Raw RGBA Buffers & Legacy Accounts Without Thumbnails (Task 2):** Passing `0x0`, length-mismatched (`rgba.len() != width * height * 4`), or >64 MiB RGBA buffers into `optimize_avatar_rgba` must fail gracefully with Dart fallback to the cropped PNG; `AppAvatar` must never request `*_avatar_thumb.png` unless `has_thumb=1` is present in the URL.
3. **Receipt PDF Offline Fallback & ToUnicode `₹` Parity (Task 3):** Rust `krilla` receipts must embed both `NotoSans` fonts, encode `₹` cleanly, omit UPI QR when `isPaid` is true or `qrData` is null, and allow `ReceiptPdfService` to fall back cleanly to built-in Helvetica when `fontLoader` fails offline.
4. **WASM Unsupported SQLite Calls & Scope Isolation Across Sessions (Tasks 4 & 5):** Running on Web (`wasm32`) must use Rust WASM for compute (`isComputeAvailable == true`) while keeping `isOfflineStoreAvailable == false` so `OfflineSyncService` never invokes SQLite on Web; on native, switching accounts or calling `StudentReadCache.clearScope` must wipe both legacy slots and SQLCipher collections atomically without draining stale mutations.
5. **Cutoff-Expired Offline Mess Toggles & Duplicate Outpass Signing Triggers (Tasks 6 & 8):** Queued `mess_opt_in_set` mutations drained after `hasMealCutoffPassed` becomes true must be discarded (acked without server write) rather than mutating past cutoffs; repeated `approved` updates on `public.outpasses` must not enqueue duplicate `SN2.` signing work or overwrite an already-signed pass for a revoked/expired row.

---

## Architecture & File Map

```text
Sabari's Nest/
├── rust/
│   ├── Cargo.toml                                  # Add hostel_shared workspace member
│   ├── hostel_shared/                              # Task 7: Formula-safe CSV + shared report models
│   │   ├── Cargo.toml
│   │   └── src/lib.rs
│   ├── hostel_core/
│   │   ├── Cargo.toml                              # Gate sqlite3mc/cc to non-wasm32; move rxing encoders to deps
│   │   ├── build.rs                                # Skip sqlite3mc C compile when target_arch == wasm32
│   │   ├── rust-toolchain.toml                     # Add wasm32-unknown-unknown target
│   │   └── src/
│   │       ├── lib.rs                              # cfg(not(target_arch = "wasm32")) for sqlite_mc
│   │       └── api/
│   │           ├── scanner.rs                      # Task 1: decode_bgra_frame + ROI cropping
│   │           ├── imaging.rs                      # Task 2: optimize_avatar_rgba + thumb_png pair
│   │           ├── bulk_pdf.rs                     # Task 3: build_receipt_pdf (krilla + rxing QR)
│   │           ├── offline_store.rs                # Task 4 & 5: wasm32 stubs + typed record structs
│   │           └── csv_export.rs                   # Task 7: export_rent_ledger_csv bridge
│   └── services/
│       └── hostel_worker/
│           ├── Cargo.toml                          # Depend on hostel_shared + hostel_core (PDF) + jsonwebtoken
│           └── src/
│               ├── main.rs                         # Mount new routes, signing listener, and scheduler loop
│               ├── lib.rs                          # Config & router wiring
│               ├── signing.rs                      # Task 8: queue listener + GET /v1/resident/id-token
│               ├── cli.rs                          # Task 7: reuse hostel_shared CSV formatter
│               ├── scheduler.rs                    # Task 9: advisory-locked outpass expiry & rent reminders
│               └── reports.rs                      # Task 9: GET /v1/admin/ledger/export (CSV & PDF)
├── hook/build.dart                                 # Task 4: keep native-assets IO build clean
├── web/pkg/                                        # Task 4: wasm-pack output consumed by FRB Web loader
├── lib/
│   ├── main.dart                                   # Task 6: register HostelOutboxProcessor lifecycle
│   ├── core/
│   │   ├── native/
│   │   │   ├── hostel_rust_bridge.dart             # Tasks 1-5, 7: extended HostelRustApi contract
│   │   │   ├── hostel_rust_bridge_io.dart          # Tasks 1-5, 7: IO implementations
│   │   │   └── hostel_rust_bridge_web.dart         # Task 4: lazy WASM initialization + safe fallback
│   │   └── services/
│   │       ├── offline_sync_service.dart           # Task 4 & 5: check isOfflineStoreAvailable + typed batches
│   │       ├── student_read_cache.dart             # Task 5: delegate native snapshots to SQLCipher store
│   │       └── hostel_outbox_processor.dart        # Task 6: idempotent mess + gate check-in replay
│   ├── features/
│   │   ├── mess/mess_menu_card.dart                # Task 6: enqueue mess_opt_in_set on offline failures
│   │   └── outpass/
│   │       ├── gate_scanner_screen.dart            # Task 1 & 6: pass raw BGRA frames + offline check-in queue
│   │       └── student_outpass_screen.dart         # Task 8: select qr_code_data, qr_signature, signed_kid
│   ├── shared/widgets/app_avatar.dart              # Task 2: resolve _avatar_thumb.png when has_thumb=1
│   ├── student/
│   │   ├── student_profile_screen.dart             # Task 2 & 8: RGBA upload + thumb + signedToken Digital ID
│   │   ├── profile/avatar_crop_dialog.dart         # Task 2: export ui.ImageByteFormat.rawRgba
│   │   └── payments/receipt_pdf_service.dart       # Task 3: delegate to Rust buildReceiptPdf when fonts load
│   └── admin/
│       ├── rent/rent_ledger_pdf_service.dart       # Task 3: lower rustBulkThreshold = 0
│       ├── rent_ledger_screen.dart                 # Task 7: Export CSV action
│       ├── room_matrix_screen.dart                 # Task 5: offline snapshot + FTS5 local search
│       ├── manage_users_screen.dart                # Task 5: offline snapshot + FTS5 local search
│       ├── admin_tickets_screen.dart               # Task 5: offline snapshot fallback
│       └── dashboard/admin_profile_screen.dart     # Task 2: upload _avatar_thumb.png + _avatar.png
└── supabase/
    ├── migrations/
    │   ├── 20261220000000_avatar_thumb_rls.sql     # Task 2: storage.objects *_avatar_thumb.png RLS
    │   └── 20261221000000_outpass_signing_queue.sql# Task 8 & 9: private.outpass_signing_queue + scheduler locks
    ├── combined_schema_backup.sql
    └── tests/audit_regression.sql
```

---

## Phase A — Eliminating Client Dart Bottlenecks (`hostel_core` + UI Call Sites)

### Task 1: Native `BGRA8888` + ROI Camera Frame Decoding (`scanner.rs` & `GateScannerScreen`)

**Files:**
- Modify: `rust/hostel_core/src/api/scanner.rs`
- Modify: `lib/core/native/hostel_rust_bridge.dart`, `lib/core/native/hostel_rust_bridge_io.dart`, `lib/core/native/hostel_rust_bridge_web.dart`
- Modify: `lib/features/outpass/gate_scanner_screen.dart:24-143`, `lib/features/outpass/gate_scanner_screen.dart:437-460`
- Test: `rust/hostel_core/tests/scanner_test.rs`, `test/features/outpass/gate_scanner_screen_test.dart`, plus update `implements HostelRustApi` fakes in `test/admin/admin_profile_screen_test.dart`, `test/admin/rent_ledger_pdf_service_test.dart`, `test/admin/rent_ledger_screen_test.dart`, `test/core/native/hostel_rust_bridge_test.dart`, `test/core/services/offline_sync_service_test.dart`, `test/features/mess/mess_management_screen_test.dart`, `test/features/outpass/outpass_verifier_test.dart`, `test/student/profile/profile_components_test.dart`, `test/student/student_profile_screen_test.dart`

**Interfaces:**
- Produces Rust (`rust/hostel_core/src/api/scanner.rs`):
  - `pub struct ScanCropRect { pub left: u32, pub top: u32, pub width: u32, pub height: u32 }`
  - `pub fn decode_bgra_frame(bgra_bytes: Vec<u8>, width: u32, height: u32, row_stride: u32, crop: Option<ScanCropRect>) -> Result<Option<DecodedBarcodeFrame>, String>`
- Produces Dart (`HostelRustApi`):
  - `Future<DecodedBarcodeFrame?> decodeBgraFrame(Uint8List bgraBytes, {required int width, required int height, required int rowStride, int? cropLeft, int? cropTop, int? cropWidth, int? cropHeight})`
  - Extends `GateScannerFrame` with `enum GateFramePixelFormat { luma8, bgra8888 }` and `pixelFormat` (defaulting to `GateFramePixelFormat.luma8` while keeping the `lumaBytes` constructor field backwards-compatible for existing tests, plus `GateScannerFrame.bgra({required Uint8List bgraBytes, ...})`).

- [ ] **Step 1: Write failing Rust & Flutter tests for `decode_bgra_frame` and zero-loop BGRA extraction**

In `rust/hostel_core/tests/scanner_test.rs`:
- Add `decodes_stride_padded_bgra8888_qr_frame_with_optional_crop`: synthesize a QR frame as BGRA8888 with `row_stride = width * 4 + 32` padding and verify `decode_bgra_frame` returns `Some(DecodedBarcodeFrame { format: "qr", ... })` both with `crop: None` and a valid centered `ScanCropRect`.
- Add `rejects_invalid_bgra_stride_crop_and_truncated_buffer` (Review Focus #1): assert `Err` when `row_stride < width * 4`, when `crop.left + crop.width > width`, and when `bgra_bytes.len() < (height - 1) * row_stride + width * 4`.
In `test/features/outpass/gate_scanner_screen_test.dart`:
- Verify fake `CameraImage` / `GateScannerFrame` with `GateFramePixelFormat.bgra8888` routes directly to `HostelRustApi.decodeBgraFrame` without allocating or converting luma in Dart.

- [ ] **Step 2: Run Rust tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test scanner_test`
Expected: FAIL (`decode_bgra_frame` and `ScanCropRect` not defined).

- [ ] **Step 3: Implement `decode_bgra_frame` in Rust and remove the Dart BGRA loop**

1. In `rust/hostel_core/src/api/scanner.rs`:
   - Enforce `MAX_FRAME_DIMENSION` (4096), `MAX_BGRA_FRAME_BYTES` (`64 * 1024 * 1024`), `row_stride >= width * 4`, and crop rectangle containment (`left + crop_w <= width`, `top + crop_h <= height`, `crop_w > 0 && crop_h > 0`).
   - Convert only the cropped region from `[B, G, R, A]` to packed 8-bit luma using `(77 * r as u32 + 150 * g as u32 + 29 * b as u32) >> 8`, then feed the shared `HybridBinarizer` + `decode_with_hints` pipeline.
2. Run `flutter_rust_bridge_codegen generate` to regenerate `lib/core/native/frb_generated*.dart`.
3. Add `decodeBgraFrame` to `HostelRustApi`, `_IoHostelRustApi`, `_WebHostelRustApi`, and update the 11 test fakes across `test/` implementing `HostelRustApi`.
4. Update `extractLumaFrameFromCameraImage` (keeping a deprecated compatibility wrapper or updating its return type cleanly for `extractScannerFrameFromCameraImage`) in `lib/features/outpass/gate_scanner_screen.dart` to pass `plane.bytes` zero-copy via `GateScannerFrame.bgra(...)` for `ImageFormatGroup.bgra8888` and route `_handleFrame` to `_api.decodeBgraFrame(...)` or `_api.decodeLumaFrame(...)`.

- [ ] **Step 4: Run Rust and Flutter verification**

Run:
- `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test scanner_test`
- `.\tooling\verify.ps1 -SkipBuilds`
Expected: `scanner_test` PASS, `verify.ps1 -SkipBuilds` PASS with zero analyzer issues.

- [ ] **Step 5: Commit Task 1**

```bash
git add rust/hostel_core/ lib/core/native/ lib/features/outpass/gate_scanner_screen.dart test/
git commit -m "perf(scanner): decode iOS BGRA8888 camera frames and crop ROIs directly in Rust"
```

---

### Task 2: Zero-Round-Trip `RGBA` Avatar Pipeline & `128x128` List Thumbnails

**Files:**
- Modify: `rust/hostel_core/src/api/imaging.rs`
- Modify: `lib/core/native/hostel_rust_bridge.dart`, `_io.dart`, `_web.dart`
- Modify: `lib/student/profile/avatar_crop_dialog.dart:74-82`
- Modify: `lib/student/student_profile_screen.dart:325-395`, `lib/admin/dashboard/admin_profile_screen.dart:195-260`
- Modify: `lib/shared/widgets/app_avatar.dart:33-58`
- Create: `supabase/migrations/20261220000000_avatar_thumb_rls.sql`
- Modify: `supabase/combined_schema_backup.sql`, `supabase/tests/audit_regression.sql`, `.github/workflows/ci.yml`
- Test: `rust/hostel_core/tests/imaging_test.rs`, `test/shared/widgets/app_avatar_test.dart`, `test/student/profile/profile_components_test.dart`, `test/student/student_profile_screen_test.dart`, `test/admin/admin_profile_screen_test.dart`, plus update remaining `HostelRustApi` fakes

**Interfaces:**
- Produces Rust (`rust/hostel_core/src/api/imaging.rs`):
  - `pub struct AvatarAssetPair { pub full_png: Vec<u8>, pub thumb_png: Vec<u8> }`
  - `pub fn optimize_avatar_rgba(rgba_bytes: Vec<u8>, width: u32, height: u32, max_dimension: u32, thumb_dimension: u32) -> Result<AvatarAssetPair, String>`
  - `pub fn optimize_avatar_png_pair(raw_bytes: Vec<u8>, max_dimension: u32, thumb_dimension: u32) -> Result<AvatarAssetPair, String>`
- Produces Dart:
  - `typedef CroppedAvatarRgba = ({Uint8List rgbaBytes, int width, int height});` from `showAvatarCropDialog` (`ui.ImageByteFormat.rawRgba`, falling back to `rawRgba` -> PNG encode only if bridge fails)
  - `Future<AvatarAssetPair> optimizeAvatarRgba({required Uint8List rgbaBytes, required int width, required int height, int maxDimension = 512, int thumbDimension = 128})` on `HostelRustApi`
  - `AppAvatar.resolveAvatarUri(Uri uri, double targetPixels)` resolving `*_avatar.png` -> `*_avatar_thumb.png` strictly when `targetPixels <= 128 && uri.queryParameters['has_thumb'] == '1'`

- [ ] **Step 1: Write failing Rust, SQL, and Flutter tests**

In `rust/hostel_core/tests/imaging_test.rs`:
- Add `optimizes_1080p_raw_rgba_into_full_and_thumb_pngs`: pass a noisy `1080×1080×4` RGBA buffer -> verify `full_png` decodes to `<= 512×512`, `thumb_png` decodes to `<= 128×128`, and `thumb_png.len() < full_png.len()`.
- Add `rejects_mismatched_and_zero_dimension_rgba_buffers` (Review Focus #2): assert `Err` on empty slice, `0×100`, `width = 4097`, and `rgba.len() != width * height * 4`.
In `supabase/tests/audit_regression.sql`:
- Add RLS checks verifying authenticated user can upload `${uid}_avatar.png` and `${uid}_avatar_thumb.png` in `storage.objects`, cannot upload `${other_uid}_avatar_thumb.png`, and cannot upload arbitrary filenames.
In `test/shared/widgets/app_avatar_test.dart`:
- Verify `AppAvatar` rewrites `.../uid_avatar.png?t=123&has_thumb=1` to `.../uid_avatar_thumb.png?t=123&has_thumb=1` when `radius * dpr <= 64` (<=128 px) and leaves legacy URLs without `has_thumb=1` untouched (Review Focus #2).

- [ ] **Step 2: Run Rust tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test imaging_test`
Expected: FAIL (`optimize_avatar_rgba` and `AvatarAssetPair` missing).

- [ ] **Step 3: Implement `imaging.rs`, SQL RLS migration, raw RGBA crop export, and thumbnail resolution**

1. Extract shared `encode_resized_indexed_png(img: &DynamicImage, target_dim: u32) -> Result<Vec<u8>, String>` inside `rust/hostel_core/src/api/imaging.rs` and implement `optimize_avatar_rgba` + `optimize_avatar_png_pair`. Enforce `rgba_bytes.len() == (width as usize) * (height as usize) * 4`, `width, height in 1..=4096`, `thumb_dimension in 32..=max_dimension`.
2. Regenerate FRB bindings (`flutter_rust_bridge_codegen generate`), update `HostelRustApi` (+ `_io.dart`, `_web.dart`, and test fakes).
3. Update `showAvatarCropDialog` (`lib/student/profile/avatar_crop_dialog.dart`) to capture `bitmap.toByteData(format: ui.ImageByteFormat.rawRgba)` alongside `bitmap.width` and `bitmap.height`.
4. Create `supabase/migrations/20261220000000_avatar_thumb_rls.sql` updating `avatars_read_own`, `avatars_insert_own`, `avatars_update_own`, `avatars_delete_own` on `storage.objects` idempotently (`DROP POLICY IF EXISTS` + `CREATE POLICY`) so `name IN ((SELECT auth.uid())::text || '_avatar.png', (SELECT auth.uid())::text || '_avatar_thumb.png')`; sync `supabase/combined_schema_backup.sql` and `.github/workflows/ci.yml` upgrade checks.
5. Update `StudentProfileScreen` and `AdminProfileScreen` to upload both `${user.id}_avatar.png` and `${user.id}_avatar_thumb.png` in parallel and save `avatar_url` with `queryParameters: {'t': ..., 'has_thumb': '1'}` (retrying/falling back cleanly without `has_thumb` if thumb upload fails on older backends). Update `AppAvatar` (`lib/shared/widgets/app_avatar.dart`) to switch to `_avatar_thumb.png` only when `pixels <= 128 && uri.queryParameters['has_thumb'] == '1'`.

- [ ] **Step 4: Run Rust, Postgres, and Flutter tests**

Run:
- `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test imaging_test`
- `.\tooling\verify.ps1 -SkipBuilds`
- Run `psql` fresh restore + `audit_regression.sql` against local Postgres 17 (if installed) or push CI branch check.
Expected: PASS across all suites.

- [ ] **Step 5: Commit Task 2**

```bash
git add rust/hostel_core/ lib/ supabase/ test/ .github/workflows/ci.yml
git commit -m "perf(avatar): stream raw RGBA crops to Rust and upload 128px list thumbnails"
```

---

### Task 3: Unify All Client PDF Generation in Rust (`bulk_pdf.rs` -> `krilla` Receipts & Ledgers)

**Files:**
- Modify: `rust/hostel_core/Cargo.toml` (move `rxing` `"encoders"` feature from `[dev-dependencies]` to `[dependencies]`)
- Create: `rust/hostel_core/src/api/receipt_pdf.rs` (shared `krilla` font/text helpers extracted with `bulk_pdf.rs`)
- Modify: `rust/hostel_core/src/api/bulk_pdf.rs`, `rust/hostel_core/src/api/mod.rs`
- Modify: `lib/core/native/hostel_rust_bridge.dart`, `_io.dart`, `_web.dart`
- Modify: `lib/student/payments/receipt_pdf_service.dart:66-315`
- Modify: `lib/admin/rent/rent_ledger_pdf_service.dart:72` (`rustBulkThreshold = 0`)
- Test: `rust/hostel_core/tests/receipt_pdf_test.rs`, `test/student/payments/receipt_pdf_service_test.dart`, `test/admin/rent_ledger_pdf_service_test.dart`, plus update `HostelRustApi` test fakes

**Interfaces:**
- Produces Rust (`rust/hostel_core/src/api/receipt_pdf.rs`):
  - `pub fn build_receipt_pdf(receipt_json: String, font_regular_bytes: Vec<u8>, font_bold_bytes: Vec<u8>) -> Result<Vec<u8>, String>` (validates payload caps `<= 256 KB`, shapes NotoSans text with `rustybuzz`, renders `PAID`/`OVERDUE`/`PARTIAL`/`DUE` badge, itemized or consolidated rows, and embeds a `rxing::qrcode::encoder::Encoder` vector QR matrix when `qr_data` is `Some(...)`).
- Produces Dart (`HostelRustApi`):
  - `Future<Uint8List> buildReceiptPdf({required String receiptJson, required Uint8List fontRegularBytes, required Uint8List fontBoldBytes})`

- [ ] **Step 1: Write failing Rust & Dart receipt PDF tests**

In `rust/hostel_core/tests/receipt_pdf_test.rs`:
- Pass JSON payloads for a `PAID` itemized receipt (`qr_data: null`) and an `OVERDUE` consolidated invoice (`qr_data: Some("upi://pay?...")`) plus `assets/fonts/NotoSans-{Regular,Bold}.ttf`.
- Assert output starts with `%PDF-`, ends with `%%EOF`, embeds `/FontFile2` font streams, contains `beginbfchar` Unicode mappings with `<20B9>` (`₹`), and omits QR vector geometry when `qr_data` is `None` (Review Focus #3).
- Assert malformed JSON or empty font bytes return `Err(...)` without panic.
In `test/student/payments/receipt_pdf_service_test.dart`:
- Add test verifying `ReceiptPdfService.build(..., api: fakeNativeApi)` delegates to `HostelRustApi.buildReceiptPdf` when `isNativeAvailable == true` and `fontBytes != null`, while preserving all existing offline Helvetica fallback tests (`fontLoader` throws -> falls back to pure-Dart `pw.Document` with `Rs.`).
In `test/admin/rent_ledger_pdf_service_test.dart`:
- Update threshold test to confirm `RentLedgerPdfService.build` delegates even a 5-resident ledger to `HostelRustApi.buildBulkRentLedgerPdf` when `isNativeAvailable == true`.

- [ ] **Step 2: Run Rust tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test receipt_pdf_test`
Expected: FAIL (`receipt_pdf` module not found).

- [ ] **Step 3: Implement shared `krilla` font/text utilities, `build_receipt_pdf`, and wire Dart PDF services**

1. Extract shared `FontBundle`, `parse_krilla_font`, `sanitize_text_capped`, `shape_line`, and `draw_shaped_line` from `bulk_pdf.rs` into a shared internal Rust module (`pdf_layout.rs`) so `bulk_pdf.rs` and `receipt_pdf.rs` never duplicate font/text code.
2. Implement `build_receipt_pdf` in `rust/hostel_core/src/api/receipt_pdf.rs` rendering A4 header, status badge, resident/room/billing rows, breakdown/balance divider, and vector QR rectangles encoded via `rxing::qrcode::encoder::Encoder`.
3. Regenerate FRB bindings, expose `buildReceiptPdf` on `HostelRustApi` (+ `_io.dart`, `_web.dart`, test fakes).
4. Set `RentLedgerPdfService.rustBulkThreshold = 0`. Update `ReceiptPdfService.build` (`lib/student/payments/receipt_pdf_service.dart`) to add optional `@visibleForTesting HostelRustApi? api`, call `activeApi.buildReceiptPdf(...)` when `fontBytes != null && activeApi.isNativeAvailable`, and fall back transparently to `compute(_renderReceiptPdfBytes, payload)` when `fontBytes == null`, on Web before WASM init, or if native call throws.

- [ ] **Step 4: Run Rust and Flutter PDF suites**

Run:
- `cargo test --manifest-path rust/Cargo.toml -p hostel_core`
- `.\tooling\verify.ps1 -SkipBuilds`
Expected: PASS on `receipt_pdf_test`, `bulk_pdf_test`, `receipt_pdf_service_test`, `rent_ledger_pdf_service_test`.

- [ ] **Step 5: Commit Task 3**

```bash
git add rust/hostel_core/ lib/core/native/ lib/student/payments/receipt_pdf_service.dart lib/admin/rent/rent_ledger_pdf_service.dart test/
git commit -m "perf(pdf): render student receipts and all native ledgers in Rust krilla"
```

---

## Phase B — WebAssembly Parity (`wasm32-unknown-unknown`)

### Task 4: WebAssembly Build & `hostel_rust_bridge_web.dart` Activation for Pure-Rust Modules

**Files:**
- Modify: `rust/hostel_core/Cargo.toml`, `rust/hostel_core/build.rs`, `rust/hostel_core/rust-toolchain.toml`, `rust/hostel_core/src/lib.rs`, `rust/hostel_core/src/api/offline_store.rs`
- Modify: `lib/core/native/hostel_rust_bridge.dart`, `lib/core/native/hostel_rust_bridge_io.dart`, `lib/core/native/hostel_rust_bridge_web.dart`
- Modify: `lib/core/services/offline_sync_service.dart:175` (check `isOfflineStoreAvailable`), `lib/admin/rent/rent_ledger_pdf_service.dart`, `lib/student/payments/receipt_pdf_service.dart`, `lib/features/outpass/outpass_verifier_service.dart` (check `isComputeAvailable`)
- Modify: `web/index.html` (if loading generated `pkg/hostel_core.js` glue) or commit build script `tooling/build_web_wasm.ps1` + `.gitignore` rules for generated `web/pkg/` artifacts if rebuilt in CI
- Modify: `.github/workflows/ci.yml` (add `web_rust_ci` job compiling `wasm32-unknown-unknown` + `flutter build web --no-pub`)
- Test: `test/core/native/hostel_rust_bridge_test.dart`, `test/core/services/offline_sync_service_test.dart`, plus update `HostelRustApi` fakes

**Interfaces:**
- Produces Dart (`HostelRustApi`):
  - `bool get isComputeAvailable` (`true` on native IO; on Web `true` once `HostelRustCore.init()` WASM succeeds, `false` if unavailable)
  - `bool get isOfflineStoreAvailable` (`true` on native IO; strictly `false` on Web)
  - Preserves `bool get isNativeAvailable` (`true` on native IO, `false` on Web) for backwards compatibility; compute callers (`RentLedgerPdfService`, `ReceiptPdfService`, `OutpassVerifierService`, `StudentProfileScreen`, `AdminProfileScreen`, `GateScannerScreen`) gate on `isComputeAvailable`, while `OfflineSyncService` gates strictly on `isOfflineStoreAvailable` (Review Focus #4).

- [ ] **Step 1: Write failing tests for capability separation (`isComputeAvailable` vs `isOfflineStoreAvailable`) and WASM target compilation**

In `test/core/services/offline_sync_service_test.dart`:
- Add test asserting that a bridge with `isComputeAvailable == true` and `isOfflineStoreAvailable == false` (Web WASM profile) prevents `OfflineSyncService.ensureInitializedForScope` from calling `initOfflineStore`.
In `test/admin/rent_ledger_pdf_service_test.dart` & `test/features/outpass/outpass_verifier_test.dart`:
- Verify callers delegate to Rust when `isComputeAvailable == true` even when `isOfflineStoreAvailable == false`.

- [ ] **Step 2: Run compilation check for `wasm32-unknown-unknown` to verify current failure**

Run: `cargo check --manifest-path rust/Cargo.toml -p hostel_core --target wasm32-unknown-unknown`
Expected: FAIL (`sqlite3mc-src` C build fails on `wasm32-unknown-unknown` and `sqlite_mc.rs` uses native C FFI).

- [ ] **Step 3: Gate `sqlite3mc` for `wasm32`, configure FRB Web WASM build, and enable `_WebHostelRustApi`**

1. Add `"wasm32-unknown-unknown"` to `rust/hostel_core/rust-toolchain.toml` and `.github/workflows/ci.yml`.
2. In `rust/hostel_core/Cargo.toml`, place `[build-dependencies]` under `[target.'cfg(not(target_arch = "wasm32"))'.build-dependencies]`; in `rust/hostel_core/build.rs`, exit early when `std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("wasm32")`.
3. In `rust/hostel_core/src/lib.rs`, mark `#[cfg(not(target_arch = "wasm32"))] mod sqlite_mc;`. In `rust/hostel_core/src/api/offline_store.rs`, keep the public FRB signatures under `#[cfg(target_arch = "wasm32")]` returning `Err("offline_store_unsupported_on_web".to_string())` so `flutter_rust_bridge_codegen` emits identical Dart signatures for both IO and Web.
4. Update `HostelRustApi`, `_IoHostelRustApi`, and `_WebHostelRustApi` (`hostel_rust_bridge_web.dart` lazily calls `HostelRustCore.init()` and caches `_wasmReady`; on failure it falls back cleanly to JS/Dart safe stubs without throwing). Update `OfflineSyncService` to check `!_bridge.isOfflineStoreAvailable`, and update PDF/imaging/verifier callers to check `isComputeAvailable`.
5. Add `tooling/build_web_wasm.ps1` (running `flutter_rust_bridge_codegen build-web --rust-root rust/hostel_core --web-root web --release` into `web/pkg/` cleanly) and add a `web_rust_ci` job to `.github/workflows/ci.yml` running `cargo clippy ... --target wasm32-unknown-unknown`, `flutter_rust_bridge_codegen build-web`, and `flutter build web --no-pub`.

- [ ] **Step 4: Run `cargo check --target wasm32-unknown-unknown`, `flutter test`, and `flutter build web`**

Run:
- `cargo check --manifest-path rust/Cargo.toml -p hostel_core --target wasm32-unknown-unknown`
- `cargo test --manifest-path rust/Cargo.toml -p hostel_core`
- `.\tooling\verify.ps1 -SkipBuilds`
- `flutter build web --no-pub`
Expected: `wasm32` check PASS, all unit/widget tests PASS, Web build PASS.

- [ ] **Step 5: Commit Task 4**

```bash
git add rust/hostel_core/ lib/core/ tooling/ .github/workflows/ci.yml web/ test/
git commit -m "feat(web): compile pure-Rust hostel_core compute modules to WebAssembly"
```

---

## Phase C — Encrypted Storage Consolidation, Typed FFI, & `sync_outbox` Activation

### Task 5: Typed FRB Batch Payloads & Unified Encrypted Read Cache (`offline_store.rs` + `StudentReadCache` + Admin Screens)

**Files:**
- Modify: `rust/hostel_core/src/api/offline_store.rs`
- Modify: `lib/core/native/hostel_rust_bridge.dart`, `_io.dart`, `_web.dart`
- Modify: `lib/core/services/offline_sync_service.dart`
- Modify: `lib/core/services/student_read_cache.dart`
- Modify: `lib/admin/room_matrix_screen.dart`, `lib/admin/manage_users_screen.dart`, `lib/admin/admin_tickets_screen.dart`
- Test: `rust/hostel_core/tests/offline_store_test.rs`, `test/core/services/student_read_cache_test.dart`, `test/core/services/offline_sync_service_test.dart`, `test/admin/room_matrix_screen_test.dart`, `test/admin/manage_users_screen_test.dart`, `test/admin/admin_tickets_screen_test.dart`, plus update `HostelRustApi` fakes

**Interfaces:**
- Produces Rust (`rust/hostel_core/src/api/offline_store.rs`):
  - `pub struct OfflineRecordInput { pub id: String, pub search_text: String, pub payload_json: String, pub updated_at_ms: i64 }`
  - `pub struct OfflineRecordHit { pub id: String, pub payload_json: String, pub updated_at_ms: i64 }`
  - `pub fn upsert_records_typed(scope: String, collection: String, rows: Vec<OfflineRecordInput>) -> Result<u32, String>`
  - `pub fn search_records_typed(scope: String, collection: String, query: String, limit: u32) -> Result<Vec<OfflineRecordHit>, String>`
  - `pub fn get_record_exact(scope: String, collection: String, record_id: String) -> Result<Option<OfflineRecordHit>, String>`
  - `pub fn delete_record(scope: String, collection: String, record_id: String) -> Result<(), String>`
- Produces Dart:
  - `OfflineSyncService.readExactSnapshot({required String scope, required String collection, required String id})` and `deleteSnapshotRecord(...)`
  - `StudentReadCache` routes native reads/writes/removals through SQLCipher collection `'student_read_cache'` when `OfflineSyncService.instance` (or injected `OfflineSyncService`) has `isOfflineStoreAvailable`, falling back to `FlutterSecureStorage` only on Web/unavailable stores or tests without a native bridge; removes the 64 KB cap for SQLCipher entries while enforcing `maxAge` timestamps.

- [ ] **Step 1: Write failing Rust & Dart tests for typed batches, `get_record_exact`, `StudentReadCache` SQLCipher routing, and Admin screen offline snapshots**

In `rust/hostel_core/tests/offline_store_test.rs`:
- Test `upsert_records_typed` + `get_record_exact` + `delete_record` across scopes (`"scope-a"` cannot read/delete `"scope-b"` records).
In `test/core/services/student_read_cache_test.dart`:
- Verify `StudentReadCache` backed by an enabled `OfflineSyncService` stores payloads larger than `64 * 1024` bytes, honors `maxAge` expiration, and wipes both memory and SQLCipher scope on `clearScope(scope)` (Review Focus #4).
In `test/admin/room_matrix_screen_test.dart`, `test/admin/manage_users_screen_test.dart`, `test/admin/admin_tickets_screen_test.dart`:
- Verify initial online fetch persists snapshot to `OfflineSyncService` and subsequent offline error restores read-only cached snapshot cleanly with offline banner (`Showing saved offline snapshot`) and disables destructive actions while offline.

- [ ] **Step 2: Run Rust and Dart tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test offline_store_test`
Expected: FAIL (`upsert_records_typed` and `get_record_exact` not defined).

- [ ] **Step 3: Implement typed SQLite FFI APIs, route `StudentReadCache`, and integrate admin offline snapshots**

1. Implement `upsert_records_typed`, `search_records_typed`, `get_record_exact`, and `delete_record` in `rust/hostel_core/src/api/offline_store.rs` (sharing helper SQL execution with existing string methods or forwarding string methods to typed helpers; keep `#[cfg(target_arch = "wasm32")]` stubs aligned).
2. Regenerate FRB bindings, expose typed methods on `HostelRustApi` (+ `_io.dart`, `_web.dart`, test fakes), and update `OfflineSyncService.upsertSnapshot` / `searchSnapshot` to pass typed `OfflineRecordInput` lists directly without building a giant JSON array string.
3. Update `StudentReadCache` (`lib/core/services/student_read_cache.dart`) with optional `OfflineSyncService? offlineSync` constructor parameter: when `!kIsWeb && offlineSync.isSupportedForScope(scope)`, delegate `read`, `write`, `remove` to `offline_store` collection `'student_read_cache'` (using `get_record_exact`, keeping `savedAt` check so `maxAge` parity holds identically); preserve `_memory` on Web and `clearScope` atomic wipe across both stores.
4. Wire `OfflineSyncService` snapshots and FTS5 local search into `RoomMatrixScreen` (`room_matrix_snapshot`, `room_matrix_residents`), `ManageUsersScreen` (`manage_users_snapshot`, `manage_users_residents`), and read-only fallback snapshot into `AdminTicketsScreen` (`admin_tickets_snapshot`).

- [ ] **Step 4: Run Rust and Flutter verification**

Run:
- `cargo test --manifest-path rust/Cargo.toml -p hostel_core --test offline_store_test`
- `.\tooling\verify.ps1 -SkipBuilds`
Expected: All pass.

- [ ] **Step 5: Commit Task 5**

```bash
git add rust/hostel_core/ lib/core/ lib/admin/ test/
git commit -m "perf(offline): use typed SQLCipher batches, unify StudentReadCache, and cache admin snapshots"
```

---

### Task 6: Idempotent Offline Mutation Replay via `sync_outbox` (`HostelOutboxProcessor`)

**Files:**
- Create: `lib/core/services/hostel_outbox_processor.dart`
- Modify: `lib/main.dart` (bind/clear `OfflineSyncService.instance.configureOutboxSender` cleanly around verified session changes)
- Modify: `lib/features/mess/mess_menu_card.dart:255-320` (enqueue `'mess_opt_in_set'` on network/connectivity failure when before `hasMealCutoffPassed`)
- Modify: `lib/features/outpass/gate_scanner_screen.dart:565-610` (allow wardens to queue `'gate_pass_complete'` offline after a valid offline `SN2.` verification)
- Test: `test/core/services/hostel_outbox_processor_test.dart`, `test/features/mess/mess_menu_card_test.dart`, `test/features/outpass/gate_scanner_screen_test.dart`

**Interfaces:**
- Produces Dart (`lib/core/services/hostel_outbox_processor.dart`):
  - `class HostelOutboxProcessor`:
    - `static const opMessOptInSet = 'mess_opt_in_set';`
    - `static const opGatePassComplete = 'gate_pass_complete';`
    - `Future<bool> processMutation(PendingSyncMutation mutation)` (validates active `SupabaseClient` session user matches payload `resident_id` for mess toggles, drops expired mess toggles where `hasMealCutoffPassed(...) == true` by returning `true` without writing to DB (Review Focus #5), executes idempotent `mess_opt_ins` upsert/delete or `outpasses` conditional `status='completed'` update, and treats permanent `401/403/23503/PGRST116` errors cleanly so poison pills don't wedge the outbox).

- [ ] **Step 1: Write failing unit & widget tests for cutoff-guarded mess replay and offline gate check-in replay**

In `test/core/services/hostel_outbox_processor_test.dart`:
- Verify `opMessOptInSet` replays upsert when before cutoff, replays delete when `attending == false` and before cutoff, and returns `true` *without* hitting Supabase when `hasMealCutoffPassed` is true (Review Focus #5).
- Verify mismatched `resident_id != currentUser.id` drops the item without writing (`return true` or `scope` rejection).
- Verify `opGatePassComplete` updates `outpasses` `status = 'completed'` where `status IN ('approved', 'Approved')` and ignores `0-row` already-completed passes cleanly.
In `test/features/mess/mess_menu_card_test.dart` & `test/features/outpass/gate_scanner_screen_test.dart`:
- Verify transport/offline error queues deterministic `opId` (`mess:<date>:<meal>` / `gate_complete:<passId>`) via `OfflineSyncService.enqueueMutation` and displays `"Saved offline — will sync when online"` UI feedback.

- [ ] **Step 2: Run new Flutter tests to verify failure**

Run: `flutter test test/core/services/hostel_outbox_processor_test.dart` (via junction alias or `.\tooling\verify.ps1 -SkipBuilds`)
Expected: FAIL (`HostelOutboxProcessor` does not exist).

- [ ] **Step 3: Implement `HostelOutboxProcessor`, register connectivity recovery drain, and wire Mess + Gate Scanner**

1. Move `hasMealCutoffPassed` into `lib/core/services/meal_cutoff.dart` and re-export it from `lib/features/mess/meal_cutoff.dart` so `lib/core/` keeps zero upward imports with zero duplicate logic. Implement `lib/core/services/hostel_outbox_processor.dart` using `hasMealCutoffPassed` and `TimeService.now()`.
2. In `lib/main.dart`, register `OfflineSyncService.instance.configureOutboxSender(processor.processMutation)` when an authenticated session activates, trigger `unawaited(OfflineSyncService.instance.drainActiveScope())` after sign-in/resume, and clear it on sign-out.
3. Update `MessMealPlanScreen` (`lib/features/mess/mess_menu_card.dart`) and `GateScannerScreen` (`lib/features/outpass/gate_scanner_screen.dart`) to call `enqueueMutation` with deterministic `opId`s when connectivity/transport failures (`AppFailure.from(e).isConnectionFailure`) occur and show clear queued status.

- [ ] **Step 4: Run full Flutter verification**

Run: `.\tooling\verify.ps1 -SkipBuilds`
Expected: PASS (`0` analyzer issues, layer acyclicity intact, all outbox tests pass).

- [ ] **Step 5: Commit Task 6**

```bash
git add lib/ test/
git commit -m "feat(offline): wire sync_outbox replay for mess opt-ins and offline gate check-ins"
```

---

## Phase D — Backend & Shared Crate Expansion (`hostel_shared` + `hostel_worker`)

### Task 7: Shared Formula-Safe CSV Crate (`hostel_shared`) & In-App Admin Ledger CSV Export

**Files:**
- Create: `rust/hostel_shared/Cargo.toml`, `rust/hostel_shared/src/lib.rs`
- Create: `rust/hostel_core/src/api/csv_export.rs`
- Modify: `rust/Cargo.toml`, `rust/hostel_core/Cargo.toml`, `rust/hostel_core/src/api/mod.rs`
- Modify: `rust/services/hostel_worker/Cargo.toml`, `rust/services/hostel_worker/src/cli.rs`
- Modify: `lib/core/native/hostel_rust_bridge.dart`, `_io.dart`, `_web.dart`
- Modify: `lib/admin/rent_ledger_screen.dart:519-540`, `lib/admin/rent/rent_ledger_widgets.dart:195-265`
- Test: `rust/hostel_shared/tests/csv_test.rs`, `rust/hostel_core/tests/csv_export_test.rs`, `test/admin/rent_ledger_screen_test.dart`, plus update `HostelRustApi` fakes

**Interfaces:**
- Produces Rust (`rust/hostel_shared/src/lib.rs`):
  - `pub const LEDGER_CSV_HEADER: &str = "room_no,bed_no,resident_id,resident_name,month_year,status,amount_due,amount_paid,due_date,payment_method,upi_reference";`
  - `pub struct LedgerCsvRow { ... }`
  - `pub fn escape_csv_field(value: &str) -> String` (prefixes `=`, `+`, `-`, `@`, `\t`, `\r` against spreadsheet formula injection + RFC 4180 quoting)
  - `pub fn format_ledger_csv(rows: &[LedgerCsvRow]) -> String`
- Produces Rust (`rust/hostel_core/src/api/csv_export.rs`):
  - `pub fn export_rent_ledger_csv(rows: Vec<LedgerCsvRow>) -> Result<String, String>`
- Produces Dart (`HostelRustApi`):
  - `Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows)` (runs on native AND WASM Web via Task 4; falls back cleanly only if unavailable)
  - Adds `"Export CSV"` action next to `"Export PDF"` in `RentLedgerWidgets` (`minWidth: 48, minHeight: 48`), copying CSV to `Clipboard` and writing `.csv` to `getApplicationDocumentsDirectory()` on IO (avoiding extra native platform share plugins across 6 runners) with clear `SnackBar` confirmation.

- [ ] **Step 1: Write failing shared CSV tests and Dart UI export tests**

In `rust/hostel_shared/tests/csv_test.rs`:
- Assert leading `=`, `+`, `-`, `@`, `\t`, `\r` (and leading-whitespace-padded `=SUM(...)`) are neutralized, embedded quotes/commas/newlines follow RFC 4180, and `format_ledger_csv` matches `hostel_worker::cli::tests`.
In `test/admin/rent_ledger_screen_test.dart`:
- Verify tapping `"Export CSV"` (`>= 48x48` touch target) invokes `HostelRustApi.exportRentLedgerCsv` with sorted ledger rows and shows confirmation feedback.

- [ ] **Step 2: Run workspace cargo test to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_shared`
Expected: FAIL (`hostel_shared` crate does not exist yet).

- [ ] **Step 3: Extract `hostel_shared`, rewire `hostel_worker/src/cli.rs` + `hostel_core`, and add UI button**

1. Create `rust/hostel_shared` and move `escape_csv_field`, `LEDGER_CSV_HEADER`, and `LedgerCsvRow` / `format_ledger_csv` from `hostel_worker/src/cli.rs` into `hostel_shared`, updating `hostel_worker` to re-export/call them cleanly without duplicate code.
2. Add `csv_export.rs` to `hostel_core`, regenerate FRB bindings, wire `exportRentLedgerCsv` into `HostelRustApi`, `_IoHostelRustApi`, `_WebHostelRustApi`, and test fakes.
3. Add `onExportCsv` callback in `lib/admin/rent/rent_ledger_widgets.dart` (`>= 48x48` IconButton/chip) and `_exportLedgerCsv` in `lib/admin/rent_ledger_screen.dart` writing `sabaris_nest_rent_ledger_<sanitized_month>.csv` (via `path_provider` on IO) + copying CSV to `Clipboard` so admins can immediately paste or open the saved file on any platform.

- [ ] **Step 4: Run workspace Rust + Flutter verification**

Run:
- `cargo test --manifest-path rust/Cargo.toml --workspace`
- `cargo check --manifest-path rust/Cargo.toml -p hostel_core --target wasm32-unknown-unknown`
- `.\tooling\verify.ps1 -SkipBuilds`
Expected: PASS.

- [ ] **Step 5: Commit Task 7**

```bash
git add rust/ lib/admin/ lib/core/native/ test/
git commit -m "feat(rent): extract hostel_shared CSV crate and add formula-safe in-app CSV export"
```

---

### Task 8: End-to-End `SN2.` Outpass Signing Queue & Resident Digital ID Token Endpoint

**Files:**
- Create: `supabase/migrations/20261221000000_outpass_signing_queue.sql`
- Modify: `supabase/combined_schema_backup.sql`, `supabase/tests/audit_regression.sql`, `.github/workflows/ci.yml`
- Modify: `rust/services/hostel_worker/Cargo.toml`, `rust/services/hostel_worker/src/lib.rs`, `rust/services/hostel_worker/src/signing.rs`, `rust/services/hostel_worker/src/main.rs`
- Modify: `lib/features/outpass/student_outpass_screen.dart:318-329`, `lib/student/student_profile_screen.dart:1025-1035`
- Create: `lib/features/outpass/digital_id_token_service.dart` (fetches short-lived `SN2.` ID token from `WORKER_BASE_URL` using current Supabase session bearer JWT when configured, caching in `OfflineSyncService` / returning `null` gracefully when `WORKER_BASE_URL` is unset)
- Test: `rust/services/hostel_worker/tests/webhooks_and_signing_test.rs`, `test/features/outpass/digital_id_token_service_test.dart`, `test/features/outpass/student_outpass_screen_test.dart`

**Interfaces:**
- Produces Postgres (`supabase/migrations/20261221000000_outpass_signing_queue.sql`):
  - `private.outpass_signing_queue(id uuid PK, outpass_id uuid UNIQUE REFERENCES public.outpasses(id) ON DELETE CASCADE, student_id uuid NOT NULL, status text DEFAULT 'pending' CHECK (status IN ('pending','signed','failed')), attempts int DEFAULT 0, next_attempt_at timestamptz DEFAULT now(), last_error text, created_at timestamptz DEFAULT now())`
  - Trigger `trg_outpasses_enqueue_signing` (`AFTER INSERT OR UPDATE` on `public.outpasses`): when `lower(NEW.status) = 'approved' AND NEW.qr_signature IS NULL AND NEW.return_time > now()`, inserts `ON CONFLICT (outpass_id) DO NOTHING` and calls `PERFORM pg_catalog.pg_notify('outpass_sign_wakeup', NEW.id::text);` (Review Focus #5).
- Produces Rust (`hostel_worker`):
  - Background listener `run_signing_listener_loop(...)` draining `private.outpass_signing_queue` via `FOR UPDATE SKIP LOCKED`, loading `(outpass.id, student_id, departure_time, return_time, profile.name, profile.room_no)`, signing `SN2.` token with active `OutpassSigningKey`, and updating `public.outpasses` (`qr_code_data, qr_signature, signed_kid`).
  - HTTP `GET /v1/resident/id-token` validating Supabase Auth bearer JWT (HS256 via `SUPABASE_JWT_SECRET` or JWKS) and issuing a 24h `SN2.` `TokenKind::Id` token for `claims.sub` when resident is approved in `public.profiles`.
- Produces Dart:
  - `StudentOutpassScreen` `activeQuery` selects `qr_code_data, qr_signature, signed_kid` so `OutpassActivePassView` automatically renders the signed `SN2.` QR once minted.
  - `StudentProfileScreen` passes `signedToken` from `DigitalIdTokenService` (configured optionally via `--dart-define=HOSTEL_WORKER_URL=...`) to `ProfileDigitalIdCard`.

- [ ] **Step 1: Write failing SQL, Rust worker, and Dart tests**

In `supabase/tests/audit_regression.sql`:
- Assert updating an outpass row to `status = 'approved'` with `qr_signature IS NULL` enqueues exactly 1 row in `private.outpass_signing_queue`, and updating an already-signed row does NOT re-enqueue; confirm `authenticated` has `0` privileges on `private.outpass_signing_queue`.
In `rust/services/hostel_worker/tests/webhooks_and_signing_test.rs`:
- Add test for signing queue processor draining an approved outpass, writing `qr_code_data`/`qr_signature`/`signed_kid`, and verifying round-trip through `hostel_core::api::qr_crypto::verify_signed_qr`.
- Add test for `GET /v1/resident/id-token`: invalid/expired JWT -> `401`, unapproved resident -> `403`, approved resident -> `200` with valid `SN2.` `id` token verified by `hostel_core`.
In `test/features/outpass/digital_id_token_service_test.dart`:
- Verify `DigitalIdTokenService` returns cached offline `SN2.` token while still unexpired, fetches fresh token when `HOSTEL_WORKER_URL` is configured, and returns `null` safely when unset.

- [ ] **Step 2: Run Rust signing tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_worker --test webhooks_and_signing_test`
Expected: FAIL (`run_signing_listener_loop` and `/v1/resident/id-token` not defined).

- [ ] **Step 3: Author SQL migration, implement worker signing listener + `/v1/resident/id-token`, and wire Flutter screens**

1. Create `supabase/migrations/20261221000000_outpass_signing_queue.sql` (strictly `private` schema table + `REVOKE ALL`, idempotent triggers/functions), sync `supabase/combined_schema_backup.sql`, and add `.github/workflows/ci.yml` idempotency check.
2. Add `jsonwebtoken = "9"` to `rust/services/hostel_worker/Cargo.toml`, add `supabase_jwt_secret: Option<String>` to `WorkerConfig`, implement `run_signing_listener_loop` (`FOR UPDATE SKIP LOCKED` + `PgListener` on `'outpass_sign_wakeup'`) and `GET /v1/resident/id-token` in `signing.rs`, and spawn the listener loop alongside `push_dispatcher` in `main.rs`.
3. Update `StudentOutpassScreen` `activeQuery` `.select(...)` to fetch `qr_code_data, qr_signature, signed_kid`, create `lib/features/outpass/digital_id_token_service.dart`, and wire `signedToken` into `ProfileDigitalIdCard` inside `StudentProfileScreen`.

- [ ] **Step 4: Run Rust workspace, Postgres CI checks, and Flutter tests**

Run:
- `cargo test --manifest-path rust/Cargo.toml --workspace`
- `.\tooling\verify.ps1 -SkipBuilds`
Expected: PASS.

- [ ] **Step 5: Commit Task 8**

```bash
git add supabase/ rust/services/hostel_worker/ lib/features/outpass/ lib/student/student_profile_screen.dart test/ .github/workflows/ci.yml
git commit -m "feat(signing): auto-sign approved outpasses via worker queue and serve resident SN2 ID tokens"
```

---

### Task 9: Advisory-Locked Scheduler Sweeps & Server-Side Streaming Exports (`hostel_worker`)

**Files:**
- Create: `rust/services/hostel_worker/src/scheduler.rs`, `rust/services/hostel_worker/src/reports.rs`
- Create: `supabase/migrations/20261222000000_scheduler_markers.sql`
- Modify: `rust/hostel_shared/Cargo.toml`, `rust/hostel_shared/src/lib.rs` (add `pdf` feature hosting core `krilla`/`rustybuzz` ledger PDF renderer)
- Modify: `rust/hostel_core/Cargo.toml`, `rust/hostel_core/src/api/bulk_pdf.rs` (delegate to `hostel_shared::pdf`)
- Modify: `rust/services/hostel_worker/Cargo.toml`, `rust/services/hostel_worker/src/lib.rs`, `rust/services/hostel_worker/src/main.rs`
- Modify: `supabase/combined_schema_backup.sql`, `supabase/tests/audit_regression.sql`, `.github/workflows/ci.yml`
- Test: `rust/services/hostel_worker/tests/scheduler_and_reports_test.rs`

**Interfaces:**
- Produces Rust (`rust/hostel_shared`): `pdf` Cargo feature containing the `krilla`/`rustybuzz` bulk PDF generator; `hostel_core::api::bulk_pdf` becomes a thin FRB wrapper over `hostel_shared` so `hostel_worker` reuses one renderer without pulling in `flutter_rust_bridge`.
- Produces Postgres (`supabase/migrations/20261222000000_scheduler_markers.sql`):
  - `private.scheduler_sent_markers(marker_key text PRIMARY KEY, created_at timestamptz DEFAULT now())` with RLS enabled and `REVOKE ALL FROM PUBLIC, anon, authenticated`.
- Produces Rust (`rust/services/hostel_worker/src/scheduler.rs`):
  - `pub async fn run_scheduler_tick(store: &impl SchedulerStore, now: DateTime<Utc>) -> Result<SweepSummary, String>`:
    - Acquires transaction/session Postgres advisory lock (`pg_try_advisory_lock`) so concurrent worker replicas never double-notify.
    - Marks overdue approved outpasses (`return_time < now() - interval '15 minutes'`) as `'expired'` and inserts a batched staff notification.
    - Inserts idempotent rent-due reminder notifications into `public.notifications` deduplicated via `private.scheduler_sent_markers`.
- Produces Rust (`rust/services/hostel_worker/src/reports.rs`):
  - `GET /v1/admin/ledger/export?month=...&format=csv|pdf` (authorizes Supabase JWT + verifies caller is active staff role in `public.profiles`, streams `text/csv` or `application/pdf` directly from Postgres without loading rows on mobile client).

- [ ] **Step 1: Write failing scheduler & admin export endpoint tests**

In `rust/services/hostel_worker/tests/scheduler_and_reports_test.rs`:
- Verify `run_scheduler_tick` skips cleanly when `try_acquire_lock` returns `false`, expires overdue outpasses once, and sends rent reminders once without duplicate runs when ticked twice on the same day.
- Verify `GET /v1/admin/ledger/export?month=December%202026&format=csv` and `format=pdf` return `401` without valid JWT, `403` for non-staff resident JWT, and `200` with formula-safe CSV or `%PDF-` bytes for approved staff JWT.

- [ ] **Step 2: Run scheduler tests to verify failure**

Run: `cargo test --manifest-path rust/Cargo.toml -p hostel_worker --test scheduler_and_reports_test`
Expected: FAIL (`scheduler` and `reports` modules missing).

- [ ] **Step 3: Move shared PDF core to `hostel_shared`, implement `scheduler.rs` + `reports.rs`, and wire `main.rs`**

1. Move core `krilla`/`rustybuzz` bulk PDF rendering from `hostel_core` into `hostel_shared` (`pdf` Cargo feature) and keep `hostel_core::api::bulk_pdf` forwarding directly to `hostel_shared` (eliminating duplicate PDF code).
2. Apply idempotent `supabase/migrations/20261222000000_scheduler_markers.sql` creating `private.scheduler_sent_markers`, sync `supabase/combined_schema_backup.sql`, and register its idempotency check in `.github/workflows/ci.yml` + `supabase/tests/audit_regression.sql`.
3. Implement `scheduler.rs` (advisory lock + 5-minute interval loop in `main.rs`) and `reports.rs` (authenticated staff JWT + role check -> `format_ledger_csv` / `hostel_shared` PDF bytes using bundled `NotoSans` bytes embedded via `include_bytes!`).

- [ ] **Step 4: Run full workspace verification across Rust, Postgres, Flutter, and Web**

Run:
1. `cargo fmt --manifest-path rust/Cargo.toml --check`
2. `cargo clippy --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings`
3. `cargo test --manifest-path rust/Cargo.toml --workspace`
4. `cargo check --manifest-path rust/Cargo.toml -p hostel_core --target wasm32-unknown-unknown`
5. `.\tooling\verify.ps1 -SkipBuilds`
Expected: All pass cleanly.

- [ ] **Step 5: Commit Task 9**

```bash
git add rust/ supabase/ .github/workflows/ci.yml
git commit -m "feat(worker): add advisory-locked maintenance sweeps and server-side CSV/PDF export endpoints"
```
