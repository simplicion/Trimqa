import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PreparedSocialImage {
  const PreparedSocialImage({
    required this.path,
    this.width,
    this.height,
    this.sizeBytes,
  });

  final String path;
  final int? width;
  final int? height;
  final int? sizeBytes;

  double? get aspectRatio => (width != null && height != null && height! > 0) ? width! / height! : null;
}

/// Converts local images (PNG, WebP, HEIC, 9:16 screenshots, etc.) into opaque JPEGs clamped to
/// `[4:5 (0.8), 1.91:1]` on Android so Instagram, Facebook, and LinkedIn accept uploads immediately
/// without server transcoding. Falls back gracefully to the original file on web/desktop/tests
/// (the server-side `social-media-normalizer` handles any remaining conversions automatically).
class SocialMediaImagePrep {
  SocialMediaImagePrep._();

  static const _channel = MethodChannel('com.workspace180.socialmanager/device');

  static const double minCarouselAspect = 0.8; // 4:5 portrait
  static const double maxCarouselAspect = 1.91; // landscape
  static const double defaultCarouselAspect = 0.8; // 1080×1350

  static bool isImagePath(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp');
  }

  static Future<PreparedSocialImage> prepareForUpload(
    String srcPath, {
    String? outPath,
    double? forceAspect,
    double minAspect = minCarouselAspect,
    double maxAspect = maxCarouselAspect,
    int maxWidth = 1080,
    int quality = 92,
  }) async {
    if (kIsWeb || !Platform.isAndroid || !isImagePath(srcPath)) {
      return PreparedSocialImage(path: srcPath);
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('encodeImageForSocial', {
        'path': srcPath,
        'outPath': ?outPath,
        'forceAspect': ?forceAspect,
        'minAspect': minAspect,
        'maxAspect': maxAspect,
        'maxWidth': maxWidth,
        'quality': quality,
      });
      final path = res?['path']?.toString();
      if (path == null || path.isEmpty) return PreparedSocialImage(path: srcPath);
      return PreparedSocialImage(
        path: path,
        width: (res?['width'] as num?)?.toInt(),
        height: (res?['height'] as num?)?.toInt(),
        sizeBytes: (res?['sizeBytes'] as num?)?.toInt(),
      );
    } catch (_) {
      return PreparedSocialImage(path: srcPath);
    }
  }
}
