import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NotificationService {
  static NotificationService? _instance;
  factory NotificationService() {
    _instance ??= NotificationService._internal();
    return _instance!;
  }
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  bool _isInitialized = false;

  Future<void> initialize() async {
    if (_isInitialized) return;
    try {
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidSettings);

      await _notificationsPlugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse details) {},
      );

      final androidImplementation = _notificationsPlugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidImplementation?.requestNotificationsPermission();
      _isInitialized = true;
    } catch (e) {
      debugPrint('[NotificationService] Initialization skipped or failed: $e');
    }
  }

  Future<void> showNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    try {
      if (!_isInitialized) {
        await initialize();
      }

      const androidDetails = AndroidNotificationDetails(
        'antigravity_remote_channel',
        'Antigravity Remote Alerts',
        channelDescription: 'Notifications for task completions and approval requests',
        importance: Importance.high,
        priority: Priority.high,
        icon: '@mipmap/ic_launcher',
      );

      const notificationDetails = NotificationDetails(android: androidDetails);

      await _notificationsPlugin.show(
        id,
        title,
        body,
        notificationDetails,
        payload: payload,
      );
    } catch (e) {
      debugPrint('[NotificationService] Failed to show notification: $e');
    }
  }

  Future<void> showOngoingConnectionNotification({
    required String host,
    required int port,
  }) async {
    try {
      if (!_isInitialized) {
        await initialize();
      }

      const androidDetails = AndroidNotificationDetails(
        'antigravity_connection_channel',
        'Antigravity Connection Status',
        channelDescription: 'Keeps background connection alive with Antigravity Bridge',
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        autoCancel: false,
        icon: '@mipmap/ic_launcher',
      );

      const notificationDetails = NotificationDetails(android: androidDetails);

      await _notificationsPlugin.show(
        1000,
        'Antigravity Remote Terhubung ⚡',
        'Sinkronisasi aktif ke PC ($host:$port)',
        notificationDetails,
      );
    } catch (e) {
      debugPrint('[NotificationService] Failed to show ongoing connection notification: $e');
    }
  }

  Future<void> cancelOngoingConnectionNotification() async {
    try {
      await _notificationsPlugin.cancel(1000);
    } catch (e) {
      debugPrint('[NotificationService] Failed to cancel ongoing notification: $e');
    }
  }
}
