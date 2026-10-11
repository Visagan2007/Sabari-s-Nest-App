# Codebase audit — 7 October 2026

Reviewed the Flutter screens, shared services, payment components, dependencies,
platform configuration, and deployed Supabase schema/policies/functions. Changes
are in the working tree. Production schema changes have not been applied.

## Client fixes

| Area | Issue addressed |
| --- | --- |
| Authentication | Cache role lookup per account; load roles from profiles; show a retry on failure; clear old navigation on account changes; preserve password whitespace; handle signups that immediately receive a session. |
| Outpasses | Compare expiry with UTC instants; display IST; convert selected IST times to UTC before inserts; reject invalid/past intervals; correct defaults crossing midnight; verify writes actually affect a row; avoid disposed controller access; preserve optimistic rollback state. |
| Accounting | Preserve paise; clamp each unpaid balance independently; include partial collections; count legacy paid records consistently; show the oldest overdue balance; avoid misleading partial/incomplete breakdowns and fabricated “Paid via UPI” labels. |
| Admin finances | Record full settlement atomically through `mark_rent_paid`; edit rent/deposit together through `update_resident_finances`; validate amounts; make bulk generation idempotent with the resident/month conflict key. |
| Meals | Upsert against the actual resident/date/meal unique key without requiring resident UPDATE permission; prevent old date fetches from overwriting the latest report. |
| Realtime | Debounce and serialize refresh bursts in room, home, outpass, and ticket screens; resync payments after joining; retain queued refreshes after failures; clean up sender-only broadcast channels; verify deletion broadcasts against the database before signing out. |
| Startup | Initialize each dashboard tab on first visit, preserve its state thereafter, and disable hidden animations; use count-only profile/outpass queries rather than fetching IDs. |
| Profile/PDF | Release cropped bitmaps, catch image-picker failures, prevent overlapping avatar actions, preserve rent precision, cache PDF fonts, and wrap long PDF labels. |
| Platforms | Restrict OneSignal to Android/iOS and handle asynchronous failures; permit macOS network requests; avoid missing-keystore casts when configuring Android debug builds; include the Cupertino icon asset required by framework widgets. |

## Database fixes prepared for deployment

File: `supabase/migrations/20261007111143_audit_hardening.sql`.

The deployed database confirmed these issues; the migration fixes them:

- **Critical:** residents could update their own role, room assignment and finance
  fields. Signup copied privileged roles directly from user-editable metadata.
  The migration restricts signup to resident roles and guards protected fields.
- Profiles were readable across all residents, including guardian and finance
  details. Profiles become self/staff only; `get_my_roommates()` returns the
  limited contact fields needed by the room screen.
- Resident outpass inserts could pre-approve requests, while legitimate
  withdrawal had no UPDATE policy. The migration scopes permitted state changes,
  rejects invalid times, enforces one active pass, and expires stale pending as
  well as approved passes using actual instants.
- Avatar upload/upsert had no Storage policies. New policies permit each resident
  to manage only their own avatar path.
- Residents could alter ticket administration fields or add comments/activity to
  another resident's ticket. Ownership and allowed updates are enforced.
- Rent invoices had no resident/month uniqueness guarantee. The migration adds
  it and changes monthly generation to one set-based insert with conflict handling.
- Payment summary/month views ignored partial receipts, null statuses, and IST
  month boundaries. Totals now match the client rules, and the summary respects RLS.
- Meal cutoffs were enforced only in the UI. They are now enforced in RLS using
  IST; staff/warden reporting access is consistent; a redundant unique index is removed.
- Bed letters/numbers could be double-booked during concurrent assignments.
  A canonical unique index prevents this without rewriting existing assignments.
- Random ticket display IDs could collide. New IDs use a sequence, and ticket
  updates record modification/resolution timestamps.
- Deletion RPC now rejects deleting the caller or a privileged account. Sensitive
  helper functions use a fixed search path and explicit execute permissions.

## Verification

- `flutter analyze --no-pub`: passed with no issues.
- Flutter regression suite: **18 tests passed**. Covers IST conversion, currency,
  partial/overpaid/legacy invoices, overdue selection, breakdown integrity,
  concurrent refreshes, retries/disposal, and lazy tab state/ticker behavior.
- Database regression suite: **57 assertions passed** on an isolated PostgreSQL
  18.6 instance using a synthetic fixture matching the deployed schema and roles.
  The live project runs PostgreSQL 17.11; no production test writes were made.
- Web release compilation: passed, including the icon assets and Wasm dry run.
- Android debug compilation: passed (`build/app/outputs/flutter-apk/app-debug.apk`). iOS/macOS builds and device payment,
  push, and image-picker behavior require their respective platforms/devices.
- `git diff --check`: passed.

Flutter's generated test imports do not escape the apostrophe in this workspace
path. Tests and web compilation used the same source/lockfile copied to
`C:/Users/Visagan/.codex/scratch/sabari-audit-20261007`, followed by `flutter pub get`.
This is a tooling-path workaround, not a source change.

To rerun the SQL suite, use an **empty disposable database**, never the live
project, with psql `ON_ERROR_STOP=1` and these files in order:

1. `supabase/tests/audit_fixture.sql`
2. `supabase/migrations/20261007111143_audit_hardening.sql`
3. `supabase/tests/audit_regression.sql`

The fixture creates synthetic Auth/Storage schemas and old policies for testing.
The regression assertions roll back their test data. The migration assumes the
existing deployed tables; it is not a replacement baseline for a new database.

## Deployment and remaining external checks

1. Deploy the reviewed migration to project `pwrptlrltsjqbxbtgfdq` before releasing
   this client. Admin financial actions use its new RPCs. Production deployment
   changes permissions and expires overdue passes, so it is awaiting explicit
   deployment approval.
2. Recheck duplicate invoice/active-pass/canonical-bed groups before deploying.
   Each was zero during the read-only audit. The migration runs in a transaction
   and fails on conflicting records rather than deleting/merging them.
3. Review the six existing privileged profiles against the authorized staff list.
   Fixing signup prevents new escalation but cannot identify whether existing
   privileged profiles were created legitimately. No exploit was established.
4. Verify the collection details in `lib/student/payments/payment_config.dart`.
   They contain an owner verification TODO and construct virtual account numbers
   from room numbers. Their banking validity cannot be established from source.
   Existing values were retained pending the owner's answer.
5. Review legacy outpass timestamps created by the old client, which sent IST
   wall-clock strings without an offset. This change fixes new requests; it does
   not guess and rewrite historical timestamps.
6. The live expiry job runs every 15 minutes; inserts also expire a resident's
   stale requests atomically. No cron schedule was changed. Leaked-password
   protection is disabled in the live Auth settings and requires an owner decision.

Reference for the added icon assets and supported SDK versions:
[Flutter Cupertino Icons changelog](https://pub.dev/packages/cupertino_icons/changelog).
