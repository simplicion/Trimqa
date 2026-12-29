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

/// Billing and entitlement status for 180 Social Studio Creator plan.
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
    this.planName,
    this.dailyRate = 54.0,
    this.monthlyRate = 1499.0,
    this.baseIncludedProjects = 2,
    this.extraProjectPriceInr = 650,
    this.unclaimedExtraSlotsCount = 0,
    this.pausedExtraProjectsCount = 0,
    this.activeExtraProjectsCount = 0,
    this.totalReactivateAllInr = 0,
    this.projectsBilling = const [],
    this.welcomeTourSeen = false,
    this.cancelAtPeriodEnd = false,
    this.cancelledAt,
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
  final String? planName;
  final double dailyRate;
  final double monthlyRate;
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
  final String? lockReason;
  final String? message;

  bool get hasActivePlan => hasActiveSubscription || hasActivePass;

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
        if (planName != null) 'planName': planName,
        'dailyRate': dailyRate,
        'monthlyRate': monthlyRate,
        'baseIncludedProjects': baseIncludedProjects,
        'extraProjectPriceInr': extraProjectPriceInr,
        'unclaimedExtraSlotsCount': unclaimedExtraSlotsCount,
        'pausedExtraProjectsCount': pausedExtraProjectsCount,
        'activeExtraProjectsCount': activeExtraProjectsCount,
        'totalReactivateAllInr': totalReactivateAllInr,
        'welcomeTourSeen': welcomeTourSeen,
        'cancelAtPeriodEnd': cancelAtPeriodEnd,
        if (cancelledAt != null) 'cancelledAt': cancelledAt!.toUtc().toIso8601String(),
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
      planName: jStr(j['planName']),
      dailyRate: (j['dailyRate'] as num?)?.toDouble() ?? 54.0,
      monthlyRate: (j['monthlyRate'] as num?)?.toDouble() ?? 1499.0,
      baseIncludedProjects: jInt(j['baseIncludedProjects']) ?? 2,
      extraProjectPriceInr: jInt(j['extraProjectPriceInr']) ?? 650,
      unclaimedExtraSlotsCount: jInt(j['unclaimedExtraSlotsCount']) ?? 0,
      pausedExtraProjectsCount: jInt(j['pausedExtraProjectsCount']) ?? 0,
      activeExtraProjectsCount: jInt(j['activeExtraProjectsCount']) ?? 0,
      totalReactivateAllInr: jInt(j['totalReactivateAllInr']) ?? 0,
      projectsBilling: jList(j['projectsBilling'], ProjectBillingInfo.fromJson),
      welcomeTourSeen: jBool(j['welcomeTourSeen']),
      cancelAtPeriodEnd: jBool(j['cancelAtPeriodEnd']),
      cancelledAt: jDate(j['cancelledAt']),
      lockReason: jStr(j['lockReason']),
      message: jStr(j['message']),
    );
  }

  static const initial = CreatorBillingStatus(
    canAccess: true,
    isTrial: true,
    trialDaysRemaining: 3,
    welcomeTourSeen: false,
    hasActiveSubscription: false,
    hasActivePass: false,
    passDaysRemaining: 0,
    dailyRate: 54.0,
    monthlyRate: 1499.0,
  );
}

/// Checkout session details returned by 180 Pay
class CreatorCheckoutResult {
  const CreatorCheckoutResult({
    required this.checkoutUrl,
    required this.amount,
    this.orderId,
    this.sessionId,
    this.currency = 'INR',
    this.title = '',
    this.type = 'monthly',
    this.days = 30,
    this.checkoutKind = 'base',
    this.projectIds = const [],
  });

  final String checkoutUrl;
  final double amount;
  final String? orderId;
  final String? sessionId;
  final String currency;
  final String title;
  final String type;
  final int days;
  final String checkoutKind;
  final List<String> projectIds;

  factory CreatorCheckoutResult.fromJson(Json j) {
    return CreatorCheckoutResult(
      checkoutUrl: jStrOr(j['checkoutUrl'], ''),
      amount: (j['amount'] as num?)?.toDouble() ?? 1499.0,
      orderId: jStr(j['orderId']),
      sessionId: jStr(j['sessionId']) ?? jStr(j['session_id']),
      currency: jStrOr(j['currency'], 'INR'),
      title: jStrOr(j['title'], ''),
      type: jStrOr(j['type'], 'monthly'),
      days: jInt(j['days']) ?? 30,
      checkoutKind: jStrOr(j['checkoutKind'], 'base'),
      projectIds: jStrList(j['projectIds']),
    );
  }
}
