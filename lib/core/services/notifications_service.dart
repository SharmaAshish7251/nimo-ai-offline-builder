import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../data/db/app_database.dart';
import '../../data/models/entities.dart';

@pragma('vm:entry-point')
Future<void> nimoFirebaseBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    return;
  }
  final notif = message.notification;
  if (notif != null) {
    await AppDatabase.instance.insertNotification(
      NotificationInboxItem(
        id: message.messageId ?? const Uuid().v4(),
        title: notif.title ?? 'Nimo AI Update',
        body: notif.body ?? '',
        deepLink: message.data['deepLink'] as String?,
        receivedAt: DateTime.now(),
      ),
    );
  }
}

class NotificationsService {
  NotificationsService._();
  static final NotificationsService instance = NotificationsService._();

  static const _muteRemoteKey = 'nimo_mute_remote_notifications';
  static const _permissionAskedKey = 'nimo_notif_permission_asked';
  static const _uuid = Uuid();

  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  final _foregroundPushController =
      StreamController<NotificationInboxItem>.broadcast();
  final _tapDeepLinkController = StreamController<String>.broadcast();

  bool _localReady = false;
  bool _firebaseReady = false;

  Stream<NotificationInboxItem> get foregroundPushes =>
      _foregroundPushController.stream;
  Stream<String> get notificationTaps => _tapDeepLinkController.stream;

  Future<void> initLocalNotifications() async {
    if (_localReady) return;
    _localReady = true;

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const settings = InitializationSettings(android: androidSettings);
    await _local.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (resp) {
        final payload = resp.payload;
        if (payload != null && payload.isNotEmpty) {
          _tapDeepLinkController.add(payload);
        }
      },
    );

    final androidPlugin = _local.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'nimo_updates',
        'Live Model & Feature Updates',
        description: 'Announcements for new verified models and updates',
        importance: Importance.defaultImportance,
      ),
    );
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'nimo_tasks',
        'Build & AI Task Alerts',
        description: 'Offline completion alerts for builds and generation',
        importance: Importance.high,
      ),
    );
  }

  Future<bool> hasPromptedPermission() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_permissionAskedKey) ?? false;
  }

  Future<void> markPermissionPrompted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_permissionAskedKey, true);
  }

  Future<bool> requestSystemNotificationPermission() async {
    await markPermissionPrompted();
    final androidPlugin = _local.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final granted = await androidPlugin?.requestNotificationsPermission();
    return granted ?? true;
  }

  Future<bool> isRemoteMuted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_muteRemoteKey) ?? false;
  }

  Future<void> setRemoteMuted(bool muted, {required DeviceRamTier tier}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_muteRemoteKey, muted);
    if (!_firebaseReady) return;
    final topic = tier == DeviceRamTier.low4Gb ? 'tier_4gb' : 'tier_8gb';
    try {
      if (muted) {
        await FirebaseMessaging.instance.unsubscribeFromTopic('all_users');
        await FirebaseMessaging.instance.unsubscribeFromTopic(topic);
      } else {
        await FirebaseMessaging.instance.subscribeToTopic('all_users');
        await FirebaseMessaging.instance.subscribeToTopic(topic);
      }
    } catch (_) {}
  }

  /// Lazily initializes Firebase Messaging after the first UI frame so 4 GB cold start stays fast.
  /// Gracefully no-ops if google-services.json is not yet configured.
  Future<void> initFirebaseLazy({required DeviceRamTier tier}) async {
    if (_firebaseReady || kIsWeb) return;
    try {
      await Firebase.initializeApp();
      _firebaseReady = true;
    } catch (_) {
      // google-services.json not configured yet; offline local alerts still run cleanly
      return;
    }

    try {
      FirebaseMessaging.onBackgroundMessage(nimoFirebaseBackgroundHandler);

      final muted = await isRemoteMuted();
      if (!muted) {
        final topic = tier == DeviceRamTier.low4Gb ? 'tier_4gb' : 'tier_8gb';
        await FirebaseMessaging.instance.subscribeToTopic('all_users');
        await FirebaseMessaging.instance.subscribeToTopic(topic);
      }

      FirebaseMessaging.onMessage.listen((message) async {
        if (await isRemoteMuted()) return;
        final notif = message.notification;
        final item = NotificationInboxItem(
          id: message.messageId ?? _uuid.v4(),
          title: notif?.title ?? 'Nimo AI Update',
          body: notif?.body ?? 'New update available',
          deepLink: message.data['deepLink'] as String?,
          receivedAt: DateTime.now(),
        );
        await AppDatabase.instance.insertNotification(item);
        _foregroundPushController.add(item);
      });

      FirebaseMessaging.onMessageOpenedApp.listen((message) async {
        final deepLink = message.data['deepLink'] as String?;
        if (deepLink != null && deepLink.isNotEmpty) {
          _tapDeepLinkController.add(deepLink);
        }
      });
    } catch (_) {}
  }

  Future<void> showOfflineTaskComplete({
    required String title,
    required String body,
    required String actionPayload,
    bool isBuild = false,
  }) async {
    await initLocalNotifications();
    final actions = isBuild
        ? const <AndroidNotificationAction>[
            AndroidNotificationAction(
              'install_share',
              'Install / Share',
              showsUserInterface: true,
            ),
          ]
        : const <AndroidNotificationAction>[
            AndroidNotificationAction(
              'open_preview',
              'Open Preview',
              showsUserInterface: true,
            ),
          ];

    await _local.show(
      id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
      title: title,
      body: body,
      payload: actionPayload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'nimo_tasks',
          'Build & AI Task Alerts',
          importance: Importance.high,
          priority: Priority.high,
          actions: actions,
        ),
      ),
    );
  }
}
