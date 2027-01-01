import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../video_agent/models/video_agent_models.dart';
import 'caption_editor_models.dart';

class CaptionEditorPrepareResult {
  const CaptionEditorPrepareResult({
    required this.durationMs,
    required this.width,
    required this.height,
    required this.hasAudio,
    required this.language,
    required this.silences,
    required this.words,
    required this.segments,
  });

  final int durationMs;
  final int width;
  final int height;
  final bool hasAudio;
  final String language;
  final List<CaptionEditorSilenceRange> silences;
  final List<CaptionEditorWord> words;
  final List<CaptionEditorSegment> segments;

  factory CaptionEditorPrepareResult.fromJson(Map<String, dynamic> json) => CaptionEditorPrepareResult(
        durationMs: (json['durationMs'] as num?)?.round() ?? 0,
        width: (json['width'] as num?)?.round() ?? 1080,
        height: (json['height'] as num?)?.round() ?? 1920,
        hasAudio: json['hasAudio'] != false,
        language: (json['language'] ?? 'auto').toString(),
        silences: (json['silences'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CaptionEditorSilenceRange.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        words: (json['words'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CaptionEditorWord.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        segments: (json['segments'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CaptionEditorSegment.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class CaptionEditorApi {
  CaptionEditorApi(this._client);
  final ApiClient _client;

  static const _base = '/api/v1/caption-editor';

  /// Uploads ONLY the extracted 1-3 MB audio file (never raw video) to generate word-level Whisper STT.
  Future<CaptionEditorPrepareResult> prepareAudioFile({
    required String audioPath,
    required CaptionEditorAutoSettings autoSettings,
    int durationMs = 0,
    int maxWordsPerSegment = 4,
    List<CaptionEditorSilenceRange> silences = const [],
  }) async {
    final form = FormData.fromMap({
      'audio': await MultipartFile.fromFile(audioPath, filename: 'speech.m4a'),
      'durationMs': durationMs,
      'language': autoSettings.language,
      'scriptMode': autoSettings.scriptMode,
      'cleanVoiceNoise': autoSettings.cleanVoiceNoise.toString(),
      'punctuation': autoSettings.punctuation.toString(),
      'titleCase': autoSettings.titleCase.toString(),
      'showCurseWords': autoSettings.showCurseWords.toString(),
      'maxWordsPerSegment': maxWordsPerSegment,
      if (silences.isNotEmpty)
        'silences': jsonEncode([
          for (final s in silences) {'startMs': s.startMs, 'endMs': s.endMs},
        ]),
    });
    final json = await _client.postForm('$_base/prepare-audio', form);
    final parsed = CaptionEditorPrepareResult.fromJson(Map<String, dynamic>.from(json));
    return CaptionEditorPrepareResult(
      durationMs: parsed.durationMs > 0 ? parsed.durationMs : durationMs,
      width: parsed.width,
      height: parsed.height,
      hasAudio: parsed.hasAudio,
      language: parsed.language,
      silences: parsed.silences.isNotEmpty ? parsed.silences : silences,
      words: parsed.words,
      segments: parsed.segments,
    );
  }

  Future<CaptionEditorPrepareResult> prepareClip({
    required String r2Key,
    required CaptionEditorAutoSettings autoSettings,
    int maxWordsPerSegment = 4,
  }) async {
    final json = await _client.post(
      '$_base/prepare',
      body: {
        'r2Key': r2Key,
        'language': autoSettings.language,
        'scriptMode': autoSettings.scriptMode,
        'cleanVoiceNoise': autoSettings.cleanVoiceNoise,
        'punctuation': autoSettings.punctuation,
        'titleCase': autoSettings.titleCase,
        'showCurseWords': autoSettings.showCurseWords,
        'maxWordsPerSegment': maxWordsPerSegment,
      },
    );
    return CaptionEditorPrepareResult.fromJson(Map<String, dynamic>.from(json));
  }

  Future<List<CaptionEditorSegment>> translateSegments({
    required List<CaptionEditorSegment> segments,
    required String targetLanguage,
    String scriptMode = 'native',
  }) async {
    final json = await _client.post(
      '$_base/translate',
      body: {
        'targetLanguage': targetLanguage,
        'script': scriptMode == 'roman_only' ? 'roman' : 'native',
        'captions': [
          for (final s in segments) {'id': s.id, 'text': s.text},
        ],
      },
    );
    final raw = (json['segments'] as List<dynamic>?) ??
        ((json['data'] is Map) ? (json['data']['captions'] as List<dynamic>?) : null) ??
        const <dynamic>[];
    final byId = <String, String>{};
    for (final item in raw) {
      if (item is Map) {
        final id = item['id']?.toString() ?? '';
        final txt = item['text']?.toString() ?? '';
        if (id.isNotEmpty && txt.isNotEmpty) byId[id] = txt;
      }
    }
    return [
      for (final s in segments)
        if (byId.containsKey(s.id)) _distributeTranslatedWords(s, byId[s.id]!),
    ];
  }

  static CaptionEditorSegment _distributeTranslatedWords(CaptionEditorSegment src, String translatedText) {
    final tokens = translatedText.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (tokens.isEmpty) return src.copyWith(text: translatedText, words: const []);
    final spanMs = (src.endMs - src.startMs).clamp(140, 600000);
    final step = spanMs / tokens.length;
    final words = <CaptionEditorWord>[];
    for (var i = 0; i < tokens.length; i++) {
      final ws = (src.startMs + step * i).round();
      final we = i == tokens.length - 1
          ? src.endMs
          : (src.startMs + step * (i + 1)).round().clamp(ws + 140, src.endMs);
      words.add(CaptionEditorWord(word: tokens[i], startMs: ws, endMs: we < ws + 140 ? ws + 140 : we));
    }
    return src.copyWith(text: translatedText.trim(), words: words);
  }

  Future<Map<String, dynamic>> extractAudio({
    required String r2Key,
    String format = 'mp3',
    bool masterAudio = true,
  }) async {
    final json = await _client.post(
      '$_base/extract-audio',
      body: {
        'r2Key': r2Key,
        'format': format,
        'masterAudio': masterAudio,
      },
    );
    return Map<String, dynamic>.from(json);
  }

  Future<VideoRenderJob> submitRender({
    required CaptionEditorRenderSpec spec,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/render',
      body: spec.toRequestPayload(projectId: projectId),
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<List<Map<String, dynamic>>> searchStockAudio({
    required String query,
    String type = 'music', // music | sfx
  }) async {
    final json = await _client.get(
      '/api/v1/media-editor/stock/unified',
      query: {
        'query': query.trim().isEmpty ? (type == 'sfx' ? 'whoosh pop' : 'upbeat creator') : query.trim(),
        'type': type,
        'perPage': '12',
      },
    );
    final raw = (json['unifiedAudio'] as List<dynamic>?) ??
        (json['audio'] as List<dynamic>?) ??
        (json['tracks'] as List<dynamic>?) ??
        const <dynamic>[];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((e) => (e['url'] ?? e['downloadUrl'] ?? '').toString().trim().isNotEmpty)
        .toList();
  }
}

final captionEditorApiProvider = Provider<CaptionEditorApi>((ref) {
  return CaptionEditorApi(ref.watch(apiClientProvider));
});
