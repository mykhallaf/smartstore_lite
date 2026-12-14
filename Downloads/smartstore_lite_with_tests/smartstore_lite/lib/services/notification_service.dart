import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/routing/app_router.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _plugin =
  FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  String? _pendingLaunchPayload;

  Future<bool> _notificationsEnabled() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool('notifications_enabled') ?? true;
  }

  Future<void> initialize() async {
    if (_initialized) return;

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const initSettings = InitializationSettings(android: androidSettings);

    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );

    final launchDetails = await _plugin.getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp ?? false) {
      _pendingLaunchPayload = launchDetails?.notificationResponse?.payload;
    }

    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.requestNotificationsPermission();

    _initialized = true;
  }

  /// Called after MaterialApp.router has mounted, for a notification tap that
  /// launched the app from a terminated state.
  void handlePendingLaunch() {
    final payload = _pendingLaunchPayload;
    _pendingLaunchPayload = null;
    if (payload == null || payload.isEmpty) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openPayload(payload);
    });
  }

  void _onNotificationTapped(NotificationResponse response) {
    _openPayload(response.payload);
  }

  void _openPayload(String? payload) {
    if (payload == null || payload.isEmpty) return;

    if (payload.startsWith('product:')) {
      final barcode = payload.substring('product:'.length);
      AppRouter.router.push('/products/$barcode');
    } else if (payload == 'movements') {
      AppRouter.router.push('/movements');
    } else {
      AppRouter.router.push('/dashboard');
    }
  }

  Future<void> showLowStockAlert({
    required String barcode,
    required String productName,
    required int currentStock,
    required int threshold,
  }) async {
    if (!await _notificationsEnabled()) return;
    await initialize();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'low_stock_channel',
        'Low Stock Alerts',
        channelDescription: 'Alerts when product stock drops below threshold',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );

    await _plugin.show(
      barcode.hashCode,
      'Low Stock Warning: $productName',
      'Only $currentStock left (minimum threshold: $threshold). Tap to view.',
      details,
      payload: 'product:$barcode',
    );
  }

  Future<void> showIncomingTransferAlert({
    required String productName,
    required int quantity,
    required String destinationName,
  }) async {
    if (!await _notificationsEnabled()) return;
    await initialize();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'transfer_channel',
        'Stock Transfers',
        channelDescription: 'Notifications for incoming inventory transfers',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );

    await _plugin.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'Incoming Stock Transfer',
      '$quantity units of $productName transferred to $destinationName.',
      details,
      payload: 'movements',
    );
  }

  Future<void> showSyncConflictAlert({
    required String productBarcode,
    required String detailsMessage,
  }) async {
    if (!await _notificationsEnabled()) return;
    await initialize();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'sync_conflict_channel',
        'Sync & Stock Conflicts',
        channelDescription: 'Alerts for offline sync conflicts needing review',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );

    await _plugin.show(
      productBarcode.hashCode + 1,
      'Sync Conflict Detected',
      detailsMessage,
      details,
      payload: 'product:$productBarcode',
    );
  }

  Future<void> showSyncCompletedAlert({required int syncedCount}) async {
    if (syncedCount <= 0 || !await _notificationsEnabled()) return;
    await initialize();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'sync_status_channel',
        'Sync Status',
        channelDescription: 'Notifications when offline changes finish syncing',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );

    await _plugin.show(
      9001,
      'Sync Complete',
      '$syncedCount offline change(s) synchronized with the cloud.',
      details,
      payload: 'dashboard',
    );
  }
}