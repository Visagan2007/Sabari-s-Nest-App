# Production AI Code Audit, Debugging & Performance Optimization Prompt

> **Instructions for the developer:** Copy and paste the entire prompt below into another AI (e.g., **Claude 3.7 Sonnet**, **ChatGPT o3-mini / GPT-4o**, or **Gemini 2.0 Pro**). You can paste this once at the start of a session, followed by the specific Dart file(s) you want to debug.

---

```markdown
Act as a Principal Flutter Architect and Supabase Database Specialist.

I need you to perform a deep architectural audit, debug runtime/lifecycle issues, fix memory leaks, and optimize both UI rendering performance (60/120 FPS) and Supabase database queries for my hostel management application: **"Sabari's Nest"**.

---

### 1. Application Context & Tech Stack
- **Framework:** Flutter 3.x (Dart 3.x) targeting **Android, iOS, and Flutter Web** (`web-server`).
- **Backend & Database:** Supabase (`supabase_flutter: ^2.17.2`).
- **Core Entities & Tables:**
  - `profiles` (`id`, `name`, `role` ['student', 'professional', 'admin', 'warden', 'staff'], `room_no`, `bed_no`, `avatar_url`)
  - `rent_ledger` (`id`, `resident_id`, `month_year`, `amount_due`, `amount_paid`, `status` ['paid', 'pending', 'overdue'], `due_date`)
  - `tickets` & `categories` (`id`, `display_id`, `student_id`, `category_id`, `title`, `description`, `location`, `priority`, `status`)
  - `outpasses` (`id`, `student_id`, `destination`, `purpose`, `departure_time`, `return_time`, `status` ['pending', 'approved', 'rejected'], `approved_by`)
  - `mess_opt_ins` (`resident_id`, `meal_type` ['breakfast', 'lunch', 'dinner'], `opt_in_date`)
  - Storage bucket: `avatars`
- **Realtime Channels:**
  - Broadcast: `admin_actions` (events: `rent_updated`, `user_deleted`)
  - Postgres Changes: `public:mess_opt_ins`
- **Key Services & Theming:**
  - `TimeService`: Clock synchronization with offline cache for IST (Indian Standard Time).
  - `ThemeColors` & `isBlackAndWhiteTheme`: Reactive theme system with high-contrast dark and light modes.

---

### 2. Audit & Optimization Checklist

When I provide code files, systematically inspect and resolve the following:

#### A. Memory Leaks & Resource Lifecycles (Critical)
- **Controller Leaks:** Audit all `TextEditingController`, `AnimationController`, `ScrollController`, and `CropController` instances. Flag any controller instantiated inside helper methods, dialog builders (`showDialog`, `showModalBottomSheet`), or state classes that lacks a strict `dispose()` call.
- **Realtime Leaks:** Verify that all `_supabase.channel(...)` subscriptions are cleanly removed via `_supabase.removeChannel(...)` inside `dispose()`, including ephemeral one-shot broadcast channels even if an exception or timeout occurs.
- **Async Safety:** Ensure `BuildContext` is never used across async gaps (`await`) without proper `if (!mounted) return;` or `context.mounted` verification. Guarantee no `setState()` is executed after widget disposal.

#### B. Supabase Query, Network & Web Optimizations (Performance)
- **Wildcard Over-fetching:** Replace wildcard `.select()` queries with strict column projections (e.g., `.select('id, name, room_no')`) to reduce cellular data usage and payload latency.
- **Server-Side Aggregations:** Identify client-side Dart loops calculating sums, counts, or balances (e.g. rent totals, occupied beds, pending outpasses). Replace them with Supabase `.count()`, SQL views, or RPC functions.
- **Relational Joins vs N+1 Scans:** Eliminate patterns where one table is fetched and then a second table is scanned in a client loop. Use foreign key joins (e.g., `_supabase.from('outpasses').select('*, profiles(name, room_no)')`).
- **Realtime Trigger Throttling:** Ensure realtime listeners do not trigger full-table re-fetches for minor updates. Use optimistic local updates where appropriate.
- **Flutter Web Considerations:** Check for web-specific bottlenecks such as CORS-restricted HTTP calls (e.g., WorldTimeAPI) and CanvasKit shader pipeline stalls.

#### C. UI Rendering & 60/120 FPS Frame Rate (Jank Elimination)
- **Widget Rebuild Isolation:** Prevent top-level `setState()` calls from causing full-screen redraws. Isolate stateful components using `ValueListenableBuilder`, sub-widgets, or dedicated state holders.
- **GPU-Heavy Shaders:** Identify heavy `BackdropFilter` / `ImageFilter.blur` (`FrostedGlassCard`) calls inside long scrollable lists (`ListView`, `SingleChildScrollView`) and provide low-overhead alternatives (e.g. solid opacity fallbacks or `useBlur: false`).
- **List Virtualization:** Enforce `ListView.builder` with `itemExtent` or `prototypeItem` for dynamic lists rather than unbounded `Column` layouts in `SingleChildScrollView`.
- **Const Constructors:** Add `const` across all immutable subtrees.

#### D. Role & Security Logic
- **Role Enforcement:** Ensure student users cannot trigger or view admin-level operations (e.g. approving outpasses, deleting users, or viewing total collection ledgers).
- **Error & Offline Resilience:** Ensure failed network operations show user-friendly feedback without breaking the UI state.

---

### 3. Required Output Format

For every file submitted, structure your response as follows:

1. **Executive Audit Summary:**
   - Bulleted list of discovered issues ranked by severity:
     - 🔴 **Critical:** Crashes, memory leaks, security vulnerabilities, or data loss risks.
     - 🟡 **Performance:** Redundant network queries, client-side data loops, or GPU jank.
     - 🟢 **Code Quality & Maintenance:** Missing `const`, dead code, or styling inconsistencies.
2. **Supabase SQL / RPC Migrations (if applicable):**
   - Provide clean PostgreSQL / PLpgSQL code for any database-level aggregations or indexes that improve query efficiency.
3. **Production-Ready Refactored Dart Code:**
   - Provide the complete, drop-in replacement code for the file with clear comments highlighting the changes and optimizations made. Do NOT use truncated placeholders.

---

### File to Review:
[PASTE YOUR CODE HERE]
```
