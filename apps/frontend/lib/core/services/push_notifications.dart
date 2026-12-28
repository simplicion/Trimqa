import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/device_registration.dart';
import '../providers.dart';
import '../routing/deep_links.dart';

/// Push notification status tracked in app state.
enum PushState {
  /// Not checked yet.
  unknown,

  /// Firebase could not start on this build (no google-services config / unsupported platform).
  notConfiguredOnDevice,

  /// The server has no Firebase credentials (`PUSH_NOT_CONFIGURED`); nothing would be delivered.
  notConfiguredOnServer,

  /// The user declined the notification permission (Android 13+ / iOS).
  permissionDenied,

  /// Token registered with the server for this device.
  enabled,

  /// Registration failed for another reason (network, server error); retryable.
  error,
}

class PushStatus {
  PushStatus(this.state, {this.message});
  final PushState state;
  final String? message;

  String get label => switch (state) {
        PushState.unknown => 'Checking…',
        PushState.notConfiguredOnDevice => 'Unavailable on this build',
        PushState.notConfiguredOnServer => 'Enabled on device',
        PushState.permissionDenied => 'Notifications are turned off',
        PushState.enabled => 'On for this device',
        PushState.error => 'Could not enable notifications',
      };
}

/// Firebase Cloud Messaging integration: permission (Android 13+ POST_NOTIFICATIONS), token registration and refresh
/// against `PUT /api/desktop/devices/:id/push-token`, and tap → deep link to the post (`data.link` /
/// `workspace180://posts/<id>`). Everything is gated: without Firebase config the app keeps working and Settings
/// says "Push not configured". Tests replace [pushServiceProvider] with a fake.
class PushNotificationService extends StateNotifier<PushStatus> {
  PushNotificationService(this._device) : super(PushStatus(PushState.unknown));

  static const MethodChannel _localNotifChannel = MethodChannel('com.workspace180.socialmanager/local_notifications');
  static final RegExp _safeRouteRe = RegExp(r'^/[A-Za-z0-9\-_/?=&%.:]*$');

  final DeviceRegistration _device;
  StreamSubscription<String>? _refreshSub;
  StreamSubscription<RemoteMessage>? _openSub;
  StreamSubscription<RemoteMessage>? _fgSub;
  bool _firebaseReady = false;
  Future<void>? _initFuture;

  /// Starts Firebase and wires tap + foreground banner handling. Never throws.
  Future<void> init({required void Function(String location) navigate}) => _initFuture ??= _init(navigate);

  Future<void> _init(void Function(String location) navigate) async {
    try {
      _localNotifChannel.setMethodCallHandler((call) async {
        if (call.method == 'onNotificationTap' && call.arguments is Map) {
          final rawRoute = (call.arguments as Map)['route']?.toString();
          if (isSafeInAppRoute(rawRoute)) navigate(rawRoute!);
        }
      });
      final initialLocalRoute = await _localNotifChannel.invokeMethod<String>('getInitialNotificationRoute');
      if (isSafeInAppRoute(initialLocalRoute)) navigate(initialLocalRoute!);
    } catch (_) {
      // Safe no-op on non-Android or test bindings without platform plugins.
    }
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      _firebaseReady = true;
    } catch (e) {
      debugPrint('[Push] Firebase unavailable: $e');
      state = PushStatus(PushState.notConfiguredOnDevice, message: 'This build has no Firebase configuration.');
      return;
    }
    try {
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _route(initial, navigate);
      _openSub = FirebaseMessaging.onMessageOpenedApp.listen((m) => _route(m, navigate));
      _fgSub = FirebaseMessaging.onMessage.listen(_showForegroundNotification);
    } catch (e) {
      debugPrint('[Push] tap handling unavailable: $e');
    }
  }

  static bool isSafeInAppRoute(String? route) {
    if (route == null) return false;
    final trimmed = route.trim();
    if (trimmed.isEmpty || !trimmed.startsWith('/')) return false;
    if (trimmed.startsWith('//') || trimmed.contains('..')) return false;
    return _safeRouteRe.hasMatch(trimmed);
  }

  static Future<void> showLocalNotification({
    required String title,
    required String body,
    String? route,
  }) async {
    if (kIsWeb) return;
    if (title.trim().isEmpty && body.trim().isEmpty) return;
    try {
      await _localNotifChannel.invokeMethod('showNotification', {
        'title': title.trim(),
        'body': body.trim(),
        'route': ?route,
      });
    } catch (_) {}
  }

  static Future<void> showProgressNotification({
    required String tag,
    required String title,
    required String body,
    required int progress,
    int max = 100,
    String? route,
  }) async {
    if (kIsWeb) return;
    try {
      await _localNotifChannel.invokeMethod('showProgressNotification', {
        'tag': tag,
        'title': title.trim(),
        'body': body.trim(),
        'progress': progress.clamp(0, max),
        'max': max,
        'route': ?route,
      });
    } catch (_) {}
  }

  static Future<void> cancelNotification(String tag) async {
    if (kIsWeb) return;
    try {
      await _localNotifChannel.invokeMethod('cancelNotification', {'tag': tag});
    } catch (_) {}
  }

  Future<void> _showForegroundNotification(RemoteMessage m) async {
    final title = (m.notification?.title ?? m.data['title'] ?? '').toString().trim();
    final body = (m.notification?.body ?? m.data['body'] ?? '').toString().trim();
    await showLocalNotification(title: title, body: body, route: locationFor(m.data));
  }

  static String? locationFor(Map<String, dynamic> data) {
    final directRoute = data['route']?.toString();
    if (isSafeInAppRoute(directRoute)) return directRoute!.trim();

    final link = data['link']?.toString().trim();
    if (link != null && link.isNotEmpty) {
      if (isSafeInAppRoute(link)) return link;
      final uri = Uri.tryParse(link);
      if (uri != null) {
        final deepRoute = DeepLinkService().routeFor(uri);
        if (deepRoute != null && isSafeInAppRoute(deepRoute)) return deepRoute;
      }
    }

    final type = (data['type'] ?? data['kind'] ?? '').toString().toLowerCase();
    final jobId = data['jobId']?.toString();
    final projectId = data['projectId']?.toString();
    final calendarId = data['calendarId']?.toString();
    final reportId = data['reportId']?.toString();
    final conversationId = data['conversationId']?.toString();
    final postId = data['postId']?.toString();
    final shareCode = data['shareCode']?.toString();

    if (shareCode != null && shareCode.isNotEmpty) return '/watch/$shareCode';
    if ((type == 'video_render_completed' || type == 'video_render_failed') && jobId != null && jobId.isNotEmpty) {
      return '/video-agent/$jobId';
    }
    if (type.startsWith('calendar_')) {
      return (calendarId != null && calendarId.isNotEmpty) ? '/planner/$calendarId' : '/planner';
    }
    if (type.startsWith('trend_')) {
      return (reportId != null && reportId.isNotEmpty) ? '/trend-lab/reports/$reportId' : '/trend-lab';
    }
    if (type.startsWith('library_')) return '/library';
    if (type.startsWith('shared_content_')) {
      return (projectId != null && projectId.isNotEmpty) ? '/projects/$projectId/shared_content' : '/projects';
    }
    if (type == 'lead_captured') {
      return (projectId != null && projectId.isNotEmpty) ? '/projects/$projectId/leads' : '/leads';
    }
    if (type == 'social_lead_qualified' || type.startsWith('inbox_')) {
      return (conversationId != null && conversationId.isNotEmpty) ? '/inbox?conversationId=$conversationId' : '/inbox';
    }
    if (type == 'account_reauth') {
      return (projectId != null && projectId.isNotEmpty) ? '/projects/$projectId/accounts' : '/projects';
    }
    if (type.startsWith('trial_') || type.startsWith('billing_') || type.startsWith('subscription_') || type.startsWith('extra_project_')) {
      return '/billing';
    }
    if (postId != null && postId.isNotEmpty) return '/posts/$postId';
    if (projectId != null && projectId.isNotEmpty) return '/projects/$projectId/content';
    return null;
  }

  void _route(RemoteMessage m, void Function(String) navigate) {
    final loc = locationFor(m.data);
    if (loc != null) navigate(loc);
  }

  /// Asks for permission (only when [prompt]) and registers the token. Call after sign-in.
  Future<void> enable({bool prompt = true}) async {
    if (_initFuture != null) await _initFuture;
    if (!_firebaseReady) {
      state = PushStatus(PushState.notConfiguredOnDevice, message: 'This build has no Firebase configuration.');
      return;
    }
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = prompt ? await messaging.requestPermission() : await messaging.getNotificationSettings();
      if (settings.authorizationStatus == AuthorizationStatus.denied || settings.authorizationStatus == AuthorizationStatus.notDetermined) {
        state = PushStatus(PushState.permissionDenied, message: 'Allow notifications for Trimqa in system settings.');
        return;
      }
      final token = await messaging.getToken();
      if (token == null) throw StateError('FCM returned no token');
      await _device.setPushToken(provider: 'fcm', token: token);
      _refreshSub ??= messaging.onTokenRefresh.listen((t) => unawaited(_device.setPushToken(provider: 'fcm', token: t).catchError((_) {})));
      state = PushStatus(PushState.enabled);
    } catch (e) {
      final msg = e.toString();
      final cleanMsg = msg.contains('workspace not found')
          ? 'Workspace not found. Re-authenticate to sync notification settings.'
          : msg.contains('404')
              ? 'Notification service unavailable on this server.'
              : msg;
      state = PushStatus(PushState.error, message: cleanMsg);
    }
  }

  @override
  void dispose() {
    _refreshSub?.cancel();
    _openSub?.cancel();
    _fgSub?.cancel();
    super.dispose();
  }
}

final pushServiceProvider = StateNotifierProvider<PushNotificationService, PushStatus>(
  (ref) => PushNotificationService(ref.watch(deviceRegistrationProvider)),
);
