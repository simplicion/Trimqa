import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import 'auth_provider.dart';

enum GoogleAuthFlowOutcome {
  completedInApp,
  launchedBrowser,
  canceled,
}

/// Distinguishes a genuine user dismissal of the Credential Manager sheet from
/// Android / Play Services failures that `google_sign_in` wraps under
/// [GoogleSignInExceptionCode.canceled] (for example SHA-1 / `[16]` /
/// `Cannot find a matching credential` / `Account reauth failed`).
/// Only true user-cancel dismissals return `false`; infrastructure and
/// Play Services failures return `true` so we fall back cleanly to browser OAuth.
@visibleForTesting
bool shouldFallbackFromNativeGoogleException(GoogleSignInException error) {
  if (error.code != GoogleSignInExceptionCode.canceled) return true;
  final desc = (error.description ?? '').trim().toLowerCase();
  if (desc.isEmpty) return false;

  const nonUserFailureMarkers = [
    '[16]',
    '16:',
    'status{statuscode=16',
    'reauth',
    'blocked',
    'failed',
    'failure',
    'error',
    'credential',
    'developer',
    'config',
    'signature',
    'sha',
    'client',
    'play services',
    'gms',
    'unavailable',
    'timeout',
    'network',
    'internal',
    'interrupted',
    'unknown',
    'exception',
    'token',
    'cannot find',
    'no matching',
    'disabled',
  ];
  for (final marker in nonUserFailureMarkers) {
    if (desc.contains(marker)) return true;
  }
  return false;
}

Future<void>? _googleSignInInitFuture;
String? _initializedServerClientId;

Future<void> _ensureGoogleSignInInitialized(String serverClientId) {
  if (_googleSignInInitFuture != null && _initializedServerClientId == serverClientId) {
    return _googleSignInInitFuture!;
  }
  _initializedServerClientId = serverClientId;
  _googleSignInInitFuture = GoogleSignIn.instance.initialize(serverClientId: serverClientId).catchError((Object e) {
    _googleSignInInitFuture = null;
    _initializedServerClientId = null;
    throw e;
  });
  return _googleSignInInitFuture!;
}

/// Clears any cached native Google session quietly on app sign-out.
Future<void> clearNativeGoogleSession() async {
  if (kIsWeb || _googleSignInInitFuture == null) return;
  try {
    await GoogleSignIn.instance.signOut();
  } catch (_) {}
}

/// Starts direct Google Sign-In / Sign-Up:
/// 1. Uses native in-app `google_sign_in` v7 (Android Credential Manager / iOS) when a Web
///    `serverClientId` is configured (`AppConfig.googleServerClientId` or `/api/auth/config`).
/// 2. Falls back automatically to direct Google OAuth 2.0 via the Trimqa backend
///    (`/api/auth/google/start` -> Google consent -> `workspace180://oauth/callback?googleAuthCode=...`)
///    only when native Credential Manager / Play Services cannot run on that device.
Future<GoogleAuthFlowOutcome> startDirectGoogleAuth(WidgetRef ref) async {
  if (!kIsWeb &&
      AppConfig.googleNativeSignIn &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
    var serverClientId = AppConfig.googleServerClientId.trim();
    if (serverClientId.isEmpty) {
      try {
        final cfg = await ref.read(authRepositoryProvider).fetchAuthConfig();
        final fromServer = cfg['googleClientId']?.toString().trim() ?? '';
        if (fromServer.isNotEmpty) serverClientId = fromServer;
      } catch (_) {}
    }

    if (serverClientId.isNotEmpty) {
      String? nativeIdToken;
      try {
        await _ensureGoogleSignInInitialized(serverClientId);
        if (GoogleSignIn.instance.supportsAuthenticate()) {
          try {
            await GoogleSignIn.instance.signOut();
          } catch (_) {}
          final account = await GoogleSignIn.instance.authenticate();
          nativeIdToken = account.authentication.idToken;
        }
      } on GoogleSignInException catch (e) {
        if (!shouldFallbackFromNativeGoogleException(e)) {
          return GoogleAuthFlowOutcome.canceled;
        }
        debugPrint('[GoogleAuth] Native fallback to browser OAuth (${e.code}): ${e.description}');
      } catch (e) {
        debugPrint('[GoogleAuth] Native fallback to browser OAuth: $e');
      }

      // Complete backend session establishment OUTSIDE the native fallback catch so real
      // server/network errors surface cleanly instead of relaunching Chrome after selection.
      if (nativeIdToken != null && nativeIdToken.isNotEmpty) {
        await ref.read(sessionProvider.notifier).loginWithGoogle(nativeIdToken);
        return GoogleAuthFlowOutcome.completedInApp;
      }
    }
  }

  // Fallback: Direct backend Google OAuth 2.0 browser flow (uses GOOGLE_CLIENT_ID + GOOGLE_CLIENT_SECRET)
  final redirectUri = AppConfig.oauthRedirectUri;
  final startUri = Uri.parse('${AppConfig.apiBaseUrl}/api/auth/google/start').replace(
    queryParameters: {'redirectUri': redirectUri},
  );
  final launched = await launchUrl(
    startUri,
    mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
  );
  if (!launched) {
    throw Exception('Could not open browser for Google Sign-In.');
  }
  return GoogleAuthFlowOutcome.launchedBrowser;
}
