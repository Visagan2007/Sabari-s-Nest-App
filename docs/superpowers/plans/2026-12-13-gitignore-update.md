# Root `.gitignore` Update Implementation Plan

> [!NOTE]
> **Historical snapshot (2026-12-13):** Records the 2026-12-13 `.gitignore` update baseline (`272` tests / `127` formatted files at that point in time).

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Update root `.gitignore` cleanly to remove contradictory `.vscode/` boilerplate and ignore all identified OS, editor, Flutter/Dart/Android/Windows/Apple, secret/config, Python, verification, and `.superpowers/` artifacts without masking any tracked or intended project files.

**Architecture:** Edit only root `.gitignore` in-place while preserving existing section ordering, existing whitelists (`!.env.*`, `!.vscode/{launch,tasks,extensions}.json`, `!/supabase/combined_schema_backup.sql`), and all six subfolder `.gitignore` files. Validate every new pattern using `git check-ignore --no-index -v` (confirming target artifacts are ignored while tracked/template paths stay unignored) and `git ls-files -c -i --exclude-standard`.

**Tech Stack:** Git, Windows PowerShell `5.1`, Flutter `3.50.3` / `tooling/verify.ps1`, Graphify `0.9.129`.

**Spec:** [2026-12-13-gitignore-update-design.md](../specs/2026-12-13-gitignore-update-design.md)

## Global Constraints
- Modify only root `.gitignore` (leave `android/.gitignore`, `ios/.gitignore`, `macos/.gitignore`, `linux/.gitignore`, `windows/.gitignore`, and `supabase/.gitignore` unchanged).
- Keep `config.example.json`, `docs/superpowers/`, `reports/`, `tmp/verification/*.{dart,ps1}`, `.vscode/{launch,tasks,extensions}.json`, `.agents/`, `.codex/`, and `supabase/combined_schema_backup.sql` unignored.
- Do not run `git rm --cached`, delete existing files, or create git commits.
- Verify repo health via `.\tooling\verify.ps1 -SkipBuilds` and `graphify update .`.

## Review Focus
1. **Tracked-file collision (`git ls-files -c -i --exclude-standard`):** None of the new patterns (`*.bak`, `*.orig`, `*.VC.db`, `*.opendb`, `*.hprof`, `*.idsig`, `*.p8`, `/config.json`, etc.) may match any currently tracked file. (Verified in Task 2.)
2. **Template & documentation visibility:** `config.example.json`, `docs/superpowers/specs/x.md`, `tmp/verification/preview_test.dart`, `tmp/verification/update.ps1`, `reports/report.md`, and `supabase/combined_schema_backup.sql` must remain unignored so future additions are not silently hidden. (Verified in Task 1.)
3. **`.vscode/` whitelist integrity:** Removing lines 26–29 (`#.vscode/`) must leave `.vscode/*` + `!.vscode/{launch,tasks,extensions}.json` intact so `.vscode/settings.json` stays ignored while shared launch/task/extension configs stay trackable. (Verified in Task 1 and Task 2.)
4. **Windows/Gradle/Apple/Agent gap coverage:** `.superpowers/`, `*.hprof`, `._*`, `*.p8`, `*.idsig`, `*.lcov`, `.venv/`, and `/tmp/verification/**/*.{webp,pdf}` must all resolve cleanly in `git check-ignore --no-index -v`. (Verified in Task 1.)
5. **Line endings & formatting:** Root `.gitignore` preserves clean LF line endings without trailing garbage or syntax errors. (Verified in Task 2.)

---

### Task 1: Baseline Pattern Check & Update Root `.gitignore`

**Files:**
- Modify: `.gitignore:1-118`

**Interfaces:**
- Consumes: Approved sections and ignore/negation rules from the spec
- Produces: Updated root `.gitignore` passing positive (`must-ignore`) and negative (`must-stay-visible`) `git check-ignore --no-index` checks

- [ ] **Step 1 (RED): Verify currently missing ignore patterns fail `git check-ignore --no-index`**

Run in PowerShell:
```powershell
$missingTargets = @(
  '._foo_test.dart', 'ehthumbs.db', 'notes~', 'SKILL.md.bak', 'patch.orig',
  'App.VC.db', 'App.opendb', '.flutter-plugins', 'lcov.info', 'java_pid1.hprof',
  'app.apk.idsig', 'app.msix', 'app.appx', 'app.appxbundle', '.venv/x', 'venv/x',
  '.pytest_cache/x', '.ruff_cache/x', 'AuthKey_123.p8', 'config.json',
  '.superpowers/x', 'playwright-report/x', 'test-results/x', '.playwright-mcp/x',
  'tmp/verification/out.webp', 'tmp/verification/out.pdf'
)
git check-ignore --no-index -v @missingTargets
```
Expected: Empty output and exit code `1` (none of these 26 target paths are currently ignored).

- [ ] **Step 2: Update `.gitignore` with cleaned sections and new ignore entries**

Update `.gitignore` to exact target contents:
- **Miscellaneous:** keep existing entries and add `._*`, `ehthumbs.db`, `*~`, `*.bak`, `*.orig`.
- **IntelliJ / Visual Studio:** keep `*.iml`, `*.ipr`, `*.iws`, `.idea/`, `.vs/`, add `*.VC.db`, `*.opendb`, and remove the redundant commented `#.vscode/` block (lines 26–29).
- **Flutter/Dart/Pub related:** keep existing entries and add `.flutter-plugins` and `*.lcov` (alongside `/coverage/`).
- **Android / Release / Symbolication:** add `*.hprof`, `*.idsig`, `*.msix`, `*.appx`, `*.appxbundle` alongside existing `app.*.symbols`, `app.*.map.json`, `/artifacts/android-symbols/`, `*.apk`, `*.aab`, `*.ipa`, `*.dSYM/`.
- **Environment variables & secrets:** keep `.env*` rules and `/config*.local*` rules, add `/config.json` and `*.p8`.
- **Python tooling:** add `.venv/`, `venv/`, `.pytest_cache/`, `.ruff_cache/` (alongside `*.pyc` / `__pycache__/`).
- **Verification & AI Agent Workspaces:** keep `/tmp/pdfs/` and existing `/tmp/verification/` globs, add `/tmp/verification/**/*.webp`, `/tmp/verification/**/*.pdf`, `playwright-report/`, `test-results/`, `.playwright-mcp/`, `.superpowers/`, and keep `graphify-out/`.

- [ ] **Step 3 (GREEN): Verify all 26 new patterns are ignored and all 10 protected paths stay visible**

Run in PowerShell:
```powershell
$mustIgnore = @(
  '._foo_test.dart', 'ehthumbs.db', 'notes~', 'SKILL.md.bak', 'patch.orig',
  'App.VC.db', 'App.opendb', '.flutter-plugins', 'lcov.info', 'java_pid1.hprof',
  'app.apk.idsig', 'app.msix', 'app.appx', 'app.appxbundle', '.venv/x', 'venv/x',
  '.pytest_cache/x', '.ruff_cache/x', 'AuthKey_123.p8', 'config.json',
  '.superpowers/x', 'playwright-report/x', 'test-results/x', '.playwright-mcp/x',
  'tmp/verification/out.webp', 'tmp/verification/out.pdf',
  '.vscode/settings.json', '.env.client.json', 'android/key.properties', 'graphify-out/graph.json'
)
$ignoredOut = git check-ignore --no-index @mustIgnore
if (@($ignoredOut).Count -ne $mustIgnore.Count) { throw "Missing ignored paths! Expected $($mustIgnore.Count), got $(@($ignoredOut).Count)" }

$mustTrack = @(
  'config.example.json', 'docs/superpowers/specs/x.md', 'docs/superpowers/plans/x.md',
  'tmp/verification/preview_test.dart', 'tmp/verification/update.ps1',
  'reports/report.md', 'supabase/combined_schema_backup.sql',
  '.vscode/launch.json', '.vscode/tasks.json', '.vscode/extensions.json',
  '.agents/rules/graphify.md'
)
$leaked = git check-ignore --no-index @mustTrack
if ($leaked) { throw "Unexpectedly ignored tracked paths: $($leaked -join ', ')" }
Write-Output "PATTERN_CHECK_PASSED: $($mustIgnore.Count) ignored, $($mustTrack.Count) visible"
```
Expected: `PATTERN_CHECK_PASSED: 30 ignored, 11 visible` with exit code `0`.

---

### Task 2: Verify Repository Integrity & Run Verification

**Files:**
- Verify: `.gitignore`

**Interfaces:**
- Consumes: Updated `.gitignore` from Task 1
- Produces: Confirmed clean tracked index (`git ls-files -c -i --exclude-standard`), passing `.\tooling\verify.ps1 -SkipBuilds`, and current `graphify update .`

- [ ] **Step 1: Verify zero tracked files collide with updated `.gitignore` and check `git status`**

Run: `git ls-files -c -i --exclude-standard; git diff -- .gitignore; git status -sb -- .gitignore docs/superpowers/`
Expected: `git ls-files -c -i --exclude-standard` outputs nothing (`exit 0`), `git diff -- .gitignore` shows only clean intended rule updates, and `docs/superpowers/` remains visible (`??`).

- [ ] **Step 2: Run repository verification and refresh Graphify**

Run: `.\tooling\verify.ps1 -SkipBuilds; graphify update .`
Expected: `.\tooling\verify.ps1 -SkipBuilds` exits `0` (`+272 ~1: All tests passed!`, `No issues found!`, `Formatted 127 files (0 changed)`) and `graphify update .` succeeds cleanly.
