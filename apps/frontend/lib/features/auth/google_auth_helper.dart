import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import 'auth_provider.dart';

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

/// Starts direct Google Sign-In / Sign-Up:
/// 1. Attempts native `google_sign_in` v7 when a Web `serverClientId` is available
///    (from `GOOGLE_SERVER_CLIENT_ID` build define or `/api/auth/config`) on mobile.
/// 2. Falls back automatically to direct Google OAuth 2.0 via the Trimqa backend
///    (`/api/auth/google/start` -> Google consent -> `workspace180://oauth/callback?googleAuthCode=...`)
///    when native Play Services / SHA-1 is not bound on the build.
Future<bool> startDirectGoogleAuth(WidgetRef ref) async {
  // Try native Google Sign-In only when explicitly enabled & configured with Android/iOS OAuth clients.
  if (!kIsWeb &&
      AppConfig.googleNativeSignIn &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
    var serverClientId = AppConfig.googleServerClientId;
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
        final account = await GoogleSignIn.instance.authenticate();
        nativeIdToken = account.authentication.idToken;
      } on GoogleSignInException catch (e) {
        if (e.code == GoogleSignInExceptionCode.canceled) {
          return false;
        }
        debugPrint('[GoogleAuth] Native fallback to browser OAuth (${e.code}): ${e.description}');
      } catch (e) {
        debugPrint('[GoogleAuth] Native fallback to browser OAuth: $e');
      }

      // Complete backend session establishment OUTSIDE the native fallback catch so real
      // server/network errors surface cleanly instead of relaunching Chrome after selection.
      if (nativeIdToken != null && nativeIdToken.isNotEmpty) {
        await ref.read(sessionProvider.notifier).loginWithGoogle(nativeIdToken);
        return true;
      }
    }
  }

  // Direct backend Google OAuth 2.0 flow (uses GOOGLE_CLIENT_ID + GOOGLE_CLIENT_SECRET on server)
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
  return false; // Completion arrives via deep link -> /oauth-callback (`googleAuthCode`)
}
