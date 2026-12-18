# README.md Complete Rewrite & Dual-Theme SVG Design (2026-12-13)

> [!NOTE]
> **Historical snapshot (2026-12-13):** Pre-audit design snapshot referencing `89` `lib/` files, `38` test files, `272` tests, and `liquid_glass_ripple.frag` before later screen decompositions and ripple shader retirement.

## Intent & Why
Completely rewrite `README.md` with a cohesive, distinctive visual identity grounded in Sabari's Nest's real design tokens, architecture, and product craft. Replace generic `shields.io` badges, plain introductory tables, and the single static banner (`docs/assets/readme-banner.svg`) with a bespoke dual-theme (`light` / `dark`) SVG showcase suite and high-clarity GitHub Flavored Markdown documentation tailored to both product exploration and developer onboarding.

## Frontend Design Token System & Anti-Cliché Revision

### Color Palette (Sourced from `lib/core/theme/app_theme.dart` & `assets/images/logo.png`)
- **Canopy Deep (`#122F29`) / Night Surface (`#131514`):** Dark hero backdrop, obsidian-sage dark card surface (`#19221E`)
- **Forest Brand (`#3A655B`) / Light Mint Primary (`#81C784` in dark):** Light-mode structural anchor & dark-mode primary interactive highlight
- **Mint Mist (`#E8F3F0`) / Soft Sage (`#83BBAE`):** Glass rim strokes, surface cards, connector accents
- **Nest Coral (`#F5B3B5` / `#FCE8E9`):** Signature warm pink accent drawn from the hostel crest — reserved sparingly for focal indicators and active states
- **Warm Ivory (`#FCF9F8`) / Slate Ink (`#202020` light, `#E0E0E0` dark):** Light canvas & primary high-contrast typography

### Typography & Copy Rules
- **Markdown copy:** Plain active-voice prose, sentence case headings, paragraph widths concise and scannable, zero filler adjectives, and accurate metrics directly verified from source (`44` beds, `2` active Impeller `.frag` shaders + `1` bundled ripple shader, `89` `lib/` files across `8` acyclic layers, `38` test files / `272` unit & widget tests).
- **SVG typography:** System geometric sans (`'Segoe UI', 'Inter', -apple-system, BlinkMacSystemFont, sans-serif`) for headings/labels, and monospace (`'Cascadia Code', 'JetBrains Mono', ui-monospace, monospace`) strictly for technical parameters (`1000px`, `1280px`, `liquid_glass.frag`, `16:00 IST`).

### Layout Concept & ASCII Wireframe
- **Centered Header Only, Left-Aligned Body:** Only the crest, hero showcase, stack strip, jump links, and closing mark are centered; all prose, callouts, diagrams, tables, and code blocks remain left-aligned for natural reading flow.
- **One Bold Focal Point + Restraint:** Spend visual density on the dual-theme SVG showcase cards (`hero`, `stack`, `workflows`, `architecture`) and keep surrounding sections crisp with native GitHub Alerts (`> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]`), collapsible `<details>` runbooks, and plain `---` separators (no decorative divider SVGs).

```text
+------------------------------------------------------------------+
|  [logo.png 96px]                                                 |
|  <picture> Hero Showcase SVG (light / dark)                      |
|    - Headline: "Hostel life, thoughtfully connected."            |
|    - Live-vector Liquid-Glass Navbar mockup (5 resident tabs)    |
|  <picture> Brand Stack Strip SVG (light / dark)                  |
|  Anchor Navigation: Overview · Experience · Craft · Arch · Start |
+------------------------------------------------------------------+
---
## Overview + [!NOTE] verified baseline (Flutter 3.50.3 / Dart 3.14.3)
## Two workspaces, one shared rhythm
  <picture> Resident vs Staff Workflows SVG (light / dark)
  Focused Resident / Staff comparison table (Rooms, Rent, Mess, Tickets, Outpass, Profile)
## Engineering craft
  <picture> Zero-Trust Startup + Impeller Glass Pipeline SVG (light / dark)
  Crisp breakdown: GLSL Liquid Glass, Adaptive Scaffold, AccountWriteGuard, StudentReadCache, TimeService
## Architecture & project map
  Mermaid Layer DAG (exact acyclic edges: main -> app/auth/admin/student/core/shared; admin -> student/features/shared/core; student -> features/shared/core; app -> core; features -> shared/core; shared -> core)
  Updated 89-file lib/ + 38-file test/ directory map + THIRD_PARTY_NOTICES link
## Get started
  3-step setup (`pub get`, `config.example.json` -> `.env.client.json` + [!WARNING], `flutter run`)
  <details> 6-Platform prerequisites (Android Gradle 9.9.4/AGP 9.5.3/Kotlin 2.5.0, Web dart2js/CanvasKit + Wasm dry-run note, Windows, iOS 15 SPM, macOS, Linux)
## Quality, maintenance & release
  `.\tooling\verify.ps1` + [!TIP] Windows apostrophe junction handling + dependency maintenance
  <details> Android APK/AppBundle (`build_android_release.ps1`), Web (`flutter build web` dart2js/CanvasKit + Wasm dry-run note), Apple/Desktop release + Deployment notes
---
  Quiet centered brand footer (retaining `Proprietary software and source code. All rights reserved.`)
```

### Pass-2 Critique & Revision (Avoiding Generic Defaults)
- **What read as generic in the existing `docs/assets/readme-banner.svg`:** All-caps eyebrow (`SABARI'S NEST`), artificial sequence numbers (`01`..`06`) on non-sequential feature tiles, middle-dot slash taglines (`THOUGHTFUL DESIGN / PRACTICAL WORKFLOWS`), and external neon `shields.io` badges.
- **Revised for uniqueness:** Replaced numbered feature boxes in the hero with an authentic vector rendition of Sabari's Nest's **5-tab Liquid-Glass Navbar** (`Home · My Room · Payments · Tickets · Outpass`) using its real translucent `LiquidGlassSelectionLens` + `#3A655B` / `#81C784` active tab color (keeping Nest Coral `#F5B3B5` strictly on the hero crest dot and role chip accent); replaced all-caps eyebrows with sentence-case titles; replaced `shields.io` badges with a dual-theme brand-palette SVG strip; and moved the 6 workflows into a purpose-built dual-column Resident ↔ Staff SVG (`readme-workflows-{light,dark}.svg`).

## Dual-Theme SVG Asset Suite (`docs/assets/`)
All SVGs must be **100% pure GitHub-safe SVG** (zero `<script>`, zero `<foreignObject>`, zero external `@import` fonts/URLs, explicit `viewBox`, accessible `<title>`/`<desc>`). Embedded via `<picture><source media="(prefers-color-scheme: dark)" srcset="..."><source media="(prefers-color-scheme: light)" srcset="..."><img alt="..." src="..."></picture>` with light as fallback `<img>` `src`.

1. `docs/assets/readme-hero-light.svg` & `docs/assets/readme-hero-dark.svg` (`1280x480` viewBox):
   - Left side: Title, subtitle ("Residents manage rooms, rent, meals, tickets, and outpasses; staff run a 44-bed operation in real time."), and crisp role chips (`Resident Workspace`, `Staff & Warden Ops`) with subtle Nest Coral (`#F5B3B5`) accent dot.
   - Right side: Stylized mobile/tablet frame showing the **Liquid-Glass capsule navbar** with glowing mint rim, translucent backdrop curves, neutral translucent selection lens (`LiquidGlassSelectionLens`), and `#3A655B` (light) / `#81C784` (dark) active tab styling.
2. `docs/assets/readme-stack-light.svg` & `docs/assets/readme-stack-dark.svg` (`1120x56` viewBox):
   - Compact inline pill bar matching brand hexes: `Flutter 3.50.3` · `Dart 3.14.3` · `Supabase` · `OneSignal` · `6 Platforms` · `v0.1.0`.
3. `docs/assets/readme-workflows-light.svg` & `docs/assets/readme-workflows-dark.svg` (`1280x420` viewBox):
   - Split card comparing **Resident 5-Tab Workspace** (`Home`, `My Room`, `Payments`, `Tickets`, `Outpass` + `Profile`) and **Staff & Warden Workspace** (`Home`, `Rooms (44 beds)`, `Ledger`, `Tickets`, `Outpass` + `Approvals · Users · Mess`), linked by a central Realtime & IST Cutoff bridge (`12 AM` / `4 PM IST`).
4. `docs/assets/readme-architecture-light.svg` & `docs/assets/readme-architecture-dark.svg` (`1280x400` viewBox):
   - Two-part technical card: Left shows the **Zero-Trust Startup Pipeline** (`AnimatedStartupSplash` → `StudentReadCache` encrypted snapshot + `AccountWriteGuard` write block → Server `AccountProfile` check → Verified session); Right shows the **Impeller Glass & Adaptive Shell** (`AdaptiveNavigationScaffold`: `<1000px` Liquid Glass Bar loading `liquid_glass.frag` + `liquid_glass_bubble.frag` with `liquid_glass_ripple.frag` bundled for fallback preview / `1000px+` Rail / `1280px+` Extended Rail + `TabActivityScope`).
5. Remove superseded `docs/assets/readme-banner.svg` once replaced by the new SVGs (only `README.md` references it).

## Goals & Non-Goals
- **Goals:** Visual polish on GitHub Light/Dark modes and IDE Markdown previews; 100% factual accuracy against current code, `pubspec.yaml` (`0.1.0+1`, `sdk: ^3.14.0`, `material_ui ^1.13.0`, `cupertino_ui ^1.1.8`, `supabase_flutter ^2.18.5`, `onesignal_flutter ^5.9.0`), Android tooling (`Gradle 9.9.4`, `AGP 9.5.3`, `Kotlin 2.5.0`), Web build (`dart2js` + CanvasKit verified by `verify.ps1`, noting `Wasm dry run succeeded` without claiming unverified `--wasm` builds), `89` `lib/` / `38` `test/` layout, proprietary footer notice (`Proprietary software and source code. All rights reserved.`), and `.\tooling\verify.ps1` / `build_android_release.ps1` commands; every relative link resolving cleanly.
- **Non-Goals:** No changes to `lib/`, `test/`, `pubspec.yaml`, `assets/`, or `shaders/`; no external image URLs (`shields.io`, remote CDNs); no fabricated benchmarks or unreleased features; no git commits.

## Constraints & Verification
- Every SVG must parse as valid XML (`xml.etree.ElementTree`), avoid `<foreignObject>` and `<script>`, and declare explicit `viewBox` + `<title>`/`<desc>`.
- Every relative file/anchor link in `README.md` must resolve to an existing file/anchor in the repository.
- Run `graphify update .` after modifying `README.md` and `docs/assets/`.
- Run `.\tooling\verify.ps1 -SkipBuilds` to confirm code/tests remain green.
