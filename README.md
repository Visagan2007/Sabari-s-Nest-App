# ![Sabari's Nest](docs/assets/readme-cover.svg)

<p align="center">
  <strong>A Flutter app for residents and wardens</strong><br>
  Plan tomorrow’s meals, check rent payments and see who’s due back tonight.
</p>

<p align="center">
  <a href="#inside-the-app">Inside the app</a> &nbsp;·&nbsp;
  <a href="#quick-start">Quick start</a> &nbsp;·&nbsp;
  <a href="#architecture">Architecture</a> &nbsp;·&nbsp;
  <a href="#testing">Testing</a> &nbsp;·&nbsp;
  <a href="#releases">Releases</a>
</p>

<p align="center">
  <a href="docs/assets/resident-home.png"><img src="docs/assets/resident-home.png" width="29%" alt="Resident home with the room assignment, rent due and today’s meal choices"></a>
  &nbsp;
  <a href="docs/assets/gate-pass.png"><img src="docs/assets/gate-pass.png" width="29%" alt="An approved weekend outpass in dark mode, with departure and return times"></a>
  &nbsp;
  <a href="docs/assets/room-matrix.png"><img src="docs/assets/room-matrix.png" width="29%" alt="The warden’s room matrix showing occupied and vacant beds by floor"></a>
</p>

<p align="center">
  <sub>Resident home &nbsp;·&nbsp; Digital gate pass &nbsp;·&nbsp; Room matrix<br>
  Screens show sample data. Select one to enlarge it.</sub>
</p>

## Inside the app

| Residents | Wardens and admins |
| --- | --- |
| Find your **room**, bed and roommates. | Approve new residents, assign beds and manage room transfers. |
| Choose **meals** for today or tomorrow. | Check each meal’s headcount and list of diners. |
| Check **rent** dues, pay by UPI and download PDF receipts. | Issue invoices, record payments and export the rent ledger. |
| Request a **repair** and follow the conversation. | Prioritize tickets, reply to residents and update the status. |
| Request an **outpass** and show it at the gate. | Review requests, scan passes and record returns. |

**Meal deadlines** follow India Standard Time. Book breakfast and lunch by midnight the night before. Dinner changes close at **4 PM** on the day itself.

**UPI payments** open in an external app on supported phones. Check the rent ledger to confirm payment. The [Autopay switch](lib/student/payments/widgets/autopay_card.dart) records interest locally and never schedules a debit.

## Quick start

Use Flutter stable with [Dart `^3.14.0`](pubspec.yaml), [Rust `1.100.0`](rust/hostel_core/rust-toolchain.toml) via rustup, and a Supabase project with the [hostel schema](supabase/combined_schema_backup.sql). Run the commands below from the repository root.

### 1. Prepare the client

```sh
flutter doctor
flutter pub get
```

Copy [config.example.json](config.example.json) to `.env.client.json`. Git ignores this local file.

```powershell
# PowerShell
Copy-Item config.example.json .env.client.json
```

```sh
# macOS or Linux
cp config.example.json .env.client.json
```

### 2. Connect your development project

Edit `.env.client.json` before launching.

- Set `SUPABASE_URL` to your project’s HTTPS URL and `SUPABASE_ANON_KEY` to its publishable key or legacy anonymous key.
- Set `ONESIGNAL_APP_ID` to your public app ID for Android and iOS notifications. Use `""` to disable push.
- Leave `HOSTEL_WIFI_PASSWORD` empty unless you intend to share it with everyone who has the app.

> [!IMPORTANT]
> Flutter compiles these values into the app. Keep database credentials, service-role keys, OneSignal REST keys and signing secrets on the server.

### 3. Launch on a device or emulator

```sh
flutter run --dart-define-from-file=.env.client.json
```

The [native build hook](hook/build.dart) builds the Rust library automatically. New residents need [staff approval](lib/auth/pending_approval_screen.dart) before they can open the dashboard.

<a id="web-setup"></a>

<details>
<summary><strong>Run in Chrome with the Rust WebAssembly bundle</strong></summary>

Install `wasm-pack` once and add the web target to the pinned Rust toolchain.

```sh
rustup target add wasm32-unknown-unknown --toolchain 1.100.0
cargo install --locked wasm-pack
```

Build the bundle before launching Flutter and repeat after changing the Rust core.

```powershell
# PowerShell on Windows
.\tooling\build_web_wasm.ps1
```

```sh
# macOS or Linux
wasm-pack build -t no-modules -d "$PWD/web/pkg" --no-typescript \
  --out-name hostel_core --release rust/hostel_core
```

```sh
flutter run -d chrome --dart-define-from-file=.env.client.json
```

The [Windows helper](tooling/build_web_wasm.ps1) handles apostrophes in the project path. Both builds produce `web/pkg/hostel_core.js` and `web/pkg/hostel_core_bg.wasm`. The [web bridge](lib/core/native/hostel_rust_bridge_web.dart) supports computation without the native offline database.

</details>

<details>
<summary><strong>Native platform requirements</strong></summary>

| Target | Build environment |
| --- | --- |
| Android | Android SDK and NDK, with [Java 17](android/app/build.gradle.kts). |
| iOS and macOS | macOS with Xcode and Swift Package Manager. The deployment targets are iOS 15 and macOS 12. |
| Windows | Visual Studio with Desktop development with C++, CMake, Windows SDK and ATL. |
| Linux | Flutter’s GTK toolchain, `libsecret-1-dev` and an unlocked Secret Service keyring. |

</details>

## Architecture

[Startup and authentication](lib/main.dart) route each account to the [resident dashboard](lib/student/student_dashboard.dart) or [staff dashboard](lib/admin/admin_dashboard.dart). A restored resident session stays [read-only](lib/app/account_write_guard.dart) until the server verifies the account.

| Component | Responsibility |
| --- | --- |
| [Flutter UI](lib/shared/) | The [navigation shell](lib/shared/navigation/adaptive_navigation_scaffold.dart) switches from a glass bottom bar to a side rail at 1,000 logical pixels, keeping the current tab and form state. |
| [Shared features](lib/features/) | Meals, outpasses, ticket conversations and notifications connect both dashboards. |
| [Rust core](rust/hostel_core/src/api/) | The [Dart bridge](lib/core/native/) exposes image processing, PDF generation, QR verification and encrypted storage on native devices. |
| [Supabase](supabase/) | Auth, Postgres, Realtime and Storage manage accounts, hostel records, live updates and avatars. |
| [Rust worker](rust/services/hostel_worker/) | A separate server process dispatches OneSignal notifications, receives payment webhooks and signs outpasses. |

### What happens if the connection drops?

Suppose a resident changes dinner plans at **3:58 PM**. On a supported native device, the [meal screen](lib/features/mess/mess_menu_card.dart) can queue the change locally. When connectivity returns, the [sync service](lib/core/services/offline_sync_service.dart) retries queued work. The [processor](lib/core/services/hostel_outbox_processor.dart) checks the resident and the [meal deadline](lib/core/services/meal_cutoff.dart) again. If it’s already 4 PM, it discards the change and the kitchen’s count stands.

<details>
<summary><strong>Backend setup and worker configuration</strong></summary>

Review the [schema snapshot](supabase/combined_schema_backup.sql) and [ordered migrations](supabase/migrations/) against your project’s current schema. The [SQL tests](supabase/tests/) exercise fresh restores and upgrades in disposable databases.

The [worker](rust/services/hostel_worker/src/main.rs) reads `DATABASE_URL` from its server environment. Check its [configuration](rust/services/hostel_worker/src/lib.rs) for the OneSignal, webhook and signing settings. Configure push credentials before processing queued notifications, since the worker marks deliveries as failed if those credentials are missing.

```sh
cargo run --manifest-path rust/Cargo.toml -p hostel_worker -- --help
```

</details>

## Testing

```sh
dart format --output=none --set-exit-if-changed lib test hook/build.dart
flutter analyze --no-pub
flutter test --no-pub
cargo test --manifest-path rust/Cargo.toml -p hostel_core
```

On Windows, [verify.ps1](tooling/verify.ps1) handles paths containing an apostrophe. Run `.\tooling\verify.ps1 -SkipBuilds` for Flutter checks or `.\tooling\verify.ps1` for a clean build of Android, web and Windows as well.

The [CI workflow](.github/workflows/ci.yml) also runs Rust linting, worker and SQL tests against PostgreSQL 17, a Docker smoke test, and iOS and WebAssembly builds.

## Releases

<details>
<summary><strong>Signed Android APKs and Play Store bundle</strong></summary>

Set `keyAlias`, `keyPassword`, `storeFile` and `storePassword` in the Git-ignored `android/key.properties`. The [release script](tooling/build_android_release.ps1) checks those settings when you pass `-RequireSigning`.

```powershell
.\tooling\build_android_release.ps1 -DartDefineFromFile .env.client.json -RequireSigning
.\tooling\build_android_release.ps1 -Format AppBundle -DartDefineFromFile .env.client.json -RequireSigning
```

Find split APKs in `build/app/outputs/flutter-apk/` and the bundle in `build/app/outputs/bundle/release/`. Keep each build’s matching Dart symbols from `artifacts/android-symbols/`.

</details>

<details>
<summary><strong>Web, Apple and desktop builds</strong></summary>

Run the command for your target on a compatible host. For web, build the [WebAssembly bundle](#web-setup) first and confirm both files reach `build/web/pkg/`.

```sh
flutter build web --dart-define-from-file=.env.client.json
flutter build ios --release --dart-define-from-file=.env.client.json
flutter build macos --release --dart-define-from-file=.env.client.json
flutter build windows --release --dart-define-from-file=.env.client.json
flutter build linux --release --dart-define-from-file=.env.client.json
```

For Windows, use a project path without apostrophes for CMake and distribute the entire release directory.

</details>

Before shipping, verify the target database policies, storage buckets and scheduled jobs. Check the [collection account](lib/student/payments/payment_config.dart) and test UPI handoff, push delivery and gate scanning on physical devices.

---

<p align="center">
  <sub>Sabari’s Nest &nbsp;·&nbsp; Proprietary software. All rights reserved. &nbsp;·&nbsp; <a href="THIRD_PARTY_NOTICES.md">Third-party notices</a></sub>
</p>
