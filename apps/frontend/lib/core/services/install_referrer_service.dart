import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../providers.dart';
import '../widgets/common.dart';

/// Play Store fallback constants used for Trimqa viral share App Links and invites.
const String kTrimqaPackageId = 'com.workspace180.social_studio_mobile';
const String kTrimqaPublicShareHost = 'https://180workspace.com';

/// Reads and consumes any Play Store Install Referrer (`trimqa_share=<code>`) once after first install.
class InstallReferrerService {
  static const MethodChannel _channel = MethodChannel('com.workspace180.socialmanager/install_referrer');
  static bool _checkedThisSession = false;

  static final RegExp _codeRe = RegExp(r'^[A-Za-z0-9_-]{4,32}$');

  /// Extracts an in-app route (`/watch/<code>` or `/home`) from a raw Play Install Referrer string.
  static String? parseRouteFromReferrer(String? rawReferrer) {
    if (rawReferrer == null || rawReferrer.trim().isEmpty) return null;
    final decoded = Uri.decodeComponent(rawReferrer.trim());
    // Play Store passes query-style key=value pairs: `utm_source=...&trimqa_share=abc123`
    final params = <String, String>{};
    for (final part in decoded.split('&')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final k = part.substring(0, eq).trim();
      final v = part.substring(eq + 1).trim();
      if (k.isNotEmpty && v.isNotEmpty) params[k] = v;
    }
    final shareCode = params['trimqa_share'] ?? params['share_code'] ?? params['watch'];
    if (shareCode != null && _codeRe.hasMatch(shareCode)) {
      return '/watch/$shareCode';
    }
    return null;
  }

  /// Queries Android `InstallReferrerClient` once (safe no-op on Web/iOS/Desktop/tests).
  static Future<String?> consumePendingRoute() async {
    if (_checkedThisSession) return null;
    _checkedThisSession = true;
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<String>('getInstallReferrer');
      return parseRouteFromReferrer(raw);
    } catch (_) {
      return null;
    }
  }
}

/// Mints opt-in viral App Links (`https://180workspace.com/s/<code>`) that open directly
/// in Trimqa when installed or redirect straight to Play Store with deferred deep linking.
class ShareLinkHelper {
  static String _sanitizeTitle(String raw) {
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    if (trimmed.isEmpty ||
        lower.startsWith('enhance my attached') ||
        lower.startsWith('create a 2d animated') ||
        lower.startsWith('create a 2d animation') ||
        lower.startsWith('make a 2d animated') ||
        lower.startsWith('render this 2d') ||
        lower.contains('dynamic hook framing, animated visual callout cards')) {
      return '2D Animation made with Trimqa';
    }
    return trimmed;
  }

  static Future<void> shareTarget({
    required BuildContext context,
    required WidgetRef ref,
    required String targetType,
    required String targetId,
    required String title,
    String? projectId,
    String? subtitle,
    String? previewImageUrl,
    String? mediaUrl,
    String? fallbackShareText,
    String? sharePrefix,
  }) async {
    final cleanTitle = _sanitizeTitle(title);
    String? shareUrl;
    String? serverShareText;
    try {
      final res = await ref.read(socialApiProvider).createShareLink(
            targetType: targetType,
            targetId: targetId,
            projectId: projectId,
            title: cleanTitle,
            subtitle: subtitle,
            previewImageUrl: previewImageUrl,
            mediaUrl: mediaUrl,
          );
      final url = (res['shareUrl'] ?? res['url'])?.toString().trim();
      if (url != null && url.isNotEmpty) {
        shareUrl = url;
      }
      final st = res['shareText']?.toString().trim();
      if (st != null && st.isNotEmpty) {
        serverShareText = st;
      }
    } catch (_) {
      // Fallback safely below if offline or transient error
    }

    final resolvedUrl = shareUrl ?? '$kTrimqaPublicShareHost/s/$targetId';
    final prefix = (sharePrefix != null && sharePrefix.trim().isNotEmpty)
        ? sharePrefix.trim()
        : '$cleanTitle — Watch on Trimqa:';
    final body = serverShareText ??
        (shareUrl != null
            ? '$prefix\n$resolvedUrl'
            : (fallbackShareText?.trim().isNotEmpty == true ? fallbackShareText!.trim() : '$prefix\n$resolvedUrl'));

    await SharePlus.instance.share(
      ShareParams(
        text: body,
        subject: cleanTitle,
      ),
    );
    if (context.mounted && shareUrl != null) {
      showSuccess(context, 'App link ready to share');
    }
  }
}
