# SmartStore Lite — Offline-First Inventory Management App

Flutter MVVM application using SQLCipher (`sqflite_sqlcipher`), `Dio`, `Provider`, `go_router`, Firebase Auth/Firestore, `flutter_local_notifications`, `flutter_tts`, and `speech_to_text`.

## How to Run

1. Generate platform folders (if not already present):
   ```bash
   flutter create .
   ```
2. Install packages:
   ```bash
   flutter pub get
   ```
3. Run in **dev** mode (API logging enabled):
   ```bash
   flutter run --dart-define=ENV=dev
   ```
4. Build in **prod** mode (logs disabled):
   ```bash
   flutter build apk --dart-define=ENV=prod
   ```

---

## Team Task Distribution (5 Members)

### ✅ Member 1 (Done): Settings, Local Notifications & Voice (TTS/STT)
- `lib/services/notification_service.dart`: Local notifications (low stock, incoming transfer, sync conflicts) with tap-to-navigate routing.
- `lib/services/voice_service.dart`: Text-to-Speech (`flutter_tts`) & Speech-to-Text (`speech_to_text`) voice command parser.
- `lib/viewmodels/settings_viewmodel.dart` & `lib/views/screens/settings_screen.dart`: Theme persistence (`light`/`dark`/`system`), language preference, low-stock threshold config, and Store/Warehouse locations management.
- Shared core foundation (`AppConfig`, `AppTheme`, `AppRouter`, `DatabaseHelper`, `DioClient`, `Validators`).

### 🔲 Member 2: Authentication & Role-Based Access
- Implement `AuthViewModel` and `AuthScreen` (`lib/views/screens/placeholder_screens.dart`) using `firebase_auth`.
- Support Sign In, Register (with `Manager` vs. `Staff` role), and Forgot Password.
- Cache the signed-in user profile and role in the `users` SQLite table so offline login works.
- Add `go_router` redirect guard in `lib/core/routing/app_router.dart` and restrict Manager-only actions for Staff.

### 🔲 Member 3: Dashboard & Product Catalog UI
- Build `ProductViewModel` and replace `DashboardScreen`, `ProductsScreen`, and `ProductDetailScreen`.
- **Dashboard:** KPI cards (total products, total inventory value, low-stock count) + sync status indicator.
- **Products:** Search bar, category & location filters, sorting, and List/Grid toggle.
- **Product Detail / Add-Edit:** Call `OpenFoodFactsService.fetchProductByBarcode(barcode)` to auto-fill product info, with manual entry fallback and responsive master-detail layout on wide screens.

### 🔲 Member 4: Stock Movements, Transfers & Reports
- Build `MovementViewModel` and replace `StockMovementsScreen` and `ReportsScreen`.
- **Stock Movements:** Forms for Stock In, Stock Out, Adjustment, and Location-to-Location Transfer (calling `DatabaseHelper.recordMovement` and `DatabaseHelper.recordTransfer`), plus movement history list.
- **Reports:** Stock value by category chart, top fastest-moving products, date-range filter, and CSV export.

### 🔲 Member 5: Offline-First Firestore Sync & Automated Tests
- Build `SyncService` to watch `connectivity_plus` and drain the `pending_changes` SQLite table to Cloud Firestore.
- Implement conflict resolution: UUID idempotency, Last-Write-Wins (`updated_at`) for product edits, and flagging negative-stock conflicts (`needs_review = 1`) + calling `NotificationService.showSyncConflictAlert()`.
- Write unit, widget, and integration tests + emulator test script.
