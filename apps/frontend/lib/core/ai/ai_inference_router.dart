import 'dart:convert';

import '../network/api_client.dart';
import '../network/api_exception.dart';

enum AiExecutionSource {
  studioServer,
}

class AiRoutedResult {
  const AiRoutedResult({
    required this.text,
    this.source = AiExecutionSource.studioServer,
    this.engineLabel = '180 Cloud AI',
    this.cached = false,
  });

  final String text;
  final AiExecutionSource source;
  final String engineLabel;
  final bool cached;

  bool get usedFallback => false;
}

class AiRouterUnavailableException implements Exception {
  AiRouterUnavailableException(this.message);
  final String message;

  @override
  String toString() => message;
}

class CloudAiStatus {
  const CloudAiStatus({
    required this.available,
    required this.status,
    this.redundancyCount = 0,
  });

  final bool available;
  final String status;
  final int redundancyCount;

  bool get isReady => available && status == 'ready';
}

/// Cloud-only AI client backed strictly by the 180 Studio server (`https://api.180workspace.com`).
/// Zero on-device LLMs, zero user API keys, zero phone heating, full Android/iOS/Web parity.
class AiInferenceRouter {
  AiInferenceRouter(this._api);

  final ApiClient _api;

  Future<CloudAiStatus> fetchStatus() async {
    final res = await _api.get('/api/v1/social-media/ai/status');
    return CloudAiStatus(
      available: res['available'] == true,
      status: res['status']?.toString() ?? 'unconfigured',
      redundancyCount: (res['redundancyCount'] as num?)?.toInt() ?? 0,
    );
  }

  /// Sends an AI request through the server's metered, failover-protected endpoint.
  /// When [studioServerCall] is supplied, executes the dedicated domain endpoint directly.
  Future<AiRoutedResult> complete({
    required String systemPrompt,
    required String userPrompt,
    String task = 'general',
    Map<String, Object?>? jsonSchema,
    bool expectJson = false,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
    bool noCache = false,
    Future<String> Function()? studioServerCall,
  }) async {
    if (studioServerCall != null) {
      final text = await studioServerCall();
      return AiRoutedResult(text: text);
    }
    try {
      final res = await _api.post(
        '/api/v1/social-media/ai/complete',
        body: {
          'task': task,
          'systemPrompt': systemPrompt,
          'userPrompt': userPrompt,
          'expectJson': expectJson || jsonSchema != null,
          'temperature': temperature,
          'maxOutputTokens': maxOutputTokens,
          if (noCache) 'noCache': true,
        },
      );
      final map = res.cast<String, dynamic>();
      final text = map['text']?.toString() ?? '';
      if (text.trim().isEmpty) {
        throw AiRouterUnavailableException('The cloud AI returned an empty response. Please try again.');
      }
      return AiRoutedResult(
        text: text,
        source: AiExecutionSource.studioServer,
        engineLabel: map['engineLabel']?.toString() ?? '180 Cloud AI',
        cached: map['cached'] == true,
      );
    } on ApiException catch (e) {
      if (e.kind == ApiErrorKind.network || e.kind == ApiErrorKind.timeout) {
        throw AiRouterUnavailableException('Connect to the internet to use 180 Cloud AI.');
      }
      throw AiRouterUnavailableException(e.message);
    }
  }

  /// Extracts a JSON object from raw model output (stripping markdown fences if present).
  static Map<String, dynamic> decodeJsonObject(String raw) {
    final cleaned = _stripFences(raw);
    try {
      final parsed = jsonDecode(cleaned);
      if (parsed is Map<String, dynamic>) return parsed;
      if (parsed is Map) return parsed.cast<String, dynamic>();
    } catch (_) {}
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start >= 0 && end > start) {
      final slice = cleaned.substring(start, end + 1);
      try {
        final parsed = jsonDecode(slice);
        if (parsed is Map<String, dynamic>) return parsed;
        if (parsed is Map) return parsed.cast<String, dynamic>();
      } catch (_) {}
    }
    // Best-effort salvage when output hits max_tokens mid-array (e.g. storyBeats).
    if (start >= 0) {
      final salvaged = _salvageTruncatedJsonObject(cleaned.substring(start));
      if (salvaged != null) return salvaged;
    }
    throw const FormatException('Model did not return a valid JSON object.');
  }

  static Map<String, dynamic>? _salvageTruncatedJsonObject(String s) {
    var inStr = false;
    var escape = false;
    var depthBrace = 0;
    var depthBracket = 0;
    var lastCompleteObjEnd = -1;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (escape) {
        escape = false;
        continue;
      }
      if (ch == r'\' && inStr) {
        escape = true;
        continue;
      }
      if (ch == '"') {
        inStr = !inStr;
        continue;
      }
      if (inStr) continue;
      if (ch == '{') {
        depthBrace++;
      } else if (ch == '}') {
        depthBrace--;
        if (depthBrace == 1 && depthBracket == 1) {
          lastCompleteObjEnd = i;
        }
      } else if (ch == '[') {
        depthBracket++;
      } else if (ch == ']') {
        depthBracket--;
      }
    }
    if (lastCompleteObjEnd > 0) {
      final candidate = '${s.substring(0, lastCompleteObjEnd + 1)}]}';
      try {
        final parsed = jsonDecode(candidate);
        if (parsed is Map<String, dynamic>) return parsed;
        if (parsed is Map) return parsed.cast<String, dynamic>();
      } catch (_) {}
    }
    return null;
  }

  /// Extracts a JSON array from raw model output (stripping markdown fences if present).
  static List<dynamic> decodeJsonArray(String raw) {
    final cleaned = _stripFences(raw);
    try {
      final parsed = jsonDecode(cleaned);
      if (parsed is List) return parsed;
    } catch (_) {}
    final start = cleaned.indexOf('[');
    final end = cleaned.lastIndexOf(']');
    if (start >= 0 && end > start) {
      final parsed = jsonDecode(cleaned.substring(start, end + 1));
      if (parsed is List) return parsed;
    }
    throw const FormatException('Model did not return a valid JSON array.');
  }

  static String _stripFences(String raw) {
    var s = raw.trim();
    if (s.startsWith('```')) {
      final nl = s.indexOf('\n');
      if (nl >= 0) s = s.substring(nl + 1);
      final endFence = s.lastIndexOf('```');
      if (endFence >= 0) s = s.substring(0, endFence);
    }
    return s.trim();
  }
}
