# Sabari’s Nest: YumaPlayer UI, Animation and Optimization Report

Prepared 27 October 2026 · Source review and current-documentation research

## Recommendation

Use YumaPlayer as a design reference and implement selected patterns with Sabari’s Nest’s existing Flutter components. The strongest additions are **sticky search and collapsing headers, clearer status transitions, compact expandable detail panels, screen-shaped loading skeletons, contextual swipe actions, and adaptive navigation for wider screens**.

Your app already has a substantial motion system: shared-axis page transitions, spring presses, animated sheets and dialogs, keyed animated lists, shimmer, animated filters, and liquid-glass navigation. The next improvement should come from applying these consistently to hostel workflows.

Before expanding visual effects, address the **iOS Reduce Motion gap**, reduce redundant background refreshes, and bound growing ticket/history payloads. Full-screen animated blur is a profiling priority. Performance benefits described below are expected opportunities supported by source inspection; no speed, memory, or battery improvements have been measured.

## 1. What was examined

All four supplied inputs were used. Both ZIPs passed full CRC integrity checks. Their manifests and all catalog rows were analyzed; selected Kotlin implementations were inspected in detail and compared with the current Sabari’s Nest working tree, including its uncommitted glass/shader changes.

| Input | Verified finding |
|---|---|
| [YumaPlayer-main.zip](<C:/Users/Visagan/Downloads/YumaPlayer-main.zip>) | 2,481 entries including directories; **1,994 actual files**, including **1,449 Kotlin files**; 40,558,251 uncompressed bytes. |
| [YumaPlayer_UI_Animations_Extracted.zip](<C:/Users/Visagan/Downloads/YumaPlayer_UI_Animations_Extracted.zip>) | **1,186 files**: 950 preserved originals, 209 focused duplicate copies, 21 quick-use Kotlin files, and six support files. |
| [YumaPlayer_UI_Animation_Catalog.csv](<C:/Users/Visagan/Downloads/YumaPlayer_UI_Animation_Catalog.csv>) | **672 unique original UI Kotlin paths**; 209 static animation/drawing/gesture candidates and 463 unflagged paths. |
| [YumaPlayer_UI_Feature_Map.md](<C:/Users/Visagan/Downloads/YumaPlayer_UI_Feature_Map.md>) | 18 visual feature groups; useful for source navigation. |

All 950 preserved originals and 209 focused copies match their corresponding files in the full archive byte for byte. The external map and catalog also match their embedded copies. Quick-use contains 19 unchanged originals and two added bridges.

The catalog’s overlapping tags include Screen UI (290), General UI (158), Animation (86), Design system (70), Player/sheet (58), Navigation (31), Lyrics (22), Splash (16), Animated background (11), Shimmer/loading (7), Glass/blur (5), and Morphing transitions (1). These are static classification counts, **not counts of independent working animations**.

Embedded instructions, comments, and quick-use guidance were treated as reference material. Archive code was not executed. This was a selective source audit, not a line-by-line review of every archived file, a standalone Compose build, or a live usability/performance test. No app source or database changes were made.

### Compatibility

YumaPlayer is Android Kotlin/Jetpack Compose source. Sabari’s Nest is Flutter, with installed Flutter **3.47.8 / Dart 3.13.7**, app version **0.1.0+1**, and the `animations` package already present at **3.0.0**. Principal recommendations can use the existing framework and dependency set. See [pubspec.yaml](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/pubspec.yaml:4>) and [pubspec.lock](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/pubspec.lock:4>).

`QUICK_USE_COMPOSE` is not a Flutter library. Its animation-disable bridge defaults to false and does not automatically inherit platform accessibility settings. Yuma’s Compose, Haze, Coil, Android RenderEffect, and RuntimeShader implementations require different Flutter implementations and platform checks.

## 2. Existing app capabilities to retain

| Capability already present | Evidence and implication |
|---|---|
| Shared motion rhythm | [AppMotion](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/core/motion.dart:9>) defines 150/300/450/500 ms durations, spring press, cubic curves, and bounded 50 ms stagger. Extend this system. Navigation deliberately has independent timing. |
| Page, sheet and dialog transitions | [Page transitions](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/core/motion.dart:257>) preserve native iOS/macOS interactive back behavior; [modal helpers](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/core/motion.dart:333>) already animate sheets and dialogs. |
| Lazy, persistent tabs | [LazyIndexedStack](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/shared/lazy_indexed_stack.dart:35>) builds visited tabs, retains their state, and disables inactive tickers, input, focus, and semantics. |
| Liquid-glass navigation | [Current navigation](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/shared/liquid_glass_navigation_bar.dart:47>) includes animated selection/pressure, shader fallback, high-contrast treatment, keyboard focus, selected semantics, and 48 px targets. |
| Loading and retained content | [App state widgets](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/shared/app_state_widgets.dart:34>) support loading/empty/error/cached states and slow-loading feedback; [dashboard skeletons](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_dashboard.dart:855>) already shimmer. |
| Animated lists and filters | [MotionSliverList](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/core/motion.dart:692>) animates keyed changes; [student ticket controls](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_tickets_screen.dart:1053>) already animate segments, icons, labels, search, and filter chips. |
| Some responsive layout | [Admin tickets](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_tickets_screen.dart:584>) switch to a two-column grid at 900 px. Wider-screen improvements should build on this existing behavior. |
| Data-refresh safeguards | [RefreshCoordinator](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/shared/refresh_coordinator.dart:5>) coalesces refreshes; [payments controller](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/payments/payments_controller.dart:123>) already serializes requests and retains successful content. |

## 3. Assessment of all 18 reference feature groups

**Priority:** P1 = strong next increment; P2 = useful after the foundation; P3 = optional polish. “Existing” means refine the current implementation. Effort describes relative integration complexity, not a delivery estimate. Source IDs resolve in section 8.

| # | Yuma feature | Fit for Sabari’s Nest | Decision / priority | Effort |
|---|---|---|---|---|
| 1 | Animated home backgrounds [Y1] | Restrained tonal glow on auth or a dashboard header. Current auth already has animated mesh. | Existing; profile first. Additional particles/snow/lava P3. | Medium–large |
| 2 | Particle explosion splash [Y2] | A short logo reveal can establish identity, while data loads independently. | Defer the particle subsystem; a simple fade is sufficient. | Large for full system |
| 3 | Morphing artwork header [Y3] | Collapse a resident/profile or dashboard summary into a compact pinned title/status. | Add restrained scroll-linked header, P2. | Medium |
| 4 | Mini-to-full player sheet [Y4] | Compact rent breakdown, ticket detail, receipt, or filters expanding into a focused panel. | Adapt the interaction with existing modal helpers, P1. | Medium |
| 5 | Kinetic album-cover motion [Y5] | Small card press/expand feedback is useful; album playback scaling has little workflow relevance. | Existing press motion; elaborate kinematics P3. | Small–medium |
| 6 | Mini-player swipe dismissal [Y6] | Dismiss a reversible notice or temporary banner with a clear undo path. | Optional P2; choose actions that can actually be undone. | Medium |
| 7 | Glass/haze [Y7] | Selective navigation and sheet surfaces. | Existing; refine contrast, bounds, and fallback before expanding, P2. | Medium |
| 8 | Elastic animated bottom navigation [Y8] | Current bar already provides selection/pressure feedback. | Existing; additional repulsion/drag polish P3. Keep destinations discoverable. | Medium |
| 9 | Shimmer loading [Y9] | Skeletons matching resident rows, ticket cards, room occupancy, and payment summary. | Existing primitive; improve coverage and geometry, P1. | Small–medium |
| 10 | Wave/equalizer [Y10] | Decorative header accent only; little value for routine hostel tasks. | Defer. Never imply transaction progress with an unrelated wave. | Small–medium |
| 11 | Marquee/fading edges [Y11] | One selected, overflowed notice title could scroll after a pause. | P3. Prefer multiline text/full detail for names, tickets, amounts, and instructions. | Small |
| 12 | Draggable scrollbar [Y12] | Long rent histories, resident lists, and admin queues, especially with mouse input. | Add where data length warrants it, P2; pair with pagination/search. | Small–medium |
| 13 | Expressive pull-to-refresh [Y13] | Consistent refresh feedback and correct insets across scrollable screens. | Existing refresh foundation; standardize presentation, P1. | Small |
| 14 | Queue swipe reveal [Y14] | Reveal explicitly labeled ticket actions, then require a tap to act. | Prototype for suitable rows, P2. Preserve cancellation confirmation. | Medium |
| 15 | Animated lyrics/focused scrolling [Y15] | Borrow current-step styling for ticket or outpass status; optional history timeline when real event data exists. | Adapt the visual hierarchy, P2. Synchronized lyrics/automatic focus-scrolling are unnecessary. | Medium |
| 16 | Header gradients [Y16] | Themed section hierarchy for Payments, Tickets, My Room, and Outpass. | Refine existing colors/gradients, P1. | Small |
| 17 | Image-driven palette and blur [Y17] | Optional photo/header accent with contrast-safe fallback. | P3. Preserve stable semantic colors for money and status. | Medium |
| 18 | Video canvas artwork [Y18] | No demonstrated benefit for hostel management. | Defer; adds decoding, downloading, and lifecycle work. | Large |

One map correction matters: **`GlassScaffold.kt` provides a transparent scaffold; it does not implement the blur itself.** The actual navigation haze is in `FloatingNavigationToolbar.kt` [Y7].

## 4. Recommended UI additions, applied to real screens

### A. Sticky search and collapsing summaries — first UI increment

Keep search/filter controls reachable while ticket or room content scrolls. Collapse large summaries into a compact title plus essential status, rather than letting filters disappear far above the current position. Admin tickets already place header/search/filter content before rows in a `CustomScrollView`; the room matrix has filters inside a larger scrolling view. Targets: [admin tickets](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_tickets_screen.dart:544>) and [room matrix](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/room_matrix_screen.dart:1951>).

Flutter’s [SliverAppBar](https://api.flutter.dev/flutter/material/SliverAppBar-class.html) supports scroll-linked collapse and pinned/floating behavior. Use a short, text-led header with stable title semantics and visible active-filter count. Prototype the room matrix separately because its existing scroll structure differs.

### B. Meaningful status changes and expandable detail — first/second increment

Animate a ticket/outpass status badge changing, a receipt becoming available, or a rent summary expanding into its breakdown. Reuse `MotionSwitcher`, `MotionSize`, and current sheet helpers. A compact detail panel can retain context while showing the next action.

Existing entry points include [payment receipt dialog](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_payments_screen.dart:158>), [ticket detail navigation](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_tickets_screen.dart:1832>), and [profile image dialog](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_profile_screen.dart:360>). Use object continuity/Hero transitions only where the same visible object continues into detail. `HeroStatementCard` is a component name, not evidence that a Flutter Hero transition already exists.

For draggable panels, Flutter’s [DraggableScrollableSheet](https://api.flutter.dev/flutter/widgets/DraggableScrollableSheet-class.html) supports snap sizes and coordinated scrolling through its supplied controller. Provide an explicit handle/open/close action and keyboard support; desktop mouse behavior differs from touch.

Animate **confirmed state**. Opening a UPI app does not establish hostel settlement, as the [existing payment documentation](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/README.md:71>) already explains. A historical timeline additionally requires real timestamped events; current status alone cannot reconstruct history.

### C. Better skeletons and refresh continuity — first increment

Match skeleton geometry to the content that will replace it. Keep card height, avatar space, and primary labels stable. During refresh, retain useful cached content with a small refresh indicator or failure/retry message. Use the existing reduced-motion-aware shimmer; do not restart entrance animations for every refetch.

### D. Contextual row actions — second increment

Prototype swipe reveal on ticket rows with explicit labels such as “View details” or an applicable status action. Keep equivalent visible menu/button actions for keyboard, screen-reader, and desktop users. Trigger a meaningful mutation after an intentional tap. [Ticket cancellation already has confirmation](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_tickets_screen.dart:755>); retain it. Haptics also already exist, so add them only where feedback is currently missing.

### E. Adaptive navigation — second increment

The [student shell](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_dashboard.dart:264>) has Home, My Room, Payments, Tickets, and Outpass, and currently renders bottom navigation at all widths. Introduce a width-aware navigation rail/wider content layout for tablet, desktop, and web, preserving selected destination, tab state, and focus. Derive breakpoints from content fit and large-text testing.

### F. Progressive forms — supplementary usability work

The [signup form](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/auth/signup_screen.dart:379>) has seven personal/guardian fields. Short sections, focused validation, and a clear completion/progress treatment could help. Preserve typed values and support back navigation. Outpass already has an [itinerary preview](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/features/student_outpass_screen.dart:3415>), presets, and quick chips; refine those rather than rebuilding the entire form. This is a source-derived usability proposal, not a measured completion-rate improvement or a direct Yuma feature.

## 5. Optimizations to include

### O1. Complete iOS Reduce Motion handling — highest priority

**Confirmed gap:** [AppMotion.reducedOf](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/core/motion.dart:25>) reads `disableAnimations`; the [navigation predicate](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/shared/liquid_glass_navigation_bar.dart:87>) combines `disableAnimations` and `accessibleNavigation`. Neither reads the separate engine `reduceMotion` signal.

The installed SDK and current official docs distinguish these: [MediaQueryData.disableAnimations](https://api.flutter.dev/flutter/widgets/MediaQueryData/disableAnimations.html) does not represent iOS Reduce Motion; [AccessibilityFeatures.reduceMotion](https://api.flutter.dev/flutter/dart-ui/AccessibilityFeatures/reduceMotion.html) covers that request. Consolidate a shared accessibility policy that includes the relevant platform signals and reacts when settings change. Retain navigation’s independent animation timings while sharing the preference signal.

**Verify:** toggle iOS Reduce Motion while the app is open; test routes, auth mesh, shimmer, sheets, and navigation. Existing tests that inject `MediaQuery.disableAnimations` do not prove this separate signal is handled. Effort: small–medium.

### O2. Reduce overlapping refresh work in visited tabs — high priority

**Confirmed structure:** [LazyIndexedStack](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/shared/lazy_indexed_stack.dart:70>) keeps visited pages mounted. Their subscriptions remain alive until disposal. A profile event on [admin home](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_dashboard.dart:108>) schedules three refreshes, while other mounted admin screens observe overlapping tables. Ticker suspension addresses animation; [TickerMode](https://api.flutter.dev/flutter/widgets/TickerMode-class.html) does not manage database subscriptions.

Use a shared, role/user-scoped repository and invalidation stream where practical. Alternatively mark inactive screens dirty, then perform one resync when shown. Keep critical badge/summary freshness and reconnect/resume reconciliation. Payments already have [resume sync](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_payments_screen.dart:57>) and [rejoin sync](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/payments/payments_controller.dart:91>).

**Verify:** visit every tab, change one resident/invoice, and compare channels, request count, refresh bursts, and return-to-tab correctness. Supabase documents per-subscriber authorization work for [Postgres Changes](https://supabase.com/docs/guides/realtime/postgres-changes#scaling-postgres-changes); there is no demonstrated need to replace the app’s entire realtime architecture. Effort: medium–large.

### O3. Bound ticket/history queries and separate summary counts — high priority

[Admin tickets](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_tickets_screen.dart:126>) currently request tickets, full description, categories, and resident details without an explicit page limit. [Status counters](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_tickets_screen.dart:150>) then scan the returned list.

Add bounded pages, server-side filters/search, deterministic ordering with `(created_at, id)` as a cursor candidate, list-specific columns, and detail loading on opening a ticket. Supabase also provides [bounded range queries](https://supabase.com/docs/reference/dart/range). A stable cursor is preferable for a frequently changing history; validate it against actual sort/filter semantics. Keep overall counters independent of the loaded page, including any server response cap. Validate supporting indexes with actual plans before proposing schema changes.

**Verify:** large seeded histories, identical timestamps, filters, new records arriving mid-scroll, and whole-dataset counter accuracy. Effort: medium–large.

### O4. Share rent summaries between Home and Payments — high priority

[Student Home](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_home_screen.dart:172>) loads resident ledger history and computes a snapshot. The [payments repository](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/payments/payments_repository.dart:31>) already prefers `get_my_payment_summary`.

Share a user-scoped summary snapshot/invalidation path so both screens consume the same data and avoid duplicate work. Preserve the current fallback/error behavior and clear cached financial data on account change. Older unpaid invoices must remain included; fetching only the newest invoice would change the balance meaning.

**Verify:** multiple outstanding months, partial settlement, realtime updates, offline refresh, account switching, and UPI return. Effort: medium.

### O5. Standardize avatar decoding — high priority, relatively small change

The [student header](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/student/student_dashboard.dart:234>) already bounds image decoding with `ResizeImage(width: 128)`. Bare `NetworkImage` remains in [resident management](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/manage_users_screen.dart:310>), [ticket detail](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_tickets_screen.dart:1495>), and [room matrix](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/room_matrix_screen.dart:1543>).

Use a shared avatar widget with decode dimensions appropriate to rendered size × device pixel ratio, fixed layout, and error placeholder. Flutter documents that [ResizeImage](https://api.flutter.dev/flutter/painting/ResizeImage-class.html) can reduce decoded image-cache memory. It does not itself reduce network download size; use server thumbnails when needed and verify web behavior separately.

**Verify:** decoded image memory after scrolling residents, visual sharpness at different DPRs, broken URLs, and web behavior. Effort: small.

### O6. Profile and simplify expensive full-screen blur — medium priority

The [authentication background](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/auth/auth_fluid_background.dart:39>) repeats a 14-second forward leg followed by a 14-second reverse leg; it paints moving mesh under a [full-screen sigma-55 backdrop blur](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/auth/auth_fluid_background.dart:90>). The long cycle still updates through animation frames; it is not one update every 14 seconds.

Compare the current scene with a directly filtered mesh (`ImageFiltered` where the intended effect is filtering that child), a simpler painter, and a static/low-cost quality mode. Keep existing reduced-motion and ticker safeguards. Flutter’s [BackdropFilter guidance](https://api.flutter.dev/flutter/widgets/BackdropFilter-class.html) explains clipping, child-only filtering, and grouping compatible non-overlapping filters. Overlapping filters must not share a group key indiscriminately.

Profile the current glass bar separately. It already caches its fragment program, disposes shader/controllers, clips its bounds, and supplies platform/high-contrast fallbacks: [navigation source](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/shared/liquid_glass_navigation_bar.dart:46>). Its [live backdrop](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/shared/liquid_glass_backdrop.dart:8>) does not use screenshot capture. These optimizations are already present.

**Verify:** raster/UI traces and sustained energy behavior on lower-end hardware; preserve visual parity and contrast. Effort: medium; benefit depends on measurements.

### O7. Consolidate remaining dashboard aggregation when warranted — medium priority

[Diner summary](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_dashboard.dart:263>) downloads resident IDs and deduplicates them; [monthly collections](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_dashboard.dart:332>) downloads amounts and sums them. A compact summary RPC could reduce round trips/payloads if measurements justify it.

Occupancy, pending outpasses, and approvals already use server-side counts. At the current fixed 44-bed scale, this is an efficiency opportunity, not proof of a present bottleneck. Any future summary function must preserve the app’s authorization boundaries and data semantics.

**Verify:** request timings and counts first; inspect [Supabase observability](https://supabase.com/docs/guides/observability) and actual database plans before index/schema changes. Effort: medium.

### O8. Scale list reconciliation and derived views only as histories grow — lower priority

[MotionSliverList](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/core/motion.dart:750>) performs repeated list searches during reconciliation; [ticket views](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/admin_tickets_screen.dart:488>) filter/sort during build, and [rent ledger](<C:/Users/Visagan/Desktop/Code/Sabari's Nest/lib/admin/rent_ledger_screen.dart:951>) derives groups during build.

First bound loaded data. If large-history profiling then shows meaningful CPU cost, index stable IDs and cache derived views per data/filter revision. Preserve keyed editors, focus, removal animation, and ordering. Avoid introducing a complex diff engine for small resident lists.

**Verify:** insert/remove/reorder bursts and long histories in profile mode, comparing CPU and allocation traces. Effort: medium; conditional value.

## 6. Optimization ideas worth borrowing from Yuma

| Source principle | Evidence | Flutter application |
|---|---|---|
| Gate expensive work by visibility and lifecycle | `home/effects/AnimationSpecs.kt:42–75` checks visibility, RESUMED lifecycle, and zero speed. | Combine tab/route visibility, app lifecycle, and accessibility preferences. Use vsync-driven Flutter animation; do not copy its fixed ~16 ms publication schedule onto 120 Hz displays. |
| Cache/downsample optional color extraction | `PlayerPaletteExtractor.kt:17–59` has a 128-entry LRU, 128×128 decode, and background work. | If palette effects are added, cache by image/version and process a small image. Palette extraction is not needed for ordinary semantic status colors. |
| Reuse paint resources | `MarqueeText.kt:60–83` caches fade brushes outside per-frame drawing. | Cache size/theme-dependent paths and gradients; use paint-only repaint signals instead of rebuilding unrelated content. |
| Enable expensive compositing only while needed | `PlayerArtworkFade.kt:31–35` switches compositing strategy during the effect. | Inspect saveLayer, masks, opacity, and blur in traces. Flutter’s [performance practices](https://docs.flutter.dev/perf/best-practices) explain their compositing costs. |
| Control blur input/quality | `FloatingNavigationToolbar.kt:81–87,146–147` caches haze style and configures input scale/blur enablement. | Extend current glass quality/fallback controls only where measured raster cost warrants it. A Compose haze input scale is not a drop-in Flutter API. |
| Avoid pointless animation | `MarqueeText.kt:57` requires overflow and visibility; `FullPlayerMotionState.kt:80–85` restricts video canvas playback. | Animate visible, meaningful state changes. Stop decorative loops and media when hidden. |
| Clean up sensors and keep fallbacks | `AnimationSpecs.kt:170–186` unregisters sensors; `LavaBackground.kt:85–103` gates Android 13 shader APIs. | Prefer ordinary interaction without sensor parallax; if introduced, subscribe only while needed and supply a static fallback. |

`ImageBlurUtils.kt:30–40` also downsamples large images before stronger CPU blur, but this bitmap-processing technique is separate from live backdrop filtering. It is not a reason to introduce a CPU blur pipeline into the app.

## 7. Delivery order and acceptance criteria

### Phase 1 — foundation and immediate usability

1. Complete iOS Reduce Motion handling (O1), recording baseline performance before visual changes.
2. Standardize avatar decoding (O5); design bounded ticket queries (O3) and visibility-aware refresh (O2).
3. Improve skeleton coverage, refresh continuity, sticky ticket filters, and restrained status changes using existing primitives.

### Phase 2 — workflow improvements

1. Share payment summaries (O4), preserving balance correctness.
2. Add compact expandable details and adaptive navigation.
3. Prototype safe row-action reveal and scrollbars on lists that benefit.
4. Address auth blur (O6) and dashboard aggregation (O7) according to baseline traces.

### Phase 3 — optional polish

Trial restrained morphing headers, selected image continuity, and subtle themed gradients. Consider palette work or marquee only for a concrete screen need. Keep particle splash, sensor parallax, decorative waves, and video canvas outside the initial scope.

### Verification required before claiming improvement

Use a physical lower-end Android device and an iPhone where supported; Flutter recommends [physical-device profiling in profile mode](https://docs.flutter.dev/perf/ui-performance). Use [DevTools frame analysis](https://docs.flutter.dev/tools/devtools/performance) for mobile/desktop and Chrome DevTools for web performance.

| Scenario | Record / check |
|---|---|
| Cold launch and auth scene | First usable frame, startup work, sustained mesh/blur raster cost. No artificial splash delay. |
| Visit all tabs, then change one record | Channel/request count, overlapping refreshes, one correct resync when returning to a stale tab. |
| Long ticket/ledger scroll with glass | UI and raster frame distributions, slow-frame frequency, image memory, pagination continuity. |
| Realtime burst and reconnect/resume | Correct totals, retained content, coalesced refreshes, fresh visible state. |
| iOS/Android motion settings | Toggles take effect while open; decorative motion is reduced and state remains understandable. |
| Keyboard, screen reader, large text | Reachable controls, stable focus, selected-tab semantics, equivalent non-swipe actions, usable expanded layouts. |
| Payment handoff/return | No false success; existing unpaid balances and server-confirmed settlement stay correct. |

Reference frame intervals are approximately **16.7 ms at 60 Hz** and **8.3 ms at 120 Hz**. Inspect UI and raster work separately and compare before/after on the same device. Set numerical improvement targets after obtaining the baseline. No runtime benchmarks, test-suite runs, live query plans, or deployed-schema checks were performed for this report; no missing-index defect has been established.

## 8. Yuma source evidence index

These are **paths inside the supplied full ZIP**, not extracted local files or web URLs. Resolve them under `YumaPlayer-main/` in [YumaPlayer-main.zip](<C:/Users/Visagan/Downloads/YumaPlayer-main.zip>). For brevity:

- `A/` = `app/src/main/kotlin/moe/rukamori/archivetune/`
- `D/` = `designsystem/src/main/kotlin/moe/rukamori/archivetune/ui/component/`

| ID | Archive source and inspected location |
|---|---|
| Y1 | `A/home/effects/HomeBackground.kt:29–34,43–115`; `A/home/effects/AnimationSpecs.kt:42–75` |
| Y2 | `A/ui/component/splash/SplashConfig.kt:15–26,166–170`; `SplashOverlay.kt:46–47` in the same directory |
| Y3 | `A/ui/component/YumaMorphingHeader.kt:85–108,161–175` |
| Y4 | `A/ui/player/player_0/FullPlayerMotionState.kt:65–85` |
| Y5 | `A/ui/player/player_0/full/FullPlayerCoverKinematics.kt:23–28,61–96` |
| Y6 | `A/ui/player/player_0/MiniPlayerDismissModifier.kt:20–42,48–64` |
| Y7 | `D/GlassScaffold.kt:25–35`; `D/FloatingNavigationToolbar.kt:81–87,140–148` |
| Y8 | `D/navigation/NavigationTabSelectorState.kt:42–46,79–85,109–113`; `NavigationBarRepulsionState.kt:40–43,65–81` in the same directory |
| Y9 | `D/shimmer/ShimmerHost.kt:34–69` |
| Y10 | `D/SineWaveLine.kt:25–46` |
| Y11 | `D/MarqueeText.kt:54–89` |
| Y12 | `D/DraggableScrollBarOverlay.kt:44–79,146–153` |
| Y13 | `D/ExpressivePullToRefreshBox.kt:25–50` |
| Y14 | `A/ui/player/queue_0/QueueItemDismissReveal.kt:44–56` |
| Y15 | `A/ui/component/lyrics/LyricsDisplayView.kt:38,123`; actual synchronized rendering is delegated |
| Y16 | `A/ui/screens/AlbumHeaderGradient.kt`; `A/ui/screens/playlist/online/OnlinePlaylistGradient.kt`; `A/ui/screens/playlist/auto/AutoPlaylistGradient.kt`; specific gradient implementations were mapped, not deeply inspected |
| Y17 | `A/ui/player/player_0/PlayerPaletteExtractor.kt:17–18,27–38,44–64`; `A/utils/ImageBlurUtils.kt:30–40` |
| Y18 | `A/ui/player/player_0/FullPlayerMotionState.kt:74–85`; separate `canvas/` module inventoried, not exhaustively audited |

The archive includes GPLv3 text in `LICENSE`, the extraction’s `LICENSE_GPL-3.0.txt`, and source headers. Prefer original Flutter implementations of the selected UX patterns. Copying/distributing source or assets requires a separate license assessment; this report does not establish reuse rights for individual fonts, imagery, or dependencies.

### Input fingerprints (SHA-256)

```text
YumaPlayer-main.zip
65c71709465074472f9b83353224068ffaa342ad329cc935199f3583795b6af1
YumaPlayer_UI_Animations_Extracted.zip
ae4c56917fe16acc87919a8d8b6c1ad029f3e2d544355cff4ffc4743babb57ea
YumaPlayer_UI_Feature_Map.md
98df21c7dceb7cc6b1322a0019b27bbd6e1046d5646bbd11ac88b51d281e8b47
YumaPlayer_UI_Animation_Catalog.csv
d5006e6a605a286c97ee7b6be3a3f66351e143079742d7603d7b94f122aa056a
```

Official Flutter and Supabase references linked beside relevant recommendations were checked on 27 October 2026. The conclusions concern the supplied Yuma source snapshot and the app’s current working tree, not an assumed latest upstream Yuma release.
