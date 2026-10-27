<div align="center">

<img src="assets/images/logo.png" alt="Sabari's Nest hostel logo" width="112" />

# Sabari's Nest

### Hostel life, thoughtfully connected.

Rooms, meals, rent, support, and outpasses — brought together in one Flutter experience.

<p>
  <img src="https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&amp;logo=flutter&amp;logoColor=white" alt="Built with Flutter" />
  <img src="https://img.shields.io/badge/Dart-3.13.4%2B-0175C2?style=for-the-badge&amp;logo=dart&amp;logoColor=white" alt="Dart 3.13.4 or later" />
  <img src="https://img.shields.io/badge/Supabase-3A655B?style=for-the-badge&amp;logo=supabase&amp;logoColor=white" alt="Supabase backend" />
  <img src="https://img.shields.io/badge/Version-0.1.0-67383B?style=for-the-badge" alt="Application version 0.1.0" />
</p>

<p>
  <a href="#overview">Overview</a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#architecture">Architecture</a> &nbsp;·&nbsp;
  <a href="#getting-started">Get started</a> &nbsp;·&nbsp;
  <a href="#quality">Quality</a> &nbsp;·&nbsp;
  <a href="#release">Release</a>
</p>

<img src="docs/assets/readme-banner.svg" alt="Sabari's Nest: a connected experience for rooms, payments, meals, support, outpasses, and people" width="100%" />

</div>

---

<a id="overview"></a>

## A home for residents. A clear view for staff.

Sabari's Nest connects the everyday work of running a hostel with the everyday needs of living in one. Residents can check their room, plan meals, manage rent records, raise maintenance tickets, and request permission to go out. Administrators and wardens can coordinate those workflows from a dedicated operational dashboard.

Built around Sabari's own room layout, the app combines a recognizable forest-and-mint visual identity with detailed workflows for residents, staff, and wardens.

<table>
<tr>
<td width="33%" valign="top">
<h3>🪺 Resident experience</h3>
<p>Five connected tabs: <strong>Home, My Room, Payments, Tickets, and Outpass.</strong> Roommate details, meal choices, receipts, and personal settings stay close at hand.</p>
</td>
<td width="33%" valign="top">
<h3>🗂️ Operational clarity</h3>
<p>A staff dashboard brings <strong>occupancy, rent collections, daily diners, and pending outpasses</strong> into view, with direct access to the work behind each number.</p>
</td>
<td width="33%" valign="top">
<h3>✨ Thoughtful interactions</h3>
<p>Glass navigation, rounded cards, animated transitions, and clear status feedback make the interface feel cohesive. <strong>Reduced-motion support</strong> is built into shared interactions.</p>
</td>
</tr>
</table>

<a id="features"></a>

## Everyday workflows, brought together

| Workflow | For residents | For administrators & wardens |
|:---|:---|:---|
| 🛏️ **Rooms & people** | Explore room and bed details, see roommates, and view contact information. | Inspect bed occupancy; assign, unassign, or transfer residents; search by resident, contact, or institution. |
| 💳 **Rent & receipts** | Review outstanding and partial balances, payment history, deposit status, UPI options, and downloadable PDFs. | Generate current-month invoices, record paid status, and update resident rent and deposit information. |
| 🍽️ **Meal planning** | Select breakfast, lunch, and dinner for today or tomorrow, with time-aware cutoffs. | View date-specific diner counts and individual meal selections to plan preparation. |
| 🛠️ **Maintenance** | Raise a complaint ticket, follow its status, and cancel eligible requests. | Search and filter the queue, prioritize work, update status, and contact the resident. |
| 🚪 **Outpasses** | Request day, overnight, weekend, emergency, or late-curfew passes; track status and recent history. | Review pending requests and approve or reject them. |
| 👤 **Profiles & settings** | Manage an avatar, view personal details, copy configured Wi-Fi credentials, and choose Light, Dark, or System appearance. | Review residents, guardian contacts, room assignments, and deposit status. |

**Payment collection:** UPI options hand off to external payment apps; the hostel confirms settlement in its rent ledger. The Autopay control currently saves interest on the device.

<details>
<summary><strong>Explore the details that make the workflows useful</strong></summary>

- **Rent history:** All, Paid, and Pending filters, plus paid-total, receipt-count, and outstanding-balance summaries.
- **Receipt exports:** Resident and room details, billing cycle, invoice-derived reference, recorded charges, amounts received, and remaining balance. Unpaid invoices can include a UPI payment QR.
- **Room allocation:** An interactive bed grid distinguishes the resident's own bed, occupied beds, and vacant beds. Staff views include floor and vacancy filters.
- **Ticket triage:** Search across ticket content and resident details, sort by newest, oldest, or priority, and inspect individual ticket information.
- **Meal cutoffs:** Breakfast and lunch close at midnight before the meal date; dinner closes at 4 PM IST on that date.
- **Outpass requests:** Purpose and destination shortcuts, duration previews, pending-request withdrawal, and recent history.
- **Avatar updates:** Gallery selection, in-app cropping, upload, full-image viewing, and removal.

</details>

## Design with purpose

The interface uses forest greens, mint accents, warm surfaces, and soft pink highlights drawn from the hostel's identity. Statement cards, status chips, and consistent spacing give information a clear hierarchy.

| Design choice | What it contributes |
|:---|:---|
| **Liquid-glass navigation** | A custom shader-backed bottom bar, with fallbacks for rendering and accessibility conditions. |
| **A shared motion language** | Coordinated entrances, page transitions, sheets, dialogs, and press feedback. |
| **Persistent tab state** | Tabs initialize lazily and retain their state; hidden content pauses its tickers and blocks interaction. |
| **Explicit read states** | Loading, empty results, errors, slow requests, and outdated data receive distinct feedback. |
| **Recoverable refreshes** | The last successful snapshot remains visible after a recoverable failure; denied access hides protected results. |
| **Careful action feedback** | Duplicate-action guards and uncertain-result messages guide users when a request's outcome cannot be confirmed. |

<a id="architecture"></a>

## Built to keep the experience coherent

The Flutter client separates resident and staff screens, shares state and motion primitives, and gives payments their own models, repository, controller, and widgets. Supabase supplies authentication, database access, realtime events, and avatar storage; OneSignal handles native mobile push integration.

```mermaid
flowchart LR
    Person["Resident / Staff"] --> App["Flutter application"]
    App --> Gate["Startup + fresh profile check"]
    Gate --> Resident["Resident workspace"]
    Gate --> Staff["Staff workspace"]
    Resident --> Shared["Repositories + shared services"]
    Staff --> Shared
    Shared --> Backend["Supabase<br/>Auth · Database · Realtime · Storage"]
    App -. "Native Android / iOS" .-> Push["OneSignal"]

    classDef product fill:#E8F3F0,stroke:#3A655B,color:#183D34,stroke-width:2px
    classDef service fill:#FCE8E9,stroke:#B9777B,color:#67383B,stroke-width:1px
    class App,Gate,Resident,Staff,Shared product
    class Backend,Push service
```

<details>
<summary><strong>Engineering decisions behind the experience</strong></summary>

- **Startup stays responsive:** The first frame appears before account services finish. Background time and notification initialization follow account readiness.
- **A fresh profile guides routing:** The account role is read from the server. The initial resident profile is reused by the dashboard and Home screen.
- **Native sessions use secure storage:** Legacy preference-based sessions migrate after a successful secure write. Web retains Supabase's browser storage.
- **Realtime has shared ownership:** A single admin-action channel serves multiple listeners; refresh bursts are debounced or coalesced.
- **Snapshots stay account-specific:** Read data is retained in memory for the current account and query. Private screen data is not persisted for offline write replay.
- **Payments have a dedicated data layer:** Typed models, paise-safe currency handling, RPC-first loading with a fallback, and a controller that owns refresh and subscription lifecycles.
- **Repeated work is reduced:** Single-pass ticket filtering, cached validation expressions, one date parse per ticket sort, and indexed room-list iteration.
- **Failures have a recovery path:** Shared failure views distinguish connection problems, missing sessions, permission errors, and unexpected failures.

</details>

### Project map

```text
lib/
├── main.dart                 App setup, theme, and account routing
├── core/                     Shared motion primitives
├── auth/                     Sign-in, registration, and validation
├── admin/                    Dashboard, rooms, residents, tickets, rent
├── student/                  Resident workspace and profile
│   └── payments/             Models, repository, controller, receipts, widgets
├── features/                 Meal planning and outpass workflows
└── shared/                   Read states, connectivity, sessions, UI, services

assets/images/                Hostel logo and payment-app images
shaders/                      Liquid-glass fragment shader
test/                         Unit and widget regression coverage
supabase/                     Local configuration and SQL test fixtures
tooling/                      Verification and Android release helpers
```

<a id="getting-started"></a>

## Get started

**Prerequisite:** Flutter with Dart **3.13.4 or later, below 4.0.0**, matching [pubspec.yaml](pubspec.yaml). The local verification baseline is Flutter **3.47.8** / Dart **3.13.7**.

### 1. Prepare the project

Open a terminal in this repository and resolve dependencies:

```sh
flutter pub get
```

### 2. Configure your environment

Copy [config.example.json](config.example.json) to `.env.client.json`, then replace the placeholders with your deployment's public client values. The `.env.*` pattern is already ignored by this repository.

```powershell
# PowerShell
Copy-Item config.example.json .env.client.json
```

```sh
# macOS / Linux
cp config.example.json .env.client.json
```

| Define | Purpose |
|:---|:---|
| `SUPABASE_URL` | HTTPS URL of the intended Supabase project. |
| `SUPABASE_ANON_KEY` | Public publishable key or legacy anonymous key. |
| `ONESIGNAL_APP_ID` | Public application ID for native mobile notifications. |
| `HOSTEL_WIFI_PASSWORD` | Optional value displayed to residents; empty by default in the example. |

Client values are compiled into the app. Keep service-role keys, database passwords, OneSignal REST secrets, and signing credentials out of this file. Existing public defaults remain in the application for compatibility; explicit configuration makes the intended environment clear.

### 3. Launch

```sh
# Connected device or emulator
flutter run --dart-define-from-file=.env.client.json

# Chrome
flutter run -d chrome --dart-define-from-file=.env.client.json
```

<details>
<summary><strong>Platform prerequisites</strong></summary>

| Platform | Tooling and integration requirements |
|:---|:---|
| **Android** | Android SDK 36 and compatible build tools. Java/Kotlin target 17; project configuration uses Gradle 9.3.1, AGP 9.1.0, and Kotlin 2.4.0. Current Flutter defaults set minimum API 24. |
| **Web** | A supported browser. Serve production builds over HTTPS. |
| **Windows** | Visual Studio with Desktop development with C++, CMake tools, a Windows SDK, and C++ ATL for secure storage. |
| **iOS** | A Mac with Xcode 26.1.1 or later and the iOS SDK. Deployment target: iOS 15.0. Signing and push capabilities require host configuration. |
| **macOS** | A Mac with Xcode 26.1.1 or later. Deployment target: macOS 12.0. Avatar selection needs user-selected file access in sandboxed builds. |
| **Linux** | Flutter Linux/GTK build tooling, `libsecret-1-dev` for compilation, `libsecret-1-0` at runtime, and an unlocked Secret Service keyring. |

All six platform runners are present. The recorded build checks below cover Android and web; other platforms require verification on their configured hosts.

</details>

<a id="quality"></a>

## Quality backed by checks

**Latest recorded verification · 13 October 2026**

| Check | Recorded result |
|:---|:---|
| 🧹 **Formatting** | Passed without formatting changes. |
| 🔎 **Flutter analyzer** | No issues found. |
| 🧪 **Regression suite** | 145 tests passed; one unsupported shader-backdrop test skipped. |
| 🤖 **Android debug build** | Passed, including resource linking. |
| 🌐 **Web release build** | Passed. |

Coverage includes startup and account routing, session storage, loading and error states, access revocation, uncertain actions, payments, motion, and accessibility. The [cleanup record](CLEANUP_REPORT.md) documents the completed checks and source optimizations. These are local verification results, not a hosted CI status.

### Repeat the checks

Use the included Windows runner for this checkout:

```powershell
# Dependencies, formatting, analysis, and tests
.\tooling\verify.ps1 -SkipBuilds

# Also clean generated outputs and build Android, web, and Windows
.\tooling\verify.ps1
```

The runner handles the apostrophe in the project path using checked temporary aliases. Direct test launches and Windows CMake builds can otherwise encounter path-quoting problems. Full verification requires the Windows prerequisites above; a missing `atlstr.h` indicates that C++ ATL is absent.

On other hosts with an ordinary project path:

```sh
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

<a id="release"></a>

## Build and release

<details>
<summary><strong>Android: release APKs and Play Store bundle</strong></summary>

The PowerShell helper produces architecture-specific APKs or an Android App Bundle using the existing signing setup:

```powershell
# Separate ARMv7, ARM64, and x86-64 APKs
.\tooling\build_android_release.ps1 -DartDefineFromFile .env.client.json

# App Bundle for device-specific store delivery
.\tooling\build_android_release.ps1 -Format AppBundle -DartDefineFromFile .env.client.json
```

Outputs appear under `build/app/outputs/flutter-apk/` or `build/app/outputs/bundle/release/`. Exact-build Dart symbols are saved separately under `artifacts/android-symbols/`; retain them with the matching release for stack-trace symbolication. Release signing credentials remain outside client configuration.

</details>

<details>
<summary><strong>Web: release build</strong></summary>

```sh
flutter build web --dart-define-from-file=.env.client.json
```

Deploy the generated `build/web/` directory through your chosen HTTPS hosting setup.

</details>

<details>
<summary><strong>Desktop and Apple builds</strong></summary>

Run these on appropriately configured hosts:

```sh
flutter build ios --release --dart-define-from-file=.env.client.json
flutter build macos --release --dart-define-from-file=.env.client.json
flutter build linux --release --dart-define-from-file=.env.client.json
```

For Windows, use the verification runner for the checked debug-build path. A release build in this apostrophe-containing checkout needs the same short-drive alias setup in the same PowerShell session, with the generated package URI restored to `../`. Clear generated caches before changing build aliases.

Distribute the complete desktop release directory, including its libraries and data files.

</details>

## Deployment notes

- **Backend setup:** The checked-in SQL fixtures support local regression tests; they are not a deployment migration history. [combined_schema_backup.sql](supabase/combined_schema_backup.sql) is retained as a schema reference. Confirm the target database's tables, policies, views, RPCs, storage rules, and scheduled jobs before deploying.
- **Collection details:** Verify the UPI and bank values in [payment_config.dart](lib/student/payments/payment_config.dart) against the hostel's real collection account.
- **Mobile integrations:** OneSignal runs on native Android/iOS. UPI uses external app schemes on supported mobile targets; actual handoff and notification delivery need device checks.
- **Delivery validation:** Confirm deployed authorization, payment settlement, signing, platform behavior, and device performance in the intended environment. Local tests and successful builds cover the checks listed above.

---

<div align="center">

### One nest. Many everyday moments. One connected experience.

**Sabari's Nest** · Built with Flutter · Designed around hostel life

<sub>Proprietary software and source code. All rights reserved.</sub>

</div>
