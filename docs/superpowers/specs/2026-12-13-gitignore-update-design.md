# Root `.gitignore` Update Design (2026-12-13)

> [!NOTE]
> **Historical snapshot (2026-12-13):** Records the root `.gitignore` update prior to later audit refinements.

## Intent & Why
Bring root `.gitignore` up to date with Sabari's Nest's current Flutter `3.50.3` / Dart `3.14.3` toolchain, Android Gradle (`HeapDumpOnOutOfMemoryError`, APK v4 signatures), Apple/OneSignal SPM push keys, Windows Visual Studio files, Python/Graphify tooling, Playwright/verification renders, and Superpowers agent workspaces — while removing contradictory template boilerplate.

## Goals
- Remove the duplicate/conflicting commented `#.vscode/` block (lines 26–29) that conflicts with the active `.vscode/*` whitelist (lines 90–94).
- Close real ignore gaps across OS/IDE junk (`._*`, `ehthumbs.db`, `*~`, `*.bak`, `*.orig`, `*.VC.db`, `*.opendb`), Flutter/Dart/Native/Android/Windows artifacts (`.flutter-plugins`, `*.lcov`, `*.hprof`, `*.idsig`, `*.msix`, `*.appx`, `*.appxbundle`), Python tooling (`.venv/`, `venv/`, `.pytest_cache/`, `.ruff_cache/`), secrets/config (`*.p8`, `/config.json`), and agent/test outputs (`.superpowers/`, `playwright-report/`, `test-results/`, `.playwright-mcp/`, `/tmp/verification/**/*.{webp,pdf}`).
- Keep all six subfolder `.gitignore` files (`android/`, `ios/`, `macos/`, `linux/`, `windows/`, `supabase/`) intact and preserve tracking for `config.example.json`, `docs/superpowers/`, `reports/`, `tmp/verification/*.{dart,ps1}`, `.vscode/{launch,tasks,extensions}.json`, and `supabase/combined_schema_backup.sql`.

## Non-Goals / Anti-Goals
- Do not modify subfolder `.gitignore` files (`android/`, `ios/`, `macos/`, `linux/`, `windows/`, `supabase/`).
- Do not use broad wildcard ignores (`*.json`, `*.sql`, `*.dart`, `*.txt`) that hide tracked configs or fixtures.
- Do not untrack or delete existing files, and do not create git commits.

## Approaches Considered
1. **Root `.gitignore` Hygiene & Gap Closure (Chosen):** Keeps platform `.gitignore` layers intact while closing all identified gaps cleanly in root `.gitignore`, matching commit `7e1d0a4`.
2. **Consolidating All Subfolder `.gitignore`s into Root (Rejected):** Removes Flutter/Supabase template parity in platform folders without improving behavior.
3. **Broad Wildcard Ignores (Rejected):** Risks hiding legitimate repo configurations, SQL scripts, and preview scripts.
