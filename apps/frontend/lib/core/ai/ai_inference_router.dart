import 'dart:convert';

import 'ai_provider_registry.dart';
import 'ai_settings_repository.dart';
import 'cloud_byok_client.dart';
import 'local_model_manager.dart';

enum AiExecutionSource {
  byokCloud,
  studioServer,
  localGemma4,
}

class AiRoutedResult {
  const AiRoutedResult({
    required this.text,
    required this.source,
    required this.engineLabel,
    this.fallbackReason,
  });

  final String text;
  final AiExecutionSource source;
  final String engineLabel;
  final String? fallbackReason;

  bool get usedFallback => fallbackReason != null && fallbackReason!.isNotEmpty;
}

class AiRouterUnavailableException implements Exception {
  AiRouterUnavailableException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Unified AI router: Cloud (Verified BYOK / 180 Server) -> Automatic Local Gemma 4 fallback.
class AiInferenceRouter {
  AiInferenceRouter({
    required AiSettingsRepository settings,
    required CloudByokClient byokClient,
    required LocalModelManager localModels,
  })  : _settings = settings,
        _byokClient = byokClient,
        _localModels = localModels;

  final AiSettingsRepository _settings;
  final CloudByokClient _byokClient;
  final LocalModelManager _localModels;

  /// True when inference should execute directly through BYOK or installed Local Gemma 4
  /// instead of relying on the 180 Studio server:
  /// - Local Only mode
  /// - Connected BYOK API key (prioritized, with Local fallback on error)
  /// - No BYOK connected + usable Local Gemma 4 model downloaded (auto-activated)
  bool get shouldUseDirectLocalOrByok {
    final s = _settings.state;
    if (s.routingMode == AiRoutingMode.localOnly) return true;
    if (s.isByokConnected) return true;
    return s.routingMode == AiRoutingMode.smartHybrid &&
        _localModels.state.hasUsableLocalModel;
  }

  Future<AiRoutedResult> complete({
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    bool expectJson = false,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
    Future<String> Function()? studioServerCall,
  }) async {
    await _localModels.ensureReady();
    final mode = _settings.state.routingMode;

    if (mode == AiRoutingMode.localOnly) {
      return _runLocal(
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        jsonSchema: jsonSchema,
        temperature: temperature,
        maxOutputTokens: maxOutputTokens,
      );
    }

    String? cloudFailureReason;

    // 1. Prioritize user's verified BYOK provider whenever connected.
    if (_settings.state.isByokConnected) {
      final cfg = _settings.state.connectedConfig!;
      final token = await _settings.readApiToken();
      if (token != null && token.trim().isNotEmpty) {
        try {
          final text = await _byokClient.complete(
            config: cfg,
            apiToken: token,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            expectJson: expectJson || jsonSchema != null,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens,
          );
          final providerName = AiProviderRegistry.byId(cfg.providerId).name;
          return AiRoutedResult(
            text: text,
            source: AiExecutionSource.byokCloud,
            engineLabel: '$providerName • ${cfg.modelId}',
          );
        } catch (e) {
          cloudFailureReason = 'BYOK (${cfg.modelId}) failed: $e';
        }
      }
    } else if (mode == AiRoutingMode.smartHybrid &&
        _localModels.state.hasUsableLocalModel) {
      // 2. No BYOK connected + Local Gemma 4 downloaded -> automatically use Local AI!
      return _runLocal(
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        jsonSchema: jsonSchema,
        temperature: temperature,
        maxOutputTokens: maxOutputTokens,
      );
    } else if (studioServerCall != null) {
      // 3. Otherwise try 180 Studio backend when available (or in cloudOnly mode).
      try {
        final text = await studioServerCall();
        return AiRoutedResult(
          text: text,
          source: AiExecutionSource.studioServer,
          engineLabel: '180 Studio Cloud',
        );
      } catch (e) {
        cloudFailureReason = '180 Cloud unavailable: $e';
      }
    } else {
      cloudFailureReason = 'No cloud AI provider connected';
    }

    // 3. In cloudOnly mode, surface the cloud error without local fallback.
    if (mode == AiRoutingMode.cloudOnly) {
      throw AiRouterUnavailableException(
        cloudFailureReason ?? 'Cloud AI is not configured.',
      );
    }

    // 4. Smart Hybrid fallback -> Local Gemma 4 (E2B / E4B).
    if (_localModels.state.hasUsableLocalModel) {
      return _runLocal(
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        jsonSchema: jsonSchema,
        temperature: temperature,
        maxOutputTokens: maxOutputTokens,
        fallbackReason: cloudFailureReason,
      );
    }

    if (_localModels.state.exportBusy) {
      throw AiRouterUnavailableException(
        '$cloudFailureReason. Local Gemma 4 is temporarily paused during video export.',
      );
    }

    throw AiRouterUnavailableException(
      '$cloudFailureReason. Download an on-device Gemma 4 model in Settings for offline AI fallback.',
    );
  }

  Future<AiRoutedResult> _runLocal({
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    required double temperature,
    required int maxOutputTokens,
    String? fallbackReason,
  }) async {
    final active = _localModels.state.activeInstalled;
    if (active == null) {
      throw AiRouterUnavailableException(
        'No local Gemma 4 model is installed. Open Settings → Local AI to install Fast Creator (E2B) or Pro Director (E4B).',
      );
    }
    final text = await _localModels.generate(
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
      jsonSchema: jsonSchema,
      temperature: temperature,
      maxOutputTokens: maxOutputTokens,
    );
    return AiRoutedResult(
      text: text,
      source: AiExecutionSource.localGemma4,
      engineLabel: 'Local • ${active.spec.modelLabel}',
      fallbackReason: fallbackReason,
    );
  }

  /// Extracts a JSON object from raw model text (tolerates markdown fences or preamble).
  static Map<String, dynamic> decodeJsonObject(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Model returned empty output.');
    }
    try {
      final direct = jsonDecode(trimmed);
      if (direct is Map) return direct.cast<String, dynamic>();
    } catch (_) {}

    final fenceMatch = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false)
        .firstMatch(trimmed);
    if (fenceMatch != null) {
      final inner = fenceMatch.group(1)?.trim() ?? '';
      final parsed = jsonDecode(inner);
      if (parsed is Map) return parsed.cast<String, dynamic>();
    }

    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start >= 0 && end > start) {
      final slice = trimmed.substring(start, end + 1);
      try {
        final parsed = jsonDecode(slice);
        if (parsed is Map) return parsed.cast<String, dynamic>();
      } catch (_) {}
    }

    if (start >= 0) {
      final repaired = _repairTruncatedJsonObject(trimmed.substring(start));
      if (repaired != null) return repaired;
    }
    throw const FormatException('Model output did not contain a valid JSON object.');
  }

  static Map<String, dynamic>? _repairTruncatedJsonObject(String raw) {
    // Walk raw JSON tracking quote/escape state and last balanced object close inside arrays.
    var inStr = false;
    var escape = false;
    final stack = <String>[];
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (inStr) {
        if (escape) {
          escape = false;
        } else if (ch == '\\') {
          escape = true;
        } else if (ch == '"') {
          inStr = false;
        }
        continue;
      }
      if (ch == '"') {
        inStr = true;
      } else if (ch == '{') {
        stack.add('}');
      } else if (ch == '[') {
        stack.add(']');
      } else if ((ch == '}' || ch == ']') && stack.isNotEmpty && stack.last == ch) {
        stack.removeLast();
      }
    }

    var candidate = raw.trimRight();
    if (inStr) {
      // Strip incomplete key/value fragment back to last complete comma or brace.
      final lastComma = candidate.lastIndexOf(',');
      final lastObjEnd = candidate.lastIndexOf('}');
      final cutAt = lastComma > lastObjEnd ? lastComma : lastObjEnd + 1;
      if (cutAt <= 0) return null;
      candidate = candidate.substring(0, cutAt);
    }
    // Trim dangling trailing comma/colon.
    candidate = candidate.replaceFirst(RegExp(r'[,:\s]+$'), '');
    // Recompute remaining open delimiters cleanly.
    final rem = <String>[];
    inStr = false;
    escape = false;
    for (var i = 0; i < candidate.length; i++) {
      final ch = candidate[i];
      if (inStr) {
        if (escape) {
          escape = false;
        } else if (ch == '\\') {
          escape = true;
        } else if (ch == '"') {
          inStr = false;
        }
        continue;
      }
      if (ch == '"') {
        inStr = true;
      } else if (ch == '{') {
        rem.add('}');
      } else if (ch == '[') {
        rem.add(']');
      } else if ((ch == '}' || ch == ']') && rem.isNotEmpty && rem.last == ch) {
        rem.removeLast();
      }
    }
    if (inStr || rem.isEmpty) return null;
    final closed = '$candidate${rem.reversed.join()}';
    try {
      final parsed = jsonDecode(closed);
      if (parsed is Map) return parsed.cast<String, dynamic>();
    } catch (_) {}
    return null;
  }

  /// Non-throwing wrapper over [decodeJsonObject] for optional JSON detection.
  static Map<String, dynamic>? decodeJsonObjectOrNull(String raw) {
    try {
      return decodeJsonObject(raw);
    } catch (_) {
      return null;
    }
  }
}
