# Codebase File Arrangement Design (2026-12-13)

> [!NOTE]
> **Historical snapshot (2026-12-13):** File counts (`89` `lib/` files, `38` `test/` files) and retired artifacts (`liquid_glass_capture.dart`, `fallback_ripple_preview_test.dart`) reflect the initial 2026-12-13 reorganization prior to later screen decompositions and ripple shader retirement.

## Intent & Why
Sabari's Nest currently has 89 Dart files in `lib/` and 38 Dart files in `test/` where `lib/shared/` has become a 40-file flat catch-all (mixing startup/auth internals, core networking/state services, liquid-glass primitives, shared widgets, and feature-specific ticket files), `lib/features/` mixes mess and outpass files flatly, and `test/` holds all 38 test files in one flat directory. Reorganizing files into clean, responsibility-driven directories makes ownership obvious, enforces strict downward architectural dependencies, and prepares clean feature boundaries without disturbing working code.

## Goals
- Reorganize every Dart file in `lib/` (89 files) and `test/` (38 files) into clear, single-responsibility directories.
- Enforce **both file-level and directory/layer-level acyclicity**: `main.dart` → `{app, auth, admin, student, features, shared, core}`; `{app, auth, admin, student, features}` → `{shared, core}`; `shared` → `core`; and `core` has zero dependencies on any higher layer (`app`, `shared`, `features`, `auth`, `admin`, `student`), while `student/payments/` has zero upward imports to parent `student/`.
- Eliminate the flat 40-file `lib/shared/` catch-all and flat 38-file `test/` root.
- Update all `lib/`, `test/`, and `tmp/verification/` imports to match the new paths.
- Update `README.md` (`### Project map` and moved file links) and refresh `graphify-out/` via `graphify update .`.
- Pass full cross-platform verification (`.\tooling\verify.ps1`) plus explicit analysis of `tmp/verification/` (`flutter analyze --no-pub tmp/verification`).

## Non-Goals / Anti-Goals
- **No monolith decomposition / logic refactoring:** Do not split large screens (such as `room_matrix_screen.dart`, `student_tickets_screen.dart`, `student_outpass_screen.dart`, `rent_ledger_screen.dart`, `outpass_request_form.dart`, etc.) or alter runtime behavior, class/symbol names, or public APIs.
- **No `data/` / `domain/` / `ui/` global rewrite:** Preserve the existing `auth/`, `admin/`, `student/` (including `student/payments/`), and `features/` mental model.
- **No asset/shader/native moves:** Keep `assets/`, `shaders/`, `android/`, `ios/`, `macos/`, `windows/`, `linux/`, `web/`, `supabase/`, `tooling/`, `reports/`, `tmp/verification/` locations and ignored root logs (`flutter_01.log`, `flutter_02.log`) intact.
- **No git commits or dependency changes:** Leave git staging/committing to the user on top of existing uncommitted work on `main`.

## Constraints
- `lib/main.dart` must remain at `lib/main.dart` as the Flutter application entrypoint.
- Relative imports inside `lib/` and `package:hostel_admin/...` imports in `test/` and `tmp/verification/` must compile cleanly with `flutter analyze --no-pub` (0 issues), `flutter analyze --no-pub tmp/verification` (0 issues), and `dart format --output=none --set-exit-if-changed lib test` (0 changes).
- Asset (`assets/...`) and shader (`shaders/...`) paths in `pubspec.yaml` and Dart files remain unchanged.
- Verification on Windows must run via `.\tooling\verify.ps1` (handling the apostrophe in `Sabari's Nest`), and `flutter test` must discover all 38 tests recursively under `test/` subdirectories.

## Approaches Considered
1. **Approach A — Clean Directory & Ownership Reorganization (Chosen):** Reorganizes `lib/app/`, `lib/core/` (`theme/`, `network/`, `services/`, `state/`), `lib/shared/` (`glass/`, `navigation/`, `widgets/`, `utils/`), `lib/features/` (`mess/`, `outpass/`, `tickets/`), `lib/student/`, `lib/admin/`, `lib/auth/`, and mirrors the structure under `test/`. Zero logic churn and minimal risk over the existing uncommitted working tree.
2. **Approach B — Reorganization + Monolith Screen Splits (Rejected):** Extracting `repository`/`controller`/`widgets/` out of the 9 screens >1,200 lines alongside moving every file would multiply diff churn on top of uncommitted feature work and risk runtime regressions.
3. **Approach C — Full Top-Level `data/` + `domain/` + `ui/` Layered Rewrite (Rejected):** Breaks the already-modular `lib/student/payments/` structure and forces invasive rewrites across all 89 `lib/` files.

## Architectural Boundary Calls (Resolved for Strict Acyclicity)
- **`tab_activity_scope.dart` → `lib/core/state/` (Architect's call):** `RefreshCoordinator` (`lib/core/state/`) depends on `TabActivityScope.isActiveOf(context)`. Placing `tab_activity_scope.dart` in `lib/core/state/` instead of `lib/shared/navigation/` keeps `lib/core/` strictly free of upward imports into `lib/shared/`.
- **`student_read_cache.dart` → `lib/core/services/` (Architect's call):** Imported by both `main.dart` (before deferred `student_dashboard.dart` loads) and `lib/student/payments/payments_repository.dart`. Placing it in `lib/core/services/` keeps `lib/student/payments/` free of upward parent imports and keeps `main.dart`'s deferred boundary clean.
- **`account_role.dart` → `lib/core/services/` (Architect's call):** Imported by `main.dart`, `lib/auth/pending_approval_screen.dart`, and `lib/student/`. Placing it in `lib/core/services/` instead of `lib/app/` keeps `lib/app/` strictly top-level (imported only by `lib/main.dart`).

## Target Directory & File Mapping

### `lib/` (89 Dart files total)

1. **Entrypoint (1 file — unchanged)**
   - `lib/main.dart`

2. **`lib/app/` — Startup, bootstrap, session & write guards (6 files, moved from `lib/shared/`)**
   - `lib/app/account_write_guard.dart`
   - `lib/app/animated_startup_splash.dart`
   - `lib/app/auth_session_state.dart`
   - `lib/app/secure_auth_storage.dart`
   - `lib/app/startup_gate.dart`
   - `lib/app/theme_preferences.dart`

3. **`lib/auth/` — Authentication & approval screens (5 files — unchanged)**
   - `lib/auth/auth_fluid_background.dart`
   - `lib/auth/input_validation.dart`
   - `lib/auth/login_screen.dart`
   - `lib/auth/pending_approval_screen.dart`
   - `lib/auth/signup_screen.dart`

4. **`lib/core/` — Cross-cutting theme, motion, network, services & state (17 files)**
   - `lib/core/theme/` (2 files, moved from `lib/core/`):
     - `app_theme.dart`
     - `motion.dart`
   - `lib/core/network/` (7 files, moved from `lib/shared/`):
     - `app_connectivity.dart`
     - `app_error_handler.dart`
     - `app_failure.dart`
     - `external_uri.dart`
     - `transport_error.dart`
     - `transport_error_io.dart`
     - `transport_error_stub.dart`
   - `lib/core/services/` (4 files, moved from `lib/shared/`):
     - `account_role.dart`
     - `onesignal_manager.dart`
     - `student_read_cache.dart`
     - `time_service.dart`
   - `lib/core/state/` (4 files, moved from `lib/shared/`):
     - `admin_actions_bus.dart`
     - `load_state.dart`
     - `refresh_coordinator.dart`
     - `tab_activity_scope.dart`

5. **`lib/shared/` — Reusable UI components & domain formatting utilities (17 files, moved from `lib/shared/`)**
   - `lib/shared/glass/` (7 files):
     - `frosted_glass_card.dart`
     - `liquid_glass_backdrop.dart`
     - `liquid_glass_bubble.dart`
     - `liquid_glass_capture.dart`
     - `liquid_glass_navigation_bar.dart`
     - `liquid_glass_settings.dart`
     - `liquid_glass_surface.dart`
   - `lib/shared/navigation/` (2 files):
     - `adaptive_navigation_scaffold.dart`
     - `lazy_indexed_stack.dart`
   - `lib/shared/widgets/` (7 files):
     - `app_avatar.dart`
     - `app_state_widgets.dart`
     - `bouncing_button.dart`
     - `loading_skeletons.dart`
     - `page_content.dart`
     - `swipe_action_reveal.dart`
     - `theme_mode_slider.dart`
   - `lib/shared/utils/` (1 file):
     - `bed_number.dart`

6. **`lib/features/` — Cross-role domain features (11 files)**
   - `lib/features/mess/` (3 files, moved from `lib/features/`):
     - `meal_cutoff.dart`
     - `mess_management_screen.dart`
     - `mess_menu_card.dart`
   - `lib/features/outpass/` (6 files, moved from `lib/features/`):
     - `outpass_actions.dart`
     - `outpass_format.dart`
     - `outpass_history_card.dart`
     - `outpass_painters.dart`
     - `outpass_request_form.dart`
     - `student_outpass_screen.dart`
   - `lib/features/tickets/` (2 files, moved from `lib/shared/`):
     - `ticket_activity_panel.dart`
     - `ticket_activity_repository.dart`

7. **`lib/admin/` — Staff dashboard & operations (8 files — unchanged)**
   - `lib/admin/admin_approvals_screen.dart`
   - `lib/admin/admin_dashboard.dart`
   - `lib/admin/admin_ticket_detail_screen.dart`
   - `lib/admin/admin_tickets_screen.dart`
   - `lib/admin/manage_users_screen.dart`
   - `lib/admin/rent_ledger_screen.dart`
   - `lib/admin/room_matrix_screen.dart`
   - `lib/admin/tickets_repository.dart`

8. **`lib/student/` — Resident workspace & payments (24 files — unchanged)**
   - Existing `lib/student/` screens (7 files):
     - `student_dashboard.dart`, `student_home_screen.dart`, `student_payments_screen.dart`, `student_profile_screen.dart`, `student_room_screen.dart`, `student_ticket_detail_screen.dart`, `student_tickets_screen.dart`
   - Existing `lib/student/payments/` (17 files, including `widgets/`)

### `test/` (38 Dart files total — mirrored to `lib/`)
- `test/app/`: `account_write_guard_test.dart`, `auth_gate_test.dart`, `secure_auth_storage_test.dart`, `startup_gate_test.dart` (4)
- `test/auth/`: `auth_accessibility_test.dart` (1)
- `test/admin/`: `admin_auth_state_test.dart`, `admin_ticket_paging_test.dart`, `dashboard_refresh_notice_test.dart`, `tickets_repository_test.dart` (4)
- `test/core/theme/`: `motion_accessibility_test.dart`, `motion_test.dart` (2)
- `test/core/network/`: `external_uri_test.dart` (1)
- `test/core/services/`: `account_profile_test.dart`, `account_role_test.dart`, `student_read_cache_test.dart`, `time_service_test.dart` (4)
- `test/core/state/`: `admin_action_test.dart`, `app_states_test.dart`, `data_refresh_test.dart`, `refresh_coordinator_test.dart` (4)
- `test/shared/glass/`: `liquid_glass_bubble_test.dart`, `liquid_glass_fallback_test.dart`, `liquid_glass_material_test.dart`, `liquid_glass_navigation_bar_test.dart` (4)
- `test/shared/navigation/`: `adaptive_navigation_scaffold_test.dart`, `lazy_indexed_stack_test.dart` (2)
- `test/shared/widgets/`: `grouped_load_state_banner_test.dart`, `loading_skeletons_test.dart`, `shared_accessibility_test.dart`, `swipe_action_reveal_test.dart` (4)
- `test/features/`: `feature_load_states_test.dart`, `screen_safety_test.dart` (2)
- `test/features/tickets/`: `ticket_activity_test.dart` (1)
- `test/student/`: `student_safety_test.dart`, `student_startup_test.dart` (2)
- `test/student/payments/`: `payments_models_test.dart`, `payments_safety_test.dart`, `receipt_pdf_service_test.dart` (3)

### Tracking Scripts & Documentation
- Update `package:hostel_admin/...` imports in the 4 preview scripts under `tmp/verification/` (`navbar_glass_20261101/fallback_ripple_preview_test.dart`, `preview_test.dart`, `ripple_shader_preview_test.dart`, and `startup_splash_20261105/preview_test.dart`).
- Update `README.md` (`### Project map` section).

## What's Left to the Builder
- Choose move order (`lib/` directories, then `test/` directories, then `tmp/verification/` and `README.md`).
- Rewrite all relative imports in `lib/` and `package:hostel_admin/` imports in `test/` and `tmp/verification/`, preserving deferred imports (`admin_dashboard.dart`, `student_dashboard.dart`), conditional `dart:io` imports (`transport_error.dart`), and lint/format ordering.
- Verify zero stray files remain at `lib/shared/*.dart`, `lib/features/*.dart`, `lib/core/*.dart`, or `test/*.dart`.
- Run `.\tooling\verify.ps1`, `flutter analyze --no-pub tmp/verification`, and `graphify update .`.
