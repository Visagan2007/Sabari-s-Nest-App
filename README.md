<div align="center">

<img src="assets/images/logo.png" alt="Sabari's Nest hostel crest" width="96" />

<h1>Sabari's Nest</h1>

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme-hero-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme-hero-light.svg" />
    <img src="docs/assets/readme-hero-light.svg" alt="Sabari's Nest — Hostel life, thoughtfully connected, showing the 5-tab Liquid-Glass navigation bar" width="100%" />
  </picture>
</p>

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme-stack-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme-stack-light.svg" />
    <img src="docs/assets/readme-stack-light.svg" alt="Built with Flutter 3.50.3, Dart 3.14.3, Supabase, OneSignal, across 6 platforms, release v0.1.0+1" width="92%" />
  </picture>
</p>

<p>
  <a href="#overview">Overview</a> &nbsp;·&nbsp;
  <a href="#experience">Experience</a> &nbsp;·&nbsp;
  <a href="#craft">Engineering Craft</a> &nbsp;·&nbsp;
  <a href="#architecture">Architecture</a> &nbsp;·&nbsp;
  <a href="#getting-started">Get Started</a> &nbsp;·&nbsp;
  <a href="#quality">Quality</a> &nbsp;·&nbsp;
  <a href="#release">Release</a>
</p>

</div>

---

<a id="overview"></a>

## Overview

Sabari's Nest brings resident life and hostel administration together in a single Flutter application built around a 44-bed residence. Residents inspect their room and bed slot, plan daily meals, track rent dues and PDF receipts, raise maintenance tickets, and submit gate passes. Administrators and wardens manage bed assignments, monthly invoices, diner counts, ticket queues, and pass approvals from a live operational workspace.

> [!NOTE]
> Verified on **Flutter 3.50.3** and **Dart 3.14.3** using decoupled `material_ui ^1.13.0` and `cupertino_ui ^1.1.8`, backed by `supabase_flutter ^2.18.5` and `onesignal_flutter ^5.9.0`.

<a id="experience"></a>

## Two workspaces, one shared rhythm

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme-workflows-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme-workflows-light.svg" />
    <img src="docs/assets/readme-workflows-light.svg" alt="Resident 5-tab workspace and Staff 44-bed operations synchronized by Supabase Realtime, IST cutoffs, and OneSignal push" width="100%" />
  </picture>
</p>

| Workflow | Resident workspace | Staff &amp; warden operations |
| :--- | :--- | :--- |
| **Rooms &amp; beds** | View room details, interactive bed map, roommates, and warden contacts. | Manage the 44-bed floor matrix; assign, transfer, or unassign residents; filter by floor or vacancy. |
| **Rent &amp; receipts** | Check outstanding or partial balances, payment history, deposits, UPI apps, and PDF receipts. | Generate monthly invoices, record settled amounts, and maintain resident rent and deposit records. |
| **Meal planning** | Opt into breakfast, lunch, and dinner for today or tomorrow under IST cutoffs. | Review date-specific diner headcounts and individual selections before kitchen prep. |
| **Maintenance tickets** | File complaints with priority, follow status updates and activity threads, or withdraw open items. | Search and sort the queue, prioritize work, update status, and contact residents directly. |
| **Outpasses** | Request day, overnight, weekend, emergency, or late-curfew passes and view digital pass cards. | Triage pending requests in real time and approve or reject with live resident updates. |
| **Profiles &amp; settings** | Crop and upload avatars, copy configured Wi-Fi credentials, and switch Light, Dark, or System mode. | Approve pending sign-ups, inspect guardian details, and manage resident directory records. |

> [!IMPORTANT]
> **Payment collection:** UPI buttons hand off to external payment apps on supported mobile devices, and the hostel confirms settlement in its rent ledger. The Autopay switch currently records resident interest locally.

<details>
<summary><strong>Workflow details built into the experience</strong></summary>

- **Meal cutoffs in IST:** Breakfast and lunch close at midnight before the meal date; dinner closes at **4:00 PM IST** on that date.
- **Paise-safe rent &amp; receipts:** Typed models preserve fractional rupee (`num`) balances without integer truncation, support RPC-first fetches with table fallbacks, and export PDFs carrying a UPI payment QR for unpaid dues.
- **Avatar &amp; access flows:** Residents pick, crop, upload, inspect full-screen, or remove avatars; pending sign-ups wait on an approval gate until verified by staff.
- **Accessible motion:** Shared page transitions, spring-pressed buttons, collapsible banners, and swipe-to-reveal row actions honor `disableAnimations` and iOS `reduceMotion`.

</details>

<a id="craft"></a>

## Engineering craft

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme-architecture-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme-architecture-light.svg" />
    <img src="docs/assets/readme-architecture-light.svg" alt="Zero-trust startup pipeline with StudentReadCache and AccountWriteGuard alongside AdaptiveNavigationScaffold and GLSL shaders" width="100%" />
  </picture>
</p>

- **GLSL liquid-glass bar:** `LiquidGlassNavigationBar` renders live refraction and a dragging selection lens on Impeller using two runtime shaders ([liquid_glass.frag](shaders/liquid_glass.frag) and [liquid_glass_bubble.frag](shaders/liquid_glass_bubble.frag), adapted with attribution in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)), with a native `BackdropFilter` fallback on other renderers.
- **Adaptive responsive shell:** `AdaptiveNavigationScaffold` keeps tab state pinned inside a `LazyIndexedStack` across viewport transitions — switching seamlessly between the liquid-glass bottom bar below `1000` logical px, a `NavigationRail` at `1000px+`, and an extended rail at `1280px+`. Hidden tabs pause tickers and scheduled refreshes through `TabActivityScope`.
- **Zero-trust startup &amp; write guard:** `AnimatedStartupSplash` renders the first frame immediately while `StudentReadCache` restores encrypted, 7-day-bounded snapshots from `FlutterSecureStorage` on native targets. `AccountWriteGuard` wraps `http.Client` to block non-read mutations (permitting only `get_my_payment_summary` and `get_my_roommates` read RPCs) until a fresh server `AccountProfile` read confirms role and approval.
- **Coordinated realtime &amp; IST time:** `AdminActionsBus` shares a single realtime broadcast channel across listeners, `RefreshCoordinator` coalesces foreground and connectivity-recovery bursts, and `TimeService` syncs IST offsets (`Asia/Kolkata`) while keeping backend rules authoritative.

<a id="architecture"></a>

## Architecture &amp; project map

The codebase organizes **122 Dart files** in `lib/` across **8 strictly acyclic layers** (verified with zero file-level or layer-level cycles) and mirrors the structure across **83 test files** in `test/`.

```mermaid
flowchart LR
    Main["main.dart"] --> App["app/"]
    Main --> Auth["auth/"]
    Main --> Admin["admin/"]
    Main --> Student["student/"]
    Main --> Shared["shared/"]
    Main --> Core["core/"]
    Admin --> Features["features/"]
    Student --> Features
    Auth --> Shared
    Auth --> Core
    Admin --> Shared
    Admin --> Core
    Student --> Shared
    Student --> Core
    Features --> Shared
    Features --> Core
    Shared --> Core
    App --> Core

    classDef entry fill:#FCE8E9,stroke:#67383B,color:#67383B,stroke-width:1.5px
    classDef workspace fill:#E8F3F0,stroke:#3A655B,color:#183D34,stroke-width:1.5px
    classDef base fill:#F1F5F3,stroke:#4C786D,color:#183D34,stroke-width:1.5px
    class Main entry
    class App,Auth,Admin,Student,Features workspace
    class Shared,Core base
```

```text
lib/                                      122 Dart files across 8 acyclic layers
├── main.dart                             App setup, theme wiring, deferred role routing
├── app/                                  Startup gate, splash, session storage, write guard
├── auth/                                 Sign-in, registration, approval gate, validation
├── admin/                                Staff dashboard, 44-bed matrix, ledger, tickets, users
│   ├── approvals/                        Applicant repository & approval cards
│   ├── dashboard/                        Admin dashboard metrics, widgets & staff profile
│   ├── rent/                             Rent ledger models, repository, dialogs & widgets
│   ├── rooms/                            Room matrix models, repository, cards & sheets
│   └── tickets/                          Ticket cards, filters, styles & list widgets
├── student/                              Resident dashboard, room & ticket screens
│   ├── home/                             Curfew policy, home cards & emergency contacts
│   ├── payments/                         Typed models, repository, controller, PDFs & widgets/
│   ├── profile/                          Profile cards, digital ID & avatar crop/preview
│   └── tickets/                          Ticket cards, segmented tabs, styles & raise form
├── features/                             Cross-role domain workflows
│   ├── mess/                             Meal planning cards, management & IST cutoffs
│   ├── outpass/                          Pass request sections, ticket preview & history cards
│   └── tickets/                          Shared ticket activity feed & repository
├── shared/                               Reusable UI primitives & formatting helpers
│   ├── glass/                            Liquid-glass navbar, refraction lens & frosted cards
│   ├── navigation/                       Adaptive scaffold & lazy indexed tab stack
│   ├── widgets/                          State views, skeletons, bouncing buttons & avatars
│   └── utils/                            Bed number normalization helpers
└── core/                                 Bottom infrastructure layer (no upward imports)
    ├── theme/                            Adaptive Material 3 themes & motion primitives
    ├── network/                          Connectivity, error mapping, transport & URI safety
    ├── services/                         Account roles, OneSignal, encrypted read cache & IST clock
    └── state/                            Load states, refresh coordinator, realtime bus & tab scope

test/                                     83 test files mirrored to lib/
assets/images/                            Hostel crest, startup artwork & payment icons
shaders/                                  Liquid-glass GLSL shaders (bar & selection lens)
supabase/                                 Migrations, local config, schema reference & SQL tests
tooling/                                  Windows junction verifier & Android release script
```

<a id="getting-started"></a>

## Get started

**Prerequisites:** Flutter **3.50.3** (Dart **3.14.0 or later, below 4.0.0**, matching [pubspec.yaml](pubspec.yaml)).

### 1. Resolve dependencies

```sh
flutter pub get
```

### 2. Configure client environment

Copy [config.example.json](config.example.json) to `.env.client.json` (already git-ignored via `.env.*`) and supply your deployment's public values:

```powershell
# PowerShell
Copy-Item config.example.json .env.client.json
```

```sh
# macOS / Linux
cp config.example.json .env.client.json
```

| Key | Purpose |
| :--- | :--- |
| `SUPABASE_URL` | HTTPS URL of the target Supabase project. |
| `SUPABASE_ANON_KEY` | Public publishable or legacy anonymous key. |
| `ONESIGNAL_APP_ID` | Public OneSignal application ID for native mobile push. |
| `HOSTEL_WIFI_PASSWORD` | Optional resident Wi-Fi credential (empty by default in the example). |

> [!WARNING]
> `--dart-define-from-file` values are compiled into client binaries. Never place service-role keys, database passwords, OneSignal REST secrets, or signing credentials in `.env.client.json`.

### 3. Run locally

```sh
# Connected device or emulator
flutter run --dart-define-from-file=.env.client.json

# Chrome
flutter run -d chrome --dart-define-from-file=.env.client.json
```

<details>
<summary><strong>Platform prerequisites (all 6 targets)</strong></summary>

| Platform | Tooling &amp; integration requirements |
| :--- | :--- |
| **Android** | Android SDK &amp; build tools for Flutter `3.50.3`; Java/Kotlin target `17`. Wrapper pinned at Gradle `9.9.4` ([gradle-wrapper.properties](android/gradle/wrapper/gradle-wrapper.properties)), AGP `9.5.3` &amp; Kotlin `2.5.0` ([settings.gradle.kts](android/settings.gradle.kts)). |
| **Web** | Modern browser over HTTPS in production (`dart2js` + CanvasKit build; Wasm dry-run compatible). |
| **Windows** | Visual Studio with Desktop development with C++, CMake tools, Windows SDK, and C++ ATL (for `flutter_secure_storage`). |
| **iOS** | macOS host with Xcode `26.1.1+` and Swift Package Manager enabled (`IPHONEOS_DEPLOYMENT_TARGET = 15.0`, required by `onesignal_flutter 5.9.0`). |
| **macOS** | macOS host with Xcode `26.1.1+` (`MACOSX_DEPLOYMENT_TARGET = 12.0`); file-picker entitlement for avatar uploads. |
| **Linux** | Flutter GTK toolchain, `libsecret-1-dev` (build), `libsecret-1-0` (runtime), and an unlocked Secret Service keyring. |

</details>

<a id="quality"></a>

## Quality &amp; maintenance

Run the Windows verification runner to check dependencies, formatting, static analysis, the **603** passing tests (plus 1 Impeller-conditional shader check) across **83** mirrored test files, and Android/Web/Windows builds:

```powershell
# Dependencies, formatting, analyzer, and tests
.\tooling\verify.ps1 -SkipBuilds

# Clean caches and verify Android debug APK, Web release, and Windows debug builds too
.\tooling\verify.ps1
```

> [!TIP]
> [verify.ps1](tooling/verify.ps1) isolates the apostrophe in `Sabari's Nest` using checked temporary directory junctions and a temporary drive mapping for Windows CMake native-asset builds, then restores `.dart_tool/package_config.json` automatically on exit.

On macOS or Linux without path-quoting constraints:

```sh
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

### Dependency maintenance

Stay on Flutter's `stable` channel, review release notes before upgrading, and avoid `dependency_overrides`:

```sh
flutter upgrade
flutter pub outdated
flutter pub upgrade --major-versions
graphify update . # Refresh local-only, gitignored knowledge graph under graphify-out/
```

<a id="release"></a>

## Release &amp; deployment

<details>
<summary><strong>Android: split APKs &amp; Play Store App Bundle</strong></summary>

[build_android_release.ps1](tooling/build_android_release.ps1) builds ARMv7, ARM64, and x86-64 outputs and stores Dart debug symbols separately outside `build/`. Release signing reads the gitignored `android/key.properties` file (`keyAlias`, `keyPassword`, `storeFile`, `storePassword`) configured in [android/app/build.gradle.kts](android/app/build.gradle.kts); if `android/key.properties` is absent or incomplete, `build_android_release.ps1` emits a warning (and fails when `-RequireSigning` is passed) so release builds never silently produce unsigned artifacts:

```powershell
# Per-ABI release APKs (add -RequireSigning to enforce signed release config)
.\tooling\build_android_release.ps1 -DartDefineFromFile .env.client.json -RequireSigning

# App Bundle (.aab)
.\tooling\build_android_release.ps1 -Format AppBundle -DartDefineFromFile .env.client.json -RequireSigning
```

Outputs land under `build/app/outputs/flutter-apk/` or `build/app/outputs/bundle/release/`, with exact-build Dart symbols retained under `artifacts/android-symbols/` for `flutter symbolize`.

</details>

<details>
<summary><strong>Web, Apple &amp; Desktop builds</strong></summary>

```sh
# Web production bundle (dart2js + CanvasKit; verify Wasm separately with --wasm if adopting Wasm hosting)
flutter build web --dart-define-from-file=.env.client.json

# Native Apple & Linux builds (on target hosts)
flutter build ios --release --dart-define-from-file=.env.client.json
flutter build macos --release --dart-define-from-file=.env.client.json
flutter build linux --release --dart-define-from-file=.env.client.json
```

For Windows release builds inside an apostrophe-containing path, use a clean junction/drive alias in the same PowerShell session with `package_config.json` restored to `../`, and distribute the complete release bundle directory.

</details>

### Deployment checklist

- **Backend schema:** Checked-in SQL fixtures support local tests; [combined_schema_backup.sql](supabase/combined_schema_backup.sql) is a schema reference. Verify tables, RLS policies, RPCs, storage buckets, and cron jobs on the target Supabase instance before launch.
- **Collection accounts:** Confirm UPI IDs and bank details in [payment_config.dart](lib/student/payments/payment_config.dart) before releasing payment flows.
- **Device smoke tests:** Verify OneSignal push delivery and external UPI app handoff on physical Android and iOS hardware.

---

<div align="center">

<p><strong>Sabari's Nest</strong> · Built with Flutter · Hostel life, thoughtfully connected</p>
<sub>Proprietary software and source code. All rights reserved.</sub>

</div>
