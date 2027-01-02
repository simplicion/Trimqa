import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

class VideoAgentVoiceOption {
  const VideoAgentVoiceOption({
    required this.id,
    required this.label,
    required this.isGemini,
    this.category = 'global',
  });
  final String id;
  final String label;
  final bool isGemini;
  final String category;
}

const kVideoAgentVoices = <VideoAgentVoiceOption>[
  VideoAgentVoiceOption(
    id: 'auto',
    label: 'Auto · Smart Script Language Match',
    isGemini: true,
    category: 'auto',
  ),
  VideoAgentVoiceOption(
    id: 'gemini_in_kabir',
    label: 'Gemini IN · Kabir (Male Hinglish / Indian English)',
    isGemini: true,
    category: 'indian',
  ),
  VideoAgentVoiceOption(
    id: 'gemini_in_ananya',
    label: 'Gemini IN · Ananya (Female Hinglish / Hindi)',
    isGemini: true,
    category: 'indian',
  ),
  VideoAgentVoiceOption(
    id: 'gemini_in_aarav',
    label: 'Gemini IN · Aarav (Energetic Indian Creator)',
    isGemini: true,
    category: 'indian',
  ),
  VideoAgentVoiceOption(
    id: 'gemini_in_meera',
    label: 'Gemini IN · Meera (Warm Indian Storyteller)',
    isGemini: true,
    category: 'indian',
  ),
  VideoAgentVoiceOption(
    id: 'edge_in_prabhat',
    label: 'Indian Neural · Prabhat (Natural Indian English)',
    isGemini: false,
    category: 'indian',
  ),
  VideoAgentVoiceOption(
    id: 'edge_in_neerja',
    label: 'Indian Neural · Neerja (Crisp Indian English)',
    isGemini: false,
    category: 'indian',
  ),
  VideoAgentVoiceOption(
    id: 'edge_in_madhur',
    label: 'Hindi Neural · Madhur (Male Hindi)',
    isGemini: false,
    category: 'indian',
  ),
  VideoAgentVoiceOption(
    id: 'edge_in_swara',
    label: 'Hindi Neural · Swara (Female Hindi)',
    isGemini: false,
    category: 'indian',
  ),
  VideoAgentVoiceOption(id: 'rohan', label: 'Rohan (Offline Devanagari Hindi)', isGemini: false, category: 'indian'),
  VideoAgentVoiceOption(id: 'pratham', label: 'Pratham (Offline Clear Hindi)', isGemini: false, category: 'indian'),
  VideoAgentVoiceOption(id: 'priyamvada', label: 'Priyamvada (Offline Female Hindi)', isGemini: false, category: 'indian'),
  VideoAgentVoiceOption(id: 'gemini_kore', label: 'Gemini · Kore (Confident)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_puck', label: 'Gemini · Puck (Upbeat)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_charon', label: 'Gemini · Charon (Deep Studio)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_aoede', label: 'Gemini · Aoede (Storyteller)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_fenrir', label: 'Gemini · Fenrir (High Energy)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_sulafat', label: 'Gemini · Sulafat (Warm)', isGemini: true),
  VideoAgentVoiceOption(id: 'ryan', label: 'Ryan (Offline US Male)', isGemini: false),
  VideoAgentVoiceOption(id: 'amy', label: 'Amy (Offline US Female)', isGemini: false),
  VideoAgentVoiceOption(id: 'lessac', label: 'Lessac (Offline US Narration)', isGemini: false),
];

final kAllowedVideoVoiceIds = {for (final v in kVideoAgentVoices) v.id};

class VideoAgentGatewayPreset {
  const VideoAgentGatewayPreset({
    required this.id,
    required this.name,
    required this.shortName,
    required this.baseUrl,
    required this.defaultModel,
    required this.keyHint,
    required this.signupUrl,
    required this.freeLimitsNote,
    this.requiresAccountId = false,
    this.isCustomUrl = false,
  });

  final String id;
  final String name;
  final String shortName;
  final String baseUrl;
  final String defaultModel;
  final String keyHint;
  final String signupUrl;
  final String freeLimitsNote;
  final bool requiresAccountId;
  final bool isCustomUrl;
}

const kFreeByokGateways = <VideoAgentGatewayPreset>[
  VideoAgentGatewayPreset(
    id: 'google_ai_studio',
    name: r'Google AI Studio ($0 Free)',
    shortName: 'AI Studio',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    defaultModel: 'gemini-2.5-flash',
    keyHint: 'AIza...',
    signupUrl: 'https://aistudio.google.com/apikey',
    freeLimitsNote: r'$0, no card · 1M+ token context · personal daily Gemini Flash quota',
  ),
  VideoAgentGatewayPreset(
    id: 'openrouter_free',
    name: 'OpenRouter (:free Gateway)',
    shortName: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    defaultModel: 'openrouter/free',
    keyHint: 'sk-or-v1-...',
    signupUrl: 'https://openrouter.ai/keys',
    freeLimitsNote: r'$0, no card (20 RPM / 50 RPD; 1,000 RPD with $10 balance)',
  ),
  VideoAgentGatewayPreset(
    id: 'nvidia_nim',
    name: r'NVIDIA NIM ($0 Developer)',
    shortName: 'NVIDIA NIM',
    baseUrl: 'https://integrate.api.nvidia.com/v1',
    defaultModel: 'qwen/qwen3-coder-480b-a35b-instruct',
    keyHint: 'nvapi-...',
    signupUrl: 'https://build.nvidia.com/',
    freeLimitsNote: r'$0, no card · 40 RPM personal quota (Qwen / DeepSeek / Llama)',
  ),
  VideoAgentGatewayPreset(
    id: 'groq_cloud',
    name: r'GroqCloud ($0 Fast LPU)',
    shortName: 'GroqCloud',
    baseUrl: 'https://api.groq.com/openai/v1',
    defaultModel: 'qwen/qwen3-32b',
    keyHint: 'gsk_...',
    signupUrl: 'https://console.groq.com/keys',
    freeLimitsNote: r'$0, no card · 10-30 RPM · ~200K TPD ultra-fast inference',
  ),
  VideoAgentGatewayPreset(
    id: 'sambanova',
    name: r'SambaNova Cloud ($0 Free)',
    shortName: 'SambaNova',
    baseUrl: 'https://api.sambanova.ai/v1',
    defaultModel: 'Qwen3-32B',
    keyHint: 'Paste SambaNova API key',
    signupUrl: 'https://cloud.sambanova.ai/',
    freeLimitsNote: r'$0 cardless · 20 RPM / 20 RPD (~200K TPD)',
  ),
  VideoAgentGatewayPreset(
    id: 'cerebras',
    name: 'Cerebras Inference (Free Trial)',
    shortName: 'Cerebras',
    baseUrl: 'https://api.cerebras.ai/v1',
    defaultModel: 'qwen-3-coder-480b',
    keyHint: 'csk-...',
    signupUrl: 'https://cloud.cerebras.ai/',
    freeLimitsNote: 'Developer free trial credits · ultra-high throughput',
  ),
  VideoAgentGatewayPreset(
    id: 'cloudflare_workers_ai',
    name: r'Cloudflare Workers AI ($0)',
    shortName: 'Cloudflare AI',
    baseUrl: 'https://api.cloudflare.com/client/v4/accounts/{ACCOUNT_ID}/ai/v1',
    defaultModel: '@cf/qwen/qwen2.5-coder-32b-instruct',
    keyHint: 'Workers AI API token',
    signupUrl: 'https://dash.cloudflare.com/',
    freeLimitsNote: r'$0 Workers Free plan · 10,000 Neurons/day',
    requiresAccountId: true,
  ),
  VideoAgentGatewayPreset(
    id: 'custom_openai',
    name: 'Custom URL / Azure / Local',
    shortName: 'Custom URL',
    baseUrl: '',
    defaultModel: '',
    keyHint: 'sk-... or Azure Foundry key',
    signupUrl: '',
    freeLimitsNote: 'Azure AI Foundry, vLLM, or any OpenAI-compatible HTTPS API',
    isCustomUrl: true,
  ),
];

enum VideoAgentProvider {
  antigravity('ANTIGRAVITY', 'Google Antigravity', 'Google OAuth & Gemini free tier'),
  claudeCode('CLAUDE_CODE', 'Claude Code', 'Anthropic Claude subscription or API key'),
  devin('DEVIN', 'Devin', 'Cognition Devin CLI (ACU trial & teams)'),
  codexCli('CODEX_CLI', 'OpenAI Codex CLI', 'ChatGPT OAuth device code or OpenAI key'),
  kiroCli('KIRO_CLI', 'AWS Kiro CLI', '50 free credits/month perpetual + student tier'),
  clineCli('CLINE_CLI', 'Cline CLI', r'Open-source autonomous CLI + $0 BYOK gateways'),
  gooseCli('GOOSE_CLI', 'Goose CLI (Block)', r'Linux Foundation Rust CLI + $0 BYOK gateways'),
  kiloCode('KILO_CODE', 'Kilo Code', 'Device OAuth or shared starter pool + BYOK'),
  githubCopilot('GITHUB_COPILOT', 'GitHub Copilot CLI', 'GitHub Copilot Free or Pro device sign-in'),
  geminiCli('GEMINI_CLI', 'Gemini CLI', r'Google AI Studio $0 API key (1M+ context)'),
  opencode('OPENCODE', 'OpenCode', r'Shared starter pool ($0) + personal BYOK gateways'),
  qwenCode('QWEN_CODE', 'Qwen Code (BYOK)', r'Qwen3-Coder via OpenRouter / NVIDIA NIM / Groq $0'),
  aiderCli('AIDER_CLI', 'Aider CLI', r'Ultra-lean token edits for $0 rate-limited APIs'),
  mistralVibe('MISTRAL_VIBE', 'Mistral Vibe', 'Mistral Devstral developer tier'),
  rovoDev('ROVO_DEV', 'Atlassian Rovo Dev', '350 cr/mo (Requires paid Jira Standard/Premium+)');

  const VideoAgentProvider(this.apiValue, this.displayName, this.subtitle);
  final String apiValue;
  final String displayName;
  final String subtitle;

  String get shortLabel => switch (this) {
        VideoAgentProvider.antigravity => 'Antigravity',
        VideoAgentProvider.claudeCode => 'Claude',
        VideoAgentProvider.devin => 'Devin',
        VideoAgentProvider.codexCli => 'Codex',
        VideoAgentProvider.kiroCli => 'Kiro',
        VideoAgentProvider.clineCli => 'Cline',
        VideoAgentProvider.gooseCli => 'Goose',
        VideoAgentProvider.kiloCode => 'Kilo',
        VideoAgentProvider.githubCopilot => 'Copilot',
        VideoAgentProvider.geminiCli => 'Gemini CLI',
        VideoAgentProvider.opencode => 'OpenCode',
        VideoAgentProvider.qwenCode => 'Qwen Code',
        VideoAgentProvider.aiderCli => 'Aider',
        VideoAgentProvider.mistralVibe => 'Mistral Vibe',
        VideoAgentProvider.rovoDev => 'Rovo Dev',
      };

  String get badgeLabel => switch (this) {
        VideoAgentProvider.antigravity => 'Free Tier',
        VideoAgentProvider.claudeCode => 'Subscription / Key',
        VideoAgentProvider.devin => 'Free Trial',
        VideoAgentProvider.codexCli => 'ChatGPT OAuth',
        VideoAgentProvider.kiroCli => 'Free · 50 cr/mo',
        VideoAgentProvider.clineCli => r'$0 Free BYOK',
        VideoAgentProvider.gooseCli => r'$0 Free BYOK',
        VideoAgentProvider.kiloCode => 'Free Starter / OAuth',
        VideoAgentProvider.githubCopilot => 'Free Tier · GitHub',
        VideoAgentProvider.geminiCli => 'Free · AI Studio Key',
        VideoAgentProvider.opencode => 'Free Starter + BYOK',
        VideoAgentProvider.qwenCode => 'Free BYOK · Qwen',
        VideoAgentProvider.aiderCli => 'Free BYOK · Lean',
        VideoAgentProvider.mistralVibe => 'Free Tier · Devstral',
        VideoAgentProvider.rovoDev => 'Jira Plan · 350 cr',
      };

  bool get supportsOAuth => switch (this) {
        VideoAgentProvider.antigravity ||
        VideoAgentProvider.claudeCode ||
        VideoAgentProvider.devin ||
        VideoAgentProvider.codexCli ||
        VideoAgentProvider.kiloCode ||
        VideoAgentProvider.githubCopilot =>
          true,
        _ => false,
      };

  bool get supportsDeviceCode => switch (this) {
        VideoAgentProvider.codexCli ||
        VideoAgentProvider.kiloCode ||
        VideoAgentProvider.githubCopilot =>
          true,
        _ => false,
      };

  bool get supportsFreeInstant => switch (this) {
        VideoAgentProvider.opencode || VideoAgentProvider.kiloCode => true,
        _ => false,
      };

  /// Engines displayed in the top auto-enabled Free tier box (logos only + Free tag).
  bool get isDefaultFreePool => switch (this) {
        VideoAgentProvider.kiloCode || VideoAgentProvider.opencode => true,
        _ => false,
      };

  /// Engines with direct one-tap browser / device sign-in shown as app icons in the 4-col grid.
  bool get isDirectBrowserApp => switch (this) {
        VideoAgentProvider.antigravity ||
        VideoAgentProvider.claudeCode ||
        VideoAgentProvider.devin ||
        VideoAgentProvider.codexCli ||
        VideoAgentProvider.githubCopilot =>
          true,
        _ => false,
      };

  String get logoAssetPath => switch (this) {
        VideoAgentProvider.antigravity => 'assets/ai_logos/antigravity.png',
        VideoAgentProvider.claudeCode => 'assets/ai_logos/claude.png',
        VideoAgentProvider.devin => 'assets/ai_logos/devin.png',
        VideoAgentProvider.codexCli => 'assets/ai_logos/codex.png',
        VideoAgentProvider.kiroCli => 'assets/ai_logos/kiro.png',
        VideoAgentProvider.clineCli => 'assets/ai_logos/cline.png',
        VideoAgentProvider.gooseCli => 'assets/ai_logos/goose.png',
        VideoAgentProvider.kiloCode => 'assets/ai_logos/kilo.png',
        VideoAgentProvider.githubCopilot => 'assets/ai_logos/copilot.png',
        VideoAgentProvider.geminiCli => 'assets/ai_logos/gemini.png',
        VideoAgentProvider.opencode => 'assets/ai_logos/opencode.png',
        VideoAgentProvider.qwenCode => 'assets/ai_logos/qwen.png',
        VideoAgentProvider.aiderCli => 'assets/ai_logos/aider.png',
        VideoAgentProvider.mistralVibe => 'assets/ai_logos/mistral.png',
        VideoAgentProvider.rovoDev => 'assets/ai_logos/rovo.png',
      };

  bool get supportsByokGateway => switch (this) {
        VideoAgentProvider.clineCli ||
        VideoAgentProvider.gooseCli ||
        VideoAgentProvider.opencode ||
        VideoAgentProvider.kiloCode ||
        VideoAgentProvider.qwenCode ||
        VideoAgentProvider.aiderCli ||
        VideoAgentProvider.geminiCli ||
        VideoAgentProvider.codexCli =>
          true,
        _ => false,
      };

  Color get accentColor => switch (this) {
        VideoAgentProvider.antigravity => AppTheme.primary,
        VideoAgentProvider.claudeCode => const Color(0xFFD97757),
        VideoAgentProvider.devin => const Color(0xFF10B981),
        VideoAgentProvider.codexCli => const Color(0xFF0EA5E9),
        VideoAgentProvider.kiroCli => const Color(0xFF6366F1),
        VideoAgentProvider.clineCli => const Color(0xFF06B6D4),
        VideoAgentProvider.gooseCli => const Color(0xFF84CC16),
        VideoAgentProvider.kiloCode => const Color(0xFFF59E0B),
        VideoAgentProvider.githubCopilot => const Color(0xFF8B5CF6),
        VideoAgentProvider.geminiCli => const Color(0xFF3B82F6),
        VideoAgentProvider.opencode => const Color(0xFF14B8A6),
        VideoAgentProvider.qwenCode => const Color(0xFF7C3AED),
        VideoAgentProvider.aiderCli => const Color(0xFF22C55E),
        VideoAgentProvider.mistralVibe => const Color(0xFFF97316),
        VideoAgentProvider.rovoDev => const Color(0xFF2563EB),
      };

  IconData get icon => switch (this) {
        VideoAgentProvider.antigravity => Icons.rocket_launch_rounded,
        VideoAgentProvider.claudeCode => Icons.terminal_rounded,
        VideoAgentProvider.devin => Icons.memory_rounded,
        VideoAgentProvider.codexCli => Icons.code_rounded,
        VideoAgentProvider.kiroCli => Icons.auto_fix_high_rounded,
        VideoAgentProvider.clineCli => Icons.smart_toy_rounded,
        VideoAgentProvider.gooseCli => Icons.flutter_dash_rounded,
        VideoAgentProvider.kiloCode => Icons.bolt_rounded,
        VideoAgentProvider.githubCopilot => Icons.hub_rounded,
        VideoAgentProvider.geminiCli => Icons.auto_awesome_rounded,
        VideoAgentProvider.opencode => Icons.developer_board_rounded,
        VideoAgentProvider.qwenCode => Icons.psychology_rounded,
        VideoAgentProvider.aiderCli => Icons.speed_rounded,
        VideoAgentProvider.mistralVibe => Icons.air_rounded,
        VideoAgentProvider.rovoDev => Icons.workspaces_rounded,
      };

  static VideoAgentProvider fromApi(String? raw) {
    final upper = (raw ?? '').trim().toUpperCase().replaceAll('-', '_');
    return switch (upper) {
      'ANTIGRAVITY' || 'AGY' || 'GOOGLE_ANTIGRAVITY' => VideoAgentProvider.antigravity,
      'CLAUDE_CODE' || 'CLAUDE' => VideoAgentProvider.claudeCode,
      'DEVIN' || 'COGNITION' || 'DEVIN_CLI' => VideoAgentProvider.devin,
      'CODEX_CLI' || 'CODEX' || 'OPENAI_CODEX' => VideoAgentProvider.codexCli,
      'KIRO_CLI' || 'KIRO' || 'AWS_KIRO' => VideoAgentProvider.kiroCli,
      'CLINE_CLI' || 'CLINE' => VideoAgentProvider.clineCli,
      'GOOSE_CLI' || 'GOOSE' || 'BLOCK_GOOSE' => VideoAgentProvider.gooseCli,
      'KILO_CODE' || 'KILO' || 'KILOCODE' => VideoAgentProvider.kiloCode,
      'GITHUB_COPILOT' || 'COPILOT' || 'GH_COPILOT' => VideoAgentProvider.githubCopilot,
      'GEMINI_CLI' || 'GEMINI' => VideoAgentProvider.geminiCli,
      'OPENCODE' || 'OPEN_CODE' => VideoAgentProvider.opencode,
      'QWEN_CODE' || 'QWEN' => VideoAgentProvider.qwenCode,
      'AIDER_CLI' || 'AIDER' => VideoAgentProvider.aiderCli,
      'MISTRAL_VIBE' || 'VIBE' || 'MISTRAL' => VideoAgentProvider.mistralVibe,
      'ROVO_DEV' || 'ROVODEV' || 'ACLI_ROVODEV' || 'ATLASSIAN_ROVO' => VideoAgentProvider.rovoDev,
      _ => VideoAgentProvider.claudeCode,
    };
  }
}

class VideoAgentUsageStats {
  const VideoAgentUsageStats({
    this.jobsTotal = 0,
    this.jobsCompleted = 0,
    this.jobsFailed = 0,
    this.jobsQuotaPaused = 0,
    this.renderDurationSec = 0,
    this.computeDurationSec = 0,
  });

  final int jobsTotal;
  final int jobsCompleted;
  final int jobsFailed;
  final int jobsQuotaPaused;
  final int renderDurationSec;
  final int computeDurationSec;

  factory VideoAgentUsageStats.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const VideoAgentUsageStats();
    return VideoAgentUsageStats(
      jobsTotal: (json['jobsTotal'] as num?)?.toInt() ?? 0,
      jobsCompleted: (json['jobsCompleted'] as num?)?.toInt() ?? 0,
      jobsFailed: (json['jobsFailed'] as num?)?.toInt() ?? 0,
      jobsQuotaPaused: (json['jobsQuotaPaused'] as num?)?.toInt() ?? 0,
      renderDurationSec: (json['renderDurationSec'] as num?)?.toInt() ?? 0,
      computeDurationSec: (json['computeDurationSec'] as num?)?.toInt() ?? 0,
    );
  }
}

class VideoAgentAccount {
  const VideoAgentAccount({
    required this.provider,
    required this.connected,
    required this.status,
    required this.isDefault,
    this.authMode,
    this.accountLabel,
    this.tokenExpiresAt,
    this.lastUsedAt,
    this.lastError,
    this.quotaExhausted = false,
    this.quotaResetAt,
    this.quotaRemainingSeconds,
    this.lastQuotaMessage,
    this.usage = const VideoAgentUsageStats(),
  });

  final VideoAgentProvider provider;
  final bool connected;
  final String status;
  final bool isDefault;
  final String? authMode;
  final String? accountLabel;
  final DateTime? tokenExpiresAt;
  final DateTime? lastUsedAt;
  final String? lastError;
  final bool quotaExhausted;
  final DateTime? quotaResetAt;
  final int? quotaRemainingSeconds;
  final String? lastQuotaMessage;
  final VideoAgentUsageStats usage;

  bool get isQuotaActivelyExhausted {
    if (!quotaExhausted) return false;
    if (quotaResetAt != null) return quotaResetAt!.isAfter(DateTime.now());
    return true;
  }

  String? get quotaResetLabel {
    if (!isQuotaActivelyExhausted) return null;
    if (quotaResetAt != null) {
      final secs = quotaResetAt!.difference(DateTime.now()).inSeconds;
      if (secs <= 0) return null;
      return formatWaitDuration(secs);
    }
    if (quotaRemainingSeconds != null && quotaRemainingSeconds! > 0) {
      return formatWaitDuration(quotaRemainingSeconds!);
    }
    return null;
  }

  static String formatWaitDuration(int seconds) {
    if (seconds <= 0) return 'Ready now';
    final totalMinutes = (seconds / 60).ceil();
    final hours = totalMinutes ~/ 60;
    final mins = totalMinutes % 60;
    if (hours >= 24) {
      final days = hours ~/ 24;
      final remHours = hours % 24;
      return remHours > 0 ? '${days}d ${remHours}h' : '${days}d';
    }
    if (hours > 0) return mins > 0 ? '${hours}h ${mins}m' : '${hours}h';
    return '${mins}m';
  }

  factory VideoAgentAccount.fromJson(Map<String, dynamic> json) {
    return VideoAgentAccount(
      provider: VideoAgentProvider.fromApi(json['provider']?.toString()),
      connected: json['connected'] == true,
      status: json['status']?.toString() ?? 'DISCONNECTED',
      isDefault: json['isDefault'] == true,
      authMode: json['authMode']?.toString(),
      accountLabel: json['accountLabel']?.toString(),
      tokenExpiresAt: DateTime.tryParse(json['tokenExpiresAt']?.toString() ?? ''),
      lastUsedAt: DateTime.tryParse(json['lastUsedAt']?.toString() ?? ''),
      lastError: json['lastError']?.toString(),
      quotaExhausted: json['quotaExhausted'] == true,
      quotaResetAt: DateTime.tryParse(json['quotaResetAt']?.toString() ?? ''),
      quotaRemainingSeconds: (json['quotaRemainingSeconds'] as num?)?.toInt(),
      lastQuotaMessage: json['lastQuotaMessage']?.toString(),
      usage: VideoAgentUsageStats.fromJson(
        json['usage'] is Map ? Map<String, dynamic>.from(json['usage'] as Map) : null,
      ),
    );
  }
}

class VideoAgentAccountsSnapshot {
  const VideoAgentAccountsSnapshot({
    required this.accounts,
    required this.hasConnectedAgent,
    this.defaultProvider,
    this.vaultConfigured = true,
    this.usageSummary = const VideoAgentUsageStats(),
  });

  final List<VideoAgentAccount> accounts;
  final bool hasConnectedAgent;
  final VideoAgentProvider? defaultProvider;
  final bool vaultConfigured;
  final VideoAgentUsageStats usageSummary;

  VideoAgentAccount accountFor(VideoAgentProvider provider) {
    return accounts.firstWhere(
      (a) => a.provider == provider,
      orElse: () => VideoAgentAccount(
        provider: provider,
        connected: false,
        status: 'DISCONNECTED',
        isDefault: false,
      ),
    );
  }

  VideoAgentAccount? get bestAvailableAccount {
    final connected = accounts.where((a) => a.connected).toList();
    if (connected.isEmpty) return null;
    final healthy = connected.where((a) => !a.isQuotaActivelyExhausted).toList();
    final pool = healthy.isNotEmpty ? healthy : connected;
    if (defaultProvider != null) {
      for (final acc in pool) {
        if (acc.provider == defaultProvider) return acc;
      }
    }
    final sorted = [...pool]
      ..sort((a, b) => a.provider.index.compareTo(b.provider.index));
    return sorted.first;
  }

  VideoAgentProvider? get bestAvailableProvider => bestAvailableAccount?.provider;

  /// True when the user has not linked any personal account yet (only free pool active)
  /// AND all free pool credits are currently exhausted.
  bool get areOnlyFreeModelsExhausted {
    final conn = accounts.where((a) => a.connected).toList();
    if (conn.isEmpty) return false;
    final onlyFree = conn.every((a) => a.authMode == 'free_tier' || a.provider.isDefaultFreePool);
    return onlyFree && conn.every((a) => a.isQuotaActivelyExhausted);
  }

  factory VideoAgentAccountsSnapshot.fromJson(Map<String, dynamic> json) {
    final rawList = (json['accounts'] as List?) ?? const [];
    final defaultRaw = json['defaultProvider']?.toString();
    return VideoAgentAccountsSnapshot(
      accounts: rawList
          .whereType<Map>()
          .map((e) => VideoAgentAccount.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      hasConnectedAgent: json['hasConnectedAgent'] == true,
      defaultProvider: defaultRaw != null && defaultRaw.isNotEmpty
          ? VideoAgentProvider.fromApi(defaultRaw)
          : null,
      vaultConfigured: json['vaultConfigured'] != false,
      usageSummary: VideoAgentUsageStats.fromJson(
        json['usageSummary'] is Map ? Map<String, dynamic>.from(json['usageSummary'] as Map) : null,
      ),
    );
  }
}

class VideoAgentAuthSession {
  const VideoAgentAuthSession({
    required this.sessionId,
    required this.provider,
    required this.authUrl,
    required this.instructions,
    required this.expiresAt,
    this.deviceCode,
    this.authFlowType = 'oauth_code',
  });

  final String sessionId;
  final VideoAgentProvider provider;
  final String authUrl;
  final String instructions;
  final DateTime expiresAt;
  final String? deviceCode;
  final String authFlowType;

  bool get isDeviceCode =>
      authFlowType == 'device_code' || (deviceCode != null && deviceCode!.trim().isNotEmpty);

  factory VideoAgentAuthSession.fromJson(Map<String, dynamic> json) {
    final rawCode = json['deviceCode']?.toString().trim();
    return VideoAgentAuthSession(
      sessionId: json['sessionId']?.toString() ?? '',
      provider: VideoAgentProvider.fromApi(json['provider']?.toString()),
      authUrl: json['authUrl']?.toString() ?? '',
      instructions: json['instructions']?.toString() ?? '',
      expiresAt: DateTime.tryParse(json['expiresAt']?.toString() ?? '') ??
          DateTime.now().add(const Duration(minutes: 15)),
      deviceCode: rawCode != null && rawCode.isNotEmpty ? rawCode : null,
      authFlowType: json['authFlowType']?.toString() ?? 'oauth_code',
    );
  }
}

class VideoAgentAuthStatus {
  const VideoAgentAuthStatus({
    required this.sessionId,
    required this.provider,
    required this.status,
    required this.completed,
    this.authUrl,
    this.deviceCode,
    this.error,
    this.account,
  });

  final String sessionId;
  final VideoAgentProvider provider;
  final String status;
  final bool completed;
  final String? authUrl;
  final String? deviceCode;
  final String? error;
  final VideoAgentAccount? account;

  factory VideoAgentAuthStatus.fromJson(Map<String, dynamic> json) {
    final rawCode = json['deviceCode']?.toString().trim();
    return VideoAgentAuthStatus(
      sessionId: json['sessionId']?.toString() ?? '',
      provider: VideoAgentProvider.fromApi(json['provider']?.toString()),
      status: json['status']?.toString() ?? 'pending',
      completed: json['completed'] == true,
      authUrl: json['authUrl']?.toString(),
      deviceCode: rawCode != null && rawCode.isNotEmpty ? rawCode : null,
      error: json['error']?.toString(),
      account: json['account'] is Map
          ? VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map))
          : null,
    );
  }
}

class VideoRenderVersion {
  const VideoRenderVersion({
    required this.id,
    this.parentJobId,
    this.rootJobId,
    this.versionNumber = 1,
    this.isOriginal = true,
    this.isRevised = false,
    required this.prompt,
    this.editPrompt = '',
    this.changedFields = const [],
    this.tier = 'original',
    this.styleName,
    this.voiceId,
    this.aspectRatio,
    this.provider = 'ANTIGRAVITY',
    this.status = 'COMPLETED',
    this.progressPercent = 100,
    this.progressMessage,
    this.outputVideoUrl,
    this.outputThumbnailUrl,
    this.durationMs,
    this.fileSizeBytes,
    this.createdAt,
    this.completedAt,
    this.updatedAt,
  });

  final String id;
  final String? parentJobId;
  final String? rootJobId;
  final int versionNumber;
  final bool isOriginal;
  final bool isRevised;
  final String prompt;
  final String editPrompt;
  final List<String> changedFields;
  final String tier;
  final String? styleName;
  final String? voiceId;
  final String? aspectRatio;
  final String provider;
  final String status;
  final int progressPercent;
  final String? progressMessage;
  final String? outputVideoUrl;
  final String? outputThumbnailUrl;
  final int? durationMs;
  final int? fileSizeBytes;
  final DateTime? createdAt;
  final DateTime? completedAt;
  final DateTime? updatedAt;

  bool get isCompleted => status == 'COMPLETED';
  bool get isFailed => status == 'FAILED';
  bool get isCancelled => status == 'CANCELLED';
  bool get isActive => !isCompleted && !isFailed && !isCancelled;

  VideoAgentProvider get providerEnum => VideoAgentProvider.fromApi(provider);

  VideoRenderJob toRenderJob({String? projectId}) {
    return VideoRenderJob(
      id: id,
      provider: providerEnum,
      prompt: prompt,
      status: status,
      progressPercent: progressPercent,
      projectId: projectId,
      parentJobId: parentJobId,
      instructions: {
        if (rootJobId != null) 'rootJobId': rootJobId,
        if (styleName != null) 'style': styleName,
        if (voiceId != null) 'voiceId': voiceId,
        if (aspectRatio != null) 'aspectRatio': aspectRatio,
      },
      progressMessage: progressMessage,
      outputVideoUrl: outputVideoUrl,
      outputThumbnailUrl: outputThumbnailUrl,
      isRevisedOverride: isRevised,
      revisionCount: versionNumber > 1 ? versionNumber - 1 : 0,
      versionNumber: versionNumber,
      versionCount: versionNumber,
      durationMs: durationMs,
      fileSizeBytes: fileSizeBytes,
      queuedAt: createdAt,
      completedAt: completedAt,
      updatedAt: updatedAt,
    );
  }

  factory VideoRenderVersion.fromJson(Map<String, dynamic> json) {
    final rawChanged = json['changedFields'];
    return VideoRenderVersion(
      id: json['id']?.toString() ?? '',
      parentJobId: json['parentJobId']?.toString(),
      rootJobId: json['rootJobId']?.toString(),
      versionNumber: (json['versionNumber'] as num?)?.toInt() ?? 1,
      isOriginal: json['isOriginal'] == true || ((json['versionNumber'] as num?)?.toInt() ?? 1) <= 1,
      isRevised: json['isRevised'] == true || ((json['versionNumber'] as num?)?.toInt() ?? 1) > 1,
      prompt: json['prompt']?.toString() ?? '',
      editPrompt: (json['editPrompt'] ?? json['prompt'])?.toString() ?? '',
      changedFields: rawChanged is List ? rawChanged.map((e) => e.toString()).toList() : const [],
      tier: json['tier']?.toString() ?? 'original',
      styleName: json['styleName']?.toString(),
      voiceId: json['voiceId']?.toString(),
      aspectRatio: json['aspectRatio']?.toString(),
      provider: json['provider']?.toString() ?? 'ANTIGRAVITY',
      status: json['status']?.toString() ?? 'COMPLETED',
      progressPercent: (json['progressPercent'] as num?)?.toInt() ?? 0,
      progressMessage: json['progressMessage']?.toString(),
      outputVideoUrl: json['outputVideoUrl']?.toString(),
      outputThumbnailUrl: json['outputThumbnailUrl']?.toString(),
      durationMs: (json['durationMs'] as num?)?.toInt(),
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
      createdAt: DateTime.tryParse((json['createdAt'] ?? json['queuedAt'])?.toString() ?? ''),
      completedAt: DateTime.tryParse(json['completedAt']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? ''),
    );
  }
}

class CaptionEditorOutputs {
  const CaptionEditorOutputs({
    this.srtUrl,
    this.vttUrl,
    this.assUrl,
    this.captionsJsonUrl,
    this.extractedAudioUrl,
    this.extractedAudioFormat,
  });

  final String? srtUrl;
  final String? vttUrl;
  final String? assUrl;
  final String? captionsJsonUrl;
  final String? extractedAudioUrl;
  final String? extractedAudioFormat;

  bool get hasAny =>
      (srtUrl?.isNotEmpty ?? false) ||
      (vttUrl?.isNotEmpty ?? false) ||
      (assUrl?.isNotEmpty ?? false) ||
      (extractedAudioUrl?.isNotEmpty ?? false);

  factory CaptionEditorOutputs.fromJson(Map<String, dynamic> json) => CaptionEditorOutputs(
        srtUrl: json['srtUrl']?.toString(),
        vttUrl: json['vttUrl']?.toString(),
        assUrl: json['assUrl']?.toString(),
        captionsJsonUrl: json['captionsJsonUrl']?.toString(),
        extractedAudioUrl: json['extractedAudioUrl']?.toString(),
        extractedAudioFormat: json['extractedAudioFormat']?.toString(),
      );
}

class VideoRenderJob {
  const VideoRenderJob({
    required this.id,
    required this.provider,
    required this.prompt,
    required this.status,
    required this.progressPercent,
    this.projectId,
    this.calendarPieceId,
    this.parentJobId,
    this.styleId,
    this.jobType,
    this.captionEditorOutputs,
    this.instructions = const {},
    this.progressMessage,
    this.queuePosition,
    this.aheadCount,
    this.estimatedStartSec,
    this.estimatedTotalSec,
    this.queueLabel,
    this.errorCode,
    this.errorMessage,
    this.outputVideoUrl,
    this.outputThumbnailUrl,
    this.socialTitle,
    this.socialCaption,
    this.hasSourceBundle = false,
    this.attemptCount = 0,
    this.isRevisedOverride,
    this.revisionCount = 0,
    this.versionNumber = 1,
    this.versionCount = 1,
    this.editSummary,
    this.versions = const [],
    this.durationMs,
    this.computeDurationMs,
    this.fileSizeBytes,
    this.queuedAt,
    this.startedAt,
    this.completedAt,
    this.updatedAt,
  });

  final String id;
  final VideoAgentProvider provider;
  final String prompt;
  final String status;
  final int progressPercent;
  final String? projectId;
  final String? calendarPieceId;
  final String? parentJobId;
  final String? styleId;
  final String? jobType;
  final CaptionEditorOutputs? captionEditorOutputs;
  final Map<String, dynamic> instructions;
  final String? progressMessage;
  final int? queuePosition;
  final int? aheadCount;
  final int? estimatedStartSec;
  final int? estimatedTotalSec;
  final String? queueLabel;
  final String? errorCode;
  final String? errorMessage;
  final String? outputVideoUrl;
  final String? outputThumbnailUrl;
  final String? socialTitle;
  final String? socialCaption;
  final bool hasSourceBundle;
  final int attemptCount;
  final bool? isRevisedOverride;
  final int revisionCount;
  final int versionNumber;
  final int versionCount;
  final String? editSummary;
  final List<VideoRenderVersion> versions;
  final int? durationMs;
  final int? computeDurationMs;
  final int? fileSizeBytes;
  final DateTime? queuedAt;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final DateTime? updatedAt;

  bool get isCompleted => status == 'COMPLETED';
  bool get isFailed => status == 'FAILED';
  bool get isCancelled => status == 'CANCELLED';
  bool get isActive => !isCompleted && !isFailed && !isCancelled;
  bool get isQuotaExhausted => errorCode == 'AGENT_QUOTA_REACHED';
  bool get canContinue => isFailed || isCancelled;

  VideoRenderJob copyWith({
    VideoAgentProvider? provider,
    String? prompt,
    String? status,
    int? progressPercent,
    String? projectId,
    String? calendarPieceId,
    String? parentJobId,
    String? styleId,
    String? jobType,
    CaptionEditorOutputs? captionEditorOutputs,
    Map<String, dynamic>? instructions,
    String? progressMessage,
    bool clearProgressMessage = false,
    int? queuePosition,
    int? aheadCount,
    int? estimatedStartSec,
    int? estimatedTotalSec,
    String? queueLabel,
    String? errorCode,
    String? errorMessage,
    bool clearError = false,
    String? outputVideoUrl,
    String? outputThumbnailUrl,
    String? socialTitle,
    String? socialCaption,
    bool? hasSourceBundle,
    int? attemptCount,
    bool? isRevisedOverride,
    int? revisionCount,
    int? versionNumber,
    int? versionCount,
    String? editSummary,
    List<VideoRenderVersion>? versions,
    int? durationMs,
    int? computeDurationMs,
    int? fileSizeBytes,
    DateTime? queuedAt,
    DateTime? startedAt,
    bool clearStartedAt = false,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    DateTime? updatedAt,
  }) {
    return VideoRenderJob(
      id: id,
      provider: provider ?? this.provider,
      prompt: prompt ?? this.prompt,
      status: status ?? this.status,
      progressPercent: progressPercent ?? this.progressPercent,
      projectId: projectId ?? this.projectId,
      calendarPieceId: calendarPieceId ?? this.calendarPieceId,
      parentJobId: parentJobId ?? this.parentJobId,
      styleId: styleId ?? this.styleId,
      jobType: jobType ?? this.jobType,
      captionEditorOutputs: captionEditorOutputs ?? this.captionEditorOutputs,
      instructions: instructions ?? this.instructions,
      progressMessage: clearProgressMessage ? null : (progressMessage ?? this.progressMessage),
      queuePosition: queuePosition ?? this.queuePosition,
      aheadCount: aheadCount ?? this.aheadCount,
      estimatedStartSec: estimatedStartSec ?? this.estimatedStartSec,
      estimatedTotalSec: estimatedTotalSec ?? this.estimatedTotalSec,
      queueLabel: queueLabel ?? this.queueLabel,
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      outputVideoUrl: outputVideoUrl ?? this.outputVideoUrl,
      outputThumbnailUrl: outputThumbnailUrl ?? this.outputThumbnailUrl,
      socialTitle: socialTitle ?? this.socialTitle,
      socialCaption: socialCaption ?? this.socialCaption,
      hasSourceBundle: hasSourceBundle ?? this.hasSourceBundle,
      attemptCount: attemptCount ?? this.attemptCount,
      isRevisedOverride: isRevisedOverride ?? this.isRevisedOverride,
      revisionCount: revisionCount ?? this.revisionCount,
      versionNumber: versionNumber ?? this.versionNumber,
      versionCount: versionCount ?? this.versionCount,
      editSummary: editSummary ?? this.editSummary,
      versions: versions ?? this.versions,
      durationMs: durationMs ?? this.durationMs,
      computeDurationMs: computeDurationMs ?? this.computeDurationMs,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      queuedAt: queuedAt ?? this.queuedAt,
      startedAt: clearStartedAt ? null : (startedAt ?? this.startedAt),
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  bool get isRevision =>
      isRevisedOverride ??
      ((parentJobId != null && parentJobId!.isNotEmpty) || versionNumber > 1);

  String get rootJobId {
    final insRoot = instructions['rootJobId']?.toString().trim();
    if (insRoot != null && insRoot.isNotEmpty) return insRoot;
    if (versions.isNotEmpty && versions.first.id.isNotEmpty) return versions.first.id;
    return id;
  }

  String get rootPrompt {
    final insPrompt = instructions['rootPrompt']?.toString().trim();
    if (insPrompt != null && insPrompt.isNotEmpty) return insPrompt;
    if (versions.isNotEmpty && versions.first.prompt.trim().isNotEmpty) {
      return versions.first.prompt.trim();
    }
    return prompt;
  }

  /// First readable line of the prompt (prefers root/original prompt when family-grouped
  /// and unwraps boilerplate calendar headers to show the actual Title/Hook).
  String get cleanFirstLineTitle {
    final source = (rootPrompt.trim().isNotEmpty ? rootPrompt : prompt).trim();
    final rawLines = source
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.replaceFirst(RegExp(r'^\s*(?:[#*\->•]+\s*)+'), '').trim())
        .where((l) => l.isNotEmpty)
        .toList();
    String picked = '';
    for (final line in rawLines) {
      if (RegExp(r'^Create a polished \d+-second (?:2D animated|AI) video matching this content calendar entry\.?$',
              caseSensitive: false)
          .hasMatch(line)) {
        continue;
      }
      picked = line
          .replaceFirst(RegExp(r'^(?:Title/Hook|Title|Hook)\s*:\s*', caseSensitive: false), '')
          .trim();
      if (picked.isNotEmpty) break;
    }
    if (picked.isEmpty && rawLines.isNotEmpty) {
      picked = rawLines.first;
    }
    final cleaned = picked.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isNotEmpty) return cleaned;
    final social = socialTitle?.trim() ?? '';
    return social.isNotEmpty ? social : 'AI Studio Video';
  }

  String get inputMode => (instructions['inputMode']?.toString().toLowerCase().trim() ?? 'script');

  String get aspectRatio => (instructions['aspectRatio']?.toString().trim() ?? '9:16');

  int? get durationSec =>
      instructions['durationMode']?.toString() == 'auto' ? null : (instructions['durationSec'] as num?)?.toInt();

  String get stylePreset => (instructions['style']?.toString().trim() ?? 'clean_white_orange');

  String? get customStyleName {
    final es = instructions['editingStyle'];
    return es is Map ? es['name']?.toString() : null;
  }

  String get voiceMode => (instructions['voiceMode']?.toString().trim() ?? 'ai_voice');

  String get voiceId => (instructions['voiceId']?.toString().trim() ?? 'auto');

  String get voiceStyle => (instructions['voiceStyle']?.toString().trim() ?? '');

  bool get enhanceMedia => instructions['enhanceMedia'] != false;

  String get renderMode {
    final rm = instructions['renderMode']?.toString().toLowerCase().trim();
    if (rm == 'normal' || rm == '2d' || rm == '3d') return rm!;
    return instructions['studioType']?.toString().toLowerCase().trim() == '3d' ? '3d' : '2d';
  }

  bool get denoiseVoice => instructions['denoiseVoice'] != false;

  bool get enhanceBeauty => instructions['enhanceBeauty'] != false;

  bool get stabilizeVideo => instructions['stabilizeVideo'] == true;

  bool get useBrandIdentity => instructions['useBrandIdentity'] != false;

  String get upscaleQuality =>
      instructions['upscaleQuality']?.toString().trim() == 'uhd_2k' ? 'uhd_2k' : 'hd_1080';

  bool get stabilizeVolume => instructions['stabilizeVolume'] != false;

  bool get useStockImages => instructions['useStockImages'] == true;

  bool get useBackgroundMusic => instructions['useBackgroundMusic'] == true;

  bool get useSoundEffects => instructions['useSoundEffects'] == true;

  bool get useVideoEffects => instructions['useVideoEffects'] == true;

  String? get speakingCharacterId => instructions['speakingCharacterId']?.toString();

  VideoAgentCharacter? get speakingCharacter {
    final raw = instructions['speakingCharacter'];
    if (raw is Map) {
      return VideoAgentCharacter.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }

  Set<String> get selectedSkillIds {
    final rawIds = instructions['skillIds'];
    if (rawIds is List) {
      return rawIds.map((e) => e.toString()).where((s) => s.isNotEmpty).toSet();
    }
    final rawSkills = instructions['selectedSkills'];
    if (rawSkills is List && rawSkills.isNotEmpty) {
      return rawSkills
          .whereType<Map>()
          .map((m) => m['slug']?.toString())
          .whereType<String>()
          .where((slug) => slug.isNotEmpty)
          .map((slug) => 'builtin:$slug')
          .toSet();
    }
    return const {'builtin:reel-caption-sync-engine', 'builtin:2d-animation'};
  }

  String get stageLabel {
    switch (status) {
      case 'QUEUED':
        return 'Pending';
      case 'PREPARING_SANDBOX':
        return 'Setting up private workspace';
      case 'PLANNING':
        return 'Planning storyboard';
      case 'GENERATING_SCENES':
        return 'Animating scenes';
      case 'RENDERING':
        return 'Rendering MP4';
      case 'UPLOADING':
        return 'Uploading video';
      case 'COMPLETED':
        return 'Ready to watch';
      case 'FAILED':
        return 'Failed';
      case 'CANCELLED':
        return 'Cancelled';
      default:
        return status;
    }
  }

  factory VideoRenderJob.fromJson(Map<String, dynamic> json) {
    final rawVersions = json['versions'];
    final parsedVersions = rawVersions is List
        ? rawVersions
            .whereType<Map>()
            .map((e) => VideoRenderVersion.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <VideoRenderVersion>[];
    final versionNum = (json['versionNumber'] as num?)?.toInt() ??
        (parsedVersions.isNotEmpty ? parsedVersions.length : (json['parentJobId'] != null ? 2 : 1));
    final versionTotal = (json['versionCount'] as num?)?.toInt() ??
        (parsedVersions.isNotEmpty
            ? parsedVersions.length
            : ((json['revisionCount'] as num?)?.toInt() ?? 0) + 1);
    final rawIns = json['instructions'] is Map
        ? Map<String, dynamic>.from(json['instructions'] as Map)
        : const <String, dynamic>{};
    final rawOutputs = json['captionEditorOutputs'] ?? rawIns['captionEditorOutputs'];
    final parsedOutputs = rawOutputs is Map
        ? CaptionEditorOutputs.fromJson(Map<String, dynamic>.from(rawOutputs))
        : null;
    return VideoRenderJob(
      id: json['id']?.toString() ?? '',
      provider: VideoAgentProvider.fromApi(json['provider']?.toString()),
      prompt: json['prompt']?.toString() ?? '',
      status: json['status']?.toString() ?? 'QUEUED',
      progressPercent: (json['progressPercent'] as num?)?.toInt() ?? 0,
      projectId: json['projectId']?.toString(),
      calendarPieceId: json['calendarPieceId']?.toString(),
      parentJobId: json['parentJobId']?.toString(),
      styleId: json['styleId']?.toString(),
      jobType: json['jobType']?.toString() ?? rawIns['jobType']?.toString(),
      captionEditorOutputs: parsedOutputs,
      instructions: rawIns,
      progressMessage: json['progressMessage']?.toString(),
      queuePosition: (json['queuePosition'] as num?)?.toInt(),
      aheadCount: (json['aheadCount'] as num?)?.toInt(),
      estimatedStartSec: (json['estimatedStartSec'] as num?)?.toInt(),
      estimatedTotalSec: (json['estimatedTotalSec'] as num?)?.toInt(),
      queueLabel: json['queueLabel']?.toString(),
      errorCode: json['errorCode']?.toString(),
      errorMessage: json['errorMessage']?.toString(),
      outputVideoUrl: json['outputVideoUrl']?.toString(),
      outputThumbnailUrl: json['outputThumbnailUrl']?.toString(),
      socialTitle: json['socialTitle']?.toString(),
      socialCaption: json['socialCaption']?.toString(),
      hasSourceBundle: json['hasSourceBundle'] == true,
      attemptCount: (json['attemptCount'] as num?)?.toInt() ?? 0,
      isRevisedOverride: json['isRevised'] is bool ? json['isRevised'] as bool : null,
      revisionCount: (json['revisionCount'] as num?)?.toInt() ?? 0,
      versionNumber: versionNum,
      versionCount: versionTotal,
      editSummary: json['editSummary']?.toString(),
      versions: parsedVersions,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      computeDurationMs: (json['computeDurationMs'] as num?)?.toInt(),
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
      queuedAt: DateTime.tryParse((json['queuedAt'] ?? json['createdAt'])?.toString() ?? ''),
      startedAt: DateTime.tryParse(json['startedAt']?.toString() ?? ''),
      completedAt: DateTime.tryParse(json['completedAt']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? ''),
    );
  }
}

class VideoSkillCategory {
  const VideoSkillCategory({required this.id, required this.label});
  final String id;
  final String label;

  factory VideoSkillCategory.fromJson(Map<String, dynamic> json) {
    return VideoSkillCategory(
      id: json['id']?.toString() ?? 'custom',
      label: json['label']?.toString() ?? 'Custom',
    );
  }
}

class VideoAgentSkill {
  const VideoAgentSkill({
    required this.id,
    required this.slug,
    required this.name,
    required this.category,
    required this.source,
    required this.isBase,
    required this.isCustom,
    required this.description,
    required this.instructionsMd,
    this.tags = const [],
  });

  final String id;
  final String slug;
  final String name;
  final String category;
  final String source;
  final bool isBase;
  final bool isCustom;
  final String description;
  final String instructionsMd;
  final List<String> tags;

  factory VideoAgentSkill.fromJson(Map<String, dynamic> json) {
    final rawTags = (json['tags'] as List?) ?? const [];
    return VideoAgentSkill(
      id: json['id']?.toString() ?? '',
      slug: json['slug']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      category: json['category']?.toString() ?? 'custom',
      source: json['source']?.toString() ?? 'built_in',
      isBase: json['isBase'] == true,
      isCustom: json['isCustom'] == true,
      description: json['description']?.toString() ?? '',
      instructionsMd: json['instructionsMd']?.toString() ?? '',
      tags: rawTags.map((e) => e.toString()).toList(),
    );
  }
}

class VideoSkillsCatalog {
  const VideoSkillsCatalog({required this.skills, required this.categories});
  final List<VideoAgentSkill> skills;
  final List<VideoSkillCategory> categories;

  factory VideoSkillsCatalog.fromJson(Map<String, dynamic> json) {
    final rawSkills = (json['skills'] as List?) ?? const [];
    final rawCats = (json['categories'] as List?) ?? const [];
    return VideoSkillsCatalog(
      skills: rawSkills
          .whereType<Map>()
          .map((e) => VideoAgentSkill.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      categories: rawCats
          .whereType<Map>()
          .map((e) => VideoSkillCategory.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class UploadedVideoAsset {
  const UploadedVideoAsset({
    required this.key,
    required this.url,
    required this.category,
    required this.filename,
    required this.mimeType,
    required this.sizeBytes,
  });

  final String key;
  final String url;
  final String category; // "video" | "image" | "audio"
  final String filename;
  final String mimeType;
  final int sizeBytes;

  Map<String, dynamic> toJson() => {
        'key': key,
        'url': url,
        'category': category,
        'filename': filename,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
      };

  factory UploadedVideoAsset.fromJson(Map<String, dynamic> json) {
    return UploadedVideoAsset(
      key: json['key']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      category: json['category']?.toString() ?? 'video',
      filename: json['filename']?.toString() ?? '',
      mimeType: json['mimeType']?.toString() ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
    );
  }
}

class VideoAgentEditingStyle {
  const VideoAgentEditingStyle({
    required this.id,
    required this.name,
    required this.guidelinesPrompt,
    this.description,
    this.colorGuidelines,
    this.renderMode = '2d',
    this.isOfficial = false,
    this.officialSlug,
    this.previewVideoUrl,
    this.previewThumbUrl,
    this.referenceAssets = const [],
    this.defaultSkillIds = const [],
    this.linkedCharacterId,
    this.useBrandIdentity = true,
    this.preferredAspectRatio,
    this.preferredDurationSec,
    this.preferredVoiceMode,
    this.preferredVoiceId,
    this.preferredVoiceStyle,
    this.upscaleQuality = 'hd_1080',
    this.enhanceMedia = true,
    this.denoiseVoice = true,
    this.enhanceBeauty = true,
    this.stabilizeVolume = true,
    this.stabilizeVideo = false,
    this.useStockImages = false,
    this.useBackgroundMusic = false,
    this.useSoundEffects = false,
    this.useVideoEffects = false,
    this.toolOverridesJson = const {},
    this.learnedNotesMd,
    this.usageCount = 0,
    this.isDefault = false,
    this.hasCapsule = false,
    this.lastUsedAt,
  });

  final String id;
  final String name;
  final String? description;
  final String guidelinesPrompt;
  final String? colorGuidelines;
  final String renderMode; // "normal" | "2d" | "3d"
  final bool isOfficial;
  final String? officialSlug;
  final String? previewVideoUrl;
  final String? previewThumbUrl;
  final List<UploadedVideoAsset> referenceAssets;
  final List<String> defaultSkillIds;
  final String? linkedCharacterId;
  final bool useBrandIdentity;
  final String? preferredAspectRatio;
  final int? preferredDurationSec;
  final String? preferredVoiceMode;
  final String? preferredVoiceId;
  final String? preferredVoiceStyle;
  final String upscaleQuality;
  final bool enhanceMedia;
  final bool denoiseVoice;
  final bool enhanceBeauty;
  final bool stabilizeVolume;
  final bool stabilizeVideo;
  final bool useStockImages;
  final bool useBackgroundMusic;
  final bool useSoundEffects;
  final bool useVideoEffects;
  final Map<String, dynamic> toolOverridesJson;
  final String? learnedNotesMd;
  final int usageCount;
  final bool isDefault;
  final bool hasCapsule;
  final DateTime? lastUsedAt;

  int get referenceVideoCount => referenceAssets.where((a) => a.category == 'video').length;

  String get renderModeLabel {
    switch (renderMode.toLowerCase()) {
      case 'normal':
        return 'Normal';
      case '3d':
        return '3D';
      default:
        return '2D';
    }
  }

  VideoAgentEditingStyle copyWith({
    bool? isDefault,
    bool? hasCapsule,
    String? previewVideoUrl,
    String? previewThumbUrl,
  }) {
    return VideoAgentEditingStyle(
      id: id,
      name: name,
      description: description,
      guidelinesPrompt: guidelinesPrompt,
      colorGuidelines: colorGuidelines,
      renderMode: renderMode,
      isOfficial: isOfficial,
      officialSlug: officialSlug,
      previewVideoUrl: previewVideoUrl ?? this.previewVideoUrl,
      previewThumbUrl: previewThumbUrl ?? this.previewThumbUrl,
      referenceAssets: referenceAssets,
      defaultSkillIds: defaultSkillIds,
      linkedCharacterId: linkedCharacterId,
      useBrandIdentity: useBrandIdentity,
      preferredAspectRatio: preferredAspectRatio,
      preferredDurationSec: preferredDurationSec,
      preferredVoiceMode: preferredVoiceMode,
      preferredVoiceId: preferredVoiceId,
      preferredVoiceStyle: preferredVoiceStyle,
      upscaleQuality: upscaleQuality,
      enhanceMedia: enhanceMedia,
      denoiseVoice: denoiseVoice,
      enhanceBeauty: enhanceBeauty,
      stabilizeVolume: stabilizeVolume,
      stabilizeVideo: stabilizeVideo,
      useStockImages: useStockImages,
      useBackgroundMusic: useBackgroundMusic,
      useSoundEffects: useSoundEffects,
      useVideoEffects: useVideoEffects,
      toolOverridesJson: toolOverridesJson,
      learnedNotesMd: learnedNotesMd,
      usageCount: usageCount,
      isDefault: isDefault ?? this.isDefault,
      hasCapsule: hasCapsule ?? this.hasCapsule,
      lastUsedAt: lastUsedAt,
    );
  }

  factory VideoAgentEditingStyle.fromJson(Map<String, dynamic> json) {
    final rawRefs = (json['referenceAssets'] as List?) ?? const [];
    final rawSkills = (json['defaultSkillIds'] as List?) ?? const [];
    final rawToolOverrides = json['toolOverridesJson'];
    return VideoAgentEditingStyle(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString(),
      guidelinesPrompt: json['guidelinesPrompt']?.toString() ?? '',
      colorGuidelines: json['colorGuidelines']?.toString(),
      renderMode: json['renderMode']?.toString() ?? '2d',
      isOfficial: json['isOfficial'] == true,
      officialSlug: json['officialSlug']?.toString(),
      previewVideoUrl: json['previewVideoUrl']?.toString(),
      previewThumbUrl: json['previewThumbUrl']?.toString(),
      referenceAssets: rawRefs
          .whereType<Map>()
          .map((e) => UploadedVideoAsset.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      defaultSkillIds: rawSkills.map((e) => e.toString()).toList(),
      linkedCharacterId: json['linkedCharacterId']?.toString(),
      useBrandIdentity: json['useBrandIdentity'] != false,
      preferredAspectRatio: json['preferredAspectRatio']?.toString(),
      preferredDurationSec: (json['preferredDurationSec'] as num?)?.toInt(),
      preferredVoiceMode: json['preferredVoiceMode']?.toString(),
      preferredVoiceId: json['preferredVoiceId']?.toString(),
      preferredVoiceStyle: json['preferredVoiceStyle']?.toString(),
      upscaleQuality: json['upscaleQuality']?.toString() ?? 'hd_1080',
      enhanceMedia: json['enhanceMedia'] != false,
      denoiseVoice: json['denoiseVoice'] != false,
      enhanceBeauty: json['enhanceBeauty'] != false,
      stabilizeVolume: json['stabilizeVolume'] != false,
      stabilizeVideo: json['stabilizeVideo'] == true,
      useStockImages: json['useStockImages'] == true,
      useBackgroundMusic: json['useBackgroundMusic'] == true,
      useSoundEffects: json['useSoundEffects'] == true,
      useVideoEffects: json['useVideoEffects'] == true,
      toolOverridesJson: rawToolOverrides is Map
          ? Map<String, dynamic>.from(rawToolOverrides)
          : const {},
      learnedNotesMd: json['learnedNotesMd']?.toString(),
      usageCount: (json['usageCount'] as num?)?.toInt() ?? 0,
      isDefault: json['isDefault'] == true,
      hasCapsule: json['hasCapsule'] == true,
      lastUsedAt: DateTime.tryParse(json['lastUsedAt']?.toString() ?? ''),
    );
  }
}

class ConnectedSocialChannel {
  const ConnectedSocialChannel({
    required this.id,
    required this.platform,
    required this.accountName,
    this.username,
    this.reauthRequired = false,
    this.eligibleFor = const {'text': true, 'carousel': true, 'video': true},
    this.reasons = const {},
  });

  final String id;
  final String platform;
  final String accountName;
  final String? username;
  final bool reauthRequired;
  final Map<String, bool> eligibleFor;
  final Map<String, String?> reasons;

  bool supportsKind(String kind) {
    if (reauthRequired) return false;
    final key = kind.toLowerCase();
    if (eligibleFor.containsKey(key)) return eligibleFor[key] == true;
    final p = platform.toLowerCase();
    if (p == 'instagram') return key != 'text';
    if (p == 'youtube') return key == 'video';
    return true;
  }

  String? ineligibilityReason(String kind) {
    if (reauthRequired) return 'Reconnect account required.';
    final key = kind.toLowerCase();
    if (reasons.containsKey(key) && reasons[key] != null) return reasons[key];
    final p = platform.toLowerCase();
    if (p == 'instagram' && key == 'text') {
      return 'Instagram API requires media and cannot publish text-only posts.';
    }
    if (p == 'youtube' && key != 'video') {
      return 'YouTube Community text/carousel posts API is unavailable.';
    }
    return null;
  }

  String get platformTitle {
    switch (platform.toLowerCase()) {
      case 'instagram':
        return 'Instagram';
      case 'youtube':
        return 'YouTube';
      case 'facebook':
        return 'Facebook';
      case 'linkedin':
        return 'LinkedIn';
      default:
        return platform;
    }
  }

  factory ConnectedSocialChannel.fromJson(Map<String, dynamic> json) {
    final rawElig = json['eligibleFor'];
    final elig = <String, bool>{'text': true, 'carousel': true, 'video': true};
    if (rawElig is Map) {
      for (final e in rawElig.entries) {
        elig[e.key.toString()] = e.value == true;
      }
    }
    final rawReasons = json['reasons'];
    final reasonsMap = <String, String?>{};
    if (rawReasons is Map) {
      for (final e in rawReasons.entries) {
        reasonsMap[e.key.toString()] = e.value?.toString();
      }
    }
    return ConnectedSocialChannel(
      id: json['id']?.toString() ?? '',
      platform: json['platform']?.toString() ?? '',
      accountName: json['accountName']?.toString() ?? '',
      username: json['username']?.toString(),
      reauthRequired: json['reauthRequired'] == true,
      eligibleFor: elig,
      reasons: reasonsMap,
    );
  }
}

class VideoCalendarAutomation {
  const VideoCalendarAutomation({
    required this.id,
    required this.calendarId,
    required this.calendarPieceId,
    this.projectId,
    this.enabled = true,
    this.contentType = 'video',
    this.priorityOrder = 3,
    this.provider,
    this.styleId,
    this.carouselTemplateId,
    this.productionConfig = const {},
    this.skillIds = const [],
    this.voiceMode = 'ai_voice',
    this.voiceId = 'auto',
    this.aspectRatio = '9:16',
    this.durationSec = 60,
    this.postingTime = '18:00',
    this.timezone = 'UTC',
    this.leadMinutes = 0,
    this.targetPlatforms = const [],
    this.socialAccountIds = const {},
    this.delayedPolicy = 'notify_hold',
    this.scheduledPostAt,
    this.intendedPostAt,
    this.actualPublishedAt,
    this.triggerAt,
    this.status = 'SCHEDULED',
    this.generationStatus = 'Pending',
    this.publishingStatus = 'Not Scheduled',
    this.generationRetryCount = 0,
    this.renderJobId,
    this.socialPostId,
    this.lastError,
    this.updatedAt,
  });

  final String id;
  final String calendarId;
  final String calendarPieceId;
  final String? projectId;
  final bool enabled;
  final String contentType;
  final int priorityOrder;
  final VideoAgentProvider? provider;
  final String? styleId;
  final String? carouselTemplateId;
  final Map<String, dynamic> productionConfig;
  final List<String> skillIds;
  final String voiceMode;
  final String voiceId;
  final String aspectRatio;
  final int durationSec;
  final String postingTime;
  final String timezone;
  final int leadMinutes;
  final List<String> targetPlatforms;
  final Map<String, String> socialAccountIds;
  final String delayedPolicy;
  final DateTime? scheduledPostAt;
  final DateTime? intendedPostAt;
  final DateTime? actualPublishedAt;
  final DateTime? triggerAt;
  final String status;
  final String generationStatus;
  final String publishingStatus;
  final int generationRetryCount;
  final String? renderJobId;
  final String? socialPostId;
  final String? lastError;
  final DateTime? updatedAt;

  bool get isQuotaPaused => status == 'PAUSED_QUOTA' || status == 'QUOTA_PAUSED' || status == 'PAUSED_ACCOUNT';
  bool get isRendering => status == 'RENDERING' || status == 'PRODUCING';
  bool get isPosted => status == 'POSTED';
  bool get isDelayed => status == 'DELAYED' || status == 'READY_DELAYED_APPROVAL';
  bool get isReadyDelayedApproval => status == 'READY_DELAYED_APPROVAL';
  bool get isScheduledPost => status == 'READY_TO_POST' || status == 'POST_SCHEDULED' || status == 'VIDEO_READY';
  bool get isSkipped => status == 'SKIPPED';
  bool get isFailed => status == 'FAILED' || isSkipped || isQuotaPaused;

  VideoCalendarAutomation copyWith({
    bool? enabled,
    String? status,
    String? generationStatus,
    String? publishingStatus,
    String? lastError,
    bool clearLastError = false,
    DateTime? actualPublishedAt,
    DateTime? updatedAt,
  }) {
    return VideoCalendarAutomation(
      id: id,
      calendarId: calendarId,
      calendarPieceId: calendarPieceId,
      projectId: projectId,
      enabled: enabled ?? this.enabled,
      contentType: contentType,
      priorityOrder: priorityOrder,
      provider: provider,
      styleId: styleId,
      carouselTemplateId: carouselTemplateId,
      productionConfig: productionConfig,
      skillIds: skillIds,
      voiceMode: voiceMode,
      voiceId: voiceId,
      aspectRatio: aspectRatio,
      durationSec: durationSec,
      postingTime: postingTime,
      timezone: timezone,
      leadMinutes: leadMinutes,
      targetPlatforms: targetPlatforms,
      socialAccountIds: socialAccountIds,
      delayedPolicy: delayedPolicy,
      scheduledPostAt: scheduledPostAt,
      intendedPostAt: intendedPostAt,
      actualPublishedAt: actualPublishedAt ?? this.actualPublishedAt,
      triggerAt: triggerAt,
      status: status ?? this.status,
      generationStatus: generationStatus ?? this.generationStatus,
      publishingStatus: publishingStatus ?? this.publishingStatus,
      generationRetryCount: generationRetryCount,
      renderJobId: renderJobId,
      socialPostId: socialPostId,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  String get contentLabel {
    switch (contentType) {
      case 'text':
        return 'Text';
      case 'carousel':
        return 'Carousel';
      default:
        return 'Video';
    }
  }

  String get shortStatusLabel {
    switch (status) {
      case 'SCHEDULED':
        return '$contentLabel · $postingTime';
      case 'PRODUCING':
        return 'Preparing $contentLabel';
      case 'RENDERING':
        return 'Rendering Video';
      case 'VIDEO_READY':
      case 'READY_TO_POST':
      case 'POST_SCHEDULED':
        return 'Ready · $postingTime';
      case 'READY_DELAYED_APPROVAL':
        return 'Ready (Delayed)';
      case 'DELAYED':
        return 'Delayed';
      case 'POSTED':
        return 'Auto-Posted';
      case 'PARTIAL_POSTED':
        return 'Partial Post';
      case 'PAUSED_QUOTA':
      case 'QUOTA_PAUSED':
        return 'Quota Paused';
      case 'PAUSED_ACCOUNT':
        return 'Account Paused';
      case 'SKIPPED':
        return 'Skipped (3 tries)';
      case 'FAILED':
        return 'Failed';
      case 'DISABLED':
        return 'Off';
      default:
        return status;
    }
  }

  factory VideoCalendarAutomation.fromJson(Map<String, dynamic> json) {
    final rawSkills = (json['skillIds'] as List?) ?? const [];
    final rawPlatforms = (json['targetPlatforms'] as List?) ?? const [];
    final rawAcctMap = json['socialAccountIds'];
    final acctMap = <String, String>{};
    if (rawAcctMap is Map) {
      for (final entry in rawAcctMap.entries) {
        acctMap[entry.key.toString()] = entry.value.toString();
      }
    }
    return VideoCalendarAutomation(
      id: json['id']?.toString() ?? '',
      calendarId: json['calendarId']?.toString() ?? '',
      calendarPieceId: json['calendarPieceId']?.toString() ?? '',
      projectId: json['projectId']?.toString(),
      enabled: json['enabled'] != false,
      contentType: json['contentType']?.toString() ?? 'video',
      priorityOrder: (json['priorityOrder'] as num?)?.toInt() ?? 3,
      provider: json['provider'] != null ? VideoAgentProvider.fromApi(json['provider'].toString()) : null,
      styleId: json['styleId']?.toString(),
      carouselTemplateId: json['carouselTemplateId']?.toString(),
      productionConfig: json['productionConfig'] is Map
          ? Map<String, dynamic>.from(json['productionConfig'] as Map)
          : const {},
      skillIds: rawSkills.map((e) => e.toString()).toList(),
      voiceMode: json['voiceMode']?.toString() ?? 'ai_voice',
      voiceId: json['voiceId']?.toString() ?? 'auto',
      aspectRatio: json['aspectRatio']?.toString() ?? '9:16',
      durationSec: (json['durationSec'] as num?)?.toInt() ?? 60,
      postingTime: json['postingTime']?.toString() ?? '18:00',
      timezone: json['timezone']?.toString() ?? 'UTC',
      leadMinutes: (json['leadMinutes'] as num?)?.toInt() ?? 0,
      targetPlatforms: rawPlatforms.map((e) => e.toString()).toList(),
      socialAccountIds: acctMap,
      delayedPolicy: json['delayedPolicy']?.toString() ?? 'notify_hold',
      scheduledPostAt: DateTime.tryParse(json['scheduledPostAt']?.toString() ?? ''),
      intendedPostAt: DateTime.tryParse(json['intendedPostAt']?.toString() ?? ''),
      actualPublishedAt: DateTime.tryParse(json['actualPublishedAt']?.toString() ?? ''),
      triggerAt: DateTime.tryParse(json['triggerAt']?.toString() ?? ''),
      status: json['status']?.toString() ?? 'SCHEDULED',
      generationStatus: json['generationStatus']?.toString() ?? 'Pending',
      publishingStatus: json['publishingStatus']?.toString() ?? 'Not Scheduled',
      generationRetryCount: (json['generationRetryCount'] as num?)?.toInt() ?? 0,
      renderJobId: json['renderJobId']?.toString(),
      socialPostId: json['socialPostId']?.toString(),
      lastError: json['lastError']?.toString(),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? ''),
    );
  }
}

class CalendarAutomationOverview {
  const CalendarAutomationOverview({
    required this.calendarId,
    this.projectId,
    this.defaultTimezone = 'UTC',
    this.automations = const [],
    this.connectedAccounts = const [],
  });

  final String calendarId;
  final String? projectId;
  final String defaultTimezone;
  final List<VideoCalendarAutomation> automations;
  final List<ConnectedSocialChannel> connectedAccounts;

  Map<String, VideoCalendarAutomation> get byPieceId => {
        for (final item in automations) item.calendarPieceId: item,
      };

  factory CalendarAutomationOverview.fromJson(Map<String, dynamic> json) {
    final rawAuto = (json['automations'] as List?) ?? const [];
    final rawAccts = (json['connectedAccounts'] as List?) ?? const [];
    return CalendarAutomationOverview(
      calendarId: json['calendarId']?.toString() ?? '',
      projectId: json['projectId']?.toString(),
      defaultTimezone: json['defaultTimezone']?.toString() ?? 'UTC',
      automations: rawAuto
          .whereType<Map>()
          .map((e) => VideoCalendarAutomation.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      connectedAccounts: rawAccts
          .whereType<Map>()
          .map((e) => ConnectedSocialChannel.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class VideoAgentCharacter {
  const VideoAgentCharacter({
    required this.id,
    this.projectId = '',
    required this.name,
    required this.descriptionPrompt,
    this.visualSpecJson = const {},
    this.characterCode,
    this.generatedByProvider,
    this.previewImageKey,
    this.previewImageUrl,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String projectId;
  final String name;
  final String descriptionPrompt;
  final Map<String, dynamic> visualSpecJson;
  final String? characterCode;
  final String? generatedByProvider;
  final String? previewImageKey;
  final String? previewImageUrl;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get hasSavedCode => (characterCode?.trim().isNotEmpty ?? false);

  factory VideoAgentCharacter.fromJson(Map<String, dynamic> json) {
    final rawSpec = json['visualSpecJson'];
    return VideoAgentCharacter(
      id: json['id']?.toString() ?? '',
      projectId: json['projectId']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Character',
      descriptionPrompt: json['descriptionPrompt']?.toString() ?? '',
      visualSpecJson: rawSpec is Map ? Map<String, dynamic>.from(rawSpec) : const {},
      characterCode: json['characterCode']?.toString(),
      generatedByProvider: json['generatedByProvider']?.toString(),
      previewImageKey: json['previewImageKey']?.toString(),
      previewImageUrl: json['previewImageUrl']?.toString(),
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? ''),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'projectId': projectId,
        'name': name,
        'descriptionPrompt': descriptionPrompt,
        'visualSpecJson': visualSpecJson,
        'characterCode': characterCode,
        'generatedByProvider': generatedByProvider,
        'previewImageKey': previewImageKey,
        'previewImageUrl': previewImageUrl,
      };
}

class CharacterGenerationSession {
  const CharacterGenerationSession({
    required this.id,
    this.projectId = '',
    required this.provider,
    this.providerLabel,
    this.existingCharacterId,
    required this.descriptionPrompt,
    required this.status,
    this.progressMessage,
    this.suggestedName,
    this.visualSpecJson = const {},
    this.characterCode,
    this.previewImageKey,
    this.previewImageUrl,
    this.errorMessage,
  });

  final String id;
  final String projectId;
  final String provider;
  final String? providerLabel;
  final String? existingCharacterId;
  final String descriptionPrompt;
  final String status;
  final String? progressMessage;
  final String? suggestedName;
  final Map<String, dynamic> visualSpecJson;
  final String? characterCode;
  final String? previewImageKey;
  final String? previewImageUrl;
  final String? errorMessage;

  bool get isTerminal => status == 'ready' || status == 'failed';
  bool get isReady => status == 'ready';
  bool get isFailed => status == 'failed';

  factory CharacterGenerationSession.fromJson(Map<String, dynamic> json) {
    final rawSpec = json['visualSpecJson'];
    return CharacterGenerationSession(
      id: (json['sessionId'] ?? json['id'])?.toString() ?? '',
      projectId: json['projectId']?.toString() ?? '',
      provider: json['provider']?.toString() ?? 'ANTIGRAVITY',
      providerLabel: json['providerLabel']?.toString(),
      existingCharacterId: json['existingCharacterId']?.toString(),
      descriptionPrompt: json['descriptionPrompt']?.toString() ?? '',
      status: json['status']?.toString() ?? 'queued',
      progressMessage: json['progressMessage']?.toString(),
      suggestedName: json['suggestedName']?.toString(),
      visualSpecJson: rawSpec is Map ? Map<String, dynamic>.from(rawSpec) : const {},
      characterCode: json['characterCode']?.toString(),
      previewImageKey: json['previewImageKey']?.toString(),
      previewImageUrl: json['previewImageUrl']?.toString(),
      errorMessage: json['errorMessage']?.toString(),
    );
  }
}
