import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, kDebugMode, kIsWeb;

/// Build-time configuration. Nothing in here is a secret.
///
/// Override per build with `--dart-define`, e.g.
/// `flutter run --dart-define=API_BASE_URL=http://localhost:4007`.
class AppConfig {
  AppConfig._();

  static String get _localHost {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return '10.0.2.2';
    }
    return 'localhost';
  }

  /// Origin of the 180 Social Studio backend (no trailing slash, no `/api`).
  static String get apiBaseUrl {
    const fromEnv = String.fromEnvironment('API_BASE_URL');
    if (fromEnv.isNotEmpty) return fromEnv;
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host == 'localhost' || host == '127.0.0.1') {
        return 'http://$host:4007';
      }
    }
    if (kDebugMode) {
      return 'http://$_localHost:4007';
    }
    return 'https://api.180workspace.com';
  }

  /// Origin of the web app. Used to build shareable links such as `/review/<token>`.
  static String get webAppUrl {
    const fromEnv = String.fromEnvironment('WEB_APP_URL');
    if (fromEnv.isNotEmpty) return fromEnv;
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host == 'localhost' || host == '127.0.0.1') {
        return 'http://$host:3002';
      }
    }
    if (kDebugMode) {
      return 'http://$_localHost:3002';
    }
    return 'https://app.180workspace.com';
  }

  /// Google OAuth *web* client id used as `serverClientId` so the native SDK mints an ID token
  /// the backend accepts. Must belong to the same GCP project (`935379430863` Trimqa) as the
  /// Android OAuth clients (`Trimqa (Playstore)`, release, debug). Public identifier, not a secret.
  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '935379430863-ptrgeiafr4qctvt82bakbi21c99op3pm.apps.googleusercontent.com',
  );

  /// Enables native in-app Android/iOS Credential Manager (`google_sign_in`) so users stay
  /// inside Trimqa with an instant system account sheet instead of hopping to an external browser.
  /// Automatically falls back to direct backend browser OAuth if Play Services / Credential Manager
  /// is unavailable on the device.
  static const bool googleNativeSignIn = bool.fromEnvironment(
    'GOOGLE_NATIVE_SIGN_IN',
    defaultValue: true,
  );

  /// Custom scheme the OS hands back to the app after a browser OAuth hop.
  static const String deepLinkScheme = 'workspace180';
  static String get oauthRedirectUri {
    const fromEnv = String.fromEnvironment('OAUTH_REDIRECT_URI');
    if (fromEnv.isNotEmpty) return fromEnv;
    if (kIsWeb) {
      final base = Uri.base.origin;
      return base.isNotEmpty ? '$base/#/oauth-callback' : 'https://social.180workspace.com/#/oauth-callback';
    }
    return 'workspace180://oauth/callback';
  }

  /// Kebab-case app id used by billing, feature flags and `moduleGuard`.
  static const String socialAppId = 'social-media';

  /// Timeouts. LLM-backed endpoints are slow; uploads are slower.
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration defaultReceiveTimeout = Duration(seconds: 30);
  static const Duration aiReceiveTimeout = Duration(seconds: 120);

  /// One AI Director turn: a whole edit runs the story pass and then the edit planner (two model calls).
  static const Duration directorTimeout = Duration(seconds: 180);
  static const Duration calendarGenerationTimeout = Duration(seconds: 180);
  static const Duration uploadTimeout = Duration(minutes: 10);

  static String absoluteWebUrl(String pathOrUrl) {
    if (pathOrUrl.startsWith('http://') || pathOrUrl.startsWith('https://')) return pathOrUrl;
    final p = pathOrUrl.startsWith('/') ? pathOrUrl : '/$pathOrUrl';
    return '$webAppUrl$p';
  }
}
