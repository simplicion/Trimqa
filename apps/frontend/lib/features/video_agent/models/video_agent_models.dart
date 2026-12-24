enum VideoAgentProvider {
  claudeCode('CLAUDE_CODE', 'Claude Code', 'Sign in with your Anthropic / Claude account'),
  antigravity('ANTIGRAVITY', 'Google Antigravity', 'Sign in with your Google account');

  const VideoAgentProvider(this.apiValue, this.displayName, this.subtitle);
  final String apiValue;
  final String displayName;
  final String subtitle;

  static VideoAgentProvider fromApi(String? raw) {
    final upper = (raw ?? '').trim().toUpperCase().replaceAll('-', '_');
    if (upper == 'ANTIGRAVITY' || upper == 'AGY') return VideoAgentProvider.antigravity;
    return VideoAgentProvider.claudeCode;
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
  });

  final String sessionId;
  final VideoAgentProvider provider;
  final String authUrl;
  final String instructions;
  final DateTime expiresAt;

  factory VideoAgentAuthSession.fromJson(Map<String, dynamic> json) {
    return VideoAgentAuthSession(
      sessionId: json['sessionId']?.toString() ?? '',
      provider: VideoAgentProvider.fromApi(json['provider']?.toString()),
      authUrl: json['authUrl']?.toString() ?? '',
      instructions: json['instructions']?.toString() ?? '',
      expiresAt: DateTime.tryParse(json['expiresAt']?.toString() ?? '') ??
          DateTime.now().add(const Duration(minutes: 15)),
    );
  }
}

class VideoRenderJob {
  const VideoRenderJob({
    required this.id,
    required this.provider,
    required this.prompt,
    required this.status,
    required this.progressPercent,
    this.parentJobId,
    this.progressMessage,
    this.errorCode,
    this.errorMessage,
    this.outputVideoUrl,
    this.outputThumbnailUrl,
    this.hasSourceBundle = false,
    this.durationMs,
    this.computeDurationMs,
    this.fileSizeBytes,
    this.queuedAt,
    this.completedAt,
  });

  final String id;
  final VideoAgentProvider provider;
  final String prompt;
  final String status;
  final int progressPercent;
  final String? parentJobId;
  final String? progressMessage;
  final String? errorCode;
  final String? errorMessage;
  final String? outputVideoUrl;
  final String? outputThumbnailUrl;
  final bool hasSourceBundle;
  final int? durationMs;
  final int? computeDurationMs;
  final int? fileSizeBytes;
  final DateTime? queuedAt;
  final DateTime? completedAt;

  bool get isCompleted => status == 'COMPLETED';
  bool get isFailed => status == 'FAILED';
  bool get isCancelled => status == 'CANCELLED';
  bool get isActive => !isCompleted && !isFailed && !isCancelled;
  bool get isQuotaExhausted => errorCode == 'AGENT_QUOTA_REACHED';
  bool get canContinue => isFailed || isCancelled;

  String get stageLabel {
    switch (status) {
      case 'QUEUED':
        return 'Queued';
      case 'PREPARING_SANDBOX':
        return 'Setting up private workspace';
      case 'PLANNING':
        return 'Planning storyboard';
      case 'GENERATING_SCENES':
        return 'Animating 2D scenes';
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
    return VideoRenderJob(
      id: json['id']?.toString() ?? '',
      provider: VideoAgentProvider.fromApi(json['provider']?.toString()),
      prompt: json['prompt']?.toString() ?? '',
      status: json['status']?.toString() ?? 'QUEUED',
      progressPercent: (json['progressPercent'] as num?)?.toInt() ?? 0,
      parentJobId: json['parentJobId']?.toString(),
      progressMessage: json['progressMessage']?.toString(),
      errorCode: json['errorCode']?.toString(),
      errorMessage: json['errorMessage']?.toString(),
      outputVideoUrl: json['outputVideoUrl']?.toString(),
      outputThumbnailUrl: json['outputThumbnailUrl']?.toString(),
      hasSourceBundle: json['hasSourceBundle'] == true,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      computeDurationMs: (json['computeDurationMs'] as num?)?.toInt(),
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
      queuedAt: DateTime.tryParse(json['queuedAt']?.toString() ?? ''),
      completedAt: DateTime.tryParse(json['completedAt']?.toString() ?? ''),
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
    this.referenceAssets = const [],
    this.defaultSkillIds = const [],
    this.preferredAspectRatio,
    this.preferredVoiceMode,
    this.preferredVoiceId,
    this.learnedNotesMd,
    this.usageCount = 0,
    this.isDefault = false,
    this.lastUsedAt,
  });

  final String id;
  final String name;
  final String? description;
  final String guidelinesPrompt;
  final List<UploadedVideoAsset> referenceAssets;
  final List<String> defaultSkillIds;
  final String? preferredAspectRatio;
  final String? preferredVoiceMode;
  final String? preferredVoiceId;
  final String? learnedNotesMd;
  final int usageCount;
  final bool isDefault;
  final DateTime? lastUsedAt;

  int get referenceVideoCount => referenceAssets.where((a) => a.category == 'video').length;

  factory VideoAgentEditingStyle.fromJson(Map<String, dynamic> json) {
    final rawRefs = (json['referenceAssets'] as List?) ?? const [];
    final rawSkills = (json['defaultSkillIds'] as List?) ?? const [];
    return VideoAgentEditingStyle(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString(),
      guidelinesPrompt: json['guidelinesPrompt']?.toString() ?? '',
      referenceAssets: rawRefs
          .whereType<Map>()
          .map((e) => UploadedVideoAsset.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      defaultSkillIds: rawSkills.map((e) => e.toString()).toList(),
      preferredAspectRatio: json['preferredAspectRatio']?.toString(),
      preferredVoiceMode: json['preferredVoiceMode']?.toString(),
      preferredVoiceId: json['preferredVoiceId']?.toString(),
      learnedNotesMd: json['learnedNotesMd']?.toString(),
      usageCount: (json['usageCount'] as num?)?.toInt() ?? 0,
      isDefault: json['isDefault'] == true,
      lastUsedAt: DateTime.tryParse(json['lastUsedAt']?.toString() ?? ''),
    );
  }
}
