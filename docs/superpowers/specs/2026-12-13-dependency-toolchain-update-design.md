# Dependency & Toolchain Update Design (2026-12-13)

> [!NOTE]
> **Historical snapshot (2026-12-13):** Records the December 2026 toolchain upgrade baseline prior to later audit tasks.

## Intent & Why
Bring Sabari's Nest's local Flutter/Dart SDK, pub dependencies, Android build toolchain, formatting, documentation, and Graphify knowledge graph up to the latest December 2026 stable releases without introducing regressions or breaking pre-release migrations.

## Goals
- Upgrade local Flutter stable SDK from `3.50.0` (`Dart 3.14.0`) to `3.50.3` (`Dart 3.14.3`).
- Upgrade all direct and transitive pub dependencies to latest stable releases (`material_ui` `^1.13.0`, `cupertino_ui` `^1.1.8`, `http` `^1.7.0`, `onesignal_flutter` `^5.9.0`, `supabase_flutter` `^2.18.5`), eliminating retracted `jni 1.2.0` (`→ 1.2.1`) without `dependency_overrides`.
- Upgrade Android Gradle wrapper (`9.9.1` → `9.9.4` with verified SHA-256), AGP (`9.5.1` → `9.5.3`), and Kotlin (`2.4.21` → `2.5.0`, falling back to `2.4.21` only if Flutter Gradle Plugin or plugins reject `2.5.0`).
- Audit and adapt any code or tests impacted by `material_ui 1.12`/`1.13` (`Typography.material2025`, 32% M3 scrim opacity) or `onesignal_flutter 5.9.0` (iOS SPM/Android), and fix formatting in `lib/core/motion.dart`.
- Update `README.md` baseline versions, check `graphify` CLI / `skills-lock.json` (`supabase/agent-skills`) for updates, refresh `graphify-out/` via `graphify update .`, and pass full verification (`.\tooling\verify.ps1`).

## Non-Goals / Anti-Goals
- No pre-release channels or breaking rewrites (`Flutter 3.51/3.52`, `supabase_flutter 3.0.0-dev`, `AGP 9.6.0-alpha`, or removing `android.newDsl=false`/`android.builtInKotlin=false` if incompatible with Flutter Gradle Plugin).
- No `dependency_overrides`.
- No git commits, and no modifications to existing uncommitted feature work (96 files), `reports/`, `tmp/`, or `flutter_01.log`/`flutter_02.log` unless required for compatibility.

## Approaches Considered
1. **Stable Ecosystem & Toolchain Update (Chosen):** Follows `README.md`'s stable-channel dependency policy, fixes retracted transitive `jni`, resolves Windows `flutter test` issues via Flutter `3.50.3`, and brings Android tooling up to current stable patches.
2. **Pre-release / Breaking Migration (Rejected):** Upgrading to `supabase_flutter 3.0.0-dev` or `AGP 9.6.0-alpha` would force invasive API rewrites and unstable alpha tooling.
3. **Pub-Only Update (Rejected):** Leaving Flutter `3.50.0`, Gradle `9.9.1`, AGP `9.5.1`, Kotlin `2.4.21`, and `graphify-out/` behind leaves known fixes and patches unapplied.

## Constraints & Architecture Decisions
- Keep `pubspec.yaml` SDK constraints and exact upstream pins compatible with `README.md` policy (`sdk: ^3.13.4` or matching minimal bump only if needed, `flutter_secure_storage: 11.2.0` and `connectivity_plus: 7.3.2` already at latest).
- iOS OneSignal `5.9.0+` requires Swift Package Manager (`FlutterGeneratedPluginSwiftPackage` is already configured in `ios/Runner.xcodeproj/project.pbxproj`).
- Windows verification uses `.\tooling\verify.ps1` to handle the apostrophe in the workspace path.
