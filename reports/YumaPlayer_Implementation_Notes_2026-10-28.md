# YumaPlayer research implementation

> [!NOTE]
> **Historical snapshot (2026-10-28):** Records implementation and verification counts (`217 passed, 1 skipped`, pre-reorganization file layout) as of 28 October 2026.

Updated 28 October 2026. These changes apply the hostel-relevant recommendations from the UI and optimization report using native Flutter components and the app's existing motion system.

## Implemented user experience

- **Adaptive navigation:** student and admin shells retain the liquid-glass bottom bar on compact screens, use a navigation rail from 1000 logical pixels, and show extended labels from 1280 pixels. The content stays in the same element position when resizing, preserving tab state and entered values. Short viewports can scroll the rail.
- **Reachable search:** ticket lists and the room matrix keep search/filter controls pinned while summaries scroll away. Ticket and room views have interactive scrollbars.
- **Explicit row actions:** swiping a ticket reveals a labeled action. Opening detail requires an explicit tap; existing visible detail actions and cancellation confirmation remain available.
- **Compact payment details:** the balance card expands its real billing breakdown, resident details, and unpaid-month count. Status changes use the existing motion switcher. Expanding the card never starts a payment or marks an invoice paid.
- **Progressive signup feedback:** a scoped progress indicator tracks the four required fields. Inline validation appears after leaving a field or submitting; input widgets and entered values remain mounted. Emergency contact remains optional.
- **Actual ticket history:** both detail screens show up to 30 recorded activity events with their stored timestamps. A separate retry handles activity failures without hiding ticket details. The cancellation action appears before history. No past steps or actor names are invented.
- **Loading continuity:** initial skeletons follow the shape of the screen; existing retained-content and failure/retry behavior remain authoritative. The existing reduced-motion-aware shimmer drives the placeholders.

## Implemented foundations and optimizations

| Report item | Implementation |
|---|---|
| O1 - iOS Reduce Motion | Shared runtime preference scope observes platform accessibility changes, including the separate iOS `reduceMotion` signal. Navigation keeps its own timing and uses the shared preference. |
| O2 - hidden/background refresh | Retained tabs expose activity through an inherited scope. Automatic invalidations merge while hidden/backgrounded and reconcile when visible. Explicit refreshes and mutation reconciliation stay immediate. |
| O3 - growing ticket payloads | Admin lists request 40 rows plus a look-ahead row. Keyset cursors include timestamp and ID; priority ordering uses bounded semantic buckets. Server filters/search and separate exact counters preserve whole-dataset totals. Late pages cannot replace a newer filter/search result. Full descriptions stay in the existing detail query. |
| O4 - duplicate rent summary reads | Home and Payments share a client/user-scoped repository, a short cache, and valid-generation in-flight requests. Auth changes clear the cache. Invalidation prevents an older response from repopulating the cache or satisfying a new reconciliation. Older unpaid invoices remain part of the total. |
| O5 - avatar decoding | Shared avatars bound decoded dimensions by logical diameter and device pixel ratio, preserving an initial/icon while loading or after image failure. This reduces decoded-image work; it does not resize network downloads. |
| O6 - full-screen auth blur | The blur now filters the mesh child directly. The original tint is separate, and animation pauses with app inactivity, reduced motion, or disabled tickers. |
| O8 - list work | Keyed sliver child lookup uses an index, and reconciliation avoids scanning for rows that are known to be new. Existing insertion/removal, focus, and rapid-update behavior remain covered. |

Refresh/reconnect, account-switch, stale-response, partial-failure, and payment-settlement semantics remain part of the verification requirements. A failed UPI launch/return cannot be turned into an animated success state.

Literal asterisk searches use an escaped case-insensitive regular expression, because PostgREST treats `*` as a wildcard alias in ILIKE patterns. Normal text searches retain ILIKE. See the documented [PostgREST filtering operators](https://docs.postgrest.org/en/v14/references/api/tables_views.html#operators).

## Existing and conditional recommendations

The existing shared-axis routes, spring press, animated sheets/dialogs, keyed lists, image fades, gradients, glass shader caching/fallbacks, keyboard semantics, and state-preserving tabs are retained. The new work extends these primitives without introducing another animation framework or Compose dependencies.

The report's conditional O7 dashboard aggregation RPC/index work requires deployed query plans and request timings; it is not introduced speculatively for a fixed 44-bed dashboard. Generic filter/sort memoization also remains conditional on large-history profiling. The implemented ticket paging and indexed list lookup address the source-backed growth paths first.

Image-driven palettes, delayed marquee, sensor parallax, and elaborate morphing/repulsion effects remain optional design trials from the report. Particle splash, music waveforms, synchronized lyrics engines, and video backgrounds remain deferred as recommended. The useful lyrics-inspired visual hierarchy is applied to real ticket history.

No database migration or new package is required for this implementation. Ticket activity uses the existing table, SELECT policy, index, and realtime channel. Payment summaries retain the existing missing-RPC fallback.

## Verification

- `tooling/verify.ps1 -SkipBuilds`: passed dependency resolution, formatting, static analysis, and the full regression suite: **217 passed, one existing test skipped**.
- `flutter build apk --debug --no-pub`: passed against the final source. APK: `build/app/outputs/flutter-apk/app-debug.apk`.
- `flutter build web --no-pub`: passed against the final source. Web output: `build/web/`.
- Headless Chrome smoke checks: sign-in and signup rendered at mobile and desktop widths with no page exceptions. The actual rendered signup progress and form layout were visually inspected. No account was submitted or created during these checks.
- `git diff --check`: passed.
- `graphify update .`: completed with 2,914 nodes and 4,107 edges.

Regression coverage includes iOS motion preference changes, navigation resizing/state preservation, large-text layouts, skeleton slow feedback, ticket paging and stale-page races, literal search characters, safe swipe behavior, real activity scope/failure/stale responses, cached-content retention, duplicate-write protection, refresh debounce/visibility/lifecycle, account changes, and unpaid balance correctness.

Source-based optimizations are not claimed as measured battery or frame-time gains. Those require physical-device profiling in profile mode; iPhone/device behavior was not exercised on hardware during this implementation.
