# Codebase cleanup — 13 October 2026

Audited Dart imports and declarations, dependencies, Flutter assets, native
resource references, tests, and supporting scripts. Existing changes in active
screens and shared motion code were retained.

## Removed unused code

- `lib/features/student_complaints_screen.dart`: unreachable from the app.
  The dashboard uses `StudentTicketsScreen`; three safety tests now exercise it.
- `lib/student/payment_history_screen.dart`: unreachable from the app.
  `StudentPaymentsScreen` and its `HistoryTab` provide the active history UI;
  both safety tests now exercise that path.
- Five stock Android `mipmap-*/ic_launcher.png` files, totaling 4,181 bytes.
  The manifest uses `launcher_icon`; its adaptive foreground/background remain.
- `loadAccountRole`, whose only application caller was the removed complaints
  screen, and its obsolete helper-specific test. Active account profile and
  authorization tests remain.
- Unused `StudentHomeTab` alias, outpass history card index parameter, three
  theme getters and their color constants, duplicate payment error storage,
  and redundant forwarding/lookup code.

All 65 remaining Dart library files are reachable from `lib/main.dart`, including
conditional platform exports. All dependencies, declared Flutter images and the
shader have runtime or tooling uses.

## Reduced repeated work

| Area | Change |
|---|---|
| Student tickets | One traversal for filtering and summary counts; search strings are normalized only when a query is present. |
| Admin tickets | Parse each creation date once before sorting; reuse constant priority weights. |
| Room and rent lists | Use indexed iteration instead of searching the full list for each animation index. |
| Payments | Send one notification through the load-state listener for each state transition; update or clear data before notifying. |
| Auth validation | Reuse compiled email and phone regular expressions. |
| Mess management | Reuse the resident lookup instead of constructing duplicate name/avatar maps. |
| Dashboard notices | Select the highest-priority, oldest snapshot in one pass instead of allocating and sorting a candidate list. |

## Verification

- `tooling/verify.ps1 -SkipBuilds`: formatting passed, analyzer reported no issues,
  and 145 tests passed. One unsupported shader-backdrop test was skipped.
- `flutter build apk --debug --no-pub`: passed, including Android resource linking.
- `flutter build web --no-pub`: release build passed.
- `git diff --check`: passed.

Runtime performance was not profiled on a device. Unreachable Dart code and
unused native resources may already be excluded by release compilation and
resource shrinking; their removal is primarily source cleanup. The runtime
improvements above come from avoiding repeated work in active code. Database
definitions and deployed backend state were not changed.
