import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

class VideoAgentVoiceOption {
  const VideoAgentVoiceOption({required this.id, required this.label, required this.isGemini});
  final String id;
  final String label;
  final bool isGemini;
}

const kVideoAgentVoices = <VideoAgentVoiceOption>[
  VideoAgentVoiceOption(id: 'gemini_kore', label: 'Gemini · Kore (Confident)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_puck', label: 'Gemini · Puck (Upbeat)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_charon', label: 'Gemini · Charon (Deep Studio)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_aoede', label: 'Gemini · Aoede (Storyteller)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_fenrir', label: 'Gemini · Fenrir (High Energy)', isGemini: true),
  VideoAgentVoiceOption(id: 'gemini_sulafat', label: 'Gemini · Sulafat (Warm)', isGemini: true),
  VideoAgentVoiceOption(id: 'ryan', label: 'Ryan (Local Fast Male)', isGemini: false),
  VideoAgentVoiceOption(id: 'amy', label: 'Amy (Local Fast Female)', isGemini: false),
  VideoAgentVoiceOption(id: 'lessac', label: 'Lessac (Local Narration)', isGemini: false),
  VideoAgentVoiceOption(id: 'rohan', label: 'Rohan (Local Hindi / IN)', isGemini: false),
];

final kAllowedVideoVoiceIds = {for (final v in kVideoAgentVoices) v.id};

enum VideoAgentProvider {
  claudeCode('CLAUDE_CODE', 'Claude Code', 'Sign in with your Anthropic / Claude account'),
  antigravity('ANTIGRAVITY', 'Google Antigravity', 'Sign in with your Google account'),
  devin('DEVIN', 'Devin', 'Sign in with your Devin account');

  const VideoAgentProvider(this.apiValue, this.displayName, this.subtitle);
  final String apiValue;
  final String displayName;
  final String subtitle;

  String get shortLabel => switch (this) {
        VideoAgentProvider.claudeCode => 'Claude',
        VideoAgentProvider.antigravity => 'Antigravity',
        VideoAgentProvider.devin => 'Devin',
      };

  Color get accentColor => switch (this) {
        VideoAgentProvider.claudeCode => const Color(0xFFD97757),
        VideoAgentProvider.antigravity => AppTheme.primary,
        VideoAgentProvider.devin => const Color(0xFF10B981),
      };

  IconData get icon => switch (this) {
        VideoAgentProvider.claudeCode => Icons.terminal_rounded,
        VideoAgentProvider.antigravity => Icons.rocket_launch_rounded,
        VideoAgentProvider.devin => Icons.memory_rounded,
      };

  static VideoAgentProvider fromApi(String? raw) {
    final upper = (raw ?? '').trim().toUpperCase().replaceAll('-', '_');
    if (upper == 'ANTIGRAVITY' || upper == 'AGY') return VideoAgentProvider.antigravity;
    if (upper == 'DEVIN' || upper == 'COGNITION' || upper == 'DEVIN_CLI') return VideoAgentProvider.devin;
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
    this.projectId,
    this.parentJobId,
    this.progressMessage,
    this.errorCode,
    this.errorMessage,
    this.outputVideoUrl,
    this.outputThumbnailUrl,
    this.socialTitle,
    this.socialCaption,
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
  final String? projectId;
  final String? parentJobId;
  final String? progressMessage;
  final String? errorCode;
  final String? errorMessage;
  final String? outputVideoUrl;
  final String? outputThumbnailUrl;
  final String? socialTitle;
  final String? socialCaption;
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

  VideoRenderJob copyWith({
    VideoAgentProvider? provider,
    String? prompt,
    String? status,
    int? progressPercent,
    String? projectId,
    String? parentJobId,
    String? progressMessage,
    bool clearProgressMessage = false,
    String? errorCode,
    String? errorMessage,
    bool clearError = false,
    String? outputVideoUrl,
    String? outputThumbnailUrl,
    String? socialTitle,
    String? socialCaption,
    bool? hasSourceBundle,
    int? durationMs,
    int? computeDurationMs,
    int? fileSizeBytes,
    DateTime? queuedAt,
    DateTime? completedAt,
  }) {
    return VideoRenderJob(
      id: id,
      provider: provider ?? this.provider,
      prompt: prompt ?? this.prompt,
      status: status ?? this.status,
      progressPercent: progressPercent ?? this.progressPercent,
      projectId: projectId ?? this.projectId,
      parentJobId: parentJobId ?? this.parentJobId,
      progressMessage: clearProgressMessage ? null : (progressMessage ?? this.progressMessage),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      outputVideoUrl: outputVideoUrl ?? this.outputVideoUrl,
      outputThumbnailUrl: outputThumbnailUrl ?? this.outputThumbnailUrl,
      socialTitle: socialTitle ?? this.socialTitle,
      socialCaption: socialCaption ?? this.socialCaption,
      hasSourceBundle: hasSourceBundle ?? this.hasSourceBundle,
      durationMs: durationMs ?? this.durationMs,
      computeDurationMs: computeDurationMs ?? this.computeDurationMs,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      queuedAt: queuedAt ?? this.queuedAt,
      completedAt: completedAt ?? this.completedAt,
    );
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
      projectId: json['projectId']?.toString(),
      parentJobId: json['parentJobId']?.toString(),
      progressMessage: json['progressMessage']?.toString(),
      errorCode: json['errorCode']?.toString(),
      errorMessage: json['errorMessage']?.toString(),
      outputVideoUrl: json['outputVideoUrl']?.toString(),
      outputThumbnailUrl: json['outputThumbnailUrl']?.toString(),
      socialTitle: json['socialTitle']?.toString(),
      socialCaption: json['socialCaption']?.toString(),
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
    this.skillIds = const [],
    this.voiceMode = 'ai_voice',
    this.voiceId = 'ryan',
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
  bool get isFailed => status == 'FAILED' || isQuotaPaused;

  VideoCalendarAutomation copyWith({
    bool? enabled,
    String? status,
    String? generationStatus,
    String? publishingStatus,
    String? lastError,
    bool clearLastError = false,
    DateTime? actualPublishedAt,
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
      updatedAt: updatedAt,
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
      skillIds: rawSkills.map((e) => e.toString()).toList(),
      voiceMode: json['voiceMode']?.toString() ?? 'ai_voice',
      voiceId: json['voiceId']?.toString() ?? 'ryan',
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
