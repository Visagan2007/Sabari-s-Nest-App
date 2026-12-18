# Full Codebase Bug Fix, Performance Optimization & Hardening Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Resolve every verified bug, security/RLS gap, concurrency/lifecycle leak, shader warning, SQL/index deficiency, UI/layout/accessibility defect, tooling/native runner issue, and test-suite gap across all **377** tracked files in Sabari's Nest without breaking layer acyclicity or baseline checks.

**Architecture:** Execute bottom-up strictly along the repository's 8-layer dependency DAG (`supabase/` -> `core/` -> `shaders/` & `shared/` -> `app/` & `auth/` & `features/` -> `student/payments/` -> `student/` & `admin/` -> native runners/`web/` -> `tooling/`/`docs/`/`test/`). Fix authoritative database contracts and core primitives first so upper layers build on transactional RPCs, serialized auth/cache primitives, reactive/scoped theming, and bug-free realtime buses, then harden screens, decompose oversized monoliths cleanly, repair native/PWA runners and tooling scripts, eliminate flaky/skipped/false-positive tests, and backfill unit/widget coverage for all 24 currently untested `lib/` modules.

**Tech Stack:** Dart `^3.14.0` (`3.14.3`), Flutter `3.50.3`, Impeller/Skia GLSL shaders, Supabase (`supabase_flutter ^2.18.5`, `realtime_client 2.13.2`, PostgreSQL + RLS + `pg_cron`), PowerShell `5.1`, Android SDK 36 (`minSdk 24`), iOS `15.0` (SPM), macOS `12.0`, Linux GTK, Windows Win32 (`PerMonitorV2`), `graphify` (`0.9.97` CLI / `0.9.129` skill).

**Baseline Observed Before Execution (`HEAD fd591f4`):**
- `.\tooling\verify.ps1 -SkipBuilds` exits `0` (`flutter pub get` OK, `dart format --output=none --set-exit-if-changed lib test` -> `127 files (0 changed)`, `flutter analyze --no-pub` -> `No issues found!`, `flutter test` -> `+272 ~1: All tests passed!`).
- **2 shader warnings** emitted on compile/test (`shaders/liquid_glass.frag`, `shaders/liquid_glass_bubble.frag` — Flutter #190809).
- `flutter analyze --no-pub tmp/verification` exits `0` (static compile only; 2 tests inside `tmp/verification/` fail at runtime).
- `graphify update .` confirms 0 AST differences across 303 scanned files (`3,424` nodes, `4,833` edges, `207` communities).

---

## Global Constraints
- **Strict Layer Acyclicity (must remain 0 violations):**
  - `lib/main.dart` -> `{app, auth, admin, student, features, shared, core}`
  - `{app, auth, admin, student, features}` -> `{shared, core}` (`auth/` must never import `app/`, `student/`, `admin/`, or `features/`; `student/` and `admin/` must never cross-import; `features/` must not import `app/`, `auth/`, `student/`, or `admin/`)
  - `lib/student/payments/` -> `{core, shared, payments}` only (never parent `lib/student/*.dart`)
  - `lib/shared/` -> `{core, shared}` only
  - `lib/core/` -> Dart/Flutter/packages + `core/` only (no upward imports)
- **Database Contract Preservation:** Keep `SELECT` privileges for `authenticated` on all 4 summary views (`current_month_rent_summary`, `today_diner_summary`, `occupancy_summary`, `admin_active_outpasses`) required by [data_api_fresh_restore.sql](file:///C:/Users/Visagan/Desktop/Code/Sabari's%20Nest/supabase/tests/data_api_fresh_restore.sql#L74-L78), while shifting mutations to forward migrations + synced [combined_schema_backup.sql](file:///C:/Users/Visagan/Desktop/Code/Sabari's%20Nest/supabase/combined_schema_backup.sql).
- **Secrets & Safety:** Never commit real keys, keystore files, `config.json`, or bypass RLS/security checks. Preserve sanitized production logging (no PII in `reportAppError`).
- **Verification Discipline:** All Flutter/Dart verification on Windows runs through `.\tooling\verify.ps1` (handles the apostrophe in `Sabari's Nest`), and after modifying code files run `graphify update .`.
- **Plan Execution Rule:** Do NOT modify product/runtime files until the user approves this plan and selects an execution mode. Do not lump monolithic refactors together without regression tests guarding every extraction.

---

## Review Focus & Explicit Owner / Product Decisions Required Before Execution
Several findings involve product intent or store-release configuration rather than pure internal bug fixes. Confirm these choices before execution:
1. **`AdminDashboard` dead `Broadcast` tile (`lib/admin/admin_dashboard.dart:810-824`):** Currently `onTap: () {}`. **Recommended:** Remove/hide the tile until backed by a real Supabase announcement flow (Alternative: wire an admin announcement modal backed by `public.notifications` + push notification trigger).
2. **Ticket category taxonomy (`supabase/combined_schema_backup.sql:222-229` vs `student_tickets_screen.dart:52-75` vs `admin_tickets_screen.dart:68-78`):** Database seeds 6 categories (`Plumbing`, `Electrical`, `Wi-Fi`, `Cleaning`, `Food`, `Other`), whereas Flutter hardcodes `Internet/Wi-Fi`, `Housekeeping`, `Mess/Food`, plus unseeded `Furniture` and `Doors & Locks`, causing 11 dropdown duplicates and `category_id: NULL` writes in Student Tickets and 0-row filters in Admin Tickets. **Recommended:** Add a migration seeding `Furniture` and `Doors & Locks`, standardize canonical names across DB + Flutter, and fetch dynamically in both Student and Admin screens (eliminating non-UUID fake fallbacks).
3. **Dead ripple shader pipeline (`shaders/liquid_glass_ripple.frag`, `LiquidGlassRippleBackdrop` in `liquid_glass_capture.dart:56-141`, `captureBackdrop` in `liquid_glass_navigation_bar.dart:12,44`, `adaptive_navigation_scaffold.dart:42-89`, and broken `tmp/verification/navbar_glass_20261101/fallback_ripple_preview_test.dart`):** Currently uncalled in production while still compiled/bundled in `pubspec.yaml:45`. **Recommended:** Remove dead ripple-capture scaffolding and shader from production bundle + retire/update the preview test (Alternative: fix and wire Skia ripple capture intentionally).
4. **Tab retention on back navigation (`student_dashboard.dart:247`, `student_tickets_screen.dart:1871`, `admin_dashboard.dart:523,832`, `admin_tickets_screen.dart:479`):** Currently closing Profile or Detail screens forces `_returnHome()` to tab `0`, wiping user context. **Recommended:** Preserve the active tab on back-navigation; only return to Home via `PopScope` or explicit post-resolution intent.
5. **Pre-release identity & banking placeholders (requires owner production values):**
   - Banking/UPI placeholders in [payment_config.dart](file:///C:/Users/Visagan/Desktop/Code/Sabari's%20Nest/lib/student/payments/payment_config.dart#L4-L21) (`sabarinest@hdfcbank`, `HDFC0001234`, `NEST<room>A9840`) carry `TODO(owner)` and `merchantCode = null`.
   - Placeholder bundle/app IDs (`com.example.hostel_admin` / `com.example.hostelAdmin` / `com.example`) in `android/`, `ios/`, `macos/`, `linux/`, `windows/` — changing these alters signing/keystore/OneSignal/store identities, so keep explicit sign-off separate from internal bug fixes.
   - `assets/images/logo.png` and `startup_logo.png` crest artwork spells `"LADIE'S HOSTEL"` (artwork raster decision by owner).
6. **Repository policy conflict on `graphify-out/`:** [`.gitignore`](file:///C:/Users/Visagan/Desktop/Code/Sabari's%20Nest/.gitignore#L139) ignores `graphify-out/`, making [`.gitattributes`](file:///C:/Users/Visagan/Desktop/Code/Sabari's%20Nest/.gitattributes#L1) (`graphify-out/graph.json merge=graphify`) dead and contradicting [`AGENTS.md`](file:///C:/Users/Visagan/Desktop/Code/Sabari's%20Nest/AGENTS.md#L13). **Recommended:** Either update `AGENTS.md` / `.gitattributes` to reflect local gitignored `graphify-out/`, or explicitly track `graphify-out/graph.json`.

---

## Phase 1 — Database Schema, RLS, Indexes, Triggers & Backend Tests (`supabase/`)

### Task 1: Fix Supabase Schema, RLS Policies, Transactional Bed RPCs, Indexes & `pg_cron`
**Files:**
- Create: `supabase/migrations/20261214000000_audit_hardening_and_bed_rpcs.sql`
- Modify: `supabase/combined_schema_backup.sql` (1091 lines — keep idempotent fresh-restore parity)

- [ ] **Step 1: Fix `pg_cron` fresh-restore failure (`combined_schema_backup.sql:1077-1088` + new migration)**
  Wrap `PERFORM cron.unschedule('expire-due-outpasses');` in an inner `IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'expire-due-outpasses')` / inner `BEGIN ... EXCEPTION WHEN OTHERS THEN NULL; END;` block before calling `cron.schedule('expire-due-outpasses', '*/15 * * * *', 'SELECT public.expire_all_due_outpasses();')` so fresh databases actually register the 15-minute expiry job instead of aborting into the outer `EXCEPTION`.

- [ ] **Step 2: Add atomic bed-management RPCs & `beds` integrity triggers (`combined_schema_backup.sql:82-90, 884, 1009` + new migration)**
  - Grant `SELECT` only (keep `beds` table direct client updates disabled or add staff-only RLS), and create `SECURITY DEFINER SET search_path = ''` RPCs restricted to `private.is_staff()` via `REVOKE ALL FROM PUBLIC, anon` + `GRANT EXECUTE ... TO authenticated, service_role`:
    1. `public.assign_bed(p_resident_id uuid, p_room_number text, p_bed_identifier text)` — locks target resident row in `profiles` (`FOR UPDATE`), verifies resident role & approved status & currently unassigned (`room_no`/`bed_no` empty/null or explicit guard), locks matching `(rooms, beds)` row (`FOR UPDATE`), checks bed unoccupied (`is_occupied = false` / `resident_id IS NULL`), updates `profiles` (`room_no`, `bed_no`) and `beds` (`is_occupied = true`, `resident_id = p_resident_id`) in one transaction.
    2. `public.vacate_bed(p_resident_id uuid, p_expected_room text, p_expected_bed text)` — locks `profiles` & matching `beds` row (`FOR UPDATE`), verifies expected `(room_no, bed_no)` matches (preventing blind overwrite races), sets `profiles.(room_no, bed_no) = NULL`, and clears `beds.(is_occupied = false, resident_id = NULL)`.
    3. `public.transfer_bed(p_resident_id uuid, p_from_room text, p_from_bed text, p_to_room text, p_to_bed text)` — locks old and new `beds` rows in deterministic UUID order (deadlock prevention) plus `profiles` row, validates source occupancy and destination vacancy, and updates `profiles` + both `beds` rows atomically.
  - Add `ON DELETE` cleanup trigger on `profiles` / `beds` (or update `delete_user_by_id`) so deleting a resident resets `is_occupied = false` and `resident_id = NULL` on any assigned bed rather than leaving `ON DELETE SET NULL` orphan `is_occupied = true` rows.

- [ ] **Step 3: Tighten security privileges, RLS policies, and resident approval enforcement**
  - Add `REVOKE ALL ON FUNCTION public.generate_monthly_rent() FROM PUBLIC, anon; GRANT EXECUTE ON FUNCTION public.generate_monthly_rent() TO authenticated, service_role;` (`combined_schema_backup.sql:639-641`).
  - Gate resident writes/reads on approved profiles (`EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = (SELECT auth.uid()) AND p.is_approved = true)` or `private.is_approved_resident()`): update `outpasses_insert` (`L898`), `tickets_insert` (`L928`), `complaints_insert` (`L915`), `mess_insert` / `mess_delete` (`L963-967`), `notifications_*` (`L970-977`), and `public.get_my_roommates()` (`L444-456`, also fixing case-insensitive room match `lower(trim(p.room_no)) = lower(trim(me.room_no))` and adding `trim(me.room_no) <> ''`).
  - Fix `private.guard_resident_ticket_update()` (`L655-665`): reject resident updates unless `lower(OLD.status) = 'open' AND NEW.status = 'Closed'`.
  - Split `multiple_permissive_policies` (`L888-892`, `L895-909`): replace `rent_staff_write` `FOR ALL` with explicit `FOR INSERT`, `FOR UPDATE`, `FOR DELETE` policies; replace `outpasses_staff` `FOR ALL` with explicit `FOR INSERT`, `FOR UPDATE` (`with check` / `using`), `FOR DELETE` staff policies.
  - Enforce `profiles.is_approved BOOLEAN NOT NULL DEFAULT false` (`L70`, plus backfill before `SET NOT NULL` in migration) and explicitly set `is_approved` in `handle_new_user()` (`L391-400`); add migration note in header (`L4-18`).

- [ ] **Step 4: Fix SQL normalization, constraints, triggers, seed categories & performance indexes**
  - Update `profiles_canonical_room_bed_unique` (`L286-292`) with partial predicate `WHERE room_no IS NOT NULL AND bed_no IS NOT NULL AND trim(room_no) <> '' AND trim(bed_no) <> ''` (and canonicalize numeric aliases if desired alongside client normalization).
  - Fix `public.count_pending_outpasses()` (`L786-792`): `WHERE lower(status) = 'pending' AND return_time > now()`.
  - Add missing `CHECK` constraints (`profiles.role IN ('student','professional','admin','warden','staff')`, `profiles.security_deposit >= 0`, `outpasses.return_time > outpasses.departure_time`, `outpasses` `lower(status)` allowlist, `complaints` `status`/`priority` allowlists, non-negative `room_rent`/`mess_charges` in `audit_rent_nonnegative`), add `BEFORE UPDATE` `updated_at` trigger on `outpasses`, fix `(SELECT auth.uid())` inside `get_my_payment_summary()` (`L569, L580`), fix stale `@supabase-linter-ignore` comments (`L384, L444, L598, L636`), remove unused `uuid-ossp` extension (`L26`), fix L2 UTF-8 mojibake.
  - Seed missing ticket categories (`'Furniture'`, `'Doors & Locks'`) and canonicalize category naming (aligned with Task 13 & Task 14).
  - Add 8 missing FK indexes (`beds(resident_id)`, `outpasses(approved_by)`, `complaints(assigned_to)`, `tickets(category_id)`, `tickets(assigned_to)`, `ticket_comments(user_id)`, `ticket_activity(actor_id)`, `notifications(user_id)`), add hot-path indexes (`idx_profiles_pending_approvals ON public.profiles(is_approved) WHERE is_approved = false`, `idx_profiles_role ON public.profiles(role)`, `idx_outpasses_active_due ON public.outpasses(return_time) WHERE lower(status) IN ('approved', 'pending')`, `idx_tickets_created_id_desc ON public.tickets(created_at DESC, id DESC)`, `idx_tickets_lower_status ON public.tickets(lower(status))`, `idx_rent_ledger_resident_created_desc ON public.rent_ledger(resident_id, created_at DESC, id DESC)`), and drop 3 redundant prefix/duplicate indexes (`idx_outpasses_student_id`, `mess_opt_ins_date_idx`, `idx_rent_ledger_resident_month`).
  - Explicitly verify all 4 summary views (`L798-841`) retain `WITH (security_invoker = true)` and `GRANT SELECT ... TO authenticated`.

### Task 2: Fix Supabase Config, Prior Migration & SQL Test Suite
**Files:**
- Modify: `supabase/config.toml` (415 lines)
- Modify: `supabase/migrations/20261016000000_add_resident_approval.sql` (55 lines)
- Modify: `supabase/tests/audit_fixture.sql` (432 lines), `supabase/tests/audit_regression.sql` (157 lines), `supabase/tests/data_api_fresh_restore.sql` (102 lines), `supabase/tests/resident_approval_migration.sql` (61 lines)
- Verified Clean: `supabase/.gitignore` (8 lines)

- [ ] **Step 1:** Update `supabase/config.toml`: either add an idempotent `supabase/seed.sql` (dev fixtures matching seeded categories/rooms) or disable `db.seed.enabled` (`L67-70`) so `supabase db reset` does not error on missing `./seed.sql`; document baseline schema workflow relative to `supabase/migrations/` and harden remote-push password warning notes (`L181-184, L225`).
- [ ] **Step 2:** Update `supabase/migrations/20261016000000_add_resident_approval.sql`: ensure backfill runs before `SET NOT NULL` (`L11-21`) and add `REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;` (`L29-55`).
- [ ] **Step 3:** Repair `supabase/tests/audit_fixture.sql`: add `CREATE TABLE IF NOT EXISTS storage.buckets` before `combined_schema_backup.sql` inserts (`L214`), include `profiles.is_approved` in baseline fixture (`L14-28`), and remove legacy collision patterns (`mess_opt_ins` dup unique constraint).
- [ ] **Step 4:** Expand `supabase/tests/audit_regression.sql`, `data_api_fresh_restore.sql`, and `resident_approval_migration.sql`:
  - Fix stale header (`audit_regression.sql:1`); add assertions for unapproved resident write denial, closing non-`Open` tickets failing with `42501`, `assign_bed`/`vacate_bed`/`transfer_bed` atomicity & `delete_user_by_id` bed cleanup, and `pg_cron` schedule registration.
  - Extend `data_api_fresh_restore.sql` (`L36-64`) to assert `anon` has no `SELECT` on views (`relkind = 'v'`), `authenticated` has `SELECT` only (no write privileges) on the 4 summary views (preserving `L74-78` contract), and `PUBLIC`/`anon` lack `EXECUTE` on `generate_monthly_rent()`.
  - Extend `resident_approval_migration.sql` to assert `idx_profiles_pending_approvals` exists and already-approved residents stay approved after idempotent re-run.
- [ ] **Step 5:** Verify locally against clean Postgres / Supabase CLI (`supabase db reset` + `psql -f` all 4 test files — report exact results).

---

## Phase 2 — Core Infrastructure, Network, Services, State & Theme (`lib/core/`)

### Task 3: Fix Core Network & Service Layer Bugs and Leaks
**Files:**
- Modify: `lib/core/network/app_connectivity.dart` (195 lines)
- Modify: `lib/core/network/app_error_handler.dart` (17 lines)
- Modify: `lib/core/network/app_failure.dart` (261 lines)
- Modify: `lib/core/network/transport_error_io.dart` (3 lines)
- Modify: `lib/core/services/account_role.dart` (112 lines)
- Modify: `lib/core/services/onesignal_manager.dart` (115 lines)
- Modify: `lib/core/services/student_read_cache.dart` (139 lines)
- Modify: `lib/core/services/time_service.dart` (118 lines)
- Verified Clean: `lib/core/network/external_uri.dart` (16 lines), `lib/core/network/transport_error.dart` (2 lines), `lib/core/network/transport_error_stub.dart` (1 line)

- [ ] **Step 1: Fix `AppConnectivity` recheck queueing & lifecycle (`app_connectivity.dart:49-64, 118-139`)**
  Clear `_inFlight` inside `try/finally` before notifying listeners, queue one follow-up `_recheckQueued` read if `recheck()` (e.g. on `AppLifecycleState.resumed`) arrives while an older platform check is in flight, and only invoke `_connection.start()` from `ConnectivityStatusHost` when `_ownsConnection` is `true` (or guard disposal).
- [ ] **Step 2: Chain `FlutterError.onError` & preserve debug stacks (`app_error_handler.dart:4-17`)**
  Capture prior `FlutterError.onError` and invoke it in `kDebugMode` after redacted logging (`reportAppError`); include sanitized runtime diagnostics without PII; avoid blindly swallowing release errors if crash telemetry is wired.
- [ ] **Step 3: Fix `AppFailure.from` HTTP/code gaps & IO transport matching (`app_failure.dart:78-87, 127-163, 220-258`; `transport_error_io.dart:3`)**
  Map `AuthException` with `statusCode == '401'` to `FailureKind.sessionExpired`, handle `StorageException` `429` (`TooManyRequests` / `rateLimit`), restrict `AuthRetryableFetchException` connection classification to `error.statusCode == null` (handling `'408'`/`'429'`), cache `int.tryParse(error.code ?? '')` once, map Postgres `57014` (`statement_timeout`), and expand `isSocketFailure` in `transport_error_io.dart` to `error is SocketException || error is TlsException || error is HttpException`.
- [ ] **Step 4: Harden `AccountProfile` & fallback timeout budget (`account_role.dart:41-98`)**
  Track elapsed `Stopwatch` in `loadAccountProfile` so the `42703` fallback query receives remaining `timeout` (throwing `TimeoutException` if exhausted), validate non-empty `userId` matching `profile['id']`, and pass an explicit `defaultApproved` only on legacy `42703` fallback so partial payloads fail closed (`isApproved = false`).
- [ ] **Step 5: Fix `OneSignalManager` init/auth race, unguarded try/catch & Settings hijack (`onesignal_manager.dart:37-114`)**
  Store desired identity state (`_hasDesiredIdentity` + `_desiredExternalId`) if `login()`/`logout()` is called before `_isInitialized` completes so `AuthGate`'s logout/login decisions are never overwritten by stale `currentUser` after `OneSignal.initialize()`; wrap lines 47-63 inside `try/catch` (setting `_isInitialized = true` only on full setup); change `requestPermission` default to `fallbackToSettings: false` for cold launch (requiring explicit `fallbackToSettings: true` only on manual user action); await pending `_initialization` when `requestPermission` is called early.
- [ ] **Step 6: Isolate `StudentReadCache` Android Keystore namespace & serialize reads/timeouts (`student_read_cache.dart:26-138`)**
  Pass `aOptions: AndroidOptions(storageNamespace: 'student_read_cache')` (`flutter_secure_storage 11.2.0`) so cache `resetOnError` can never erase `SecureAuthStorage` Supabase auth tokens; add timeout protection inside `_mutate` so native keychain hangs cannot permanently wedge `_writes[slot]`; serialize or supersede concurrent `read()` vs queued writes; reject empty `iss`/`sub` in `scopeFor`; delete corrupt JSON entries cleanly in `remove()`.
- [ ] **Step 7: Fix `TimeService` sleep drift, failed init caching & clock-jump corruption (`time_service.dart:17-100`)**
  Replace paused-during-sleep `_elapsed`-only extrapolation with wall-clock bounds check + re-sync trigger (`resync()` on `AppLifecycleState.resumed` / connectivity restore); clear `_initialization = null` on failed `_sync()` so retries recover; store offset + timestamp in one JSON pref and discard stale cached offsets across large wall-clock jumps; parse HTTP `Date` fallback when `worldtimeapi.org` fails and handle timezone-less date strings safely in `parseIst`.
- [ ] **Step 8: Write TDD unit tests for `time_service_test.dart`, `onesignal_manager_test.dart`, `account_profile_test.dart`, `student_read_cache_test.dart`, `app_states_test.dart`**, then run targeted tests via `.\tooling\verify.ps1 -SkipBuilds`.

### Task 4: Fix Core State Buses, Theme Contrasts & Motion Primitives
**Files:**
- Modify: `lib/core/state/admin_actions_bus.dart` (156 lines)
- Modify: `lib/core/state/load_state.dart` (141 lines)
- Modify: `lib/core/state/refresh_coordinator.dart` (130 lines)
- Modify: `lib/core/theme/app_theme.dart` (166 lines)
- Modify: `lib/core/theme/motion.dart` (984 lines)
- Verified Clean: `lib/core/state/tab_activity_scope.dart` (21 lines)

- [ ] **Step 1: Fix `AdminActionsBus` crash on `const {}`, dead-channel rejoin & same-client delivery (`admin_actions_bus.dart:24-35, 79-145`)**
  Clone payload (`Map<String, dynamic>.of(payload)`) before calling `channel.sendBroadcastMessage(...)` (preventing `UnsupportedError: Cannot modify unmodifiable map` in `realtime_client-2.13.2/lib/src/realtime_channel.dart:792`); coalesce concurrent `_join()` calls and clear `_channel`/`_subscribeCompleter` + schedule rejoin on `RealtimeSubscribeStatus.closed`; configure `RealtimeChannelConfig(self: true)` (or emit confirmed local broadcasts onto `_controller` with optional `@visibleForTesting` `SupabaseClient` injection); check returned `ChannelResponse` (`!= ChannelResponse.ok`) and report errors via `reportAppError`; emit/notify reconnect recovery.
- [ ] **Step 2: Fix `LoadStateController` timer cleanup & `RefreshCoordinator` timer starvation (`load_state.dart:102-117`; `refresh_coordinator.dart:34-70, 88-123`)**
  Cancel & clear `_staleTimer` unconditionally at the top of `LoadStateController.fail()` and reset `_wasEmpty = false` when clearing `_hasLoaded`; in `RefreshCoordinator.setActive()`, only call `schedule()` when `_dirty` and `!(_timer?.isActive ?? false)` (preventing `didChangeDependencies` storms from resetting the 300ms timer continuously), clear `_timer = null` after cancel, and track `paused`/`hidden`/`detached` for `_dirty = true` without triggering redundant full refetches on brief `inactive` interruptions.
- [ ] **Step 3: Fix `AppTheme` dark-mode contrast, elevation hierarchy & scoped `ThemeExtension` support (`app_theme.dart:19-65, 99-166`)**
  Lighten dark `statusDanger` (e.g. `#F28B82`) and `ink300` so `statusDanger` on `pink100` and secondary text on `cardColor` exceed `4.5:1` WCAG AA contrast; differentiate dark `surface0`, `surfaceContainer`, `surface50`, `surface100`, `cardColor`; align `ThemeData.colorScheme` tokens (`surfaceContainerLowest`, `onSurfaceVariant`); introduce `ThemeExtension<AppPalette>` attached to `buildAppTheme` so context-driven subtrees animate smoothly with `AnimatedTheme` while preserving safe fallback access until static `ThemeColors` call sites migrate incrementally; guard `WidgetsBinding` top-level access (`L100`) so pure Dart tests don't throw before binding init.
- [ ] **Step 4: Fix `motion.dart` Reduced Motion route durations, live-toggle keys, dialog context & hover/height leaks (`motion.dart:26-32, 222-253, 276-313, 322-504, 572-664, 773-884, 959-980`)**
  - Update `MotionPageRoute` (`L368-395`) to query `AppMotion.reducedOf(navigator!.context)` so `transitionDuration` and `reverseTransitionDuration` become `Duration.zero` under Reduced Motion (stopping 450-500ms stale overlays), and remove double-easing `CurveTween` wrapper on `SharedAxisTransition` (`L356-358`).
  - Preserve inner subtree identity (`GlobalKey` / key stability) across live Reduced Motion flips in `MotionSwitcher` & `MotionSize`, add `key: old.key` on outer `IgnorePointer` in `MotionSwitcher.layoutBuilder` (`L227`), and schedule `_MotionFocusBlock` unfocus from `initState`/`didChangeDependencies` (only when focused) instead of `build()`.
  - Wrap `showMotionDialog` builder with caller `Directionality` and `MediaQuery` (`L488`), avoid constructor-context subscription in `MotionDialogRoute`, implement `didUpdateWidget` in `_MotionDialogTransitionState`.
  - Reset `_hovered = false` in `MotionPress.didChangeDependencies`/`didUpdateWidget` when settling to 0, guard `_settle()` with `TickerMode.valuesOf(context).enabled`, and check `IconButton.onLongPress != null`.
  - Prune removed keys from `MotionSliverList._heights` when `_listKey.currentState == null` (`L809-814`) and assert unique keys in debug mode.
  - Remove redundant `save`/`clipRect`/`restore` in `_ShimmerPainter.paint` and support brightness-aware shimmer highlight so skeletons are visible in light mode.
- [ ] **Step 5: Add unit tests for `AdminActionsBus` (`admin_action_test.dart`), `MotionPress`/`MotionDialogRoute`/`MotionSliverList` (`motion_test.dart`, `motion_accessibility_test.dart`), and `ThemeColors`/`AppPalette` contrast**, then run tests.

---

## Phase 3 — Shaders, Liquid Glass Pipeline & Shared UI (`shaders/`, `lib/shared/`)

### Task 5: Fix Shader Compiler Warnings, Coordinate Math & Glass Pipeline
**Files:**
- Modify: `shaders/liquid_glass.frag` (161 lines), `shaders/liquid_glass_bubble.frag` (70 lines)
- Modify or Retire: `shaders/liquid_glass_ripple.frag` (89 lines)
- Modify: `lib/shared/glass/liquid_glass_settings.dart` (41 lines)
- Modify: `lib/shared/glass/liquid_glass_surface.dart` (346 lines)
- Modify: `lib/shared/glass/liquid_glass_capture.dart` (141 lines)
- Modify: `lib/shared/glass/liquid_glass_backdrop.dart` (215 lines)
- Modify: `lib/shared/glass/liquid_glass_bubble.dart` (188 lines)
- Modify: `lib/shared/glass/liquid_glass_navigation_bar.dart` (612 lines)
- Modify: `lib/shared/glass/frosted_glass_card.dart` (125 lines)

- [ ] **Step 1: Eliminate Flutter #190809 shader compiler warnings & NaN/perf bugs (`shaders/*.frag`)**
  - In `shaders/liquid_glass.frag` (`L60, L77, L107-161`) and `shaders/liquid_glass_bubble.frag` (`L49-70`), replace early `return;` statements inside `main()` with structured `if (...) { ... } else { ... }` blocks so `main()` has a single exit path (0 `impellerc` warnings!). Clamp `max(uTextureSize, vec2(1.0))` and `max(size, vec2(1.0))` in `liquid_glass.frag`.
  - Per Decision 3: either remove `shaders/liquid_glass_ripple.frag` from `pubspec.yaml:45` and delete unused `LiquidGlassRippleBackdrop`/`captureBackdrop`, or skip `frostedCapture()` 9-tap sampling when `coverage <= 0.0` in `liquid_glass_ripple.frag`.
- [ ] **Step 2: Fix `LiquidGlassSettings`, `LiquidGlassSurface`, `LiquidGlassBackdrop`, `LiquidGlassBubble` & `FrostedGlassCard`**
  - Implement value `operator ==` and `hashCode` in `LiquidGlassSettings` (`liquid_glass_settings.dart:8-41`) and `LiquidGlassRipple`.
  - In `RenderLiquidGlassBackdrop` (`liquid_glass_backdrop.dart:112-206`): implement early-return diff check in `update()` (matching `RenderLiquidGlassBubbleBackdrop`), assert `destinationCount >= 1` / `pixelRatio > 0` / `ui.ImageFilter.isShaderFilterSupported`, compute physical bounds via `MatrixUtils.transformRect(getTransformTo(null), Offset.zero & size)` scaled by `_pixelRatio` (also tracking transform changes in `RenderLiquidGlassBubbleBackdrop` at `L134-181`), set uniforms directly without allocating `List<double>`, and cache blur `ImageFilter`.
  - In `LiquidGlassBubbleBackdrop` (`liquid_glass_bubble.dart:62-81`): handle unbounded `constraints`, avoid stateful reparenting across `refraction` toggles, and apply frosted/clip fallback on Skia matching `LiquidGlassSelectionLens` (`liquid_glass_surface.dart:5-62` — wire `frosted` treatment and fix `_GlassBevelPainter` high-contrast dark color at `L223`).
  - In `FrostedGlassCard` (`frosted_glass_card.dart:48-120`): validate `blur >= 0` & `borderRadius >= 0`, gate `BackdropFilter` on `useBlur && blur > 0 && clipBehavior != Clip.none && (effectiveColor == null || effectiveColor.a < 1.0)`, and read brightness from `Theme.of(context)`.
- [ ] **Step 3: Fix `LiquidGlassNavigationBar` semantics, RTL motion, drag lock & allocations (`liquid_glass_navigation_bar.dart:171-605`)**
  - `_GlassTab.build` (`L541-553`): keep `Semantics(container: true, selected: widget.selected, inMutuallyExclusiveGroup: true, button: true, label: ...)` while preserving `InkWell`'s `FocusableActionDetector` focus & enabled state (move `ExcludeSemantics` onto visual `Icon`/`Text` inside `InkWell`, pass `isDark` from parent).
  - Flip `_selection.velocity` sign for `rtl` at `L480`: `((rtl ? -1 : 1) * _selection.velocity * 0.14).clamp(-1.0, 1.0)`.
  - Call `_releaseDragGlass()` cleanly in `_finishDrag(cancelled: true)` even when `_dragFraction == null`, reset `_dragAllowed = false` on pointer up (`L294`), and track active pointer ID for multi-touch safety.
  - Guard `_gestureKey.currentContext?.findRenderObject()` (`L171, 185, 190`), cache `Listenable.merge` as a `State` field (`L300`), omit `BackdropFilter(sigma: 0)` when `drag == 1.0` (`L431`), remove or wire dead `captureBackdrop` (`L12, 44`), and fix text-scale label truncation (`L590-591`) / `Positioned` `height - 10` (`L460`).
- [ ] **Step 4: If retaining `LiquidGlassCaptureBoundary`, add `!debugNeedsPaint` & clamped bounds assertions (`liquid_glass_capture.dart:21-54`)**, and update `test/shared/glass/*` (including real `LiquidGlassBubbleBackdrop` widget tests + zero shader compiler warnings in `verify.ps1`).

### Task 6: Fix Shared Navigation & Shared Widgets
**Files:**
- Modify: `lib/shared/navigation/adaptive_navigation_scaffold.dart` (208 lines)
- Modify: `lib/shared/navigation/lazy_indexed_stack.dart` (95 lines)
- Modify: `lib/shared/widgets/app_avatar.dart` (63 lines)
- Modify: `lib/shared/widgets/app_state_widgets.dart` (657 lines)
- Modify: `lib/shared/widgets/bouncing_button.dart` (58 lines)
- Modify: `lib/shared/widgets/loading_skeletons.dart` (197 lines)
- Modify: `lib/shared/widgets/swipe_action_reveal.dart` (118 lines)
- Modify: `lib/shared/widgets/theme_mode_slider.dart` (458 lines)
- Modify (Optional Enhancement): `lib/shared/utils/bed_number.dart` (22 lines — normalize leading zeros `'01'` -> `'1'` if desired across callers, or normalize integers explicitly in `student_room_screen.dart` & `room_matrix_screen.dart` while keeping `bed_number_test` unit contracts)
- Verified Clean: `lib/shared/widgets/page_content.dart` (18 lines)

- [ ] **Step 1: Fix `AdaptiveNavigationScaffold` & `LazyIndexedStack` RTL, safe-area & focus bugs**
  - `adaptive_navigation_scaffold.dart:155-161`: switch `Border(right: ...)` to `BorderDirectional(end: ...)` and compute `SafeArea(left: !isRtl, right: isRtl)`; guard `_scrollToTop` against `pixels == minScrollExtent`; scale `minExtendedWidth` with `textScaler`; clean up unused `_captureBackdrop` if removed in Task 5.
  - `lazy_indexed_stack.dart:22-78`: multiply slide `Offset` by `rtl ? -1 : 1` (`L65`), release focus cleanly on inactive tab switch (per-tab `FocusScopeNode` or `primaryFocus?.unfocus()` on active index change), and prune stale `_visited`/`_visible` indices when `widget.children.length` shrinks.
- [ ] **Step 2: Fix `AppAvatar`, `AppStateWidgets` & `BouncingButton` semantics and rebuild side effects**
  - `app_avatar.dart:42-61`: add optional `String? semanticLabel`, avoid leaking `"?"`/`"S"` initials redundantly when an image is loaded or when wrapped with adjacent label, and wrap fallback `Text` in `FittedBox(fit: BoxFit.scaleDown)`.
  - `app_state_widgets.dart:270-271, 376, 454-459, 564-575`: make `AppFailureView` trigger `onSessionExpired` once per failure transition (not every `build()`), make `GroupedLoadStateBanner` cache `Listenable.merge(states)` in `State`, add `semanticsLabel` on `_GuardedButton`'s busy spinner, remove redundant nested `AnimatedBuilder` / empty `Align` in `LoadStateBanner`, and add spacing (`height: 8`) in `NotificationPermissionNotice`.
  - `bouncing_button.dart:21-56`: avoid unconditional `MergeSemantics` collapsing independent child actions (or offer explicit `semanticLabel` / `excludeSemantics` mode so cards with inner buttons don't wrap in outer `BouncingButton`), add visible keyboard focus ring (`onShowFocusHighlight`), enforce `minWidth: 48, minHeight: 48` touch targets (where compact variants allow or opt-in cleanly), and replace dummy `onTapDown`/`onTapUp`/`onTapCancel` with `onTap`.
- [ ] **Step 3: Fix `LoadingSkeletons`, `SwipeActionReveal` & `ThemeModeSlider`**
  - `loading_skeletons.dart:24, 118, 147, 174, 192`: floor card width / subtract `0.5px` epsilon in `_cards` to prevent float-rounding 3-col wrap and guard `!constraints.hasBoundedWidth`, use `AlignmentDirectional.centerStart`, and hoist `Theme.of(context)` lookups.
  - `swipe_action_reveal.dart:28, 63-112`: set `TextButton` `foregroundColor: colorScheme.onPrimaryContainer` for contrast, handle text scaling inside action extent, hide `ColoredBox` when `_distance == 0 && !_open`, unfocus button on close, add `CustomSemanticsAction`, and drive drag offset via `AnimationController` + `AnimatedBuilder(child: widget.child)` instead of calling `setState` on every drag pixel.
  - `theme_mode_slider.dart:91-94, 118, 169-223, 361-457`: use `AlignmentDirectional(alignX, 0.0)` for RTL correctness, add `Semantics(selected: isSelected, inMutuallyExclusiveGroup: true, button: true)` on segments + `ExcludeSemantics` on redundant badge, add RTL-aware horizontal drag support, derive dark foreground contrast on dark-mode pill from brightness rather than static `ThemeColors.isDark`, enforce `widget.onModeChanged != null`, raise min height to `48dp`, and remove dead `AnimatedOpacity(opacity: 1)`.
- [ ] **Step 4: Add dedicated unit/widget tests for `app_avatar_test.dart`, `page_content_test.dart`, `theme_mode_slider_test.dart`, plus update existing `test/shared/` suites and run verify.**

---

## Phase 4 — App Entry, Auth & Reusable Features (`lib/main.dart`, `lib/app/`, `lib/auth/`, `lib/features/`)

### Task 7: Fix `lib/main.dart` & `lib/app/` Startup, Session Recovery, Write Guard & Storage Serialization
**Files:**
- Modify: `lib/main.dart` (606 lines)
- Modify: `lib/app/account_write_guard.dart` (120 lines)
- Modify: `lib/app/animated_startup_splash.dart` (338 lines)
- Modify: `lib/app/auth_session_state.dart` (54 lines)
- Modify: `lib/app/secure_auth_storage.dart` (109 lines)
- Modify: `lib/app/startup_gate.dart` (163 lines)
- Modify: `lib/app/theme_preferences.dart` (37 lines)

- [ ] **Step 1: Fix `lib/main.dart` sticky session recovery, `PendingApprovalScreen` unmount & theme teardown (`L41-92, 120-238, 281-298, 345-378, 441-520, 588-604`)**
  - Scope `_sessionRecoveryRequired` cleanly to `_AuthGateState` and clear it when `AuthSessionState` receives a fresh valid `signedIn`/`tokenRefreshed` session (not only `session == null`).
  - Pass `force: tokenRecovered` (or clear `_profileError` on token recovery) so `_refreshUnverified()` retries after `401` expiry recovery; refresh unapproved profiles on `AppLifecycleState.resumed` (`L367-372`).
  - Preserve `PendingApprovalScreen` when user-triggered refresh hits a temporary network error (`L466-478`, only clearing `_profile = null` on initial boot, propagating refresh error back to `PendingApprovalScreen._handleCheckStatus` rather than swallowing).
  - Flip `_writeGuard.verified = profile.isApproved;` only *after* `loadLibrary()` succeeds (`L441-458`); remove brute-force `(context as Element).visitChildren(rebuild)` in `_onThemeFlipped` (`L183-193`) once `AppPalette` `ThemeExtension` replaces static `ThemeColors` polling; wrap `AuthGate` `'Sign out'` error button in `SafeArea(top: false)` (`L588-604`).
  - Guard `Supabase.instance.dispose()` when init fails before `Supabase.initialize` completes (`L67, L85`), close superseded retry transports, deduplicate `_clearLocalSession` / `_signOut` into one helper, and register removable theme listener.
- [ ] **Step 2: Fix `AccountWriteGuard`, `SecureAuthStorage`, `AuthSessionState`, `AnimatedStartupSplash`, `StartupGate`, `ThemePreferences`**
  - `account_write_guard.dart:9-11, 47-74`: route `POST $_basePath/auth/v1/signup` through `_sendAuth(request, _authTimeout)` with `AbortableRequest` (preventing late autoconfirm signup after client 15s timeout), uppercase `request.method`, and reset/isolate `verified` cleanly inside `wrap(...)`.
  - `secure_auth_storage.dart:25-38, 73-81`: make `_serialize<T>` generic and run `accessToken()` inside `_serialize(...)`; normalize `""` or `_signedOutMarker` to `null`.
  - `auth_session_state.dart:21, 26`: remove unused `error` / `_error` field/getter if unconsumed.
  - `animated_startup_splash.dart:83-89, 229-307`: add `errorBuilder` (forcing `_entrance.value = 1` or fallback icon on artwork decode error) and `cacheWidth` on `Image.asset`; guard `illustrationSize <= 0` before rendering `_StartupLogo`.
  - `startup_gate.dart:1-9, 81-159`: reorder imports (`dart:` -> `package:` -> relative), remove dead `'startup-loading'` / `if (snapshot.hasError)` branches and `failure!`, wrap error `Scaffold` in `SafeArea`, add `Semantics(liveRegion: true)`, and add `errorBuilder` to `Image.asset`.
  - `theme_preferences.dart:25-36`: serialize `save()` calls sequentially (latest-wins queue) and guard debug-only logging (`if (kDebugMode)` or `reportAppError`).
- [ ] **Step 3: Add tests covering `main.dart` initialization recovery/deferred errors, `AccountWriteGuard` `PATCH`/`PUT`/`DELETE`/`HEAD`/`OPTIONS`/signup timeout, `SecureAuthStorage` fallback & empty string normalization, `ThemePreferences`**, then run targeted tests.

### Task 8: Fix Auth Screens, Background Shader/Painters, Realtime & Form State
**Files:**
- Modify: `lib/auth/auth_fluid_background.dart` (962 lines)
- Modify: `lib/auth/login_screen.dart` (561 lines)
- Modify: `lib/auth/pending_approval_screen.dart` (524 lines)
- Modify: `lib/auth/signup_screen.dart` (902 lines)
- Verified Clean: `lib/auth/input_validation.dart` (12 lines — optional note: document RFC email validation boundary or test consecutive dot inputs)

- [ ] **Step 1: Fix `auth_fluid_background.dart` `CurvedAnimation` leak, blur perf & contrast (`L48-58, 93-107, 162-228, 273, 347-543, 617-786, 866-940`)**
  - Replace/dispose `_FluidTextFieldState._focusCurve` (`CurveTween` via `drive(...)` or dispose in `dispose()`).
  - Wrap `FluidBackground` mesh in `RepaintBoundary` and remove/downscale redundant `ImageFilter.blur(sigma: 55)` over already-soft radial gradients (`isComplex: true, willChange: true`); also check `accessibleNavigationOf(context)` in `didChangeDependencies`.
  - Fix dark/light WCAG contrast tokens across `FluidTextField`, `FluidRoleToggle` (avoid fading unselected label to `0.55` alpha; add `Semantics(button: true, selected: isSelected, enabled: enabled)`), deduplicate `FluidTextField` label (`ExcludeSemantics` on visual label), gate password toggle & `MotionPress` by `widget.enabled`, clamp `(tabWidth - 2).clamp(0, inf)`, replace missing `'Inter'` font with `'Roboto'`, and change fixed `SizedBox(height: finalHeight)` on `FluidSubmitButton` to `ConstrainedBox(minHeight: finalHeight)`.
- [ ] **Step 2: Fix `login_screen.dart` ticker lifecycle, contrast & autofill (`L21, 42-54, 65-107, 171-178, 247-368, 531-543`)**
  - Stop `_pulseController` whenever `!TickerMode.valuesOf(context).enabled || accessibleNavigationOf(context)` in `didChangeDependencies`.
  - Wrap credential fields in `AutofillGroup` and call `TextInput.finishAutofillContext()` on sign-in success; replace hardcoded `AppColors.brand700`/`ink300`/`white38` with high-contrast tokens; move `if (isLoading) return;` above validation and clarify/wire `isResident` toggle; add `cacheWidth`/`errorBuilder` on logo.
- [ ] **Step 3: Fix `pending_approval_screen.dart` approval/deletion races, logout lock & `CurvedAnimation` leaks (`L46-123, 243-296, 316-453, 503-522`)**
  - Subscribe to `PostgresChangeEvent.all` (`update` checking `is_approved == true || isStaffRole(...)` AND `delete` calling `onSignOut`), subscribe to `AdminActionsBus.instance.on('user_deleted').where((a) => a.targets(widget.profile.userId))`, and re-check status in `.subscribe((status, _) ...)` on initial join/reconnect.
  - Guard `"Sign Out"` with `_isSigningOut` state, disable both buttons during `_isSigningOut || _isChecking`, catch `widget.onSignOut()` errors via `showAppFailure`, and dispose both `_pulseScale`/`_pulseOpacity` `CurvedAnimation`s cleanly.
  - Stop `_pulseController` on disabled `TickerMode` / `accessibleNavigationOf`; make `_buildInfoRow` wrap safely, fix `Wrap` width, contrast (`ink300`/`Awaiting Review`), and spinner semantics (`'Checking approval status'`).
- [ ] **Step 4: Fix `signup_screen.dart` verification dialog trap, `maybePop` & semantics (`L107-294, 308-375, 474, 542-830`)**
  - Move `if (mounted) await Navigator.maybePop(context);` cleanly after `await showMotionDialog(...)` (or set `barrierDismissible: false` + `maybePop` so pressing Back/scrim cannot leave user stranded on `SignupScreen` with disabled submit button).
  - Fix `AppBar.leading` back button (`48x48` target + `tooltip: 'Back'`), wrap guidelines `Checkbox` + label in `MergeSemantics` + `InkWell` / `CheckboxListTile`, add `AutofillGroup`, fix dark `brand700` contrast, add logo `cacheWidth`/`errorBuilder`, and prune unreachable checks (`L198`, duplicate `L228`, extra `.trim()`).
- [ ] **Step 5: Run real-tap accessibility & auth lifecycle tests (`auth_accessibility_test.dart`, `auth_gate_test.dart`, new PendingApproval/Signup/Login tests).**

### Task 9: Fix Features Layer — Mess & Ticket Activity
**Files:**
- Modify: `lib/features/mess/mess_management_screen.dart` (625 lines)
- Modify: `lib/features/mess/mess_menu_card.dart` (577 lines)
- Modify: `lib/features/tickets/ticket_activity_panel.dart` (289 lines)
- Verified Clean: `lib/features/mess/meal_cutoff.dart` (23 lines), `lib/features/tickets/ticket_activity_repository.dart` (94 lines)

- [ ] **Step 1: Fix `mess_management_screen.dart` stuck loading, suppressed error banner & date/realtime bugs (`L30-98, 107-243, 272-343, 411-610`)**
  - Throw `const AppSessionExpiredException()` when signed-in `userId` changes mid-fetch (`L131-135`) instead of leaving `_loadState.isLoading == true`; remove `showCachedBanner: false` (`L343`) so `LoadStateBanner` surfaces refresh errors and cached states.
  - Normalize `_selectedDate`, `firstDate`, `lastDate` to UTC calendar dates (`DateTime.utc(y, m, d)`), clamp `initialDate`, and compare `(year, month, day)` before resetting.
  - Replace manual 30s `_autoRefreshTimer` + `_loadState.addListener(_onLoadChanged)` with `RefreshCoordinator`, add reconnect reconciliation on `RealtimeSubscribeStatus.subscribed`, remove double `begin()` on date change, remove dead `role` column, sort `optInList` deterministically, reuse `AppAvatar`, fix `_buildCountCard`/`Wrap` overflows at `2.0x` scale, and convert eager inner `ListView(shrinkWrap: true)` to `CustomScrollView` + `MotionSliverList`/`SliverList`.
- [ ] **Step 2: Fix `mess_menu_card.dart` silent 0-row delete, midnight rollover & cutoff timer (`L43-82, 109-210, 284-387, 437-464`)**
  - Chain `.select('id').single()` on `.delete().match(...)` (`L178-186`) so PostgREST RLS cutoff misses (`0 rows`) throw `PostgrestException` and trigger UI revert rather than showing `'Meal plan updated.'`.
  - Throw `AppSessionExpiredException` on auth change in `_fetchOptIns` (`L78-82`); schedule a cutoff/midnight rollover timer + `WidgetsBindingObserver` resume refresh so `_today`, `_tomorrow`, `_viewDate`, and dinner lock state auto-advance without stale UI (and call `setState` when `_isLocked` hits in `_toggleMeal`).
  - Guard `_fetchOptIns` / `RefreshIndicator.onRefresh` when `_isUpdatingMeal == true`, fix `height: 48` segmented tab clipping + `Semantics(selected: ...)` / `MergeSemantics`, and remove redundant `_onLoadChanged` listener (`L43`).
- [ ] **Step 3: Fix `ticket_activity_panel.dart` RTL timeline, queued ticket switch & `DateFormat` alloc (`L57-85, 221-232`)**
  - Hoist `static final _timestampFormat = DateFormat('d MMM y, h:mm a');`; change `Positioned(left: 11.5)` to `PositionedDirectional(start: 11.5)`; avoid double `_state.begin()` (`reset()` + `begin()`) and supersede in-flight fetches cleanly across rapid `ticketId` changes instead of stalling behind a hung prior `RefreshCoordinator` read.

### Task 10: Fix Features Layer — Outpass Module & `StudentOutpassScreen` Decomposition
**Files:**
- Modify: `lib/features/outpass/outpass_history_card.dart` (547 lines)
- Modify: `lib/features/outpass/outpass_painters.dart` (132 lines)
- Modify: `lib/features/outpass/outpass_request_form.dart` (2149 lines — decompose helper sections cleanly)
- Modify: `lib/features/outpass/student_outpass_screen.dart` (2635 lines — decompose active card / help sheet / admin card)
- Verified Clean: `lib/features/outpass/outpass_actions.dart` (19 lines), `lib/features/outpass/outpass_format.dart` (12 lines)

- [ ] **Step 1: Fix `outpass_painters.dart` stale theme repaint & zero-size bounds (`L5-28, 109-126`)**
  Pass explicit `required this.color` to `const DashedLinePainter({required this.color})`, update `shouldRepaint` (`oldDelegate.color != color`), clamp final dash `endX` to `size.width`, and guard `if (size.isEmpty) return;` + unit bar width clamping in `BarcodeCustomPainter`.
- [ ] **Step 2: Fix `outpass_history_card.dart` overflows, copy accessibility & dark contrast (`L33-63, 99-174, 253-330, 409-531`)**
  Wrap subtitle/footer/header/detail-tile `Row`s in `Flexible` / `Wrap`, upgrade token copy `GestureDetector` to accessible `InkWell`/`BouncingButton` with `>=48dp` target + semantic label + copy `SnackBar`, expose expansion semantics, normalize `""` strings & non-Map `profiles`, and use `ThemeColors.statusInfo` in dark mode `'Approved'` pill.
- [ ] **Step 3: Fix `outpass_request_form.dart` UTC/DST date mixing, Emergency `:00` cutoff, stale defaults & layout (`L127-209, 226-310, 400-420, 560-563, 701-1039, 1222-2145`)**
  - Normalize all `_departureDate`, `_returnDate`, `firstDate`, `lastDate` to UTC wall-clock dates (`DateTime.utc(y, m, d)`), eliminating evening IST `firstDate` jump-back and DST duration errors (`_calculateDuration` using `TimeService.utcFromIst`).
  - Set `Emergency` default departure to `now + 1 min` (preventing immediate `< now - 1m` rejection after `:40s`), handle post-9 PM edge case on `"Today 9 PM"` preset, re-apply smart defaults in `didUpdateWidget` when `activePass` clears, and re-check `widget.enabled` + `activePass['id'] != null` in `_confirmWithdrawPass`.
  - Fix `'Draft / Pending'` `mainAxisSize: MainAxisSize.min` (`L1921`), wrap `spaceBetween` `Wrap`s in `SizedBox(width: double.infinity)`, add `Flexible` on blocked-state rows, add selection/date/spinner `Semantics`, remove unused `isDark`/`destination` params, and scope controller listeners (`ValueListenableBuilder`) + extract helper form widgets cleanly.
- [ ] **Step 4: Fix `student_outpass_screen.dart` stuck load, stale status overwrite, tab flash & UI bugs (`L66-206, 314-322, 406-737, 1056-1164, 1411-2622`)**
  - Throw `AppSessionExpiredException` on auth switch mid-load (`L161, L206`); guard `_updateOutpassStatus` with `.inFilter('status', ['pending', 'Pending']).select('id').single()` + post-await UID check (`L314-322`); call `unawaited(_fetchData())` before switching `onSubmitted` to Tab 0 so `'No Active Gate Pass'` cannot flash for 300ms (`L734-737`).
  - Switch Realtime subscribe callbacks to reconnect-only `_resyncOnJoin`, add `.limit(...)` on admin active query, add 1-minute periodic ticker while an active pass renders (`!now.isBefore(retDateTime)` at `L1143`), normalize whitespace-split initials & use `AppAvatar`, guard `_isWithdrawing` & `op['id'] != null`, fix segmented control height/semantics (`selected`), fix help sheet `SingleChildScrollView` + phone chip wrapping + `SizedBox(width: double.infinity)` around `Wrap`s, remove dead `AnimatedOpacity(opacity: 1)` / `_onLoadChanged`, reuse `isStaffRole`, clamp `_selectedTab` for admins, and extract modular widgets cleanly.
- [ ] **Step 5: Verify `lib/app/`, `lib/auth/`, `lib/features/` boundary purity & add comprehensive unit/widget tests for `OutpassRequestForm`, `OutpassHistoryCard`, `MessMenuCard`, `StudentOutpassScreen`.**

---

## Phase 5 — Student Workspaces, Payments & Admin Workspaces (`lib/student/`, `lib/admin/`)

### Task 11: Fix Payments Architecture, Paise Arithmetic, Controller & All 11 Payment Widgets
**Files (`lib/student/payments/` — 17 files, 0 boundary violations):**
- Modify: `payment_config.dart` (22), `payments_controller.dart` (271), `payments_models.dart` (371), `payments_repository.dart` (254), `receipt_pdf_service.dart` (221), `upi_launcher.dart` (129)
- Modify (all 11 under `widgets/`): `autopay_card.dart` (214), `bank_transfer_card.dart` (211), `hero_statement_card.dart` (508), `history_tab.dart` (311), `payment_method_sheet.dart` (412), `payments_segmented_control.dart` (304), `payments_theme.dart` (227), `receipt_card.dart` (149), `receipt_dialog.dart` (268), `security_deposit_card.dart` (85), `upi_section.dart` (181)

- [ ] **Step 1: Fix `payments_models.dart`, `payment_config.dart`, `upi_launcher.dart` integer-paise arithmetic & normalization**
  - Convert monetary arithmetic, sums, and equality in `RentInvoice` and `PaymentsSnapshot` (`payments_models.dart:29-59, 134-152, 256-370`) to integer paise (`(v * 100).round()`) so IEEE-754 float drift never makes `hasDues == true` with `₹0.00` (which crashes `UpiPaymentRequest.query`), fix `Money.format` (`paise % 100 == 0`), normalize `-0.0` in `_numOrNull`, trim `_date` strings (`RegExp(r'^\d{4}-\d{2}-\d{2}$')`), and prioritize dated/overdue invoices in `dueStatus`/`_isOlder` (`L316-322, L350-370`).
  - Normalize whitespace & empty strings in `HostelPaymentConfig.virtualAccountFor` (`payment_config.dart:20-21`) and flag owner verification of banking/VPA constants (`L4-16`).
  - Normalize paise and strip ASCII control chars (`[\x00-\x1F\x7F]`) + blank `reference` in `UpiPaymentRequest.query` (`upi_launcher.dart:43-65`).
- [ ] **Step 2: Fix `payments_repository.dart`, `payments_controller.dart` & `receipt_pdf_service.dart`**
  - `payments_repository.dart:58-74, 107-133, 171-218`: ensure `fetch(userId, force: true)` bumps `_generation++` before checking `_inFlight` so forced refreshes never attach to stale unforced futures; use monotonic `Stopwatch` (or `!age.isNegative`) for cache expiry (`L120`); do not drop in-flight fetches on routine `accessToken` rotation when `scope == null`; match RPC permission error in `_fetchDirect` if `profile == null`.
  - `payments_controller.dart:49, 75-81, 107-118, 141-209, 265-268`: start with `_resyncOnJoin = false` (enable on `channelError`/`timedOut`/`closed` or initial error, stopping the double fetch 400ms after mount); invalidate repository when `refresh(force: true)` is called; re-resolve `currentUser?.id` in `refresh()` after recovery; fix double `_schedulePendingRefresh()` in `setForeground(true)`; wrap `_adminSub?.cancel()` and `removeChannel` in `unawaited(...catchError(...))` and avoid topic collision across overlapping controllers.
  - `receipt_pdf_service.dart:18-27, 82-87, 160-220`: reset `_themeFuture = null` in `_fetchTheme` catch block so offline font failures can recover later; gate QR generation with integer paise `>= 1` and pass `reference: invoice.receiptNumber`; switch `pw.Page` to `pw.MultiPage` (`footer:` disclaimer); return `Future<bool>` from `share()` and offload CPU-heavy `doc.save()` where isolate-safe.
- [ ] **Step 3: Fix all 11 widgets under `lib/student/payments/widgets/`**
  - `autopay_card.dart:34-53, 161-200`: fix 1:1 dark/light active `Switch` contrast (remove `activeThumbColor: p.brand` on M3 `primary` track), add semantic label, lock trailing `SizedBox(width: 52, height: 48)` width during `_saving`, track auth user changes on `_prefKey`, drop 5m stale timer on local prefs, style loading/error texts.
  - `bank_transfer_card.dart:35-44, 78-83, 173-204`, `hero_statement_card.dart:285, 479-504`, `history_tab.dart:116-129, 221-289`, `upi_section.dart:68-174`: eliminate duplicate outer `Semantics(button: true)` wrapping `BouncingButton`, raise Copy / `_GhostAction` / `_FilterChip` targets to `>=48dp`, bump muted contrast (`Colors.white70`), stabilize `MotionSwitcher` keys, make `MotionSliverList` keys & bottom spacing removal-safe, clamp `cacheWidth.clamp(1, 512)`, and handle responsive short labels in `UPISection`.
  - `payment_method_sheet.dart:101-184, 240-304, 384-408`: memoize QR `Path` + reuse `Paint` in `_QrPainter` (fixing per-frame QR rebuild), add QR `Semantics`, fix sub-48dp Copy pill + in-sheet copy feedback (also align Paytm option & header gap), eliminate outer `Semantics(button: true)`.
  - `payments_segmented_control.dart:36, 52-54, 161-298`: replace `Alignment.centerLeft`/`Right` with `AlignmentDirectional.centerStart`/`End`, raise height to `>=48dp` without shrinking labels unreadably, pass `selected`/label directly to button semantics, boost dark danger badge contrast, and remove dead `AnimatedOpacity(opacity: 1)`.
  - `payments_theme.dart:110-112, 165-227`: replace `AnimatedContainer` in static `StatusPill` with `DecoratedBox`, implement palette `==` in `updateShouldNotify`, catch `Object` in `copyWithFeedback`.
  - `receipt_card.dart:31, 75-144` & `receipt_dialog.dart:51-62, 110, 157-220` & `security_deposit_card.dart:64-79`: fix nested button semantics & sub-48dp targets, wrap `ReceiptCard` date+pill in `Wrap`, treat `settled > 0` as `PARTIAL`, render inline error banner + return bool in `ReceiptDialog` (instead of hidden `SnackBar` behind modal barrier), fix total `Row` gap/`Flexible`/theme contrast, parity badges (`OVERDUE`/`PARTIAL`/`Amount received`), and add `'Not recorded'` semantics label on `SecurityDepositCard`.
- [ ] **Step 4: Add direct unit/widget tests across `payments_controller`, `payment_config`, `upi_launcher`, `receipt_pdf_service` (paid/breakdown/offline), and all 11 `widgets/`**, then run verify.

### Task 12: Fix `StudentDashboardScreen`, `StudentHomeScreen`, `StudentPaymentsScreen` & `StudentProfileScreen`
**Files:**
- Modify: `lib/student/student_dashboard.dart` (324), `lib/student/student_home_screen.dart` (1298), `lib/student/student_payments_screen.dart` (372), `lib/student/student_profile_screen.dart` (1671)

- [ ] **Step 1: `student_dashboard.dart`** (`L52-144, 188-267, 285`)
  Remove `_returnHome()` from profile pop (`L247`) and `StudentTicketsScreen(onReturnHome: ...)` (`L285`) per Decision 4; await `signOut(scope: SignOutScope.local).timeout(10s)` + `unawaited(_adminSub?.cancel())` (`L92, L110`); re-fetch & `setState` cleanly on `didUpdateWidget` changes; scale `toolbarHeight` `(scale(30) * 1.45 + 12)` with `Column(mainAxisSize: MainAxisSize.min)`; switch padding to `EdgeInsetsDirectional`; guard double-tap on profile push.
- [ ] **Step 2: `student_home_screen.dart`** (`L88-195, 233-280, 349-382, 497, 567-613, 728-762, 986-1055, 1206-1297`)
  Normalize empty strings & apply `normalizedBedNumber(trimmedBed)` (`L103-104`); scope channel `'student_home:mess:${user.id}'` + track `_resyncOnJoin` on `channelError`/`timedOut`/`closed` + safe `unawaited(removeChannel(...))`; add `.retry(enabled: false)` on `mess_opt_ins` query (`L259`) and remove duplicate `begin()` (`L238`); replace raw `'₹...'` with `Money.format` + `billingLabel` and fix curfew copy mismatch vs Profile; make meal chips wrap safely at `2.0x` scale, raise SOS Call target to `48x48`, use `EdgeInsetsDirectional` (`L1049`), and auto-refresh on midnight rollover; extract home cards & SOS sheet into `lib/student/home/`.
- [ ] **Step 3: `student_payments_screen.dart`** (`L106-187, 326-328`)
  Return selected `UpiApp` as pop result from `PaymentMethodSheet.show` (or clear `_paymentSheetOpen` cleanly before triggering QR fallback) so `UpiLauncher.launch` finishing in `<300ms` never drops `_openPaymentSheet(showQr: true)`; guard `_openReceipt` double-tap, wrap haptic/share/dialog calls in `unawaited`, avoid unconditional `100.0` bottom padding on desktop `NavigationRail` layouts.
- [ ] **Step 4: `student_profile_screen.dart`** (`L42-105, 117-435, 553-554, 620-977, 1166-1366, 1485-1517`)
  - **Critical fixes:** Implement `didChangeDependencies() { super.didChangeDependencies(); _refresh.bindTo(context); }` (`L42-60`); await `MotionDialogRoute.completed` before disposing `CropController` (`L161-239`); disable `"Crop & Upload"` until `CropController.getImage() != null` (preventing early-tap `_bitmap!` crash) and replace fixed `400x400` dialog box with responsive `ConstrainedBox` + `AspectRatio(1)`.
  - Update `_profile` safely / handle refresh failures after avatar upload & delete; remove `'${user.id}_avatar.png'` from Storage in `_removeAvatar()`; guard `RefreshIndicator` during active avatar upload (`L553`); capture `avatarUrl` before fullscreen dialog (`L363`); fix `RentInvoice` dummy parse (`L99`); use `Uri.replace` for cache-busting; fix empty room/bed/floor (`toUpperCase().startsWith('S')` / `rooms`) & invalid-phone `'WhatsApp'` display; unify curfew text; replace `BouncingButton(child: ElevatedButton(onPressed: null))` with `MotionPress(child: ElevatedButton(...))`; hide/explain unconfigured Wi-Fi Copy button; set `_isSigningOut = true` only after logout confirmation; fix scaled `toolbarHeight`, footer contrast (`ThemeColors.ink500`), fullscreen `SafeArea` + `PositionedDirectional`, and `MotionSwitcher` keys; extract crop/upload/ID components cleanly.

### Task 13: Fix `StudentRoomScreen`, `StudentTicketDetailScreen` & `StudentTicketsScreen`
**Files:**
- Modify: `lib/student/student_room_screen.dart` (1667)
- Modify: `lib/student/student_ticket_detail_screen.dart` (539)
- Modify: `lib/student/student_tickets_screen.dart` (2957)

- [ ] **Step 1: `student_room_screen.dart`** (`L77-137, 167-429, 698, 740-1625`)
  Clamp remaining timeout budget before `Future.wait` (`remaining <= Duration.zero` throws `TimeoutException`); do not clear `_allOccupants`/`_dbBeds` on same-room bed updates before fetch finishes; use `.ilike('room_number', roomNo)`; add pending-leave awareness + reconnect resync + `unawaited(removeChannel)` cleanup; deduplicate `allocated` occupants **before** `occupantByBed` fallback (`L813`) so one resident never renders twice; parse integer bed numbers (`'01'` -> `'1'`), include out-of-range occupied beds, and reuse `AppAvatar` (eliminating 4x `.substring(0, 1)` crashes); fix row/grid overflows (`Flexible`, responsive grid instead of fixed `childAspectRatio: 1.45`), scrollable modals + `_buildNotAssigned`, `copyWithFeedback` (`48x48`), and `EdgeInsetsDirectional`.
- [ ] **Step 2: `student_ticket_detail_screen.dart`** (`L46-134, 150-232, 296-491`)
  Compare `user.id == _ownerId` (and non-null `_ownerScope`) instead of mutable `accessToken` in `_sessionIdentity` (`L46-54`) so token refresh never wipes the screen with `'Access denied'`; switch Realtime to reconnect-only `_resyncOnJoin` + safe `removeChannel`; add confirmation dialog before closing (`L475`); add `RefreshIndicator` (`L332`), `Wrap` header pills (`L340-382`), scaled `AppBar.toolbarHeight`, bottom safe-area inset (`L333`), `48x48` Cancel button, empty-string guards, `created_at` display/removal, and `liveRegion` semantics.
- [ ] **Step 3: `student_tickets_screen.dart`** (`L52-298, 336-922, 1065-1699, 1871-2875`)
  - **Critical schema fix:** Replace inverted `dbName.contains(hardcodedName)` (`L256-273`) & `'wifi'` preset mismatch (`L138`) with canonical category matching aligned to Task 1 (`categories` table); never silently submit `category_id: NULL` for fake client IDs.
  - Guard ambiguity state with query/ambiguity revision counters (`L353-354`); keep cancelled ticket disabled/removed cleanly across optimistic cancel + refresh (`L897, L919`); move `_formRefresh.bindTo(context)` into `didChangeDependencies`; add reconnect-only resync & safe `removeChannel`; remove `widget.onReturnHome` (`L1871`).
  - Guard `_activeSearchController` listener with `mounted && text != _activeSearchQuery` (`L176-180`); search `categories.name` & fallback `displayId`; handle `'On Hold'` in pipeline & consider closed/rejected history access.
  - Fix RTL segmented slider (`AnimatedPositioned(left: ...)` at `L1142` -> `AnimatedAlign(AlignmentDirectional)` + `FractionallySizedBox`) and `EdgeInsetsDirectional`; replace fixed `44/40` heights and remove `FittedBox` crushing; separate outer card `BouncingButton` from inner `'Cancel'`/`'View Details'` buttons so screen readers focus each action; fix clear/info `(i)` icons (`48x48` `IconButton`s with tooltips), selection semantics, responsive stats/pipeline/priority rows, scaled preset tooltip positioning, null `catData['name']`, dead `isActive`/`key` params, and extract modular files under `lib/student/tickets/`.

### Task 14: Fix `TicketsRepository` & All 7 Admin Screens
**Files (`lib/admin/` — 8 files):**
- Modify: `tickets_repository.dart` (197), `admin_dashboard.dart` (1149), `admin_approvals_screen.dart` (1019), `manage_users_screen.dart` (429), `admin_ticket_detail_screen.dart` (649), `admin_tickets_screen.dart` (1787), `rent_ledger_screen.dart` (2404), `room_matrix_screen.dart` (3163)

- [ ] **Step 1: `tickets_repository.dart`** (`L16-138, 170`)
  Restrict `sort == 'priority'` buckets when `filters.status == 'Urgent'` (`lastBucket = 1`) and advance cursor bucket when probe row comes from later bucket (or replace with DB sorted RPC/view); exclude `'rejected'` alongside `'resolved'`/`'closed'`; escape `%`, `_`, wildcards in `filters.category`; `.trim()` `priority` in `TicketCursor.fromTicket`; align `literalContains` docstring.
- [ ] **Step 2: `admin_dashboard.dart`** (`L38-57, 74-138, 208-385, 387-418, 516-568, 810-832, 1017-1041`)
  Resolve Decision 1 (`Broadcast` tile `onTap: () {}` at `L810-824`); remove `onReturnHome` resets on Profile/Tickets (`L523, L832`); track `_approvalsState` with `LoadStateController` in `GroupedLoadStateBanner` + `42703` fallback; exclude empty `room_no` (`neq('room_no', '')`) and query `today_diner_summary`, `current_month_rent_summary`, `occupancy_summary` views (preserving dynamic bed count instead of hardcoded `44`); add `RealtimeSubscribeStatus.subscribed` reconnect scheduling on channels; use `.ilike('status', 'pending')` for outpasses; remove dead `WidgetsBindingObserver`; fix `_formatAmount` rounding/`0.0`; add Profile `Semantics` & stat `FittedBox`; extract repository & dashboard widgets cleanly.
- [ ] **Step 3: `admin_approvals_screen.dart`** (`L43-166, 168-339, 370-580, 641, 815, 922-1018`)
  Add `_uncertainUsers` / revision guard + `showActionFailure` + post-mutation `_fetchResidents()` reconciliation (`r['id']?.toString()`); expose refresh/stale errors via `LoadStateView`/`LoadStateBanner`; align Tab 1 & Tab 2 count filtering; replace fixed `height: 44`/`PreferredSize(104)` with `ConstrainedBox(minHeight: 44)` + scaled/sliver layout; wrap Approve spinner in `MotionProgress`; enforce `48x48` & distinct semantic labels on applicant/guardian Call buttons; fix `_makePhoneCall` empty/failure feedback; remove unused `_tabController` listener, guard `_searchController`, bound `profiles` read, use `AppAvatar`, key `MotionEntrance`, fix `_buildEmptyState` landscape overflow; extract repository/cards.
- [ ] **Step 4: `manage_users_screen.dart`** (`L84-200, 283, 395-413`)
  Add fetch revision guard and post-delete `_fetchUsers()` reconciliation in `_deleteUser`; guard null/empty `id`; add deterministic `.order('name').order('id')` + bounds; style disabled delete `IconButton` icon with `disabledColor`; wrap delete dialog content in `SingleChildScrollView`.
- [ ] **Step 5: `admin_ticket_detail_screen.dart`** (`L59-66, 115-227, 272-435, 479-641`)
  Add optimistic concurrency filter (`.eq(field, oldValue)` or server RPC updating ticket + logging `ticket_activity` together) & case-insensitive canonical check; filter `profiles` Realtime sub to `id=eq.$studentId`; render fetched `location` and clickable Call button for `profiles.phone` (fix `'Room ?'`); move mobile actions into scroll flow/compact bottom bar (instead of eating 50% height), fix desktop divider stretching & dropdown `Semantics`; guard `Navigator.maybePop` and avoid overlapping offline failure snack + banner.
- [ ] **Step 6: `admin_tickets_screen.dart`** (`L54-94, 114-162, 378-482, 601-616, 814-832, 1076-1765`)
  Load `_categories` dynamically from `public.categories` (aligned to Task 1) and add `'On Hold'` to `_buildStatusDropdown`; guard `_searchController` listener with `mounted && text != _searchQuery` and remove re-entrant nested `setState` in `_changeFilters`; refresh after `_quickUpdateStatus` only on success (not in failing `finally`) + add `'Assigned'`/`'Rejected'` quick statuses + case-insensitive diff + throttle `profiles` channel; remove `widget.onReturnHome` (`L479`); replace card outer `BouncingButton` (`MergeSemantics`) colliding with inner Call/`PopupMenuButton`, upgrade `'Reset filters'` to `TextButton` + Refresh `Semantics`, fix top `Wrap` `width: double.infinity`, replace `Spacer()`, constrain `Text(currentStatus)` overflow & grid `mainAxisExtent`; decompose cleanly.
- [ ] **Step 7: `rent_ledger_screen.dart`** (`L79-83, 139-316, 377-955, 1097-1118, 1363-1767, 2120-2372`)
  Exclude empty `room_no` (`neq('room_no', '')`), scope hero totals/chip counts consistently to `_residents` & align `isPaid` parity with `RentInvoice`, normalize `.toString()` map keys (`L687, 901, 955, 1941`), and use `putIfAbsent` (`L211`) so newest row isn't overwritten by older duplicate; keep month-switch controls accessible when a selected month fails to load; compute generated `due_date` from `_selectedDate` and inspect `upsert` `.select('id')` rows rather than ignoring skips silently; reorder `_saveFinances` success snack & unlock `_financeBusy` before/unawaited `_broadcastRentUpdate()`; make dialogs scrollable with `try/finally` controller disposal; fix search `height: 44`, listener guard, tiny `<`/`>`/`LIVE`/row edit/`MARK PAID` hit targets (`48x48` + `Semantics`), progress semantics, and `(resident['bed_no'] ?? '-').toString()`; decompose repository & widgets cleanly.
- [ ] **Step 8: `room_matrix_screen.dart`** (`L56-204, 306-379, 576-744, 796-1898, 2012-3048`)
  Migrate assign/vacate/transfer mutations (`_assignResidentImpl`, `_unassignResidentImpl`, `_transferResidentImpl`) to call Task 1's atomic Postgres RPCs (`assign_bed`, `vacate_bed`, `transfer_bed`), removing swallowed `catch (_) {}` and multi-call `beds` races; fix `_showUnassignedResidentsSheet` `'Assign Room'` (`L1829-1837`) to open bed picker pre-bound to the tapped resident; treat trimmed-empty `room_no`/`bed_no` as unassigned, normalize integer bed numbers (`'01'` -> `'1'`), and load room/bed definitions from `public.rooms` & `public.beds`; keep sheets live/safe across updates, add `viewInsets.bottom` + scrollability to sheets, replace fixed bed-tile heights/ellipsis risks, check empty digits in `_makePhoneCall`/`_launchWhatsApp`, convert eager floors list to lazy `SliverList`, fix `Tween(begin == end)` & Sync semantics; decompose repository, sheets & cards cleanly.

---

## Phase 6 — Native Runners, Web PWA, Tooling/Docs, Verification & Test Suite Hardening

### Task 15: Fix Android, iOS, macOS, Linux, Windows & Web Native Configurations & Branding
**Files:**
- Modify `android/` (4 of 30 + new `res/xml/data_extraction_rules.xml`): `android/app/src/main/AndroidManifest.xml`, `android/app/build.gradle.kts`, `android/app/src/main/res/values-night/styles.xml`, `android/app/src/main/res/mipmap-anydpi-v26/launcher_icon.xml`
- Modify `ios/` (8 of 46 + new `ios/Runner/Runner.entitlements`): `ios/Runner/Info.plist`, `ios/Runner.xcodeproj/project.pbxproj`, clean/retire unused `ios/Runner/Assets.xcassets/LaunchImage.imageset/{Contents.json,LaunchImage.png,LaunchImage@2x.png,LaunchImage@3x.png,README.md}` & empty `ios/RunnerTests/RunnerTests.swift`
- Modify `macos/` (12 of 28): `macos/Runner.xcodeproj/project.pbxproj`, `macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme`, `macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{16,32,64,128,256,512,1024}.png`, `macos/Runner/{DebugProfile,Release}.entitlements` (if `layoutPdf` needed), `macos/RunnerTests/RunnerTests.swift`
- Modify `linux/` (1 of 10): `linux/runner/my_application.cc` (`48, 52, 65`)
- Modify `windows/` (6 of 18): `windows/runner/{main.cpp,Runner.rc,flutter_window.cpp,win32_window.cpp,utils.cpp}`, `windows/runner/resources/app_icon.ico`
- Modify `web/` (7 of 8; `web/robots.txt` verified clean): `web/index.html`, `web/manifest.json`, `web/favicon.png`, `web/icons/Icon-192.png`, `web/icons/Icon-512.png`, `web/icons/Icon-maskable-192.png`, `web/icons/Icon-maskable-512.png`

- [ ] **Step 1: Fix `tel:` scheme queries on Android & iOS (fixes `admin_approvals_screen.dart:335-337`)**
  - Add `<intent><action android:name="android.intent.action.VIEW"/><data android:scheme="tel"/></intent>` inside `<queries>` in `android/app/src/main/AndroidManifest.xml:43-65`.
  - Add `<string>tel</string>` inside `LSApplicationQueriesSchemes` in `ios/Runner/Info.plist:71-78`.
- [ ] **Step 2: Configure OneSignal APNs capabilities on iOS (`onesignal_flutter ^5.9.0`)**
  - Add `UIBackgroundModes` -> `remote-notification` to `ios/Runner/Info.plist`.
  - Create `ios/Runner/Runner.entitlements` with `aps-environment` (`development` / `production` per scheme/Xcode) and wire `CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements` in `ios/Runner.xcodeproj/project.pbxproj`.
- [ ] **Step 3: Fix macOS `RunnerTests` `TEST_HOST`, desktop titles/dark splash & Win32 runner safety**
  - Update `macos/Runner.xcodeproj/project.pbxproj` (`L68, 137, 227, 401, 415, 429`) and `macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme` (`L18, 36, 53, 64, 87, 104`) from `hostel_admin.app` / `hostel_admin` to `Sabari's Nest.app` / `Sabari's Nest` so `RunnerTests` links cleanly.
  - Set window titles to `"Sabari's Nest"` (`linux/runner/my_application.cc:48, 52`, `windows/runner/main.cpp:30`), align Linux pre-frame background (`#F1F7F4` at `L65`), and fix Win32 template bugs (`windows/runner/flutter_window.cpp:64-68` `if (flutter_controller_)` null guard on `WM_FONTCHANGE`; `win32_window.cpp` pass `hwnd` to `DefWindowProc` & guard double `OnDestroy()`; `utils.cpp:13-18` `stderr` redirection).
  - Add `android:dataExtractionRules` in `AndroidManifest.xml` excluding `FlutterSecureStorage` SharedPreferences on API 31+ D2D transfers, guard missing keys in `android/app/build.gradle.kts:39-42`, use dark `windowBackground` for `NormalTheme` in `values-night/styles.xml:9-10`, and resolve double `16%` adaptive icon inset (`launcher_icon.xml:5-7`).
  - Document bundle IDs (`com.example.*`) for Decision 5 before release.
- [ ] **Step 4: Regenerate Web & Desktop icons from brand crest + harden `web/` PWA**
  - Enable `web: generate: true` (plus `windows` / `macos`) in `pubspec.yaml` `flutter_launcher_icons` and regenerate `web/favicon.png` (include >=32px/48px), `web/icons/Icon-*.png`, `macos/.../app_icon_*.png`, and `windows/runner/resources/app_icon.ico` from `assets/images/logo.png` (or `startup_logo_artwork.png` for 1024px sharp master), replacing all default Flutter logos.
  - Update `web/index.html` (`L20, 22, 23, 37-41, 63-65`): add dark `<meta name="theme-color" content="#141716" media="(prefers-color-scheme: dark)">`, add `<noscript>` / script-error fallback in `#app-loader`, avoid unconditional `* { scrollbar-width: none; }`, review font preload (`L38`) & add downscaled loader icon vs 168 KB `500x500` raw load, improve `aria-label="Loading Sabari's Nest"`, drop obsolete `IE=Edge` & `"for students"` wording.
  - Update `web/manifest.json` (`L6, 8, 9`): align `background_color` (`#F8FAF9`), broaden description, remove `"orientation": "portrait-primary"` so responsive wide layouts work as an installed PWA, and add `id`/`scope`.

### Task 16: Fix Tooling, Verification Scripts, Root Configs & Documentation Hygiene
**Files:**
- Modify: `tooling/verify.ps1` (251), `tooling/build_android_release.ps1` (111)
- Modify or Retire `tmp/verification/` (5): `update-windows-build-20261103.ps1`, `navbar_glass_20261101/{fallback_ripple_preview_test,preview_test,ripple_shader_preview_test}.dart`, `startup_splash_20261105/preview_test.dart`
- Modify: `pubspec.yaml` (61), `analysis_options.yaml` (23), `.gitattributes` / `AGENTS.md` / `THIRD_PARTY_NOTICES.md` / `README.md`, `docs/assets/readme-{hero,architecture}-{light,dark}.svg`
- Stale History (note or update): `docs/superpowers/{specs,plans}/2026-12-13-*.md` (specific stale version/paths in `dependency-toolchain-update*`, `readme-rewrite*`, `codebase-file-arrangement-design`), `reports/YumaPlayer_*.md` (2 files)

- [ ] **Step 1: Harden `tooling/verify.ps1` & `tooling/build_android_release.ps1`**
  - In `verify.ps1:216-249`: nest inner `try/finally` around `Get-SubstMappings` / `$packagePathScript` cleanup so `$junctionPath` and `$junctionContainer` always clean up cleanly even if `subst` throws.
  - In `build_android_release.ps1:54-102`: validate `$DartDefineFromFile` (`Test-Path -LiteralPath ... -PathType Leaf`) *before* creating `artifacts\android-symbols\<stamp>-...`, clean empty output dir on build failure, and check/warn if `android/key.properties` is absent (so release runs don't silently build unsigned).
- [ ] **Step 2: Fix or retire broken `tmp/verification/` preview tests & script**
  - Update or retire `tmp/verification/navbar_glass_20261101/fallback_ripple_preview_test.dart` (currently fails asserting `LiquidGlassRippleBackdrop`), remove hardcoded `C:\Windows\Fonts\segoeui.ttf` font path in both `preview_test.dart` & `fallback_ripple_preview_test.dart`, add `takeException()` / `FragmentProgram` dispose in `ripple_shader_preview_test.dart`, generate or retire missing PNG goldens in `startup_splash_20261105/preview_test.dart`, remove superseded `update-windows-build-20261103.ps1` (or fix its `finally` restore/cleanup bug), and remove `tmp/verification/**` exclusion from `analysis_options.yaml:13` once fixed.
- [ ] **Step 3: Sync `pubspec.yaml`, `.gitattributes`/`AGENTS.md`, notices, `README.md` & SVGs**
  - Remove dead `shaders/liquid_glass_ripple.frag` from `pubspec.yaml:45` (if Decision 3 confirms removal), check whether `Roboto-Bold.ttf` should be added alongside `Roboto-Regular.ttf` (`L38-41`), and enable `flutter_launcher_icons` for `web`/`macos`/`windows` (`L54-61`).
  - Reconcile `.gitattributes:1` (`merge=graphify`), `.gitignore:139` (`graphify-out/`), and `AGENTS.md:13` per Decision 6.
  - Document Apache 2.0 (`Roboto`), SIL OFL 1.1 (`NotoSans`), and payment brand icon attribution in `THIRD_PARTY_NOTICES.md`; update `README.md:92, 266` and `readme-architecture-*.svg` to match dead ripple shader removal and `key.properties` signing requirement; widen gap between headline (`x=64`) and mockup (`x=672`) in `readme-hero-{light,dark}.svg`; mark historical `2026-12-13` / `2026-10-27` docs/reports cleanly if desired (removing non-portable local `C:/Users/...` paths).

### Task 17: Harden All 38 Existing Tests & Eliminate All 24 Zero-Coverage `lib/` Blind Spots
**Files (`test/` — 38 existing files + new unit/widget tests):**
- Modify systemic issues across existing 38 files under `test/{app,auth,admin,core,shared,features,student}/`
- Create missing test suites so every `lib/` module has direct behavioral coverage

- [ ] **Step 1: Fix all 6 systemic anti-patterns in the existing 38 `test/` files**
  1. **Stop invoking callbacks directly — drive real UI interactions & semantics:** Replace `.onTap!()`, `.onPressed!()`, `LoadStateView.onRetry()`, and `RefreshIndicator.onRefresh()` with `tester.tap`, `tester.fling` (pull-to-refresh), `tester.sendKeyEvent` / `tester.binding.defaultBinaryMessenger` (`Semantics`), plus `tester.ensureSemantics()` in: `auth_accessibility_test.dart`, `shared_accessibility_test.dart`, `admin_auth_state_test.dart`, `feature_load_states_test.dart`, `student_safety_test.dart`, `student_startup_test.dart`.
  2. **Eliminate false-positive masking bugs:**
     - `test/core/services/student_read_cache_test.dart:65`: remove duplicate `await cache.clearScope('first')` before asserting `read == null`.
     - `test/features/screen_safety_test.dart:184-215`: count HTTP mock calls (`expect(calls, 1)`) outside `MockClient` callback.
     - `test/app/secure_auth_storage_test.dart:70`: assert `secure.value == 'hostel_admin:signed_out'` and `await storage.accessToken() == null` instead of `isNot('fixture-session')`.
  3. **Eliminate real-time `runAsync(Future.delayed)` polling & unbounded spin loops:** Replace polling loops with deterministic `Completer` signals + bounded timeouts (`expectLater(completer.future.timeout(...), completes)`), especially fixing the potential infinite spin `while (request == null)` in `ticket_activity_test.dart:117-119`, plus `auth_gate_test.dart`, `admin_auth_state_test.dart`, `admin_ticket_paging_test.dart`, `dashboard_refresh_notice_test.dart`, `feature_load_states_test.dart`, `student_safety_test.dart`, `student_startup_test.dart`, `auth_accessibility_test.dart`.
  4. **Eliminate singleton & `FlutterSecureStorage` cross-test state pollution:** Move `FlutterSecureStorage.setMockInitialValues({})` into `setUp` in `data_refresh_test.dart`, `student_safety_test.dart`, `student_startup_test.dart`, `payments_safety_test.dart`; add `addTearDown` resets for `AccountWriteGuard.instance.verified`, `AppConnectivity`, `TimeService`, `handleAppLifecycleStateChanged` (`data_refresh_test.dart`), and inline-disposed `LoadStateController` / `RefreshCoordinator` instances (`app_states_test.dart`, `refresh_coordinator_test.dart`, `grouped_load_state_banner_test.dart`, `loading_skeletons_test.dart`); replace real `DateTime.now()` (`student_safety_test.dart`, `student_startup_test.dart`) with fixed clocks.
  5. **Close glass & widget test gaps + speed up bottleneck suites:** Make `liquid_glass_bubble_test.dart` instantiate and verify `LiquidGlassBubbleBackdrop`/`RenderLiquidGlassBubbleBackdrop` directly; test `LiquidGlassBackdrop` widget & un-skip or add dedicated Skia fallback vs Impeller fixture separation (`liquid_glass_fallback_test.dart`, `liquid_glass_material_test.dart`); split/dedupe the 56+72 redundant responsive builds in `admin_auth_state_test.dart` and `student_safety_test.dart` while keeping worst-case widths/scales; add `tester.takeException()` assertions across `startup_gate_test.dart`, `lazy_indexed_stack_test.dart`, `grouped_load_state_banner_test.dart`, `swipe_action_reveal_test.dart`, `student_startup_test.dart`, `motion_test.dart`.
- [ ] **Step 2: Add direct unit & widget tests for ALL 24 zero-import `lib/` files & untested CRUD paths**
  - **Core & App:** `test/core/services/onesignal_manager_test.dart` (`onesignal_manager.dart`), expanded `time_service_test.dart` (`init`, `_sync`, cache, sleep/resume), expanded `admin_action_test.dart` (`AdminActionsBus` broadcast `const {}`, `closed` rejoin, `ChannelResponse` error), `test/core/network/app_error_handler_test.dart` (`app_error_handler.dart`, `transport_error*.dart`), `test/app/theme_preferences_test.dart` (`theme_preferences.dart`), `test/app/startup_flow_test.dart` (`SabariNestApp`, `_initializeAccountServices`, `_sessionRecoveryRequired` recovery).
  - **Shared UI:** `test/shared/utils/bed_number_test.dart`, `test/shared/widgets/app_avatar_test.dart`, `test/shared/widgets/page_content_test.dart`, `test/shared/widgets/theme_mode_slider_test.dart`, `test/shared/glass/liquid_glass_settings_test.dart`, plus active shimmer & snap-back/RTL coverage in `loading_skeletons_test.dart` / `swipe_action_reveal_test.dart` / `lazy_indexed_stack_test.dart` / `adaptive_navigation_scaffold_test.dart`.
  - **Payments:** `test/student/payments/payments_controller_test.dart`, `test/student/payments/payment_config_test.dart`, `test/student/payments/upi_launcher_test.dart`, `test/student/payments/payments_widgets_test.dart` (`BankTransferCard`, `HistoryTab`, `PaymentMethodSheet`, `PaymentsSegmentedControl`, `PaymentsTheme`, `ReceiptCard`, `ReceiptDialog`, `SecurityDepositCard`, `UPISection`), plus `ReceiptPdfService` paid/breakdown/offline recovery in `receipt_pdf_service_test.dart`, plus `_payWith` QR sheet fallback race in `payments_safety_test.dart`.
  - **Features, Student & Admin CRUD Workflows:** Interactive submit/withdraw/validation/expiry/cutoff tests for `OutpassRequestForm`, `OutpassHistoryCard`, `OutpassPainters`, `MessMenuCard`, `MessManagementScreen`; interactive avatar crop/upload, category submission, ticket cancel/filter, room bed dedupe for `StudentProfileScreen`, `StudentRoomScreen`, `StudentTicketsScreen`, `StudentTicketDetailScreen`; interactive approvals/declines, user deletion race, room assign/vacate/transfer RPCs, invoice generation, finance edits, ticket detail updates, and `In Progress`/`Urgent`/`On Hold` filters across `lib/admin/`.

### Task 18: Full Verification & Graphify Refresh
- [ ] **Step 1:** Run full format, analyze, test, and build verification:
  - `.\tooling\verify.ps1` (with builds — or `-SkipBuilds` + native builds on target OSes — confirm `0` format changes, `0` analyzer issues, `0` shader #190809 warnings, and `100%` passing tests with zero unintended skips).
  - `flutter analyze --no-pub tmp/verification` (`No issues found!`) + run updated verification previews.
- [ ] **Step 2:** Verify 0 layer/import violations via automated Dart import check across all `lib/**` files.
- [ ] **Step 3:** Verify Supabase SQL migrations and all 4 tests (`audit_fixture.sql`, `audit_regression.sql`, `data_api_fresh_restore.sql`, `resident_approval_migration.sql`) pass against clean local Postgres.
- [ ] **Step 4:** Run `graphify update .` to bring `graphify-out/` completely up to date with every modified/added file, and verify `git status --short` contains only intentional changes with zero stray temp files or leaked secrets.

---

## Complete 377-File Audit Coverage & Verification Index
Every single git-tracked file (`377` total across `git ls-files`) is accounted for below:

1. **Product Source (`lib/` — 89 files):**
   - `lib/main.dart` (1) -> **Task 7**
   - `lib/app/` (6): `account_write_guard.dart`, `animated_startup_splash.dart`, `auth_session_state.dart`, `secure_auth_storage.dart`, `startup_gate.dart`, `theme_preferences.dart` -> **Task 7**
   - `lib/auth/` (5): `auth_fluid_background.dart`, `login_screen.dart`, `pending_approval_screen.dart`, `signup_screen.dart` -> **Task 8**; `input_validation.dart` -> **Verified Clean (Task 8)**
   - `lib/core/` (17): `network/` (4 modified + 3 verified clean: `external_uri.dart`, `transport_error.dart`, `transport_error_stub.dart`), `services/` (4 modified), `theme/` (2 modified), `state/` (3 modified + 1 verified clean: `tab_activity_scope.dart`) -> **Tasks 3–4**
   - `lib/shared/` (17): `glass/` (7 modified), `navigation/` (2 modified), `utils/bed_number.dart` -> **Verified Clean (optional enhancement noted in Task 6)**, `widgets/` (6 modified + 1 verified clean: `page_content.dart`) -> **Tasks 5–6**
   - `lib/features/` (11): `mess/` (`mess_management_screen.dart`, `mess_menu_card.dart` -> **Task 9**; `meal_cutoff.dart` -> **Verified Clean**), `tickets/` (`ticket_activity_panel.dart` -> **Task 9**; `ticket_activity_repository.dart` -> **Verified Clean**), `outpass/` (`outpass_history_card.dart`, `outpass_painters.dart`, `outpass_request_form.dart`, `student_outpass_screen.dart` -> **Task 10**; `outpass_actions.dart`, `outpass_format.dart` -> **Verified Clean**)
   - `lib/student/payments/` (17): all 6 root payments files + all 11 `widgets/*.dart` -> **Task 11**
   - `lib/student/` root (7): `student_dashboard.dart`, `student_home_screen.dart`, `student_payments_screen.dart`, `student_profile_screen.dart` -> **Task 12**; `student_room_screen.dart`, `student_ticket_detail_screen.dart`, `student_tickets_screen.dart` -> **Task 13**
   - `lib/admin/` (8): all 8 files (`tickets_repository.dart`, `admin_dashboard.dart`, `admin_approvals_screen.dart`, `manage_users_screen.dart`, `admin_ticket_detail_screen.dart`, `admin_tickets_screen.dart`, `rent_ledger_screen.dart`, `room_matrix_screen.dart`) -> **Task 14**

2. **Shaders (`shaders/` — 3 files):**
   - `shaders/liquid_glass.frag`, `shaders/liquid_glass_bubble.frag`, `shaders/liquid_glass_ripple.frag` -> **Task 5**

3. **Backend (`supabase/` — 8 files):**
   - `supabase/combined_schema_backup.sql`, `config.toml`, `migrations/20261016000000_add_resident_approval.sql`, `tests/{audit_fixture,audit_regression,data_api_fresh_restore,resident_approval_migration}.sql` -> **Tasks 1–2**; `supabase/.gitignore` -> **Verified Clean**

4. **Test Suite (`test/` — 38 files -> Task 17):**
   - `test/admin/` (4): `admin_auth_state_test.dart`, `admin_ticket_paging_test.dart`, `dashboard_refresh_notice_test.dart`, `tickets_repository_test.dart` *(add `In Progress`/`Urgent`/`On Hold` filter & `TicketCursor` `FormatException` cases)*
   - `test/app/` (4): `account_write_guard_test.dart` *(add `PATCH`/`PUT`/`DELETE`/`HEAD`/`OPTIONS`/signup/logout timeout cases)*, `auth_gate_test.dart`, `secure_auth_storage_test.dart`, `startup_gate_test.dart`
   - `test/auth/` (1): `auth_accessibility_test.dart`
   - `test/core/` (11): `network/external_uri_test.dart` *(add uppercase `HTTPS://`, whitespace-only, IPv6/port/control-char cases)*; `services/` (`account_profile_test.dart`, `account_role_test.dart` *[add `admin`/`staff`/`student`/`''` cases]*, `student_read_cache_test.dart`, `time_service_test.dart`); `state/` (`admin_action_test.dart`, `app_states_test.dart`, `data_refresh_test.dart`, `refresh_coordinator_test.dart`); `theme/` (`motion_accessibility_test.dart`, `motion_test.dart`)
   - `test/features/` (3): `feature_load_states_test.dart`, `screen_safety_test.dart`, `tickets/ticket_activity_test.dart`
   - `test/shared/` (10): `glass/` (`liquid_glass_bubble_test.dart`, `liquid_glass_fallback_test.dart`, `liquid_glass_material_test.dart`, `liquid_glass_navigation_bar_test.dart` *[add `captureBackdrop`/dynamic destinations/out-of-bounds index cases]*); `navigation/` (`adaptive_navigation_scaffold_test.dart`, `lazy_indexed_stack_test.dart`); `widgets/` (`grouped_load_state_banner_test.dart`, `loading_skeletons_test.dart`, `shared_accessibility_test.dart`, `swipe_action_reveal_test.dart`)
   - `test/student/` (5): `payments/` (`payments_models_test.dart` *[add `dueSoon`/`dueToday`/`upcoming`/invalid date/`Money` edge cases]*, `payments_safety_test.dart`, `receipt_pdf_service_test.dart`); `student_safety_test.dart`, `student_startup_test.dart`

5. **Tooling & Temporary Verification (`tooling/` [2] + `tmp/` [5] -> Task 16):**
   - `tooling/verify.ps1`, `tooling/build_android_release.ps1`
   - `tmp/verification/update-windows-build-20261103.ps1`, `tmp/verification/navbar_glass_20261101/fallback_ripple_preview_test.dart`, `tmp/verification/navbar_glass_20261101/preview_test.dart`, `tmp/verification/navbar_glass_20261101/ripple_shader_preview_test.dart`, `tmp/verification/startup_splash_20261105/preview_test.dart`

6. **Web (`web/` — 8 files) & Native Platforms (`android/` [30] + `ios/` [46] + `macos/` [28] + `linux/` [10] + `windows/` [18]):**
   - `web/`: `web/index.html`, `web/manifest.json`, `web/favicon.png`, `web/icons/Icon-192.png`, `web/icons/Icon-512.png`, `web/icons/Icon-maskable-192.png`, `web/icons/Icon-maskable-512.png` -> **Task 15**; `web/robots.txt` -> **Verified Clean**
   - `android/` (30): `android/app/src/main/AndroidManifest.xml`, `android/app/build.gradle.kts`, `android/app/src/main/res/values-night/styles.xml`, `android/app/src/main/res/mipmap-anydpi-v26/launcher_icon.xml` (+ release signing/IDs flagged in Decision 5) -> **Task 15**; remaining 26 (`android/.gitignore`, `android/build.gradle.kts`, `android/gradle.properties`, `android/settings.gradle.kts`, `android/gradle/wrapper/gradle-wrapper.properties`, `android/app/src/debug/AndroidManifest.xml`, `android/app/src/profile/AndroidManifest.xml`, `android/app/src/main/kotlin/com/example/hostel_admin/MainActivity.kt`, `android/app/src/main/res/values/colors.xml`, `values{,-v23,-v27,-v31}/styles.xml` [4], `drawable{,-v21}/launch_background.xml` [2], `drawable/splash_icon_transparent.xml`, 5 `mipmap-*/launcher_icon.png`, 5 `drawable-*/ic_launcher_foreground.png`) -> **Verified Clean** (modulo placeholder `com.example.hostel_admin` package & 16% adaptive inset)
   - `ios/` (46): `ios/Runner/Info.plist`, `ios/Runner.xcodeproj/project.pbxproj`, `ios/Runner/Assets.xcassets/LaunchImage.imageset/{Contents.json,LaunchImage.png,LaunchImage@2x.png,LaunchImage@3x.png,README.md}` (5 files), `ios/RunnerTests/RunnerTests.swift` -> **Task 15**; remaining 38 (`ios/.gitignore`, `ios/Flutter/AppFrameworkInfo.plist`, `ios/Flutter/Debug.xcconfig`, `ios/Flutter/Release.xcconfig`, `ios/Runner/AppDelegate.swift`, `ios/Runner/SceneDelegate.swift`, `ios/Runner/Runner-Bridging-Header.h`, `ios/Runner/Base.lproj/LaunchScreen.storyboard`, `ios/Runner/Base.lproj/Main.storyboard`, `ios/Runner/Assets.xcassets/AppIcon.appiconset/*` [22], `ios/Runner.xcodeproj/project.xcworkspace/contents.xcworkspacedata`, `ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/IDEWorkspaceChecks.plist`, `ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/WorkspaceSettings.xcsettings`, `ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme`, `ios/Runner.xcworkspace/contents.xcworkspacedata`, `ios/Runner.xcworkspace/xcshareddata/IDEWorkspaceChecks.plist`, `ios/Runner.xcworkspace/xcshareddata/WorkspaceSettings.xcsettings`) -> **Verified Clean** (modulo placeholder `com.example.hostelAdmin` ID & upscaled `1024x1024` icon note)
   - `macos/` (28): `macos/Runner.xcodeproj/project.pbxproj`, `macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme`, `macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_*.png` (7 PNGs), `macos/RunnerTests/RunnerTests.swift`, `macos/Runner/DebugProfile.entitlements`, `macos/Runner/Release.entitlements` (if adding `layoutPdf`) -> **Task 15**; remaining 16 (`macos/.gitignore`, `macos/Flutter/Flutter-Debug.xcconfig`, `macos/Flutter/Flutter-Release.xcconfig`, `macos/Flutter/GeneratedPluginRegistrant.swift`, `macos/Runner/AppDelegate.swift`, `macos/Runner/MainFlutterWindow.swift`, `macos/Runner/Info.plist`, `macos/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json`, `macos/Runner/Base.lproj/MainMenu.xib`, `macos/Runner/Configs/AppInfo.xcconfig`, `macos/Runner/Configs/Debug.xcconfig`, `macos/Runner/Configs/Release.xcconfig`, `macos/Runner/Configs/Warnings.xcconfig`, `macos/Runner.xcodeproj/project.xcworkspace/xcshareddata/IDEWorkspaceChecks.plist`, `macos/Runner.xcworkspace/contents.xcworkspacedata`, `macos/Runner.xcworkspace/xcshareddata/IDEWorkspaceChecks.plist`) -> **Verified Clean** (modulo `AppInfo.xcconfig` `com.example.hostelAdmin` ID in Decision 5)
   - `linux/` (10): `linux/runner/my_application.cc` -> **Task 15**; remaining 9 (`linux/.gitignore`, `linux/CMakeLists.txt`, `linux/flutter/CMakeLists.txt`, `linux/flutter/generated_plugin_registrant.cc`, `linux/flutter/generated_plugin_registrant.h`, `linux/flutter/generated_plugins.cmake`, `linux/runner/CMakeLists.txt`, `linux/runner/main.cc`, `linux/runner/my_application.h`) -> **Verified Clean** (modulo `com.example.hostel_admin` ID in Decision 5)
   - `windows/` (18): `windows/runner/main.cpp`, `windows/runner/Runner.rc`, `windows/runner/flutter_window.cpp`, `windows/runner/win32_window.cpp`, `windows/runner/utils.cpp`, `windows/runner/resources/app_icon.ico` -> **Task 15**; remaining 12 (`windows/.gitignore`, `windows/CMakeLists.txt`, `windows/flutter/CMakeLists.txt`, `windows/flutter/generated_plugin_registrant.cc`, `windows/flutter/generated_plugin_registrant.h`, `windows/flutter/generated_plugins.cmake`, `windows/runner/CMakeLists.txt`, `windows/runner/flutter_window.h`, `windows/runner/resource.h`, `windows/runner/runner.exe.manifest`, `windows/runner/utils.h`, `windows/runner/win32_window.h`) -> **Verified Clean** (modulo `BINARY_NAME` / `com.example`)

7. **Root Config, Assets, Documentation & Agent Meta (`<root>` [11] + `assets/` [10] + `docs/` [16] + `reports/` [2] + `.codex/` [1] + `.agents/` [52] = 92 files):**
   - Modified/Reconciled in **Task 16**: `.gitattributes`, `AGENTS.md`, `pubspec.yaml`, `analysis_options.yaml`, `THIRD_PARTY_NOTICES.md`, `README.md`, `docs/assets/readme-hero-light.svg`, `docs/assets/readme-hero-dark.svg`, `docs/assets/readme-architecture-light.svg`, `docs/assets/readme-architecture-dark.svg`, stale doc/report references (`docs/superpowers/specs/2026-12-13-codebase-file-arrangement-design.md`, `docs/superpowers/specs/2026-12-13-dependency-toolchain-update-design.md`, `docs/superpowers/plans/2026-12-13-dependency-toolchain-update.md`, `docs/superpowers/specs/2026-12-13-readme-rewrite-design.md`, `docs/superpowers/plans/2026-12-13-readme-rewrite.md`, `reports/YumaPlayer_UI_and_Optimization_Report_2026-10-27.md`, `reports/YumaPlayer_Implementation_Notes_2026-10-28.md`), plus `assets/images/logo.png` & `assets/images/startup_logo.png` crest spelling & web preload sizing decision.
   - **Verified Clean (no edits needed):**
     - Root & Meta (6): `.gitignore` (unless Decision 6 un-ignores `graph.json`), `.metadata`, `.codex/hooks.json`, `config.example.json`, `pubspec.lock`, `skills-lock.json`
     - `assets/` (8): `assets/fonts/LICENSE.txt`, `assets/fonts/NotoSans-OFL.txt`, `assets/fonts/NotoSans-Regular.ttf`, `assets/fonts/NotoSans-Bold.ttf`, `assets/fonts/Roboto-Regular.ttf`, `assets/images/gpay.png`, `assets/images/phonepe.png`, `assets/images/startup_logo_artwork.png`
     - `docs/` (7): `docs/assets/readme-stack-light.svg`, `docs/assets/readme-stack-dark.svg`, `docs/assets/readme-workflows-light.svg`, `docs/assets/readme-workflows-dark.svg`, `docs/superpowers/plans/2026-12-13-codebase-file-arrangement.md`, `docs/superpowers/specs/2026-12-13-gitignore-update-design.md`, `docs/superpowers/plans/2026-12-13-gitignore-update.md`
     - `.agents/` (52): `.agents/rules/graphify.md`, `.agents/workflows/graphify.md`, plus all 50 upstream skill files under `.agents/skills/{graphify,supabase,supabase-postgres-best-practices}/**` (note only upstream version metadata `0.1.2` vs `CHANGELOG.md` `0.1.9` in `skills/supabase/SKILL.md`)
