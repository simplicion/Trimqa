import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/native_engine/media_engine_service.dart';
import '../../data/models/vault_item.dart';

class DeviceExtractedMediaFile {
  const DeviceExtractedMediaFile({
    required this.localPath,
    required this.filename,
    required this.type,
    required this.mimeType,
    required this.sizeBytes,
    this.durationMs = 0,
  });

  final String localPath;
  final String filename;
  final VaultItemType type;
  final String mimeType;
  final int sizeBytes;
  final int durationMs;
}

class DeviceExtractionResult {
  const DeviceExtractionResult({
    required this.title,
    required this.files,
    required this.workDir,
  });

  final String title;
  final List<DeviceExtractedMediaFile> files;
  final String workDir;
}

typedef NativeMuxFn = Future<String> Function({
  required String videoPath,
  required String audioPath,
  required String destPath,
  bool useWebm,
});

/// On-device multi-platform media extractor executed on the user's residential/mobile IP
/// when cloud server datacenter IPs hit anti-bot walls (e.g. YouTube "Sign in to confirm you're not a bot").
class DeviceUrlMediaExtractor {
  static const _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36';
  static const _iosYtUa =
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
  static const _androidYtUa =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 15) gzip';
  static const _androidVrUa =
      'com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static String? extractYouTubeVideoId(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(trimmed)) return trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    if (host == 'youtu.be' || host.endsWith('.youtu.be')) {
      final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '';
      return RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(seg) ? seg : null;
    }
    if (host == 'youtube.com' || host.endsWith('.youtube.com')) {
      final v = uri.queryParameters['v'] ?? '';
      if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(v)) return v;
      final segs = uri.pathSegments;
      for (final marker in const ['shorts', 'live', 'embed']) {
        final idx = segs.indexOf(marker);
        if (idx >= 0 && idx + 1 < segs.length) {
          final id = segs[idx + 1];
          if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) return id;
        }
      }
    }
    return null;
  }

  static bool isYouTubeUrl(String url) => extractYouTubeVideoId(url) != null;

  static String sanitizeFilename(String raw, String fallback) {
    final cleaned = raw
        .replaceAll(RegExp(r'[^\w\s.-]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return fallback;
    return cleaned.length > 72 ? cleaned.substring(0, 72).trim() : cleaned;
  }

  static Map<String, dynamic>? selectBestYouTubeStreams(
    Map<String, dynamic> playerJson, {
    bool extractAudioOnly = false,
  }) {
    if ((playerJson['streamingData'] as Map?) == null) return null;
    final streaming = Map<String, dynamic>.from(playerJson['streamingData'] as Map);
    final adaptive = (streaming['adaptiveFormats'] as List?)?.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() ?? [];
    final muxed = (streaming['formats'] as List?)?.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() ?? [];

    final mp4Audios = adaptive
        .where((f) => (f['mimeType']?.toString() ?? '').contains('audio/mp4') && f['url'] is String)
        .toList()
      ..sort((a, b) => ((b['bitrate'] as num?)?.toInt() ?? 0).compareTo((a['bitrate'] as num?)?.toInt() ?? 0));

    final bestAudio = mp4Audios.isNotEmpty
        ? mp4Audios.first
        : (adaptive.where((f) => (f['mimeType']?.toString() ?? '').startsWith('audio/') && f['url'] is String).toList()
          ..sort((a, b) => ((b['bitrate'] as num?)?.toInt() ?? 0).compareTo((a['bitrate'] as num?)?.toInt() ?? 0)))
            .firstOrNull;

    if (extractAudioOnly) {
      if (bestAudio != null) return {'mode': 'audio_only', 'audio': bestAudio};
      return null;
    }

    int shortEdge(Map<String, dynamic> f) {
      final w = (f['width'] as num?)?.toInt() ?? 0;
      final h = (f['height'] as num?)?.toInt() ?? 0;
      if (w <= 0 || h <= 0) return math.max(w, h);
      return math.min(w, h);
    }

    final mp4Videos = adaptive.where((f) {
      final mime = f['mimeType']?.toString() ?? '';
      final edge = shortEdge(f);
      return mime.contains('video/mp4') && f['url'] is String && edge > 0 && edge <= 1080;
    }).toList()
      ..sort((a, b) {
        final edgeCmp = shortEdge(b).compareTo(shortEdge(a));
        if (edgeCmp != 0) return edgeCmp;
        // Prefer H.264 (avc1) over AV1 so native MediaMuxer MP4 output plays everywhere seamlessly.
        final aAvc = (a['mimeType']?.toString() ?? '').contains('avc1') ? 1 : 0;
        final bAvc = (b['mimeType']?.toString() ?? '').contains('avc1') ? 1 : 0;
        if (aAvc != bAvc) return bAvc.compareTo(aAvc);
        return ((b['bitrate'] as num?)?.toInt() ?? 0).compareTo((a['bitrate'] as num?)?.toInt() ?? 0);
      });

    if (mp4Videos.isNotEmpty && mp4Audios.isNotEmpty) {
      return {
        'mode': 'dash_mp4_mux',
        'video': mp4Videos.first,
        'audio': mp4Audios.first,
      };
    }

    final webmVideos = adaptive.where((f) {
      final mime = f['mimeType']?.toString() ?? '';
      final edge = shortEdge(f);
      return mime.contains('video/webm') && f['url'] is String && edge > 0 && edge <= 1080;
    }).toList()
      ..sort((a, b) => shortEdge(b).compareTo(shortEdge(a)));
    final webmAudios = adaptive
        .where((f) => (f['mimeType']?.toString() ?? '').contains('audio/webm') && f['url'] is String)
        .toList()
      ..sort((a, b) => ((b['bitrate'] as num?)?.toInt() ?? 0).compareTo((a['bitrate'] as num?)?.toInt() ?? 0));

    if (webmVideos.isNotEmpty && webmAudios.isNotEmpty) {
      return {
        'mode': 'dash_webm_mux',
        'video': webmVideos.first,
        'audio': webmAudios.first,
      };
    }

    final bestMuxed = muxed.where((f) => f['url'] is String && shortEdge(f) <= 1080).toList()
      ..sort((a, b) => shortEdge(b).compareTo(shortEdge(a)));
    if (bestMuxed.isNotEmpty) {
      return {'mode': 'muxed_single', 'video': bestMuxed.first};
    }
    return null;
  }

  static Future<DeviceExtractionResult?> extractAndDownload({
    required String url,
    bool extractAudio = false,
    void Function(int progressPct, String stage)? onProgress,
    Dio? dio,
    NativeMuxFn? muxFn,
  }) async {
    final http = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 25),
            receiveTimeout: const Duration(minutes: 4),
            followRedirects: true,
            maxRedirects: 5,
            headers: const {'User-Agent': _desktopUa, 'Accept-Language': 'en-US,en;q=0.9'},
          ),
        );

    final tmpRoot = await getTemporaryDirectory();
    final workDir = Directory('${tmpRoot.path}/trimqa_devurl_${DateTime.now().millisecondsSinceEpoch}');
    await workDir.create(recursive: true);

    try {
      final ytId = extractYouTubeVideoId(url);
      if (ytId != null) {
        return await _downloadYouTubeOnDevice(
          videoId: ytId,
          workDir: workDir,
          extractAudio: extractAudio,
          onProgress: onProgress,
          dio: http,
          muxFn: muxFn ?? MediaEngineService.muxAudioAndVideo,
        );
      }

      final lower = url.toLowerCase();
      if (lower.contains('x.com') || lower.contains('twitter.com')) {
        return await _downloadTwitterOnDevice(url: url, workDir: workDir, extractAudio: extractAudio, onProgress: onProgress, dio: http);
      }
      if (lower.contains('instagram.com') || lower.contains('instagr.am') || lower.contains('ig.me')) {
        return await _downloadInstagramOnDevice(url: url, workDir: workDir, extractAudio: extractAudio, onProgress: onProgress, dio: http);
      }
      if (lower.contains('facebook.com') || lower.contains('fb.watch') || lower.contains('fb.com')) {
        return await _downloadFacebookOnDevice(url: url, workDir: workDir, extractAudio: extractAudio, onProgress: onProgress, dio: http);
      }
      if (lower.contains('linkedin.com') || lower.contains('lnkd.in')) {
        return await _downloadLinkedInOnDevice(url: url, workDir: workDir, extractAudio: extractAudio, onProgress: onProgress, dio: http);
      }
      if (lower.contains('tiktok.com')) {
        return await _downloadTikTokOnDevice(url: url, workDir: workDir, extractAudio: extractAudio, onProgress: onProgress, dio: http);
      }
      return null;
    } catch (_) {
      await workDir.delete(recursive: true).catchError((_) => workDir);
      rethrow;
    }
  }

  static Future<DeviceExtractionResult?> _downloadYouTubeOnDevice({
    required String videoId,
    required Directory workDir,
    required bool extractAudio,
    void Function(int, String)? onProgress,
    required Dio dio,
    required NativeMuxFn muxFn,
  }) async {
    final clients = [
      {
        'ua': _iosYtUa,
        'client': {
          'clientName': 'IOS',
          'clientVersion': '20.10.4',
          'deviceMake': 'Apple',
          'deviceModel': 'iPhone16,2',
          'osName': 'iOS',
          'osVersion': '18.3.2',
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'ua': _androidVrUa,
        'client': {
          'clientName': 'ANDROID_VR',
          'clientVersion': '1.60.19',
          'androidSdkVersion': 32,
          'osName': 'Android',
          'osVersion': '12L',
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'ua': _androidYtUa,
        'client': {
          'clientName': 'ANDROID',
          'clientVersion': '20.10.38',
          'androidSdkVersion': 35,
          'osName': 'Android',
          'osVersion': '15',
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'ua': _desktopUa,
        'client': {
          'clientName': 'TVHTML5',
          'clientVersion': '7.20250312.16.00',
          'hl': 'en',
          'gl': 'US',
        },
      },
    ];

    for (final cfg in clients) {
      final ua = cfg['ua'] as String;
      try {
        onProgress?.call(22, 'Fetching 1080p stream via device...');
        final res = await dio.post<Map<String, dynamic>>(
          'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
          data: {
            'videoId': videoId,
            'context': {'client': cfg['client']},
          },
          options: Options(headers: {'Content-Type': 'application/json', 'User-Agent': ua}),
        );
        final json = res.data;
        if (json == null) continue;
        final status = (json['playabilityStatus'] as Map?)?['status']?.toString();
        if (status != 'OK') continue;

        final details = json['videoDetails'] is Map ? Map<String, dynamic>.from(json['videoDetails'] as Map) : <String, dynamic>{};
        final rawTitle = details['title']?.toString() ?? 'YouTube Video';
        final safeTitle = sanitizeFilename(rawTitle, 'youtube_$videoId');
        final durationSec = int.tryParse(details['lengthSeconds']?.toString() ?? '0') ?? 0;
        final plan = selectBestYouTubeStreams(json, extractAudioOnly: extractAudio);
        if (plan == null) continue;

        final mode = plan['mode'] as String;
        if (mode == 'audio_only') {
          final a = Map<String, dynamic>.from(plan['audio'] as Map);
          final outPath = '${workDir.path}/$safeTitle.m4a';
          await _downloadStream(
            dio: dio,
            url: a['url'] as String,
            destPath: outPath,
            ua: ua,
            onPct: (f) => onProgress?.call(25 + (f * 50).round(), 'Downloading audio (${(f * 100).round()}%)...'),
          );
          final size = await File(outPath).length();
          return DeviceExtractionResult(
            title: rawTitle,
            workDir: workDir.path,
            files: [
              DeviceExtractedMediaFile(
                localPath: outPath,
                filename: '$safeTitle.m4a',
                type: VaultItemType.audio,
                mimeType: 'audio/mp4',
                sizeBytes: size,
                durationMs: durationSec * 1000,
              ),
            ],
          );
        }

        if (mode == 'muxed_single') {
          final v = Map<String, dynamic>.from(plan['video'] as Map);
          final outPath = '${workDir.path}/$safeTitle.mp4';
          await _downloadStream(
            dio: dio,
            url: v['url'] as String,
            destPath: outPath,
            ua: ua,
            onPct: (f) => onProgress?.call(25 + (f * 50).round(), 'Downloading video (${(f * 100).round()}%)...'),
          );
          final size = await File(outPath).length();
          return DeviceExtractionResult(
            title: rawTitle,
            workDir: workDir.path,
            files: [
              DeviceExtractedMediaFile(
                localPath: outPath,
                filename: '$safeTitle.mp4',
                type: VaultItemType.video,
                mimeType: 'video/mp4',
                sizeBytes: size,
                durationMs: durationSec * 1000,
              ),
            ],
          );
        }

        // Separate 1080p video + high-bitrate audio -> native zero-APK-bloat MediaMuxer merge.
        final useWebm = mode == 'dash_webm_mux';
        final ext = useWebm ? 'webm' : 'mp4';
        final v = Map<String, dynamic>.from(plan['video'] as Map);
        final a = Map<String, dynamic>.from(plan['audio'] as Map);
        final vTmp = '${workDir.path}/v_part.$ext';
        final aTmp = '${workDir.path}/a_part.${useWebm ? 'webm' : 'm4a'}';
        final outPath = '${workDir.path}/$safeTitle.$ext';

        await _downloadStream(
          dio: dio,
          url: v['url'] as String,
          destPath: vTmp,
          ua: ua,
          onPct: (f) => onProgress?.call(25 + (f * 35).round(), 'Downloading 1080p video (${(f * 100).round()}%)...'),
        );
        await _downloadStream(
          dio: dio,
          url: a['url'] as String,
          destPath: aTmp,
          ua: ua,
          onPct: (f) => onProgress?.call(60 + (f * 15).round(), 'Downloading audio track (${(f * 100).round()}%)...'),
        );

        onProgress?.call(78, 'Merging 1080p audio & video...');
        await muxFn(videoPath: vTmp, audioPath: aTmp, destPath: outPath, useWebm: useWebm);
        await File(vTmp).delete().catchError((_) => File(vTmp));
        await File(aTmp).delete().catchError((_) => File(aTmp));

        final size = await File(outPath).length();
        return DeviceExtractionResult(
          title: rawTitle,
          workDir: workDir.path,
          files: [
            DeviceExtractedMediaFile(
              localPath: outPath,
              filename: '$safeTitle.$ext',
              type: VaultItemType.video,
              mimeType: useWebm ? 'video/webm' : 'video/mp4',
              sizeBytes: size,
              durationMs: durationSec * 1000,
            ),
          ],
        );
      } catch (_) {
        // Try next InnerTube client
      }
    }
    return null;
  }

  static Future<void> _downloadStream({
    required Dio dio,
    required String url,
    required String destPath,
    required String ua,
    Map<String, String> extraHeaders = const {},
    void Function(double fraction)? onPct,
  }) async {
    await dio.download(
      url,
      destPath,
      options: Options(headers: {'User-Agent': ua, ...extraHeaders}),
      onReceiveProgress: (received, total) {
        if (total > 0) onPct?.call((received / total).clamp(0.0, 1.0));
      },
    );
    final file = File(destPath);
    if (!await file.exists() || await file.length() < 512) {
      throw Exception('Downloaded stream was empty.');
    }
  }

  static String _decodeEscaped(String s) => s
      .replaceAll(r'\u0026', '&')
      .replaceAll(r'\u002F', '/')
      .replaceAll(r'\/', '/')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .trim();

  static Future<DeviceExtractionResult?> _downloadTwitterOnDevice({
    required String url,
    required Directory workDir,
    required bool extractAudio,
    void Function(int, String)? onProgress,
    required Dio dio,
  }) async {
    final m = RegExp(r'^https?://(?:(?:www|mobile)\.)?(?:twitter\.com|x\.com)/([^/?#]+)/status/(\d+)', caseSensitive: false)
        .firstMatch(url);
    if (m == null) return null;
    final handle = m.group(1)!;
    final statusId = m.group(2)!;
    for (final ep in ['https://api.fxtwitter.com/$handle/status/$statusId', 'https://api.vxtwitter.com/$handle/status/$statusId']) {
      try {
        onProgress?.call(30, 'Fetching X post media...');
        final res = await dio.get<Map<String, dynamic>>(ep);
        final data = res.data;
        if (data == null) continue;
        final tweet = data['tweet'] is Map ? Map<String, dynamic>.from(data['tweet'] as Map) : data;
        final title = tweet['text']?.toString() ?? 'X post $statusId';
        final safe = sanitizeFilename(title, 'x_$statusId');
        final mediaList = <Map<String, String>>[];

        final media = tweet['media'] is Map ? Map<String, dynamic>.from(tweet['media'] as Map) : null;
        final videos = (media?['videos'] as List?)?.whereType<Map>() ?? const [];
        for (final v in videos) {
          final variants = (v['variants'] as List?)?.whereType<Map>().toList() ?? [];
          variants.sort((a, b) => ((b['bitrate'] as num?)?.toInt() ?? 0).compareTo((a['bitrate'] as num?)?.toInt() ?? 0));
          final u = variants.where((x) => (x['content_type']?.toString() ?? '').contains('mp4')).firstOrNull?['url']?.toString() ??
              v['url']?.toString();
          if (u != null && u.startsWith('http')) mediaList.add({'url': u, 'type': 'video', 'ext': 'mp4', 'mime': 'video/mp4'});
        }
        if (!extractAudio) {
          final photos = (media?['photos'] as List?)?.whereType<Map>() ?? const [];
          for (final p in photos) {
            final u = p['url']?.toString();
            if (u != null && u.startsWith('http')) mediaList.add({'url': u, 'type': 'image', 'ext': 'jpg', 'mime': 'image/jpeg'});
          }
        }
        if (mediaList.isEmpty) continue;
        return await _downloadCandidateList(mediaList, safe, title, workDir, onProgress, dio);
      } catch (_) {}
    }
    return null;
  }

  static Future<DeviceExtractionResult?> _downloadInstagramOnDevice({
    required String url,
    required Directory workDir,
    required bool extractAudio,
    void Function(int, String)? onProgress,
    required Dio dio,
  }) async {
    onProgress?.call(25, 'Fetching Instagram media via device...');
    final res = await dio.get<String>(url);
    final finalUrl = res.realUri.toString();
    final sc = RegExp(r'instagram\.com/(?:p|reel|reels|tv)/([A-Za-z0-9_-]+)', caseSensitive: false).firstMatch(finalUrl)?.group(1) ??
        RegExp(r'instagram\.com/(?:p|reel|reels|tv)/([A-Za-z0-9_-]+)', caseSensitive: false).firstMatch(url)?.group(1);
    if (sc == null) return null;

    final isReel = finalUrl.toLowerCase().contains('/reel') || url.toLowerCase().contains('/reel');
    final urls = [
      'https://www.instagram.com/${isReel ? 'reel' : 'p'}/$sc/embed/captioned/',
      'https://www.instagram.com/p/$sc/embed/',
    ];
    for (final ep in urls) {
      try {
        final r = await dio.get<String>(ep, options: Options(headers: {'Referer': 'https://www.instagram.com/'}));
        final html = r.data ?? '';
        final mediaList = <Map<String, String>>[];
        final seen = <String>{};
        for (final m in RegExp(r'"video_url"\s*:\s*"([^"]+)"').allMatches(html)) {
          final u = _decodeEscaped(m.group(1)!);
          if (u.startsWith('http') && seen.add(u)) mediaList.add({'url': u, 'type': 'video', 'ext': 'mp4', 'mime': 'video/mp4'});
        }
        for (final m in RegExp(r'<video[^>]+src="([^"]+)"', caseSensitive: false).allMatches(html)) {
          final u = _decodeEscaped(m.group(1)!);
          if (u.startsWith('http') && seen.add(u)) mediaList.add({'url': u, 'type': 'video', 'ext': 'mp4', 'mime': 'video/mp4'});
        }
        if (mediaList.isEmpty && !extractAudio) {
          for (final m in RegExp(r'"display_url"\s*:\s*"([^"]+)"').allMatches(html)) {
            final u = _decodeEscaped(m.group(1)!);
            if (u.startsWith('http') && !u.contains('logo') && seen.add(u)) {
              mediaList.add({'url': u, 'type': 'image', 'ext': 'jpg', 'mime': 'image/jpeg'});
            }
          }
        }
        if (mediaList.isNotEmpty) {
          final safe = 'instagram_$sc';
          return await _downloadCandidateList(mediaList, safe, 'Instagram Media', workDir, onProgress, dio);
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<DeviceExtractionResult?> _downloadFacebookOnDevice({
    required String url,
    required Directory workDir,
    required bool extractAudio,
    void Function(int, String)? onProgress,
    required Dio dio,
  }) async {
    onProgress?.call(25, 'Fetching Facebook video via device...');
    for (final ep in [url, 'https://www.facebook.com/plugins/video.php?href=${Uri.encodeComponent(url)}&show_text=0']) {
      try {
        final r = await dio.get<String>(ep);
        final html = r.data ?? '';
        final title = _decodeEscaped(RegExp(r'<meta[^>]+property="og:title"[^>]+content="([^"]+)"', caseSensitive: false).firstMatch(html)?.group(1) ?? 'Facebook Video');
        final patterns = [
          RegExp(r'"browser_native_hd_url"\s*:\s*"([^"]+)"'),
          RegExp(r'"playable_url_quality_hd"\s*:\s*"([^"]+)"'),
          RegExp(r'hd_src\s*:\s*"([^"]+)"'),
          RegExp(r'"browser_native_sd_url"\s*:\s*"([^"]+)"'),
          RegExp(r'"playable_url"\s*:\s*"([^"]+)"'),
          RegExp(r'<meta[^>]+property="og:video(?::secure_url|:url)?"[^>]+content="([^"]+)"', caseSensitive: false),
        ];
        for (final re in patterns) {
          final match = re.firstMatch(html);
          if (match != null) {
            final u = _decodeEscaped(match.group(1)!);
            if (u.startsWith('http')) {
              return await _downloadCandidateList(
                [{'url': u, 'type': 'video', 'ext': 'mp4', 'mime': 'video/mp4'}],
                sanitizeFilename(title, 'facebook_video'),
                title,
                workDir,
                onProgress,
                dio,
              );
            }
          }
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<DeviceExtractionResult?> _downloadLinkedInOnDevice({
    required String url,
    required Directory workDir,
    required bool extractAudio,
    void Function(int, String)? onProgress,
    required Dio dio,
  }) async {
    onProgress?.call(25, 'Fetching LinkedIn video via device...');
    final r = await dio.get<String>(url);
    final html = r.data ?? '';
    final title = _decodeEscaped(RegExp(r'<meta[^>]+property="og:title"[^>]+content="([^"]+)"', caseSensitive: false).firstMatch(html)?.group(1) ?? 'LinkedIn Video');
    final mediaList = <Map<String, String>>[];
    final seen = <String>{};

    for (final dm in RegExp(r'''data-sources=["'](\[[^\]]+\])["']''', caseSensitive: false).allMatches(html)) {
      final rawJson = dm.group(1)!.replaceAll('&quot;', '"').replaceAll('&amp;', '&').replaceAll('&#39;', "'");
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is List) {
          final sources = decoded.whereType<Map>().where((s) => (s['src']?.toString() ?? '').startsWith('http')).toList();
          sources.sort((a, b) {
            final brA = (a['data']?['bitrate'] ?? a['bitrate'] ?? 0) as num;
            final brB = (b['data']?['bitrate'] ?? b['bitrate'] ?? 0) as num;
            return brB.compareTo(brA);
          });
          if (sources.isNotEmpty) {
            final u = sources.first['src'].toString();
            if (seen.add(u)) mediaList.add({'url': u, 'type': 'video', 'ext': 'mp4', 'mime': 'video/mp4'});
          }
        }
      } catch (_) {}
    }

    if (mediaList.isEmpty) {
      for (final m in RegExp(r'''(?:contentUrl|og:video(?::secure_url)?)[^h]*(https?://[^"'\s<]*dms\.licdn\.com[^"'\s<]+)''', caseSensitive: false)
          .allMatches(html)) {
        final u = _decodeEscaped(m.group(1)!);
        if (u.startsWith('http') && seen.add(u)) mediaList.add({'url': u, 'type': 'video', 'ext': 'mp4', 'mime': 'video/mp4'});
      }
    }

    if (mediaList.isEmpty) return null;
    return await _downloadCandidateList(mediaList, sanitizeFilename(title, 'linkedin_video'), title, workDir, onProgress, dio);
  }

  static Future<DeviceExtractionResult?> _downloadTikTokOnDevice({
    required String url,
    required Directory workDir,
    required bool extractAudio,
    void Function(int, String)? onProgress,
    required Dio dio,
  }) async {
    onProgress?.call(25, 'Fetching TikTok media via device...');
    final r = await dio.get<String>(url, options: Options(headers: {'Referer': 'https://www.tiktok.com/'}));
    final html = r.data ?? '';
    final m = RegExp(r'''<script[^>]+id=["']__UNIVERSAL_DATA_FOR_REHYDRATION__["'][^>]*>([\s\S]*?)</script>''', caseSensitive: false)
        .firstMatch(html);
    if (m == null) return null;
    try {
      final data = jsonDecode(m.group(1)!);
      final item = data['__DEFAULT_SCOPE__']?['webapp.video-detail']?['itemInfo']?['itemStruct'];
      if (item is! Map) return null;
      final title = item['desc']?.toString() ?? 'TikTok Video';
      final mediaList = <Map<String, String>>[];
      final playUrl = item['video']?['downloadAddr']?.toString() ?? item['video']?['playAddr']?.toString();
      if (playUrl != null && playUrl.startsWith('http')) {
        mediaList.add({'url': playUrl, 'type': 'video', 'ext': 'mp4', 'mime': 'video/mp4'});
      }
      if (mediaList.isEmpty) return null;
      return await _downloadCandidateList(
        mediaList,
        sanitizeFilename(title, 'tiktok_video'),
        title,
        workDir,
        onProgress,
        dio,
        extraHeaders: const {'Referer': 'https://www.tiktok.com/'},
      );
    } catch (_) {
      return null;
    }
  }

  static Future<DeviceExtractionResult?> _downloadCandidateList(
    List<Map<String, String>> candidates,
    String safeBase,
    String rawTitle,
    Directory workDir,
    void Function(int, String)? onProgress,
    Dio dio, {
    Map<String, String> extraHeaders = const {},
  }) async {
    final files = <DeviceExtractedMediaFile>[];
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      final ext = c['ext'] ?? 'mp4';
      final name = candidates.length > 1 ? '${safeBase}_${i + 1}.$ext' : '$safeBase.$ext';
      final dst = '${workDir.path}/$name';
      await _downloadStream(
        dio: dio,
        url: c['url']!,
        destPath: dst,
        ua: _desktopUa,
        extraHeaders: extraHeaders,
        onPct: (f) => onProgress?.call(30 + ((i + f) / candidates.length * 45).round(), 'Downloading media (${(f * 100).round()}%)...'),
      );
      final size = await File(dst).length();
      files.add(DeviceExtractedMediaFile(
        localPath: dst,
        filename: name,
        type: c['type'] == 'image' ? VaultItemType.image : (c['type'] == 'audio' ? VaultItemType.audio : VaultItemType.video),
        mimeType: c['mime'] ?? 'video/mp4',
        sizeBytes: size,
      ));
    }
    if (files.isEmpty) return null;
    return DeviceExtractionResult(title: rawTitle, files: files, workDir: workDir.path);
  }
}
