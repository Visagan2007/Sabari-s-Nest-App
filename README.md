# 🪺 Sabari's Nest — Modern Hostel Management System

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.13+-0175C2?logo=dart&logoColor=white)](https://dart.dev)
[![Supabase](https://img.shields.io/badge/Supabase-Backend%20%26%20Realtime-3ECF8E?logo=supabase&logoColor=white)](https://supabase.com)
[![OneSignal](https://img.shields.io/badge/OneSignal-Push%20Notifications-E53935?logo=onesignal&logoColor=white)](https://onesignal.com)
[![Platforms](https://img.shields.io/badge/Platforms-Android%20%7C%20iOS%20%7C%20Web%20(WASM)%20%7C%20Desktop-4CAF50)](#platform-support)
[![License](https://img.shields.io/badge/License-Proprietary-grey)](#license)

**Sabari's Nest** is a full-featured, cross-platform hostel management ecosystem designed to streamline residential hostel operations for both administrative staff and students. Built with **Flutter** and powered by **Supabase**, the platform provides an intuitive, high-performance interface for digital gate passes (outpasses), fee tracking, meal management, complaint resolution, and real-time room occupancy visualization.

---

## 🌟 Key Highlights

* **Cross-Platform:** Single codebase running natively on **Android**, **iOS**, **Web** (with WebAssembly / WASM compilation support), **Windows**, **macOS**, and **Linux**.
* **Zero-Latency Realtime Updates:** Instant bi-directional communication between students and wardens via Supabase Realtime Channels (PostgreSQL changes & ephemeral broadcasts).
* **60 / 120 FPS Fluid UI:** Engineered with list virtualization, cached date formatters, isolated state rebuilds, and GPU shader optimizations for responsive performance on mobile and web.
* **Rock-Solid Security:** Complete backend protection utilizing PostgreSQL Row Level Security (RLS) policies, hardened search paths, and role-based access control (RBAC).
* **Smart Time Synchronization:** Built-in offline-resilient `TimeService` synchronized with Indian Standard Time (IST) for tamper-proof outpass and mess cut-off validations.
* **Push Notifications:** Deep integration with OneSignal for instant notification delivery on pass approvals, payment updates, and notices.

---

## 📱 Features

### 🎓 Student / Resident Portal

* **🎫 Digital Outpass System:**
  * Request leaves across categories (*Day Out*, *Weekend*, *Night Out*, *Emergency*, *Late Curfew*).
  * Real-time approval/rejection updates from wardens.
  * Dynamic digital pass with verification details and status tracking.
  * Automatic pass completion and expiration triggers.
* **💳 Rent Ledger & Payment Tracking:**
  * Transparent fee breakdown (rent, maintenance, utility dues).
  * Historical payment logs and status markers (*Paid*, *Pending*, *Overdue*).
  * Real-time payment verification and instant receipt records.
* **🍽️ Smart Mess Management:**
  * Daily meal opt-in/opt-out toggles for Breakfast, Lunch, and Dinner.
  * Cutoff timer enforcement to reduce kitchen food waste.
* **🛠️ Maintenance Tickets & Complaints:**
  * Raise tickets with category tags (Plumbing, Electrical, Cleanliness, Wi-Fi) and priority levels.
  * Live status tracking from *Open* to *In Progress* to *Resolved*.
* **🛏️ Room & Bed Overview:**
  * View assigned room, bed number, and roommate details.
* **👤 Profile Customization:**
  * Manage profile details with interactive avatar image picking and cropping.

---

### 🛡️ Admin & Warden Operations Desk

* **📊 Executive Analytics Dashboard:**
  * High-level operational metrics: total occupancy rate, active outpass count, pending maintenance tickets, and daily mess diner counts.
* **🏢 Interactive Room Matrix:**
  * Visual floor-by-floor and room-by-room grid showing bed capacity, occupied beds, and vacant slots.
  * Quick tenant assignment and reallocation workflows.
* **👥 Resident & User Management:**
  * Manage student profiles, contact details, emergency contacts, and assigned rooms.
  * Role management supporting `student`, `admin`, `warden`, and `staff`.
* **🧾 Rent Billing & Invoicing:**
  * Monthly invoice generation across residents.
  * Payment recording, balance adjustments, and audit trail.
* **⚡ Instant Outpass Approvals:**
  * Streamlined approval desk allowing wardens to review, approve, or reject student requests with a single tap.
  * Broadcasts real-time events back to students without requiring pull-to-refresh.
* **📋 Grievance Management Desk:**
  * Centralized queue to assign staff to open maintenance issues and update resolution progress.

---

## 🏗️ Architecture & Technology Stack

| Layer | Technology |
|---|---|
| **Frontend Framework** | [Flutter 3.x](https://flutter.dev) (Dart SDK `^3.13.4`) |
| **Backend & Database** | [Supabase](https://supabase.com) (PostgreSQL 17, PostgREST, RLS, Storage) |
| **Authentication** | Supabase Auth (Session-based JWT authentication with RBAC) |
| **Realtime Sync** | Supabase Realtime Channels (Postgres Changes & Ephemeral Broadcasts) |
| **Push Notifications** | [OneSignal Flutter](https://pub.dev/packages/onesignal_flutter) (`^5.7.0`) |
| **Design System** | Custom Material 3 dynamic theming (Dark & Light modes, High-Contrast UI) |
| **Utilities** | `crop_image`, `image_picker`, `intl`, `shared_preferences`, `http` |

---

## 📂 Project Structure

```
Sabari's Nest/
├── assets/
│   └── images/                     # App logo and graphical assets
├── lib/
│   ├── admin/                      # Admin & Warden operational screens
│   │   ├── admin_dashboard.dart           # Executive dashboard & quick actions
│   │   ├── admin_tickets_screen.dart      # Maintenance ticket management queue
│   │   ├── admin_ticket_detail_screen.dart# Ticket resolution & communication
│   │   ├── manage_users_screen.dart       # User directory & role assignment
│   │   ├── rent_ledger_screen.dart        # Invoicing & payment reconciliation
│   │   └── room_matrix_screen.dart        # Visual floor & bed occupancy grid
│   ├── auth/                       # Authentication flow
│   │   ├── login_screen.dart              # User sign-in
│   │   └── signup_screen.dart             # Resident registration
│   ├── features/                   # Shared feature modules
│   │   ├── mess_management_screen.dart    # Daily diner planning & kitchen counts
│   │   ├── mess_menu_card.dart            # Meal card with opt-in/opt-out toggles
│   │   ├── student_complaints_screen.dart # Resident grievance submission
│   │   └── student_outpass_screen.dart    # Gate pass requests & digital passes
│   ├── shared/                     # Reusable widgets and background services
│   │   ├── bouncing_button.dart           # Micro-interaction animated button
│   │   ├── frosted_glass_card.dart        # Glassmorphic card container
│   │   ├── onesignal_manager.dart         # Push notification lifecycle handler
│   │   └── time_service.dart              # Synchronized IST clock with offline cache
│   ├── student/                    # Student/Resident specific screens
│   │   ├── payment_history_screen.dart    # Historical payment logs
│   │   ├── student_dashboard.dart         # Resident home dashboard
│   │   ├── student_payments_screen.dart   # Rent payment & receipt views
│   │   ├── student_profile_screen.dart    # Profile editor & avatar cropper
│   │   ├── student_room_screen.dart       # Room & roommate details
│   │   ├── student_tickets_screen.dart    # Ticket list view
│   │   └── student_ticket_detail_screen.dart
│   └── main.dart                   # App entrypoint, AuthGate, and Theme system
├── supabase/
│   ├── migrations/                 # Version-controlled database migrations
│   └── config.toml                 # Supabase local configuration
├── web/                            # Web platform configuration & WASM entry
├── pubspec.yaml                    # Dependencies and metadata
└── README.md                       # Documentation
```

---

## 🚀 Getting Started

### Prerequisites

* [Flutter SDK](https://docs.flutter.dev/get-started/install) (version 3.13.0 or higher)
* [Dart SDK](https://dart.dev/get-dart)
* A [Supabase](https://supabase.com) project with database migrations applied
* A [OneSignal](https://onesignal.com) application account for push notifications

### 1. Clone the Repository

```bash
git clone https://github.com/Visagan2007/Sabari-s-Nest-App.git
cd "Sabari's Nest"
```

### 2. Install Dependencies

```bash
flutter pub get
```

### 3. Environment Configuration

The application reads configuration parameters via Dart defines (`--dart-define`):

| Parameter | Description |
|---|---|
| `SUPABASE_URL` | Your Supabase project URL (e.g., `https://your-project.supabase.co`) |
| `SUPABASE_ANON_KEY` | Your Supabase anonymous public API key |

### 4. Running the Application

#### Mobile / Desktop (Debug Mode)
```bash
flutter run \
  --dart-define=SUPABASE_URL=https://your-project.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=your-anon-key
```

#### Flutter Web (WebAssembly / CanvasKit)
```bash
# Build with modern WASM support:
flutter build web --wasm \
  --dart-define=SUPABASE_URL=https://your-project.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=your-anon-key

# Or run the local web preview server:
python serve_wasm.py
```

---

## 🗄️ Database & Backend Setup

Database migrations are located in [`supabase/migrations/`](file:///c:/Users/Visagan/Desktop/Code/Sabari's%20Nest/supabase/migrations).

### Core Database Entities

* `profiles`: User information, roles (`student`, `admin`, `warden`, `staff`), allocated `room_no`, `bed_no`, and `avatar_url`.
* `outpasses`: Digital gate passes with timestamps, status machine (`pending`, `approved`, `rejected`, `completed`, `expired`), and QR payload.
* `rent_ledger`: Monthly rent dues, invoice dates, amount paid, and status tracking.
* `tickets` & `categories`: Maintenance requests with status and priority indexing.
* `mess_opt_ins`: Daily meal preference records for Breakfast, Lunch, and Dinner.
* `storage.buckets`: Public `avatars` bucket with RLS upload policies.

### Database Best Practices Enforced
* **Row Level Security (RLS):** All tables strictly require authenticated tenant/user ownership or administrative role access.
* **Compound & Partial Indexes:** Optimized for high-frequency queries such as `idx_outpasses_return_time_approved` and `idx_rent_ledger_resident_month`.
* **Automated Expiration:** Database triggers (`trg_outpass_auto_expire`) and scheduled maintenance jobs keep records accurate without client overhead.

---

## 🎨 Design Philosophy & Theming

* **Fluid Dark & Light Modes:** Built on top of `ThemeColors` with dynamic contrast handling and clean surface separation.
* **Glassmorphic Accents:** Uses `FrostedGlassCard` with selective blur shaders to preserve high frame rates on budget devices.
* **Micro-interactions:** Custom `BouncingButton` feedback for tactile physical button presses.
* **Typography:** Modern, readable layout using the `Inter` type family.

---

## 📄 License

This software and its source code are proprietary to **Sabari's Nest**. All rights reserved.
