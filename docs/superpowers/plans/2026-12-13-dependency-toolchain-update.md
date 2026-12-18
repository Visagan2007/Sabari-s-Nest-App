# Dependency & Toolchain Update Implementation Plan

> [!NOTE]
> **Historical snapshot (2026-12-13):** Records the December 2026 Flutter/Dart/Android toolchain upgrade. Later codebase audit tasks expanded `lib/` and `test/`, retired `liquid_glass_ripple.frag`, and confirmed `graphify-out/` is local-only and gitignored.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Upgrade Sabari's Nest's local Flutter/Dart SDK, pub dependencies, Android build toolchain, formatting, documentation, skills/CLI tooling, and Graphify knowledge graph to December 2026 stable releases and pass full cross-platform verification.

**Architecture:** Execute the update in four ordered layers—Flutter/Dart SDK first, pub packages + compatibility audit/formatting second, Android Gradle/AGP/Kotlin third, and tooling/docs/graphify/full verification last—so each layer's compatibility can be validated independently before moving on. All changes sit cleanly on top of the existing working tree with no git commits and no pre-release or `dependency_overrides` workarounds.

**Tech Stack:** Flutter `3.50.3`, Dart `3.14.3`, `material_ui ^1.13.0`, `cupertino_ui ^1.1.8`, `http ^1.7.0`, `onesignal_flutter ^5.9.0`, `supabase_flutter ^2.18.5`, Gradle `9.9.4`, AGP `9.5.3`, Kotlin `2.5.0`, Graphify `0.9.129`, PowerShell verification (`tooling/verify.ps1`).

**Spec:** [2026-12-13-dependency-toolchain-update-design.md](../specs/2026-12-13-dependency-toolchain-update-design.md)

## Global Constraints
- Stay strictly on stable channels/releases (`Flutter 3.50.3` / `Dart 3.14.3`, Gradle `9.9.4`, AGP `9.5.3`, Kotlin `2.5.0` if supported by FGP; no `3.51+` pre-release, no `supabase_flutter 3.0.0-dev`, no `AGP 9.6.0-alpha`).
- Never add `dependency_overrides` to `pubspec.yaml`; keep `flutter_secure_storage: 11.2.0` and `connectivity_plus: 7.3.2` exact pins intact (both already at latest) and keep `sdk: ^3.13.4` compatible with `README.md` unless a package bump requires raising the floor.
- Retain `android.newDsl=false` and `android.builtInKotlin=false` in `android/gradle.properties` for Flutter Gradle Plugin compatibility.
- Do not create git commits, and leave existing uncommitted feature work, `reports/`, `tmp/`, and `flutter_01.log`/`flutter_02.log` untouched unless compatibility fixes require code edits.
- Run verification through `.\tooling\verify.ps1` on Windows due to the apostrophe in the workspace path (`Sabari's Nest`), and refresh `graphify-out/` via `graphify update .` after code/tooling changes.

## Review Focus
1. **Retracted transitive package (`jni 1.2.0`):** `pubspec.lock` must resolve `jni` to `>=1.2.1` (non-retracted) and `flutter pub outdated` must show zero retracted packages and zero unexpected major overrides. (Verified in Task 2.)
2. **`material_ui 1.12`/`1.13` behavioral shifts (`Typography.material2025` `*Emphasized` fields & 32% scrim opacity):** Custom dialog/sheet routes (`lib/core/motion.dart`, `lib/admin/rent_ledger_screen.dart`) and theme tests must compile and pass with zero visual/layout/theme test regressions. (Audited and tested in Task 2.)
3. **`onesignal_flutter 5.9.0` native compatibility:** iOS Swift Package Manager configuration (`ios/Runner.xcodeproj/project.pbxproj`) stays intact and Android release/debug APK builds succeed with OneSignal `5.9.0`. (Audited in Task 2 and verified by Android build in Task 3.)
4. **Kotlin `2.5.0` + AGP `9.5.3` + Gradle `9.9.4` vs Flutter Gradle Plugin `DependencyVersionChecker`:** Gradle/AGP/KGP versions must pass Flutter `3.50.3`'s Gradle plugin checks and build the Android debug APK cleanly (falling back Kotlin to `2.4.21` only if FGP or a plugin explicitly rejects `2.5.0`). (Verified in Task 3.)
5. **Windows apostrophe-path testing & native-asset builds:** Full `.\tooling\verify.ps1` (deps, formatting, analyzer, unit/widget tests, Android APK, Web release, Windows debug) must exit 0 and restore `.dart_tool/package_config.json` cleanly. (Verified in Task 4.)

---

### Task 1: Upgrade Local Flutter & Dart SDK

**Files:**
- Inspect/Verify: `<FLUTTER_SDK>` (external local Flutter SDK installation)
- Verify constraint compatibility: `pubspec.yaml:6-7`

**Interfaces:**
- Consumes: Clean local `stable` checkout in `<FLUTTER_SDK>`
- Produces: Active `Flutter 3.50.3` and `Dart 3.14.3` toolchain on `PATH`

- [ ] **Step 1: Verify local Flutter channel and clean SDK git state**

Run: `flutter channel; git -C <FLUTTER_SDK> status -sb`
Expected: Active channel is `* stable` and no dirty tracked files exist in the Flutter SDK directory.

- [ ] **Step 2: Upgrade Flutter SDK to `3.50.3`**

Run: `flutter upgrade`
Expected: Command completes with exit code 0 on `stable`.

- [ ] **Step 3: Verify upgraded SDK versions and inspect updated Android template/version checker**

Run: `flutter --version; Get-Content <FLUTTER_SDK>\packages\flutter_tools\gradle\src\main\kotlin\DependencyVersionChecker.kt | Select-String -Pattern "warnGradleVersion|warnAGPVersion|firstUnsupportedAGPMajorVersion|warnKGPVersion"`
Expected: `Flutter 3.50.3 • channel stable`, `Dart 3.14.3`, and confirmed supported Gradle/AGP/KGP bounds.

---

### Task 2: Upgrade Pub Dependencies, Audit Behavioral Changes & Fix Formatting

**Files:**
- Modify: `pubspec.yaml:12-28`
- Modify (via `flutter pub upgrade`): `pubspec.lock`
- Audit & possibly adjust: `lib/core/motion.dart` (formatting + `barrierColor` audit), `lib/admin/rent_ledger_screen.dart:166-175`, `lib/core/app_theme.dart`, and any tests impacted by `material_ui 1.13.0` / `supabase_flutter 2.18.5` / `onesignal_flutter 5.9.0`

**Interfaces:**
- Consumes: `Flutter 3.50.3` / `Dart 3.14.3` from Task 1
- Produces: Resolved `pubspec.yaml` and `pubspec.lock` with all direct deps at latest stable (`material_ui ^1.13.0`, `cupertino_ui ^1.1.8`, `http ^1.7.0`, `onesignal_flutter ^5.9.0`, `supabase_flutter ^2.18.5`), clean formatting, and passing `flutter test`

- [ ] **Step 1: Update direct dependency bounds in `pubspec.yaml`**

Update constraints in `pubspec.yaml` for the 5 upgradable direct dependencies (keeping `sdk: ^3.13.4`, exact pins `flutter_secure_storage: 11.2.0` and `connectivity_plus: 7.3.2`, and all other constraints intact unless `flutter_3.50.3` introduces a conflict):
- `material_ui: ^1.13.0`
- `cupertino_ui: ^1.1.8`
- `http: ^1.7.0`
- `onesignal_flutter: ^5.9.0`
- `supabase_flutter: ^2.18.5`

- [ ] **Step 2: Run `flutter pub upgrade` and check `flutter pub outdated`**

Run: `flutter pub upgrade; flutter pub outdated`
Expected: All 5 direct dependencies resolve to `1.13.0`, `1.1.8`, `1.7.0`, `5.9.0`, `2.18.5`; `jni` upgrades from retracted `1.2.0` to `>=1.2.1`; 0 retracted packages remain in `pubspec.lock`.

- [ ] **Step 3: Audit code sites potentially affected by `material_ui 1.12`/`1.13` and `onesignal_flutter 5.9.0`**

Inspect `lib/core/motion.dart:480-540`, `lib/admin/rent_ledger_screen.dart:160-185`, `lib/core/app_theme.dart`, and `ios/Runner.xcodeproj/project.pbxproj` (confirming `FlutterGeneratedPluginSwiftPackage` remains valid for OneSignal `5.9.0` SPM). Make minimal, targeted fixes only if `Typography.material2025` (`*Emphasized` text styles), 32% M3 scrim defaults, or analyzer diagnostics require them.

- [ ] **Step 4: Format `lib/` and `test/` (fixing `lib/core/motion.dart`)**

Run: `dart format lib test; dart format --output=none --set-exit-if-changed lib test`
Expected: `dart format --output=none --set-exit-if-changed lib test` exits 0 with 0 changes needed.

- [ ] **Step 5: Run pre-Android verification (`SkipBuilds`)**

Run: `.\tooling\verify.ps1 -SkipBuilds`
Expected: `flutter pub get`, `dart format`, `flutter analyze --no-pub` (0 issues), and the entire `flutter test` suite pass cleanly.

---

### Task 3: Upgrade Android Gradle, AGP & Kotlin Toolchain

**Files:**
- Modify: `android/gradle/wrapper/gradle-wrapper.properties:3-4`
- Modify: `android/settings.gradle.kts:22-23`
- Keep compatible flags: `android/gradle.properties:4-6`

**Interfaces:**
- Consumes: Updated `pubspec.lock` (including `onesignal_flutter 5.9.0` and `jni >=1.2.1`) from Task 2
- Produces: Android project configured on Gradle `9.9.4`, AGP `9.5.3`, and Kotlin `2.5.0` (or `2.4.21` fallback only if FGP/plugins reject `2.5.0`), verified by a debug APK build

- [ ] **Step 1: Update Gradle wrapper to `9.9.4` in `android/gradle/wrapper/gradle-wrapper.properties`**

Set:
- `distributionSha256Sum=69da9326e9172e435e986b750a438985ebd0b5ba2b908150f4e04b3be18f15d1`
- `distributionUrl=https\://services.gradle.org/distributions/gradle-9.9.4-all.zip`

- [ ] **Step 2: Update AGP and Kotlin versions in `android/settings.gradle.kts`**

Set:
- `id("com.android.application") version "9.5.3" apply false`
- `id("org.jetbrains.kotlin.android") version "2.5.0" apply false`

Keep `android.newDsl=false` and `android.builtInKotlin=false` in `android/gradle.properties`.

- [ ] **Step 3: Build Android debug APK to validate Gradle `9.9.4`, AGP `9.5.3`, and Kotlin `2.5.0`**

Run: `flutter build apk --debug --no-pub`
Expected: Build succeeds and outputs `build/app/outputs/flutter-apk/app-debug.apk` with no Gradle/AGP/KGP compatibility errors. (If any Flutter plugin or FGP fails specifically due to Kotlin `2.5.0`, revert only KGP to `2.4.21`, re-run `flutter build apk --debug --no-pub`, and record the constraint.)

---

### Task 4: Update Tooling, Docs, Knowledge Graph & Run Full Verification

**Files:**
- Modify: `README.md:160` (and review lines `208-215` for any toolchain version notes)
- Check/Update (if outdated): local `graphify` (`0.9.127` → `0.9.129` via `uv tool upgrade graphifyy` or `pip`) and check `skills-lock.json` upstream status
- Update: `graphify-out/` (via `graphify update .`)

**Interfaces:**
- Consumes: Final upgraded SDK, pub dependencies, code, and Android build configs from Tasks 1–3
- Produces: Current `README.md`, current `graphify-out/`, and full passing `.\tooling\verify.ps1` execution

- [ ] **Step 1: Check and update `graphify` CLI and inspect `skills-lock.json` upstream**

Run: `uv tool upgrade graphifyy` (if installed via `uv`) or check `graphify --version` after upgrading to `0.9.129`; check whether `supabase/agent-skills` in `skills-lock.json` has newer versions (`npx skills check` if available, without breaking local rules).

- [ ] **Step 2: Update `README.md` baseline versions**

Update `README.md:160` from `Flutter **3.50.0** / Dart **3.14.0**` to `Flutter **3.50.3** / Dart **3.14.3**`. Verify badges (`Dart 3.13.4+` matching `pubspec.yaml`), Gradle/AGP/Kotlin references, and links remain accurate.

- [ ] **Step 3: Run full Windows verification suite**

Run: `.\tooling\verify.ps1`
Expected: `flutter clean`, `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --no-pub`, full `flutter test`, `flutter build apk --debug --no-pub`, `flutter build web --no-pub`, and `flutter build windows --debug --no-pub` all succeed with `Verification completed successfully.`

- [ ] **Step 4: Refresh the Graphify knowledge graph and check final `git status` & `flutter pub outdated`**

Run: `graphify update .; git status -sb; flutter pub outdated`
Expected: `graphify-out/` updates cleanly without errors, `git status` shows only expected working-tree modifications plus refreshed `graphify-out/` and `docs/superpowers/`, and `flutter pub outdated` reports 0 upgradable direct dependencies and 0 retracted packages.
