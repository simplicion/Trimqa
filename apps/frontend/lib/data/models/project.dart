import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import 'brand_voice.dart';
import 'content_calendar.dart';
import 'creator_billing.dart';
import 'inbox.dart';
import 'social_account.dart';
import 'social_post.dart';

enum ProjectStatus {
  inProgress('in_progress', 'In progress'),
  inReview('in_review', 'In review'),
  paused('paused', 'Paused'),
  completed('completed', 'Completed'),
  unknown('unknown', 'Unknown');

  const ProjectStatus(this.id, this.label);
  final String id;
  final String label;
  
  Color get color {
    switch (this) {
      case ProjectStatus.inProgress: return AppTheme.accent;
      case ProjectStatus.inReview: return AppTheme.warning;
      case ProjectStatus.paused: return AppTheme.textMuted;
      case ProjectStatus.completed: return AppTheme.success;
      case ProjectStatus.unknown: return AppTheme.textMuted;
    }
  }


  static const editable = [inProgress, paused, completed];
  static const listFilters = [inProgress, paused, completed];

  static ProjectStatus parse(Object? raw) =>
      ProjectStatus.values.firstWhere((s) => s.id == raw, orElse: () => ProjectStatus.unknown);
}

/// Services a project can include (create wizard step 2).
const socialServiceOptions = <String, String>{
  'content_calendar': 'Content calendar',
  'short_form_video': 'Short-form video',
  'static_posts': 'Static posts',
  'publishing': 'Publishing',
  'inbox': 'Inbox management',
  'analytics': 'Analytics',
};

const timezoneOptions = [
  'UTC',
  'America/New_York',
  'America/Los_Angeles',
  'Europe/London',
  'Asia/Kolkata',
  'Australia/Sydney',
];

class ProjectMetrics {
  const ProjectMetrics({
    this.scheduledPosts = 0,
    this.publishedPosts = 0,
    this.totalPosts = 0,
  });

  final int scheduledPosts;
  final int publishedPosts;
  final int totalPosts;

  factory ProjectMetrics.fromJson(Json j) => ProjectMetrics(
        scheduledPosts: jInt(j['scheduledPosts']) ?? 0,
        publishedPosts: jInt(j['publishedPosts']) ?? 0,
        totalPosts: jInt(j['totalPosts']) ?? 0,
      );
}

class ProjectSettings {
  const ProjectSettings({
    this.approvalRequired = false,
    this.defaultTimezone = 'UTC',
    this.storageRetentionDays = 30,
    this.defaultReviewerId,
    this.projectSetupCompleted,
    this.setupStep = 2,
  });

  final bool approvalRequired;
  final String defaultTimezone;
  final int storageRetentionDays;
  final String? defaultReviewerId;
  /// `false` while Steps 2–3 of project onboarding are still pending; `null` on legacy projects.
  final bool? projectSetupCompleted;
  final int setupStep;

  factory ProjectSettings.fromJson(Json j) => ProjectSettings(
        approvalRequired: jBool(j['approvalRequired'], false),
        defaultTimezone: jStr(j['defaultTimezone']) ?? 'UTC',
        storageRetentionDays: jInt(j['storageRetentionDays']) ?? 30,
        defaultReviewerId: jStr(j['defaultReviewerId']),
        projectSetupCompleted:
            j['projectSetupCompleted'] is bool ? j['projectSetupCompleted'] as bool : null,
        setupStep: jInt(j['setupStep']) ?? 2,
      );

  Json toJson() => compact({
        'approvalRequired': approvalRequired,
        'defaultTimezone': defaultTimezone,
        'storageRetentionDays': storageRetentionDays,
        'defaultReviewerId': defaultReviewerId,
        if (projectSetupCompleted != null) 'projectSetupCompleted': projectSetupCompleted,
        if (projectSetupCompleted == false) 'setupStep': setupStep,
      });
}

class Project {
  Project({
    required this.id,
    required this.name,
    this.description,
    this.status = ProjectStatus.inProgress,
    this.priority,
    this.startDate,
    this.deadline,
    this.socialServices = const [],
    this.settings = const ProjectSettings(),
    this.socialAccounts = const [],
    this.brandVoice,
    this.metrics = const ProjectMetrics(),
    this.billingStatus,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String? description;
  final ProjectStatus status;
  final String? priority;
  final DateTime? startDate;
  final DateTime? deadline;
  final List<String> socialServices;
  final ProjectSettings settings;
  final List<SocialAccount> socialAccounts;
  final BrandVoice? brandVoice;
  final ProjectMetrics metrics;
  final ProjectBillingInfo? billingStatus;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isBillingPaused => billingStatus?.isPaused ?? false;
  bool get needsSetupCompletion => !isBillingPaused && settings.projectSetupCompleted == false;
  int get pendingSetupStep => settings.setupStep.clamp(2, 3);

  factory Project.fromJson(Json j) {
    final bv = jMapOrNull(j['brandVoiceProfile']);
    final bs = jMapOrNull(j['billingStatus']);
    return Project(
      id: jStrOr(j['id'], ''),
      name: jStr(j['name']) ?? 'Untitled project',
      description: jStr(j['description']),
      status: ProjectStatus.parse(j['status']),
      priority: jStr(j['priority']),
      startDate: jDate(j['startDate']),
      deadline: jDate(j['deadline'] ?? j['endDate']),
      socialServices: jStrList(j['socialServices']),
      settings: ProjectSettings.fromJson(jMap(j['socialSettings'])),
      socialAccounts: jList(j['socialAccounts'], SocialAccount.fromJson),
      brandVoice: bv == null ? null : BrandVoice.fromJson(bv, projectId: jStr(j['id'])),
      metrics: ProjectMetrics.fromJson(jMap(j['metrics'])),
      billingStatus: bs == null ? null : ProjectBillingInfo.fromJson(bs),
      createdAt: jDate(j['createdAt']),
      updatedAt: jDate(j['updatedAt']),
    );
  }
}

/// `GET /projects/:id` — the project plus its related collections.
class ProjectDetail {
  ProjectDetail({
    required this.project,
    this.calendars = const [],
    this.posts = const [],
    this.conversations = const [],
  });

  final Project project;
  final List<ContentCalendar> calendars;
  final List<SocialPost> posts;
  final List<Conversation> conversations;

  factory ProjectDetail.fromJson(Json j) => ProjectDetail(
        project: Project.fromJson(j),
        calendars: jList(j['contentCalendars_ProjectContentCalendars'], ContentCalendar.fromJson),
        posts: jList(j['socialPosts'], SocialPost.fromJson),
        conversations: jList(j['socialConversations'], Conversation.fromJson),
      );
}

class AttentionItem {
  AttentionItem({
    required this.id,
    required this.type,
    required this.title,
    this.description,
    this.priority,
    this.actionLink,
  });

  final String id;
  final String type;
  final String title;
  final String? description;
  final String? priority;
  final String? actionLink;

  /// The project tab the web action link points at (`?tab=x`).
  String? get targetTab {
    final link = actionLink;
    if (link == null) return null;
    return Uri.tryParse(link)?.queryParameters['tab'];
  }

  factory AttentionItem.fromJson(Json j) => AttentionItem(
        id: jStrOr(j['id'], ''),
        type: jStrOr(j['type'], ''),
        title: jStrOr(j['title'], ''),
        description: jStr(j['description']),
        priority: jStr(j['priority']),
        actionLink: jStr(j['actionLink']),
      );
}

class PlatformUsageSummary {
  const PlatformUsageSummary({
    this.range = 'current_month',
    this.videosRendered = 0,
    this.activeRenders = 0,
    this.failedRenders = 0,
    this.calendarTotalPieces = 0,
    this.calendarReadyPieces = 0,
    this.calendarReelsCount = 0,
    this.calendarCarouselsCount = 0,
    this.calendarTextCount = 0,
    this.calendarCoverageEnd,
    this.autoPostActiveCount = 0,
    this.autoPostReadyCount = 0,
    this.autoPostReviewCount = 0,
    this.autoPostFailedCount = 0,
    this.activeRules = 0,
    this.dmsSent = 0,
    this.publicRepliesSent = 0,
    this.commentsLiked = 0,
    this.failedOrSkipped = 0,
    this.leadsCaptured = 0,
    this.leadsQualifiedOrConverted = 0,
    this.unreadConversations = 0,
    this.projectFiles = 0,
    this.projectUsedBytes = 0,
    this.projectVideos = 0,
    this.projectImages = 0,
    this.projectAudio = 0,
    this.projectNotesScripts = 0,
    this.indexedEntries = 0,
    this.accountUsedBytes = 0,
    this.accountQuotaBytes = 2147483648,
    this.totalProviders = 9,
    this.connectedEngines = 0,
    this.cooldownEngines = 0,
    this.brandRulesLearned = 0,
    this.trendReportsCompleted = 0,
    this.sharedLinksWaiting = 0,
  });

  final String range;
  final int videosRendered;
  final int activeRenders;
  final int failedRenders;
  final int calendarTotalPieces;
  final int calendarReadyPieces;
  final int calendarReelsCount;
  final int calendarCarouselsCount;
  final int calendarTextCount;
  final DateTime? calendarCoverageEnd;
  final int autoPostActiveCount;
  final int autoPostReadyCount;
  final int autoPostReviewCount;
  final int autoPostFailedCount;
  final int activeRules;
  final int dmsSent;
  final int publicRepliesSent;
  final int commentsLiked;
  final int failedOrSkipped;
  final int leadsCaptured;
  final int leadsQualifiedOrConverted;
  final int unreadConversations;
  final int projectFiles;
  final int projectUsedBytes;
  final int projectVideos;
  final int projectImages;
  final int projectAudio;
  final int projectNotesScripts;
  final int indexedEntries;
  final int accountUsedBytes;
  final int accountQuotaBytes;
  final int totalProviders;
  final int connectedEngines;
  final int cooldownEngines;
  final int brandRulesLearned;
  final int trendReportsCompleted;
  final int sharedLinksWaiting;

  factory PlatformUsageSummary.fromJson(Json j) {
    final ai = jMap(j['aiProduction']);
    final eng = jMap(j['engagement']);
    final leads = jMap(j['leadsAndInbox']);
    final lib = jMap(j['library']);
    final engines = jMap(j['aiEngines']);
    final intel = jMap(j['intelligence']);
    return PlatformUsageSummary(
      range: jStr(j['range']) ?? 'current_month',
      videosRendered: jInt(ai['videosRendered']) ?? 0,
      activeRenders: jInt(ai['activeRenders']) ?? 0,
      failedRenders: jInt(ai['failedRenders']) ?? 0,
      calendarTotalPieces: jInt(ai['calendarTotalPieces']) ?? 0,
      calendarReadyPieces: jInt(ai['calendarReadyPieces']) ?? 0,
      calendarReelsCount: jInt(ai['calendarReelsCount']) ?? 0,
      calendarCarouselsCount: jInt(ai['calendarCarouselsCount']) ?? 0,
      calendarTextCount: jInt(ai['calendarTextCount']) ?? 0,
      calendarCoverageEnd: jDate(ai['calendarCoverageEndIso']),
      autoPostActiveCount: jInt(ai['autoPostActiveCount']) ?? 0,
      autoPostReadyCount: jInt(ai['autoPostReadyCount']) ?? 0,
      autoPostReviewCount: jInt(ai['autoPostReviewCount']) ?? 0,
      autoPostFailedCount: jInt(ai['autoPostFailedCount']) ?? 0,
      activeRules: jInt(eng['activeRules']) ?? 0,
      dmsSent: jInt(eng['dmsSent']) ?? 0,
      publicRepliesSent: jInt(eng['publicRepliesSent']) ?? 0,
      commentsLiked: jInt(eng['commentsLiked']) ?? 0,
      failedOrSkipped: jInt(eng['failedOrSkipped']) ?? 0,
      leadsCaptured: jInt(leads['leadsCaptured']) ?? 0,
      leadsQualifiedOrConverted: jInt(leads['leadsQualifiedOrConverted']) ?? 0,
      unreadConversations: jInt(leads['unreadConversations']) ?? 0,
      projectFiles: jInt(lib['projectFiles']) ?? 0,
      projectUsedBytes: jInt(lib['projectUsedBytes']) ?? 0,
      projectVideos: jInt(lib['projectVideos']) ?? 0,
      projectImages: jInt(lib['projectImages']) ?? 0,
      projectAudio: jInt(lib['projectAudio']) ?? 0,
      projectNotesScripts: jInt(lib['projectNotesScripts']) ?? 0,
      indexedEntries: jInt(lib['indexedEntries']) ?? 0,
      accountUsedBytes: jInt(lib['accountUsedBytes']) ?? 0,
      accountQuotaBytes: jInt(lib['accountQuotaBytes']) ?? 2147483648,
      totalProviders: jInt(engines['totalProviders']) ?? 9,
      connectedEngines: jInt(engines['connectedCount']) ?? 0,
      cooldownEngines: jInt(engines['cooldownCount']) ?? 0,
      brandRulesLearned: jInt(intel['brandRulesLearned']) ?? 0,
      trendReportsCompleted: jInt(intel['trendReportsCompleted']) ?? 0,
      sharedLinksWaiting: jInt(intel['sharedLinksWaiting']) ?? 0,
    );
  }
}

class ProjectDashboard {
  ProjectDashboard({
    required this.metrics,
    required this.attentionItems,
    required this.upcomingContent,
    this.platformUsage = const PlatformUsageSummary(),
  });

  final Map<String, int> metrics;
  final List<AttentionItem> attentionItems;
  final List<SocialPost> upcomingContent;
  final PlatformUsageSummary platformUsage;

  int metric(String key) => metrics[key] ?? 0;

  factory ProjectDashboard.fromJson(Json j) => ProjectDashboard(
        metrics: jMap(j['metrics']).map((k, v) => MapEntry(k, jInt(v) ?? 0)),
        attentionItems: jList(j['attentionItems'], AttentionItem.fromJson),
        upcomingContent: jList(j['upcomingContent'], SocialPost.fromJson),
        platformUsage: PlatformUsageSummary.fromJson(jMap(j['platformUsage'])),
      );
}

class ActivityItem {
  ActivityItem({
    required this.id,
    required this.type,
    required this.title,
    this.action,
    this.description,
    this.status,
    this.targetId,
    this.route,
    this.timestamp,
  });

  final String id;
  final String type;
  final String title;
  final String? action;
  final String? description;
  final String? status;
  final String? targetId;
  final String? route;
  final DateTime? timestamp;

  /// Resolves the exact destination route even when only legacy fields (`id`, `type`) exist.
  String? get resolvedRoute {
    if (route != null && route!.isNotEmpty) return route;
    if (targetId != null && targetId!.isNotEmpty && type == 'post') {
      return '/posts/$targetId';
    }
    if (type == 'post' && id.startsWith('post-')) {
      final body = id.substring(5);
      final lastDash = body.lastIndexOf('-');
      if (lastDash > 0) {
        final maybeId = body.substring(0, lastDash);
        if (maybeId.isNotEmpty) return '/posts/$maybeId';
      }
    }
    if (type == 'video') return '/studio';
    if (type == 'calendar' && targetId != null && targetId!.isNotEmpty) {
      return '/planner/$targetId';
    }
    return null;
  }

  factory ActivityItem.fromJson(Json j) => ActivityItem(
        id: jStrOr(j['id'], ''),
        type: jStrOr(j['type'], ''),
        title: jStrOr(j['title'], ''),
        action: jStr(j['action']),
        description: jStr(j['description']),
        status: jStr(j['status']),
        targetId: jStr(j['targetId']),
        route: jStr(j['route']),
        timestamp: jDate(j['timestamp']),
      );
}
