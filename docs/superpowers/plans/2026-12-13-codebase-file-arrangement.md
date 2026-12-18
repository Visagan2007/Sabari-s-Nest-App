# Codebase File Arrangement Implementation Plan

> [!NOTE]
> **Historical snapshot (2026-12-13):** Reflects the initial 89-file `lib/` / 38-file `test/` reorganization before later audit tasks decomposed screens and retired `liquid_glass_capture.dart` / `fallback_ripple_preview_test.dart`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reorganize all 89 Dart files in `lib/` and all 38 Dart files in `test/` into clean, responsibility-driven, strictly acyclic directories with updated imports, `tmp/verification/` paths, `README.md` project map, and refreshed `graphify-out/`.

**Architecture:** Perform pure file relocations and import path rewrites across `lib/` (Task 1), mirror `test/` subdirectories (Task 2), update `tmp/verification/` preview imports and `README.md` (Task 3), and validate strict layer/file acyclicity, full `.\tooling\verify.ps1`, and `graphify update .` (Task 4). Use a deterministic path-mapping table to move files safely (preserving both git-tracked and untracked working-tree files) and rewrite relative/package imports without changing any class, function, or runtime behavior.

**Tech Stack:** Dart `3.14.3`, Flutter `3.50.3`, PowerShell `5.1`, Graphify `0.9.129`, `tooling/verify.ps1`.

**Spec:** [2026-12-13-codebase-file-arrangement-design.md](../specs/2026-12-13-codebase-file-arrangement-design.md)

## Global Constraints
- Preserve all runtime behavior, symbol names, deferred imports (`admin_dashboard.dart`, `student_dashboard.dart`), and conditional `dart:io` imports (`transport_error.dart`).
- Keep `lib/main.dart` at `lib/main.dart`, and preserve `assets/`, `shaders/`, `android/`, `ios/`, `macos/`, `windows/`, `linux/`, `web/`, `supabase/`, `tooling/`, `reports/`, `tmp/verification/`, and ignored root logs (`flutter_01.log`, `flutter_02.log`).
- Enforce strict file-level and layer-level acyclicity: `main.dart` → `{app, auth, admin, student, features, shared, core}`; `{app, auth, admin, student, features}` → `{shared, core}`; `shared` → `core`; `core` has zero imports from higher layers (`app`, `shared`, `features`, `auth`, `admin`, `student`); `student/payments/` has zero upward imports to parent `student/`.
- Do not split large screen files, alter dependencies, or create git commits.
- Run verification via `.\tooling\verify.ps1` (handling the apostrophe in `Sabari's Nest`), and refresh `graphify-out/` via `graphify update .`.

## Review Focus
1. **Conditional & deferred imports (`lib/main.dart`, `lib/core/network/transport_error.dart`):** Verify `deferred as admin_dashboard` / `deferred as student_dashboard` in `lib/main.dart` and `if (dart.library.io) 'transport_error_io.dart'` in `transport_error.dart` remain valid after moves. (Checked in Task 1 and Task 4.)
2. **Strict layer DAG (`lib/core/`, `lib/shared/`, `lib/app/`, `lib/student/payments/`):** Verify automated import-graph scan finds zero file cycles and zero upward boundary violations (`core` -> `shared`/`features`/`auth`/`admin`/`student`/`app`, `shared` -> `features`/`auth`/`admin`/`student`/`app`, `student/payments/` -> parent `student/`, or anything other than `main.dart` -> `app/`). (Verified in Task 4.)
3. **Recursive `test/` discovery & path-alias execution (`.\tooling\verify.ps1`):** Verify `flutter test` via the temporary Windows junction discovers and executes all 272+ tests across nested `test/**` subdirectories (`+272 ~1`, zero missing or skipped-by-discovery tests). (Verified in Task 2 and Task 4.)
4. **Dangling `package:hostel_admin/` imports in `test/` and excluded `tmp/verification/`:** Verify zero `package:hostel_admin/shared/*.dart`, `package:hostel_admin/core/*.dart` (non-subdir), or `package:hostel_admin/features/*.dart` (non-subdir) references remain in `test/` or `tmp/verification/`. (Verified in Task 2 and Task 3.)
5. **Tracked vs untracked file moves on uncommitted `main`:** Verify `account_write_guard.dart`, `page_content.dart`, `student_read_cache.dart`, `account_write_guard_test.dart`, `student_read_cache_test.dart`, and all tracked files move cleanly without leaving duplicate copies at old paths or losing uncommitted Nov 19 / Dec 13 changes. (Verified in Task 1, Task 2, and Task 4.)

---

### Task 1: Reorganize `lib/` Directories and Rewrite All `lib/` Relative Imports

**Files:**
- Move 6 files from `lib/shared/` → `lib/app/`: `account_write_guard.dart`, `animated_startup_splash.dart`, `auth_session_state.dart`, `secure_auth_storage.dart`, `startup_gate.dart`, `theme_preferences.dart`
- Move 2 files from `lib/core/` → `lib/core/theme/`: `app_theme.dart`, `motion.dart`
- Move 7 files from `lib/shared/` → `lib/core/network/`: `app_connectivity.dart`, `app_error_handler.dart`, `app_failure.dart`, `external_uri.dart`, `transport_error.dart`, `transport_error_io.dart`, `transport_error_stub.dart`
- Move 4 files from `lib/shared/` → `lib/core/services/`: `account_role.dart`, `onesignal_manager.dart`, `student_read_cache.dart`, `time_service.dart`
- Move 4 files from `lib/shared/` → `lib/core/state/`: `admin_actions_bus.dart`, `load_state.dart`, `refresh_coordinator.dart`, `tab_activity_scope.dart`
- Move 7 files from `lib/shared/` → `lib/shared/glass/`: `frosted_glass_card.dart`, `liquid_glass_backdrop.dart`, `liquid_glass_bubble.dart`, `liquid_glass_capture.dart`, `liquid_glass_navigation_bar.dart`, `liquid_glass_settings.dart`, `liquid_glass_surface.dart`
- Move 2 files from `lib/shared/` → `lib/shared/navigation/`: `adaptive_navigation_scaffold.dart`, `lazy_indexed_stack.dart`
- Move 7 files from `lib/shared/` → `lib/shared/widgets/`: `app_avatar.dart`, `app_state_widgets.dart`, `bouncing_button.dart`, `loading_skeletons.dart`, `page_content.dart`, `swipe_action_reveal.dart`, `theme_mode_slider.dart`
- Move 1 file from `lib/shared/` → `lib/shared/utils/`: `bed_number.dart`
- Move 3 files from `lib/features/` → `lib/features/mess/`: `meal_cutoff.dart`, `mess_management_screen.dart`, `mess_menu_card.dart`
- Move 6 files from `lib/features/` → `lib/features/outpass/`: `outpass_actions.dart`, `outpass_format.dart`, `outpass_history_card.dart`, `outpass_painters.dart`, `outpass_request_form.dart`, `student_outpass_screen.dart`
- Move 2 files from `lib/shared/` → `lib/features/tickets/`: `ticket_activity_panel.dart`, `ticket_activity_repository.dart`
- Rewrite relative imports across all 89 Dart files in `lib/` (including `lib/main.dart`, `lib/auth/*`, `lib/admin/*`, `lib/student/**`, and moved files)

**Interfaces:**
- Consumes: Spec Target Directory & File Mapping (`lib/` section)
- Produces: Complete 89-file reorganized `lib/` tree with zero analyzer errors (`flutter analyze --no-pub lib`) and clean `dart format`

- [ ] **Step 1: Snapshot old-to-new `lib/` path map and move all 51 relocated files in `lib/`**

Create target directories (`lib/app`, `lib/core/{theme,network,services,state}`, `lib/shared/{glass,navigation,widgets,utils}`, `lib/features/{mess,outpass,tickets}`) and move each file from its exact old `lib/` path to its exact new `lib/` path (using `git mv` for tracked files and `Move-Item` for untracked files so git rename detection and untracked content are both preserved). Verify 89 `.dart` files remain in `lib/` and zero `.dart` files remain directly under `lib/shared/`, `lib/features/`, or `lib/core/`.

- [ ] **Step 2: Deterministically rewrite all relative imports across all 89 files in `lib/`**

For every `.dart` file in `lib/`, resolve each relative import string (`import '...'` and conditional `if (dart.library.io) '...'` / `export '...'` where present) from its old directory to the new location via the old-to-new path map, compute the exact new POSIX relative path from the file's new directory, and replace it without modifying deferred aliases (`deferred as admin_dashboard`, `deferred as student_dashboard`), `show`/`hide` combinators, or asset/shader strings.

- [ ] **Step 3: Format `lib/` and run static analysis on `lib/`**

Run: `dart format lib; dart format --output=none --set-exit-if-changed lib; flutter analyze --no-pub lib`
Expected: `dart format` exits 0 with 0 changes on check, and `flutter analyze --no-pub lib` prints `No issues found!`.

---

### Task 2: Mirror `test/` Directory Structure and Rewrite All `test/` Imports

**Files:**
- Move all 38 files from `test/*.dart` into mirrored subdirectories per the spec:
  - `test/app/` (4): `account_write_guard_test.dart`, `auth_gate_test.dart`, `secure_auth_storage_test.dart`, `startup_gate_test.dart`
  - `test/auth/` (1): `auth_accessibility_test.dart`
  - `test/admin/` (4): `admin_auth_state_test.dart`, `admin_ticket_paging_test.dart`, `dashboard_refresh_notice_test.dart`, `tickets_repository_test.dart`
  - `test/core/theme/` (2): `motion_accessibility_test.dart`, `motion_test.dart`
  - `test/core/network/` (1): `external_uri_test.dart`
  - `test/core/services/` (4): `account_profile_test.dart`, `account_role_test.dart`, `student_read_cache_test.dart`, `time_service_test.dart`
  - `test/core/state/` (4): `admin_action_test.dart`, `app_states_test.dart`, `data_refresh_test.dart`, `refresh_coordinator_test.dart`
  - `test/shared/glass/` (4): `liquid_glass_bubble_test.dart`, `liquid_glass_fallback_test.dart`, `liquid_glass_material_test.dart`, `liquid_glass_navigation_bar_test.dart`
  - `test/shared/navigation/` (2): `adaptive_navigation_scaffold_test.dart`, `lazy_indexed_stack_test.dart`
  - `test/shared/widgets/` (4): `grouped_load_state_banner_test.dart`, `loading_skeletons_test.dart`, `shared_accessibility_test.dart`, `swipe_action_reveal_test.dart`
  - `test/features/` (2): `feature_load_states_test.dart`, `screen_safety_test.dart`
  - `test/features/tickets/` (1): `ticket_activity_test.dart`
  - `test/student/` (2): `student_safety_test.dart`, `student_startup_test.dart`
  - `test/student/payments/` (3): `payments_models_test.dart`, `payments_safety_test.dart`, `receipt_pdf_service_test.dart`

**Interfaces:**
- Consumes: Final old-to-new `lib/` path map from Task 1
- Produces: Mirrored 38-file `test/` tree with updated `package:hostel_admin/...` imports and full passing test suite

- [ ] **Step 1: Move all 38 test files into their mirrored `test/` subdirectories**

Create mirrored `test/` subdirectories (`app`, `auth`, `admin`, `core/{theme,network,services,state}`, `shared/{glass,navigation,widgets}`, `features`, `features/tickets`, `student`, `student/payments`) and move all 38 test files (`git mv` for tracked, `Move-Item` for untracked). Verify 38 `.dart` files exist under `test/` and zero `.dart` files remain directly at `test/*.dart`.

- [ ] **Step 2: Rewrite all `package:hostel_admin/...` imports in all 38 test files**

Replace every `package:hostel_admin/<old-rel-path>` import across `test/` with `package:hostel_admin/<new-rel-path>` using the exact Task 1 mapping. Verify zero stale `package:hostel_admin/` imports fail to map to an existing `lib/` file.

- [ ] **Step 3: Format `lib/` & `test/` and run `.\tooling\verify.ps1 -SkipBuilds`**

Run: `dart format lib test; .\tooling\verify.ps1 -SkipBuilds`
Expected: `dart format --output=none --set-exit-if-changed lib test` passes with 0 changes, `flutter analyze --no-pub` prints `No issues found!`, and `flutter test` executes `+272 ~1: All tests passed!`.

---

### Task 3: Update `tmp/verification/` Preview Imports and `README.md` Project Map

**Files:**
- Modify: `tmp/verification/navbar_glass_20261101/fallback_ripple_preview_test.dart:8-11`
- Modify: `tmp/verification/navbar_glass_20261101/preview_test.dart:8-9`
- Modify: `tmp/verification/navbar_glass_20261101/ripple_shader_preview_test.dart:6`
- Modify: `tmp/verification/startup_splash_20261105/preview_test.dart:4`
- Modify: `README.md:136-154`

**Interfaces:**
- Consumes: Final `lib/` and `test/` layout from Tasks 1–2
- Produces: Consistent preview script imports and updated `README.md` Project map

- [ ] **Step 1: Update `package:hostel_admin/...` imports in all 4 `tmp/verification/` Dart scripts**

Update:
- `package:hostel_admin/shared/adaptive_navigation_scaffold.dart` → `package:hostel_admin/shared/navigation/adaptive_navigation_scaffold.dart`
- `package:hostel_admin/shared/liquid_glass_capture.dart` → `package:hostel_admin/shared/glass/liquid_glass_capture.dart`
- `package:hostel_admin/shared/liquid_glass_navigation_bar.dart` → `package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart`
- `package:hostel_admin/shared/animated_startup_splash.dart` → `package:hostel_admin/app/animated_startup_splash.dart`

Leave `analysis_options.yaml` untouched and verify every `package:hostel_admin/...` import across `tmp/verification/` resolves to an existing `lib/` file.

- [ ] **Step 2: Update `README.md` `### Project map` and check internal file links**

Update `README.md:138-154` so `lib/` (`main.dart`, `app/`, `auth/`, `core/`, `shared/`, `features/`, `admin/`, `student/`) and `test/` accurately reflect the reorganized codebase, and confirm all `[label](path)` relative file links in `README.md` point to valid paths.

---

### Task 4: Verify Architectural Acyclicity, Refresh Graphify & Run Full Verification

**Files:**
- Verify (read-only checks): All 89 files in `lib/`, all 38 files in `test/`, 4 files in `tmp/verification/`
- Update (generated): `graphify-out/` (via `graphify update .`)

**Interfaces:**
- Consumes: Complete reorganized repository from Tasks 1–3
- Produces: Verified acyclic layer graph, full passing `.\tooling\verify.ps1` build/test run, and up-to-date `graphify-out/`

- [ ] **Step 1: Run structural invariants & layer-acyclicity verification script**

Execute a PowerShell verification script checking:
1. Exactly 89 `.dart` files under `lib/` and 38 `.dart` files under `test/`, with zero `.dart` files left directly in `lib/shared/`, `lib/features/`, `lib/core/`, or `test/` root.
2. Every relative import in `lib/` and every `package:hostel_admin/` import in `test/` and `tmp/verification/` resolves to an existing file on disk.
3. Zero layer violations: `core/` has 0 imports outside `core/`; `shared/` has 0 imports outside `{core, shared}`; `features/` has 0 imports from `{app, auth, admin, student}`; `student/payments/` has 0 imports into parent `student/`; `app/` is imported solely by `lib/main.dart`.

Expected: Script prints `INVARIANT_CHECKS_PASSED` with 0 violations.

- [ ] **Step 2: Run full Windows verification suite (`.\tooling\verify.ps1`)**

Run: `.\tooling\verify.ps1`
Expected: `flutter clean`, `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --no-pub`, `flutter test` (`+272 ~1: All tests passed!`), Android debug APK, Web release (`Wasm dry run succeeded`), and Windows debug build all succeed with `Verification completed successfully.`.

- [ ] **Step 3: Refresh Graphify knowledge graph and confirm zero import cycles**

Run: `graphify update .; Select-String -Path graphify-out/GRAPH_REPORT.md -Pattern "## Import Cycles" -Context 0,3; git status -sb`
Expected: `graphify update .` succeeds cleanly, `GRAPH_REPORT.md` confirms `Import Cycles: None detected`, and `git status` reflects only clean file moves/renames, import updates, `README.md`, `tmp/verification/`, and `docs/superpowers/`.
