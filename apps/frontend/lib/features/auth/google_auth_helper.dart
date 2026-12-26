import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import 'auth_provider.dart';

/// Starts direct Google Sign-In / Sign-Up:
/// 1. Attempts native `google_sign_in` v7 when a Web `serverClientId` is available
///    (from `GOOGLE_SERVER_CLIENT_ID` build define or `/api/auth/config`) on mobile.
/// 2. Falls back automatically to direct Google OAuth 2.0 via the Trimqa backend
///    (`/api/auth/google/start` -> Google consent -> `workspace180://oauth/callback?googleAuthCode=...`)
///    when native Play Services / SHA-1 is not bound on the build.
Future<bool> startDirectGoogleAuth(WidgetRef ref) async {
  var serverClientId = AppConfig.googleServerClientId;
  if (serverClientId.isEmpty) {
    try {
      final cfg = await ref.read(authRepositoryProvider).fetchAuthConfig();
      final fromServer = cfg['googleClientId']?.toString().trim() ?? '';
      if (fromServer.isNotEmpty) serverClientId = fromServer;
    } catch (_) {}
  }

  // Try native Google Sign-In only when supported & configured.
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) &&
      serverClientId.isNotEmpty) {
    try {
      final gsi = GoogleSignIn.instance;
      await gsi.initialize(serverClientId: serverClientId);
      final account = await gsi.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken != null && idToken.isNotEmpty) {
        await ref.read(sessionProvider.notifier).loginWithGoogle(idToken);
        return true;
      }
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return false;
      }
      debugPrint('[GoogleAuth] Native fallback to browser OAuth (${e.code}): ${e.description}');
    } catch (e) {
      debugPrint('[GoogleAuth] Native fallback to browser OAuth: $e');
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
  return false; // Completion arrives via deep link (`googleAuthCode`)
}
