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

  factory CreatorBillingStatus.fromJson(Json j) {
    return CreatorBillingStatus(
      canAccess: jBool(j['canAccess']),
      isTrial: jBool(j['isTrial']),
      trialDaysRemaining: jInt(j['trialDaysRemaining']) ?? 0,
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
