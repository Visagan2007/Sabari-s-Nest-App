# Autonomous Technical Hardening & Gap Closure Plan

> **For agentic workers:** Execute task-by-task using TDD (`flutter test` on each task's new/updated tests before and after implementation), strictly preserving the 8-layer acyclic architecture and running `.\tooling\verify.ps1 -SkipBuilds` + `graphify update .` at completion.

**Goal:** Close every technical gap in **Sabari's Nest** that requires zero owner decisions, external paid keys, or store credentials — replacing static QR/barcode placeholders, wiring `ticket_comments`, adding profile self-edit, adding password reset/recovery, adding partial rent settlements + monthly ledger PDF export, wiring `public.notifications` + automated monthly billing (`pg_cron`), and adding GitHub Actions CI.

**Architecture:** All changes preserve the repository's 8-layer DAG (`main.dart` -> `{app, auth, admin, student, features, shared, core}` -> `{shared, core}` -> `core/`), keep `admin/` and `student/` completely isolated (0 cross-imports), avoid new pub dependencies by reusing `package:barcode`, `package:pdf`, `package:printing`, and `supabase_flutter`, and maintain full backward compatibility with existing Supabase databases via RPC fallback where appropriate.

**Tech Stack:** Flutter `3.50.3` / Dart `^3.14.0`, `supabase_flutter ^2.18.5`, `barcode ^2.2.9`, `pdf ^3.13.1`, `printing ^5.15.1`, PostgreSQL 17 + RLS + `pg_cron`.

## Global Constraints
- **Excluded (Owner / External Input Required):** Production VPA/bank values (`payment_config.dart`), real emergency phone numbers (`warden_emergency_sheet.dart`), production bundle IDs (`com.example.hostel_admin`), OneSignal REST secrets / paid crash-telemetry SaaS keys, Wi-Fi password policy, and multi-hostel tenancy.
- **Strict Layer Acyclicity:** `admin/` and `student/` never cross-import; neither imports `auth/`; `shared/` imports only `core/` and `shared/`; `features/` never imports `app/`, `auth/`, `student/`, or `admin/`.
- **Single `LoadStateView` Invariant:** Panels embedded inside `StudentTicketDetailScreen` (`TicketCommentsPanel`) must use `ListenableBuilder` around `LoadStateController` (matching `TicketActivityPanel`), never nesting a second `LoadStateView` (required by `test/student/student_safety_test.dart`).
- **Database View Contract:** Keep the exact 4 public summary views (`admin_active_outpasses`, `current_month_rent_summary`, `occupancy_summary`, `today_diner_summary`) verified by `supabase/tests/data_api_fresh_restore.sql`.
- **Verification:** Windows verification runs through `.\tooling\verify.ps1 -SkipBuilds`, and `graphify update .` runs after all code modifications.

## Review Focus
1. **RLS on `ticket_comments` author lookup:** Residents cannot `SELECT` staff rows in `public.profiles` (`profiles_read`); `TicketCommentsRepository` must only join `profiles` when `isStaff == true`, and render `'You'` vs `'Hostel Staff'` safely for residents.
2. **Test harness compatibility on existing detail/dashboard mocks:** Existing `MockClient` tests return a ticket `Map` or `[]` for unknown routes; new panels (`TicketCommentsPanel`, `NotificationsBellButton`) must fail/empty-handle gracefully without crashing or altering `LoadStateView` counts, and must gate startup requests on `accountVerified` where tested.
3. **`pg_cron` privilege compatibility:** `generate_monthly_rent_invoices()` must use `private.assert_staff_or_service(...)` rather than `private.is_staff()` so `pg_cron` (`postgres`, `auth.uid() IS NULL`) can run it while residents remain blocked (`42501`).
4. **Input / Barcode edge cases:** `EncodedBarcodePainter` and `BarcodeCustomPainter` must handle empty strings, non-ASCII/unsupported Code-128 control characters, and zero/non-finite sizes without throwing `BarcodeException` during paint.
5. **Currency & overpayment precision in `record_rent_payment`:** All client/server calculations must validate finite positive amounts, prevent `NaN`/`Infinity`, preserve `amount_paid` accurately, and compute `'paid' | 'partial' | 'pending'` consistently with `RentInvoiceMetrics`.

---

### Task 1: Real Scannable QR & Code-128 Barcodes
**Files:**
- Create: `lib/shared/widgets/barcode_painter.dart`
- Modify: `lib/features/outpass/outpass_painters.dart`
- Modify: `lib/features/outpass/outpass_active_pass_view.dart`
- Modify: `lib/student/profile/profile_digital_id_card.dart`
- Test: `test/shared/widgets/barcode_painter_test.dart`, `test/features/outpass/outpass_painters_test.dart`, `test/student/profile/profile_components_test.dart`

**Interfaces:**
- Produces: `EncodedBarcodePainter({required String data, required Barcode barcode, required Color color, EdgeInsets padding = EdgeInsets.zero})` in `lib/shared/widgets/barcode_painter.dart`.
- Updates: `BarcodeCustomPainter({required Color color, String? data})` in `lib/features/outpass/outpass_painters.dart`.

- [ ] **Step 1:** Write failing tests in `test/shared/widgets/barcode_painter_test.dart` and expand `test/features/outpass/outpass_painters_test.dart` asserting distinct pass payloads produce distinct bar geometries while preserving empty-size/fallback guards.
- [ ] **Step 2:** Implement `EncodedBarcodePainter` using `package:barcode` (`Barcode.code128()`, `Barcode.qrCode()`), guarding `Size` and `BarcodeException`.
- [ ] **Step 3:** Wire `BarcodeCustomPainter(color: ..., data: qrPayload)` into `OutpassActivePassView._buildBarcodeBox` and wire `EncodedBarcodePainter` (`Barcode.qrCode()`) into `ProfileDigitalIdCard` when `userId.trim().isNotEmpty` (keeping fallback icon for empty `userId`).
- [ ] **Step 4:** Run `flutter test test/shared/widgets/barcode_painter_test.dart test/features/outpass/outpass_painters_test.dart test/features/outpass/outpass_subwidgets_test.dart test/student/profile/profile_components_test.dart` via junction/verify and verify PASS.

---

### Task 2: Ticket Conversation Thread & Internal Staff Notes (`public.ticket_comments`)
**Files:**
- Create: `lib/features/tickets/ticket_comments_repository.dart`
- Create: `lib/features/tickets/ticket_comments_panel.dart`
- Modify: `lib/admin/admin_ticket_detail_screen.dart`
- Modify: `lib/student/student_ticket_detail_screen.dart`
- Test: `test/features/tickets/ticket_comments_test.dart`, update `test/admin/admin_ticket_detail_screen_test.dart` & `test/student/student_ticket_detail_screen_test.dart`

**Interfaces:**
- Produces: `TicketComment`, `TicketCommentsPage`, `TicketCommentsRepository(SupabaseClient client, {bool isStaff = false})` (`fetch(String ticketId)`, `addComment({required String ticketId, required String message, bool isInternal = false})`), and `TicketCommentsPanel({required String ticketId, bool isStaff = false, bool canReply = true, int revision = 0, SupabaseClient? client})`.

- [ ] **Step 1:** Write failing unit & widget tests in `test/features/tickets/ticket_comments_test.dart` covering public replies, internal staff notes (`is_internal = true`), resident RLS-safe author labeling (`You` vs `Hostel Staff`), empty/long validation, and session-mismatch cancellation.
- [ ] **Step 2:** Implement `TicketCommentsRepository` and `TicketCommentsPanel` (using `ListenableBuilder` around `LoadStateController`, `RefreshCoordinator`, connection-ambiguity guard, and `>= 48x48` controls).
- [ ] **Step 3:** Wire `ticket_comments` Realtime filtering and `TicketCommentsPanel` into `AdminTicketDetailScreen` (`isStaff: true`) and `StudentTicketDetailScreen` (`isStaff: false`, `canReply: s != 'closed' && s != 'rejected'`).
- [ ] **Step 4:** Update/verify `admin_ticket_detail_screen_test.dart`, `student_ticket_detail_screen_test.dart`, `student_safety_test.dart`, and `ticket_comments_test.dart`.

---

### Task 3: Resident & Staff Profile Self-Edit
**Files:**
- Create: `lib/shared/utils/input_validation.dart`
- Modify: `lib/auth/input_validation.dart` (re-export `lib/shared/utils/input_validation.dart`)
- Create: `lib/shared/widgets/edit_profile_dialog.dart`
- Modify: `lib/student/student_profile_screen.dart`
- Modify: `lib/admin/dashboard/admin_profile_screen.dart`
- Test: `test/shared/widgets/edit_profile_dialog_test.dart`, expand `test/student/student_profile_screen_test.dart` & `test/admin/admin_dashboard_test.dart`

**Interfaces:**
- Produces: `showEditProfileDialog(BuildContext context, {required String initialName, required String initialPhone, String? initialInstitution, String? initialGuardianName, String? initialGuardianPhone, required bool includeResidentFields})`.

- [ ] **Step 1:** Write failing validation and dialog tests in `test/shared/widgets/edit_profile_dialog_test.dart` and profile update tests in `student_profile_screen_test.dart` and `admin_dashboard_test.dart`.
- [ ] **Step 2:** Move validators to `lib/shared/utils/input_validation.dart` (re-exported by `lib/auth/input_validation.dart`) and implement `showEditProfileDialog`.
- [ ] **Step 3:** Update `StudentProfileScreen` to fetch & display `guardian_name` / `guardian_phone` and wire the `Edit` action (updating only RLS-allowed contact columns with session verification and refresh), and wire `Edit` on `AdminProfileScreen` (`name`, `phone`).
- [ ] **Step 4:** Run profile and dialog tests and verify PASS.

---

### Task 4: Password Reset & Recovery Flow
**Files:**
- Modify: `lib/app/auth_session_state.dart`
- Create: `lib/auth/password_recovery_sheet.dart` (`showForgotPasswordSheet`, `ResetPasswordScreen`)
- Modify: `lib/auth/login_screen.dart`
- Modify: `lib/main.dart`
- Test: `test/auth/password_recovery_test.dart`, expand `test/app/auth_gate_test.dart`

**Interfaces:**
- Produces: `AuthSessionState.isPasswordRecovery`, `showForgotPasswordSheet(BuildContext context, {SupabaseClient? client})`, `ResetPasswordScreen({VoidCallback? onComplete, Future<void> Function()? onSignOut, SupabaseClient? client})`.

- [ ] **Step 1:** Write failing tests in `test/auth/password_recovery_test.dart` and `test/app/auth_gate_test.dart` covering OTP recovery submission, password strength validation (`>= 6` chars matching signup), and `AuthGate` routing on `AuthChangeEvent.passwordRecovery`.
- [ ] **Step 2:** Add `isPasswordRecovery` to `AuthSessionState` and implement `showForgotPasswordSheet` + `ResetPasswordScreen`.
- [ ] **Step 3:** Wire `'Forgot password?'` onto `LoginScreen` and route `passwordRecovery` in `AuthGate` (`lib/main.dart`).
- [ ] **Step 4:** Run auth and recovery tests and verify PASS.

---

### Task 5: Admin Rent Ledger Partial Payments, Itemization & Monthly PDF Export
**Files:**
- Modify: `lib/admin/rent/rent_ledger_models.dart`
- Modify: `lib/admin/rent/rent_ledger_repository.dart`
- Create: `lib/admin/rent/rent_ledger_pdf_service.dart`
- Modify: `lib/admin/rent/rent_ledger_dialogs.dart`
- Modify: `lib/admin/rent/rent_ledger_widgets.dart`
- Modify: `lib/admin/rent_ledger_screen.dart`
- Test: `test/admin/rent_ledger_pdf_service_test.dart`, expand `test/admin/rent_ledger_screen_test.dart` & `test/admin/rent_ledger_components_test.dart`

**Interfaces:**
- Produces: `RentLedgerRepository.recordPayment({required String invoiceId, required num paymentAmount, required num currentPaid, required num amountDue, String? paymentMethod, String? reference})`, `RentLedgerPdfService.build(...)` & `.share(...)`, `showRecordPaymentDialog(...)`.

- [ ] **Step 1:** Write failing tests for partial/full payment status computation (`RentInvoiceMetrics.isPartial`), `recordPayment` RPC + fallback, and `RentLedgerPdfService.build` PDF byte generation.
- [ ] **Step 2:** Update models, repository (`42703` fallback for itemization/method columns + `record_rent_payment` RPC with direct `rent_ledger.update` fallback), and `RentLedgerPdfService`.
- [ ] **Step 3:** Add `showRecordPaymentDialog` (`UPI` / `Cash` / `Bank Transfer` + optional reference), optional `room_rent` + `mess_charges` breakdown inputs, partial badge on `RentResidentRow`, and Export PDF button on `RentLedgerScreen`.
- [ ] **Step 4:** Run all rent ledger tests and verify PASS.

---

### Task 6: In-App Notifications Feed, Supabase Automation Migration & GitHub Actions CI
**Files:**
- Create: `supabase/migrations/20261218000000_notifications_cron_and_rent_payment.sql`
- Modify: `supabase/combined_schema_backup.sql`
- Modify: `supabase/tests/audit_regression.sql`
- Create: `lib/features/notifications/notifications_repository.dart`
- Create: `lib/features/notifications/notifications_sheet.dart`
- Modify: `lib/admin/admin_dashboard.dart`
- Modify: `lib/student/student_dashboard.dart`
- Create: `.github/workflows/ci.yml`
- Test: `test/features/notifications/notifications_test.dart`

**Interfaces:**
- Produces: `AppNotification`, `NotificationsRepository`, `NotificationsBellButton({bool enabled = true, SupabaseClient? client})`, Postgres `public.record_rent_payment(...)` RPC, `pg_cron` job `'generate-monthly-rent-invoices'`, notification triggers on `profiles`, `outpasses`, `tickets`, `ticket_comments`, `rent_ledger`.

- [ ] **Step 1:** Write failing tests in `test/features/notifications/notifications_test.dart` covering notification fetching, unread badge counts, mark-read / mark-all-read, and disabled/unverified no-op behavior (`enabled: false`).
- [ ] **Step 2:** Author `supabase/migrations/20261218000000_notifications_cron_and_rent_payment.sql`, sync `supabase/combined_schema_backup.sql` (preserving the exact 4 public views and explicit table `GRANT`s), and extend `supabase/tests/audit_regression.sql`.
- [ ] **Step 3:** Implement `NotificationsRepository` & `NotificationsBellButton` + `NotificationsSheet`, and mount into `AdminDashboardScreen` & `StudentDashboardScreen` (gated by `widget.accountVerified` on resident startup!).
- [ ] **Step 4:** Create `.github/workflows/ci.yml` automating Flutter format/analyze/test and Postgres 17 SQL test suites.
- [ ] **Step 5:** Run `.\tooling\verify.ps1 -SkipBuilds` and `graphify update .`, confirming 0 analyzer issues, 0 format diffs, and all tests passing.
