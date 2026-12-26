import '../../core/util/json.dart';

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
  });

  final String checkoutUrl;
  final double amount;
  final String? orderId;
  final String? sessionId;
  final String currency;
  final String title;
  final String type;
  final int days;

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
    );
  }
}
