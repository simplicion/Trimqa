import '../../core/util/json.dart';

/// Per-project billing slot summary returned by `/billing/status` and `/projects`.
class ProjectBillingInfo {
  const ProjectBillingInfo({
    required this.projectId,
    required this.name,
    this.slotIndex = 0,
    this.slotKind = 'base',
    this.status = 'active',
    this.isActive = true,
    this.isPaused = false,
    this.pauseReason,
    this.extraAccessExpiresAt,
    this.monthlyPriceInr = 0,
    this.canSelectForPayment = false,
  });

  final String projectId;
  final String name;
  final int slotIndex;
  final String slotKind; // 'base' | 'extra'
  final String status; // 'active' | 'paused'
  final bool isActive;
  final bool isPaused;
  final String? pauseReason; // 'BASE_PLAN_EXPIRED' | 'EXTRA_PROJECT_UNPAID'
  final DateTime? extraAccessExpiresAt;
  final int monthlyPriceInr;
  final bool canSelectForPayment;

  bool get isExtra => slotKind == 'extra';

  factory ProjectBillingInfo.fromJson(Json j) {
    final active = jBool(j['isActive'], jStr(j['status']) != 'paused');
    return ProjectBillingInfo(
      projectId: jStrOr(j['projectId'], ''),
      name: jStrOr(j['name'], 'Untitled Project'),
      slotIndex: jInt(j['slotIndex']) ?? 0,
      slotKind: jStrOr(j['slotKind'], 'base'),
      status: jStrOr(j['status'], active ? 'active' : 'paused'),
      isActive: active,
      isPaused: jBool(j['isPaused'], !active),
      pauseReason: jStr(j['pauseReason']),
      extraAccessExpiresAt: jDate(j['extraAccessExpiresAt']),
      monthlyPriceInr: jInt(j['monthlyPriceInr']) ?? 0,
      canSelectForPayment: jBool(j['canSelectForPayment']),
    );
  }
}

/// Monthly feature & quota entitlements returned inside `/billing/status` (`entitlements`).
class PlanEntitlements {
  const PlanEntitlements({
    required this.planId,
    required this.planName,
    this.priceInr = 0,
    this.cycleKey,
    this.includedProjects = 1,
    this.activeExtraProjectsCount = 0,
    this.maxVideosPerMonth = 35,
    this.videosRemaining = 35,
    this.videosCreatedCount = 0,
    this.carouselsCount = 0,
    this.textPostsCount = 0,
    this.calendarsCreated = 0,
    this.maxVideoDurationSec = 90,
    this.maxRevisionsPerVideo = 1,
    this.maxConnectedPlatforms = 1,
    this.maxCalendarsPerMonth = 1,
    this.maxCarouselsPerMonth = 35,
    this.maxTextPostsPerMonth = 35,
    this.allowDeleteCreatedVideos = false,
    this.allowedFeatures = const {},
    this.lockedFeatures = const {},
  });

  final String planId; // 'trial' | 'starter_500' | 'creator_1000' | 'pro_1500'
  final String planName;
  final int priceInr;
  final String? cycleKey;
  final int includedProjects;
  final int activeExtraProjectsCount;
  final int maxVideosPerMonth;
  final int videosRemaining;
  final int videosCreatedCount;
  final int carouselsCount;
  final int textPostsCount;
  final int calendarsCreated;
  final int maxVideoDurationSec;
  final int maxRevisionsPerVideo;
  final int? maxConnectedPlatforms;
  final int? maxCalendarsPerMonth;
  final int? maxCarouselsPerMonth;
  final int? maxTextPostsPerMonth;
  final bool allowDeleteCreatedVideos;
  final Set<String> allowedFeatures;
  final Set<String> lockedFeatures;

  bool hasFeature(String featureKey) {
    if (allowedFeatures.isNotEmpty) return allowedFeatures.contains(featureKey);
    if (lockedFeatures.isNotEmpty) return !lockedFeatures.contains(featureKey);
    return planId == 'creator_1000' || planId == 'pro_1500';
  }

  Json toJson() => {
        'planId': planId,
        'planName': planName,
        'priceInr': priceInr,
        if (cycleKey != null) 'cycleKey': cycleKey,
        'includedProjects': includedProjects,
        'activeExtraProjectsCount': activeExtraProjectsCount,
        'maxVideosPerMonth': maxVideosPerMonth,
        'videosRemaining': videosRemaining,
        'maxVideoDurationSec': maxVideoDurationSec,
        'maxRevisionsPerVideo': maxRevisionsPerVideo,
        if (maxConnectedPlatforms != null) 'maxConnectedPlatforms': maxConnectedPlatforms,
        if (maxCalendarsPerMonth != null) 'maxCalendarsPerMonth': maxCalendarsPerMonth,
        if (maxCarouselsPerMonth != null) 'maxCarouselsPerMonth': maxCarouselsPerMonth,
        if (maxTextPostsPerMonth != null) 'maxTextPostsPerMonth': maxTextPostsPerMonth,
        'allowDeleteCreatedVideos': allowDeleteCreatedVideos,
        'allowedFeatures': allowedFeatures.toList(),
        'lockedFeatures': lockedFeatures.toList(),
        'usage': {
          'videosCreatedCount': videosCreatedCount,
          'carouselsCount': carouselsCount,
          'textPostsCount': textPostsCount,
          'calendarsCreated': calendarsCreated,
        },
      };

  factory PlanEntitlements.fromJson(Json j) {
    final usage = jMap(j['usage']);
    final allowed = jStrList(j['allowedFeatures']).toSet();
    final locked = jStrList(j['lockedFeatures']).toSet();
    final rawMaxDur = jInt(j['maxVideoDurationSec']);
    final maxVideos = jInt(j['maxVideosPerMonth']) ?? 35;
    final usedVideos = jInt(usage['videosCreatedCount']) ?? 0;
    return PlanEntitlements(
      planId: jStrOr(j['planId'], 'starter_500'),
      planName: jStrOr(j['planName'], 'Starter'),
      priceInr: jInt(j['priceInr']) ?? 0,
      cycleKey: jStr(j['cycleKey']),
      includedProjects: jInt(j['includedProjects']) ?? 1,
      activeExtraProjectsCount: jInt(j['activeExtraProjectsCount']) ?? 0,
      maxVideosPerMonth: maxVideos,
      videosRemaining: jInt(j['videosRemaining']) ?? (maxVideos - usedVideos).clamp(0, maxVideos),
      videosCreatedCount: usedVideos,
      carouselsCount: jInt(usage['carouselsCount']) ?? 0,
      textPostsCount: jInt(usage['textPostsCount']) ?? 0,
      calendarsCreated: jInt(usage['calendarsCreated']) ?? 0,
      maxVideoDurationSec: rawMaxDur ?? 90,
      maxRevisionsPerVideo: jInt(j['maxRevisionsPerVideo']) ?? 1,
      maxConnectedPlatforms: j['maxConnectedPlatforms'] == null ? null : jInt(j['maxConnectedPlatforms']),
      maxCalendarsPerMonth: j['maxCalendarsPerMonth'] == null ? null : jInt(j['maxCalendarsPerMonth']),
      maxCarouselsPerMonth: j['maxCarouselsPerMonth'] == null ? null : jInt(j['maxCarouselsPerMonth']),
      maxTextPostsPerMonth: j['maxTextPostsPerMonth'] == null ? null : jInt(j['maxTextPostsPerMonth']),
      allowDeleteCreatedVideos: jBool(j['allowDeleteCreatedVideos'], false),
      allowedFeatures: allowed,
      lockedFeatures: locked,
    );
  }
}

/// Billing and entitlement status for Trimqa Creator plans.
class CreatorBillingStatus {
  const CreatorBillingStatus({
    required this.canAccess,
    required this.isTrial,
    required this.trialDaysRemaining,
    this.trialSecondsRemaining,
    this.remainingLabel,
    this.serverNow,
    this.parsedAtLocal,
    this.trialEndDate,
    required this.hasActiveSubscription,
    required this.hasActivePass,
    required this.passDaysRemaining,
    this.hoursRemaining = 0,
    this.subscriptionEndDate,
    this.planId,
    this.planName,
    this.dailyRate = 54.0,
    this.monthlyRate = 499.0,
    this.entitlements,
    this.baseIncludedProjects = 1,
    this.extraProjectPriceInr = 650,
    this.unclaimedExtraSlotsCount = 0,
    this.pausedExtraProjectsCount = 0,
    this.activeExtraProjectsCount = 0,
    this.totalReactivateAllInr = 0,
    this.projectsBilling = const [],
    this.welcomeTourSeen = false,
    this.cancelAtPeriodEnd = false,
    this.cancelledAt,
    this.autoPayEnabled = false,
    this.subscriptionStatus,
    this.nextBillingDate,
    this.nextBillingAmountInr,
    this.remoteSubscriptionId,
    this.razorpaySubscriptionId,
    this.hasUsedTrial = false,
    this.lockReason,
    this.message,
  });

  final bool canAccess;
  final bool isTrial;
  final int trialDaysRemaining;
  final int? trialSecondsRemaining;
  final String? remainingLabel;
  final DateTime? serverNow;
  final DateTime? parsedAtLocal;
  final DateTime? trialEndDate;
  final bool hasActiveSubscription;
  final bool hasActivePass;
  final int passDaysRemaining;
  final int hoursRemaining;
  final DateTime? subscriptionEndDate;
  final String? planId;
  final String? planName;
  final double dailyRate;
  final double monthlyRate;
  final PlanEntitlements? entitlements;
  final int baseIncludedProjects;
  final int extraProjectPriceInr;
  final int unclaimedExtraSlotsCount;
  final int pausedExtraProjectsCount;
  final int activeExtraProjectsCount;
  final int totalReactivateAllInr;
  final List<ProjectBillingInfo> projectsBilling;
  final bool welcomeTourSeen;
  final bool cancelAtPeriodEnd;
  final DateTime? cancelledAt;
  final bool autoPayEnabled;
  final String? subscriptionStatus;
  final DateTime? nextBillingDate;
  final int? nextBillingAmountInr;
  final String? remoteSubscriptionId;
  final String? razorpaySubscriptionId;
  final bool hasUsedTrial;
  final String? lockReason;
  final String? message;

  bool get hasActivePlan => hasActiveSubscription || hasActivePass;
  int get resolvedRecurringAmountInr =>
      nextBillingAmountInr ??
      (effectivePlanId == 'starter_500'
          ? 499
          : effectivePlanId == 'creator_1000'
              ? 999
              : 1499);
  String get effectivePlanId => entitlements?.planId ?? planId ?? (isTrial ? 'trial' : 'starter_500');
  int get effectiveIncludedProjects => entitlements?.includedProjects ?? baseIncludedProjects;
  int get effectiveMaxDurationSec => entitlements?.maxVideoDurationSec ?? ((effectivePlanId == 'creator_1000' || effectivePlanId == 'pro_1500') ? 180 : 90);
  int get effectiveMaxRevisions => entitlements?.maxRevisionsPerVideo ?? ((effectivePlanId == 'creator_1000' || effectivePlanId == 'pro_1500') ? 3 : 1);
  bool get allowDeleteCreatedVideos => entitlements?.allowDeleteCreatedVideos ?? false;
  bool hasFeature(String featureKey) => entitlements?.hasFeature(featureKey) ?? (effectivePlanId == 'creator_1000' || effectivePlanId == 'pro_1500');

  /// Current instant adjusted for any clock skew observed when parsing `serverNow`.
  DateTime get effectiveNow {
    if (serverNow != null && parsedAtLocal != null) {
      return serverNow!.add(DateTime.now().difference(parsedAtLocal!));
    }
    return DateTime.now();
  }

  /// Exact remaining duration on an active free trial (`Duration.zero` once expired).
  Duration? remainingTrialDuration([DateTime? clockNow]) {
    if (!isTrial) return null;
    if (trialEndDate != null) {
      final now = clockNow ??
          (serverNow != null && parsedAtLocal != null ? effectiveNow : DateTime.now());
      final diff = trialEndDate!.difference(now);
      return diff.isNegative ? Duration.zero : diff;
    }
    if (trialSecondsRemaining != null) {
      return Duration(seconds: trialSecondsRemaining! > 0 ? trialSecondsRemaining! : 0);
    }
    if (trialDaysRemaining > 0) {
      return Duration(days: trialDaysRemaining);
    }
    return Duration.zero;
  }

  bool get isTrialLiveActive {
    if (!isTrial || !canAccess) return false;
    final rem = remainingTrialDuration();
    return rem != null && rem > Duration.zero;
  }

  bool get isPassLiveActive {
    if (!hasActivePlan || !canAccess) return false;
    if (subscriptionEndDate != null) {
      return subscriptionEndDate!.difference(effectiveNow) > Duration.zero;
    }
    return passDaysRemaining > 0 || hoursRemaining > 0;
  }

  static String formatExactRemaining(Duration d) {
    if (d <= Duration.zero) return '0s';
    final days = d.inDays;
    final hours = d.inHours % 24;
    final minutes = d.inMinutes % 60;
    final seconds = d.inSeconds % 60;
    if (days > 0) {
      return '${days}d ${hours}h ${minutes}m';
    }
    if (hours > 0) {
      return '${hours}h ${minutes}m ${seconds}s';
    }
    if (minutes > 0) {
      return '${minutes}m ${seconds}s';
    }
    return '${seconds}s';
  }

  static String formatCompactRemaining(Duration d) {
    if (d <= Duration.zero) return '0s left';
    final days = d.inDays;
    final hours = d.inHours % 24;
    final minutes = d.inMinutes % 60;
    final seconds = d.inSeconds % 60;
    if (days > 0) {
      return hours > 0 ? '${days}d ${hours}h left' : '${days}d left';
    }
    if (hours > 0) {
      return minutes > 0 ? '${hours}h ${minutes}m left' : '${hours}h left';
    }
    if (minutes > 0) {
      return '${minutes}m left';
    }
    return '${seconds}s left';
  }

  Json toCacheJson() => {
        'canAccess': canAccess,
        'isTrial': isTrial,
        'trialDaysRemaining': trialDaysRemaining,
        if (trialSecondsRemaining != null) 'trialSecondsRemaining': trialSecondsRemaining,
        if (remainingLabel != null) 'remainingLabel': remainingLabel,
        if (serverNow != null) 'serverNow': serverNow!.toUtc().toIso8601String(),
        if (trialEndDate != null) 'trialEndDate': trialEndDate!.toUtc().toIso8601String(),
        'hasActiveSubscription': hasActiveSubscription,
        'hasActivePass': hasActivePass,
        'passDaysRemaining': passDaysRemaining,
        'hoursRemaining': hoursRemaining,
        if (subscriptionEndDate != null) 'subscriptionEndDate': subscriptionEndDate!.toUtc().toIso8601String(),
        if (planId != null) 'planId': planId,
        if (planName != null) 'planName': planName,
        'dailyRate': dailyRate,
        'monthlyRate': monthlyRate,
        if (entitlements != null) 'entitlements': entitlements!.toJson(),
        'baseIncludedProjects': baseIncludedProjects,
        'extraProjectPriceInr': extraProjectPriceInr,
        'unclaimedExtraSlotsCount': unclaimedExtraSlotsCount,
        'pausedExtraProjectsCount': pausedExtraProjectsCount,
        'activeExtraProjectsCount': activeExtraProjectsCount,
        'totalReactivateAllInr': totalReactivateAllInr,
        'welcomeTourSeen': welcomeTourSeen,
        'cancelAtPeriodEnd': cancelAtPeriodEnd,
        if (cancelledAt != null) 'cancelledAt': cancelledAt!.toUtc().toIso8601String(),
        'autoPayEnabled': autoPayEnabled,
        if (subscriptionStatus != null) 'subscriptionStatus': subscriptionStatus,
        if (nextBillingDate != null) 'nextBillingDate': nextBillingDate!.toUtc().toIso8601String(),
        if (nextBillingAmountInr != null) 'nextBillingAmountInr': nextBillingAmountInr,
        if (remoteSubscriptionId != null) 'remoteSubscriptionId': remoteSubscriptionId,
        if (razorpaySubscriptionId != null) 'razorpaySubscriptionId': razorpaySubscriptionId,
        'hasUsedTrial': hasUsedTrial,
        if (lockReason != null) 'lockReason': lockReason,
        if (message != null) 'message': message,
      };

  factory CreatorBillingStatus.fromJson(Json j) {
    final parsedServerNow = jDate(j['serverNow']);
    return CreatorBillingStatus(
      canAccess: jBool(j['canAccess']),
      isTrial: jBool(j['isTrial']),
      trialDaysRemaining: jInt(j['trialDaysRemaining']) ?? 0,
      trialSecondsRemaining: jInt(j['trialSecondsRemaining']),
      remainingLabel: jStr(j['remainingLabel']),
      serverNow: parsedServerNow,
      parsedAtLocal: parsedServerNow != null ? DateTime.now() : null,
      trialEndDate: jDate(j['trialEndDate']),
      hasActiveSubscription: jBool(j['hasActiveSubscription']),
      hasActivePass: jBool(j['hasActivePass']),
      passDaysRemaining: jInt(j['passDaysRemaining']) ?? 0,
      hoursRemaining: jInt(j['hoursRemaining']) ?? 0,
      subscriptionEndDate: jDate(j['subscriptionEndDate']),
      planId: jStr(j['planId']),
      planName: jStr(j['planName']),
      dailyRate: (j['dailyRate'] as num?)?.toDouble() ?? 54.0,
      monthlyRate: (j['monthlyRate'] as num?)?.toDouble() ?? 499.0,
      entitlements: j['entitlements'] is Map ? PlanEntitlements.fromJson(jMap(j['entitlements'])) : null,
      baseIncludedProjects: jInt(j['baseIncludedProjects']) ?? 1,
      extraProjectPriceInr: jInt(j['extraProjectPriceInr']) ?? 650,
      unclaimedExtraSlotsCount: jInt(j['unclaimedExtraSlotsCount']) ?? 0,
      pausedExtraProjectsCount: jInt(j['pausedExtraProjectsCount']) ?? 0,
      activeExtraProjectsCount: jInt(j['activeExtraProjectsCount']) ?? 0,
      totalReactivateAllInr: jInt(j['totalReactivateAllInr']) ?? 0,
      projectsBilling: jList(j['projectsBilling'], ProjectBillingInfo.fromJson),
      welcomeTourSeen: jBool(j['welcomeTourSeen']),
      cancelAtPeriodEnd: jBool(j['cancelAtPeriodEnd']),
      cancelledAt: jDate(j['cancelledAt']),
      autoPayEnabled: jBool(j['autoPayEnabled']),
      subscriptionStatus: jStr(j['subscriptionStatus']),
      nextBillingDate: jDate(j['nextBillingDate']),
      nextBillingAmountInr: jInt(j['nextBillingAmountInr']),
      remoteSubscriptionId: jStr(j['remoteSubscriptionId']),
      razorpaySubscriptionId: jStr(j['razorpaySubscriptionId']),
      hasUsedTrial: jBool(j['hasUsedTrial']),
      lockReason: jStr(j['lockReason']),
      message: jStr(j['message']),
    );
  }

  static const initial = CreatorBillingStatus(
    canAccess: false,
    isTrial: false,
    trialDaysRemaining: 0,
    welcomeTourSeen: false,
    hasActiveSubscription: false,
    hasActivePass: false,
    passDaysRemaining: 0,
    planId: null,
    dailyRate: 54.0,
    monthlyRate: 499.0,
    baseIncludedProjects: 1,
    hasUsedTrial: false,
  );
}

/// Checkout session details returned by 180 Pay
class CreatorCheckoutResult {
  const CreatorCheckoutResult({
    required this.checkoutUrl,
    required this.amount,
    this.recurringAmount,
    this.trialDays = 0,
    this.setupAmount = 0,
    this.orderId,
    this.sessionId,
    this.currency = 'INR',
    this.title = '',
    this.planId,
    this.externalPlanId,
    this.planTier,
    this.type = 'monthly',
    this.days = 30,
    this.checkoutKind = 'base',
    this.projectIds = const [],
  });

  final String checkoutUrl;
  final double amount;
  final double? recurringAmount;
  final int trialDays;
  final double setupAmount;
  final String? orderId;
  final String? sessionId;
  final String currency;
  final String title;
  final String? planId;
  final String? externalPlanId;
  final String? planTier;
  final String type;
  final int days;
  final String checkoutKind;
  final List<String> projectIds;

  factory CreatorCheckoutResult.fromJson(Json j) {
    return CreatorCheckoutResult(
      checkoutUrl: jStrOr(j['checkoutUrl'], ''),
      amount: (j['amount'] as num?)?.toDouble() ?? 499.0,
      recurringAmount: (j['recurringAmount'] as num?)?.toDouble(),
      trialDays: jInt(j['trialDays']) ?? 0,
      setupAmount: (j['setupAmount'] as num?)?.toDouble() ?? 0.0,
      orderId: jStr(j['orderId']),
      sessionId: jStr(j['sessionId']) ?? jStr(j['session_id']),
      currency: jStrOr(j['currency'], 'INR'),
      title: jStrOr(j['title'], ''),
      planId: jStr(j['planId']),
      externalPlanId: jStr(j['externalPlanId']),
      planTier: jStr(j['planTier']),
      type: jStrOr(j['type'], 'monthly'),
      days: jInt(j['days']) ?? 30,
      checkoutKind: jStrOr(j['checkoutKind'], 'base'),
      projectIds: jStrList(j['projectIds']),
    );
  }
}
