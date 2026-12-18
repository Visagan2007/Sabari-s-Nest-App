# README.md Complete Rewrite & Dual-Theme SVG Implementation Plan

> [!NOTE]
> **Historical snapshot (2026-12-13):** Records the pre-audit `README.md` rewrite baseline (`89` `lib/` files, `38` `test/` files, `272` tests, and `liquid_glass_ripple.frag`). Later audit tasks retired `liquid_glass_ripple.frag`, decomposed screens, and updated `README.md` + `docs/assets/` accordingly.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Completely rewrite `README.md` and create an 8-file dual-theme (`light` / `dark`) pure-SVG visual suite under `docs/assets/` grounded in Sabari's Nest's real design tokens, 8-layer codebase architecture, shader pipeline, and workflows.

**Architecture:** Build four pairs of GitHub-safe light/dark SVGs (`readme-hero`, `readme-stack`, `readme-workflows`, `readme-architecture`) in `docs/assets/`, embed them in `README.md` via `<picture>` `prefers-color-scheme` media queries with light fallback `<img>` tags, replace `docs/assets/readme-banner.svg` and external `shields.io` badges, and verify all SVGs, relative links, `#anchor` targets, `.\tooling\verify.ps1 -SkipBuilds`, and `graphify update .`.

**Tech Stack:** GitHub Flavored Markdown (Alerts, `<picture>`, `<details>`, Mermaid), Pure SVG (XML, linear/radial gradients, geometric vector primitives), Python XML/link verifier, PowerShell (`tooling/verify.ps1`), Graphify `0.9.129`.

**Spec:** [2026-12-13-readme-rewrite-design.md](../specs/2026-12-13-readme-rewrite-design.md)

## Global Constraints
- Pure GitHub-safe SVG only: zero `<script>`, zero `<foreignObject>`, zero external `@import` fonts or `http(s)://` URLs; every SVG must declare explicit `viewBox`, `<title>`, and `<desc>`.
- Exact brand palette from `lib/core/theme/app_theme.dart`: Canopy Deep `#122F29`, Night Surface `#131514` / `#19221E`, Forest Brand `#3A655B`, Light Mint `#81C784`, Mint Mist `#E8F3F0`, Soft Sage `#83BBAE`, Nest Coral `#F5B3B5` / `#FCE8E9`, Warm Ivory `#FCF9F8`, Slate Ink `#202020` / `#E0E0E0`.
- Strict factual accuracy: `44` beds, `2` active Impeller shaders (`liquid_glass.frag`, `liquid_glass_bubble.frag`) + `1` bundled ripple shader (`liquid_glass_ripple.frag`), `AdaptiveNavigationScaffold` breakpoints (`<1000px` bar, `1000px+` rail, `1280px+` extended rail), `12 AM` / `4 PM IST` meal cutoffs, `Flutter 3.50.3` / `Dart 3.14.3` (`sdk: ^3.14.0`), `Gradle 9.9.4` / `AGP 9.5.3` / `Kotlin 2.5.0`, Web `flutter build web` (`dart2js` + CanvasKit + `Wasm dry run succeeded`), `89` `lib/` files across `8` layers, `38` test files / `272` tests, and retaining `Proprietary software and source code. All rights reserved.`.
- Do not modify `lib/`, `test/`, `pubspec.yaml`, `assets/`, or `shaders/`, and do not create git commits.

## Review Focus
1. **GitHub `<picture>` & SVG sanitization safety:** Every `<svg>` parses cleanly as XML without `<script>`, `<foreignObject>`, or external URLs, and every `<picture>` has both `prefers-color-scheme: dark` and `prefers-color-scheme: light` `<source>` elements plus a valid fallback `<img>`. (Verified in Tasks 1, 2, and 4.)
2. **Dark/Light legibility & text overflow in fixed `viewBox` SVGs:** All SVG labels stay comfortably inside card bounds with accessible foreground/background contrast in both light (`#FCF9F8` / `#FFFFFF`) and dark (`#122F29` / `#19221E`) variants. (Audited in Tasks 1–2 and visually checked in Task 4.)
3. **Hero navbar visual fidelity:** `readme-hero-{light,dark}.svg` renders the 5-tab Liquid-Glass bar using neutral translucent `LiquidGlassSelectionLens` styling and `#3A655B` (light) / `#81C784` (dark) active tab indicators, reserving Nest Coral `#F5B3B5` for crest/role accents. (Checked in Task 1.)
4. **Zero broken links, stale `readme-banner.svg` refs, or missing `#anchor` targets:** Every relative `href`/`src`/`srcset`/Markdown link and `#anchor` in `README.md` resolves cleanly after removing `docs/assets/readme-banner.svg`. (Verified in Task 4.)
5. **Exact factual parity with reorganized codebase & Mermaid DAG:** Mermaid edges match the verified 8-layer DAG (`main`, `app`, `auth`, `admin`, `student`, `features`, `shared`, `core`) and zero `shields.io` links remain. (Verified in Tasks 3 and 4.)

---

### Task 1: Create Dual-Theme Hero & Stack SVGs (`readme-hero` & `readme-stack`)

**Files:**
- Create: `docs/assets/readme-hero-light.svg`
- Create: `docs/assets/readme-hero-dark.svg`
- Create: `docs/assets/readme-stack-light.svg`
- Create: `docs/assets/readme-stack-dark.svg`

**Interfaces:**
- Consumes: Palette tokens and layout rules from the spec
- Produces: 4 validated pure-SVG assets embedded at the top of `README.md` in Task 3

- [ ] **Step 1: Write a baseline SVG validator script check (RED)**

Create/run a short Python check (in memory or scratch) asserting the 4 target SVG paths (`readme-hero-{light,dark}.svg`, `readme-stack-{light,dark}.svg`) exist, parse via `xml.etree.ElementTree`, contain `viewBox`, `<title>`, `<desc>`, and have zero `<script>`, `<foreignObject>`, or `http://`/`https://` strings.
Run:
`C:\Python314\python.exe -c "from pathlib import Path; files=[Path('docs/assets')/f for f in ('readme-hero-light.svg','readme-hero-dark.svg','readme-stack-light.svg','readme-stack-dark.svg')]; missing=[str(f) for f in files if not f.exists()]; assert not missing, f'MISSING: {missing}'"`
Expected: Assertion fails with `MISSING: ['docs/assets/readme-hero-light.svg', ...]`.

- [ ] **Step 2: Create `docs/assets/readme-hero-light.svg` and `docs/assets/readme-hero-dark.svg`**

Both share `viewBox="0 0 1280 480"` (`width="1280" height="480"`, `role="img"`, `<title>`, `<desc>`):
- Left column: Subtle nest/leaf arc motifs, headline `"Hostel life, thoughtfully connected."`, concise subtitle (`"Residents manage rooms, rent, meals, tickets, and outpasses; staff run a 44-bed operation in real time."`), and two rounded role chips (`Resident Workspace`, `Staff & Warden Ops`) accented with Nest Coral `#F5B3B5` dots.
- Right column: Clean stylized mobile/tablet card frame previewing Sabari's Nest's 5-tab Liquid-Glass capsule navbar (`Home`, `My Room`, `Payments`, `Tickets`, `Outpass`) with mint rim stroke (`#83BBAE`), neutral translucent `LiquidGlassSelectionLens` pill over `Home`, and `#3A655B` (light) / `#81C784` (dark) active icon & label.

- [ ] **Step 3: Create `docs/assets/readme-stack-light.svg` and `docs/assets/readme-stack-dark.svg`**

Both share `viewBox="0 0 1120 56"` (`width="1120" height="56"`, `<title>`, `<desc>`) rendering 6 evenly spaced brand-styled pills:
`Flutter 3.50.3` · `Dart 3.14.3` · `Supabase` · `OneSignal` · `6 Platforms` · `v0.1.0`
using `#FCF9F8`/`#FFFFFF`/`#E8F3F0` + `#3A655B` border/text (light) and `#122F29`/`#19221E` + `#83BBAE`/`#E0E0E0` (dark) with subtle coral/mint dot accents.

- [ ] **Step 4: Validate all 4 SVGs pass XML & GitHub-safety rules (GREEN)**

Run Python check verifying all 4 files parse with `xml.etree.ElementTree`, expose `viewBox`, `<title>`, `<desc>`, and contain zero `<script>`, `<foreignObject>`, or `http://`/`https://` strings.
Expected: `HERO_STACK_SVGS_OK: 4`.

---

### Task 2: Create Dual-Theme Workflows & Architecture SVGs (`readme-workflows` & `readme-architecture`)

**Files:**
- Create: `docs/assets/readme-workflows-light.svg`
- Create: `docs/assets/readme-workflows-dark.svg`
- Create: `docs/assets/readme-architecture-light.svg`
- Create: `docs/assets/readme-architecture-dark.svg`

**Interfaces:**
- Consumes: Palette tokens and exact runtime specs (`44` beds, `12 AM` / `4 PM IST`, `AccountWriteGuard`, `StudentReadCache`, `AdaptiveNavigationScaffold` breakpoints, `2` active + `1` bundled `.frag` shaders)
- Produces: 4 validated pure-SVG feature & engineering diagrams embedded in `README.md` in Task 3

- [ ] **Step 1: Verify target paths are absent before creation (RED)**

Run:
`C:\Python314\python.exe -c "from pathlib import Path; files=[Path('docs/assets')/f for f in ('readme-workflows-light.svg','readme-workflows-dark.svg','readme-architecture-light.svg','readme-architecture-dark.svg')]; missing=[str(f) for f in files if not f.exists()]; assert not missing, f'MISSING: {missing}'"`
Expected: Assertion fails with `MISSING: [...]`.

- [ ] **Step 2: Create `docs/assets/readme-workflows-light.svg` and `docs/assets/readme-workflows-dark.svg`**

Both share `viewBox="0 0 1280 420"`:
- Left panel (**Resident Workspace**): 5 tabs (`Home`, `My Room`, `Payments`, `Tickets`, `Outpass`) + `Profile` drawer/modal card (roommates, PDF receipts & UPI QR, meal opt-ins, complaint thread, digital gate pass).
- Center bridge (**Shared Backend & IST Clock**): `Supabase Realtime` + `TimeService` IST cutoffs (`12:00 AM` breakfast/lunch · `4:00 PM IST` dinner) + `OneSignal` push.
- Right panel (**Staff & Warden Workspace**): 5 tabs (`Home`, `Rooms (44 beds)`, `Ledger`, `Tickets`, `Outpass`) + dedicated staff workflows (`Approvals`, `Manage Users`, `Mess Planning`).

- [ ] **Step 3: Create `docs/assets/readme-architecture-light.svg` and `docs/assets/readme-architecture-dark.svg`**

Both share `viewBox="0 0 1280 400"`:
- Left module (**Zero-Trust Startup Pipeline**): `AnimatedStartupSplash` (first frame) → `StudentReadCache` (`FlutterSecureStorage` snapshot) + `AccountWriteGuard` (blocks mutating HTTP requests; permits read RPCs only) → Server `AccountProfile` verification → Role-routed workspace (`Resident` / `Staff` / `Pending`).
- Right module (**Impeller Glass & Adaptive Shell**): `AdaptiveNavigationScaffold` showing `<1000px` `LiquidGlassNavigationBar` (`liquid_glass.frag` + `liquid_glass_bubble.frag` active; `liquid_glass_ripple.frag` bundled for fallback preview), `1000px+` `NavigationRail`, `1280px+` Extended Rail, plus `LazyIndexedStack` + `TabActivityScope` pausing inactive tickers/refreshes.

- [ ] **Step 4: Validate all 4 SVGs pass XML & GitHub-safety rules (GREEN)**

Run Python validation across all 4 files (`xml.etree.ElementTree`, `viewBox`, `<title>`, `<desc>`, zero `<script>`, `<foreignObject>`, `http://`, `https://`).
Expected: `WORKFLOW_ARCH_SVGS_OK: 4`.

---

### Task 3: Rewrite `README.md` & Remove Superseded `docs/assets/readme-banner.svg`

**Files:**
- Modify: `README.md` (full rewrite)
- Delete: `docs/assets/readme-banner.svg`

**Interfaces:**
- Consumes: All 8 dual-theme SVGs created in Tasks 1–2 and verified repository structure/commands
- Produces: Complete rewritten `README.md` with zero `shields.io` or `readme-banner.svg` links

- [ ] **Step 1: Rewrite `README.md` matching all 8 sections from the spec**

Author `README.md` cleanly with:
1. **Centered Header Block:** `assets/images/logo.png` (`width="96"`), dual-theme `<picture>` hero (`readme-hero-{dark,light}.svg`), dual-theme `<picture>` stack strip (`readme-stack-{dark,light}.svg`), and 6 jump links (`#overview`, `#experience`, `#craft`, `#architecture`, `#getting-started`, `#release`).
2. **Overview (`<a id="overview"></a>`):** Concise product framing (`44`-bed hostel workspace) + GitHub `> [!NOTE]` highlighting the verified `Flutter 3.50.3` / `Dart 3.14.3` baseline and dual-theme design.
3. **Experience (`<a id="experience"></a>`):** Dual-theme `<picture>` workflows visual (`readme-workflows-{dark,light}.svg`) + crisp Resident vs. Staff comparison table + collapsible workflow details (`12 AM` / `4 PM IST` cutoffs, paise-safe PDF receipts with UPI QR, 44-bed occupancy matrix, ticket triage, outpass history, avatar cropping).
4. **Engineering Craft (`<a id="craft"></a>`):** Dual-theme `<picture>` architecture visual (`readme-architecture-{dark,light}.svg`) + concise technical highlights (GLSL liquid-glass shaders with non-Impeller blur fallback, `AdaptiveNavigationScaffold` + `TabActivityScope`, zero-trust `AccountWriteGuard` + `StudentReadCache`, `TimeService`, `AdminActionsBus` / `RefreshCoordinator`).
5. **Architecture & Project Map (`<a id="architecture"></a>`):** Exact Mermaid Layer DAG (`main`, `app`, `auth`, `admin`, `student`, `features`, `shared`, `core`), updated 89-file `lib/` + 38-file `test/` project map, and link to `THIRD_PARTY_NOTICES.md`.
6. **Get Started (`<a id="getting-started"></a>`):** 3-step setup (`flutter pub get`, `config.example.json` → `.env.client.json` + `> [!WARNING]` secret hygiene, `flutter run`), plus collapsible 6-platform prerequisites table (`Android` Gradle `9.9.4` / AGP `9.5.3` / Kotlin `2.5.0`, `Web` `dart2js` + CanvasKit + Wasm dry-run compatibility, `Windows` VS C++/ATL, `iOS 15.0` SPM / Xcode `26.1.1+`, `macOS 12.0`, `Linux` GTK/`libsecret`).
7. **Quality, Maintenance & Release (`<a id="quality"></a>`, `<a id="release"></a>`):** `.\tooling\verify.ps1` + `> [!TIP]` explaining the Windows apostrophe-path junction check (`272` tests across `38` test files), dependency maintenance commands + `graphify update .`, collapsible Android (`build_android_release.ps1`), Web (`flutter build web` + Wasm dry-run note), and Apple/Desktop build instructions, plus deployment checklist.
8. **Footer:** Quiet centered closing mark retaining `Proprietary software and source code. All rights reserved.`.

- [ ] **Step 2: Remove superseded `docs/assets/readme-banner.svg`**

Delete `docs/assets/readme-banner.svg` and confirm `Select-String` across the repo finds zero remaining references to `readme-banner.svg` or `shields.io`.

---

### Task 4: Verify SVG Visuals, Links, Anchors, Code/Tests & Graphify

**Files:**
- Verify: `README.md`, `docs/assets/*.svg`
- Update (generated): `graphify-out/` (via `graphify update .`)

**Interfaces:**
- Consumes: Final `README.md` and 8 `docs/assets/*.svg` files from Tasks 1–3
- Produces: Verified XML/links/anchors, green `.\tooling\verify.ps1 -SkipBuilds`, and refreshed `graphify-out/`

- [ ] **Step 1: Run comprehensive SVG, `<picture>`, link, and anchor validation script**

Run a Python script checking:
1. All 8 expected `docs/assets/readme-*.svg` files exist, parse as XML, have `viewBox`, `<title>`, `<desc>`, and zero `<script>`, `<foreignObject>`, or `http://`/`https://` URLs; `docs/assets/readme-banner.svg` is absent.
2. All 4 `<picture>` blocks in `README.md` contain both `prefers-color-scheme: dark` and `prefers-color-scheme: light` `<source>` elements and a valid `<img>` fallback `src`.
3. Every relative Markdown/HTML link (`href`, `src`, `srcset`, `[label](path)`) resolves to an existing workspace path, every `#anchor` resolves to an `<a id="...">` or heading slug in `README.md`, and zero `shields.io` or `readme-banner.svg` strings appear.

Expected: `README_ASSET_LINK_CHECKS_PASSED` with 0 errors.

- [ ] **Step 2: Run repository verification and refresh Graphify**

Run: `.\tooling\verify.ps1 -SkipBuilds; graphify update .`
Expected: `.\tooling\verify.ps1 -SkipBuilds` passes (`127` formatted, `0` analyzer issues, `+272 ~1: All tests passed!`) and `graphify update .` updates cleanly.

- [ ] **Step 3: Visual SVG sanity check (if browser/image render available)**

Optionally inspect rendered SVG dimensions/layout or open in browser/preview to confirm zero overlapping text, clean light/dark contrast, and crisp visual balance before presenting final output.
