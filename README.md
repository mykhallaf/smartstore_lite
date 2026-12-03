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

## Trying the Products Screens

Each device has its own SQLite database, so the product list starts empty. Products are not shared between devices until the Firestore sync is built.

1. Register or sign in, then open **Products** and tap **+**.
2. Enter a barcode, tap **Fill from barcode**, type a price and tap **Save**. Barcodes to try:

   | Barcode | Product |
   |---|---|
   | `3017620422003` | Nutella |
   | `5449000000996` | Coca-Cola |
   | `7622210449283` | Prince biscuits |

3. If a barcode is not found, type the details by hand (the barcode must be a valid EAN-13).
4. Try search, the category and location filters, sorting and grid view. Rotate the device to see the list and details side by side.
5. **Voice search:** tap the mic and say "find Nutella". On the emulator, first enable **⋯ → Microphone → Virtual microphone uses host audio input**.

On the Dashboard, tap **Read low-stock list** to hear it. A new product starts with the default low-stock threshold from **Settings**.

Quantities stay at 0, and the location filter shows no products, until the Stock Movements screen records stock.

---

## Team Task Distribution (5 Members)

### ✅ Member 1 (Done): Settings, Local Notifications & Voice (TTS/STT)
- `lib/services/notification_service.dart`: Local notifications (low stock, incoming transfer, sync conflicts) with tap-to-navigate routing.
- `lib/services/voice_service.dart`: Text-to-Speech (`flutter_tts`) & Speech-to-Text (`speech_to_text`) voice command parser.
- `lib/viewmodels/settings_viewmodel.dart` & `lib/views/screens/settings_screen.dart`: Theme persistence (`light`/`dark`/`system`), language preference, low-stock threshold config, and Store/Warehouse locations management.
- Shared core foundation (`AppConfig`, `AppTheme`, `AppRouter`, `DatabaseHelper`, `DioClient`, `Validators`).

### ✅ Member 2 (Done): Authentication & Role-Based Access
- Implement `AuthViewModel` and `AuthScreen` (`lib/views/screens/auth_screen.dart`) using `firebase_auth`.
- Support Sign In, Register (with `Manager` vs. `Staff` role), and Forgot Password.
- Cache the signed-in user profile and role in the `users` SQLite table so offline login works.
- Add `go_router` redirect guard in `lib/core/routing/app_router.dart` and restrict Manager-only actions for Staff.

### ✅ Member 3 (Done): Dashboard & Product Catalog UI
- ✅ **Dashboard:** Total stock value, low-stock count, today's movements, sync status (online/offline and changes waiting), and a button that reads the low-stock list aloud (`DashboardViewModel`, `dashboard_screen.dart`). Uploading the waiting changes belongs to the sync service.
- ✅ **Products:** Search bar with voice search, category & location filters, sorting, and List/Grid toggle (`ProductListViewModel`, `products_screen.dart`).
- ✅ **Product Detail / Add-Edit:** Barcode lookup through `ProductRepository` (Open Food Facts, with the cached response when offline), manual entry fallback, quantity per location, and a side-by-side layout on wide screens (`ProductFormViewModel`, `product_form_screen.dart`).

### 🔲 Member 4: Stock Movements, Transfers & Reports
- Build `MovementViewModel` and replace `StockMovementsScreen` and `ReportsScreen`.
- **Stock Movements:** Forms for Stock In, Stock Out, Adjustment, and Location-to-Location Transfer (calling `DatabaseHelper.recordMovement` and `DatabaseHelper.recordTransfer`), plus movement history list.
- **Reports:** Stock value by category chart, top fastest-moving products, date-range filter, and CSV export.

### 🔲 Member 5: Offline-First Firestore Sync & Automated Tests
- Build `SyncService` to watch `connectivity_plus` and drain the `pending_changes` SQLite table to Cloud Firestore.
- Implement conflict resolution: UUID idempotency, Last-Write-Wins (`updated_at`) for product edits, and flagging negative-stock conflicts (`needs_review = 1`) + calling `NotificationService.showSyncConflictAlert()`.
- Write unit, widget, and integration tests + emulator test script.
