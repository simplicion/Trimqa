import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/config/app_config.dart';
import '../../core/payment/pay_bottom_sheet.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/creator_billing.dart';
import '../auth/auth_provider.dart';
import '../auth/auth_repository.dart';
import '../projects/project_provider.dart';

/// Shown when the creator manages their subscription, views plan limits, or upgrades plans.
/// Displays Trimqa's 3 monthly tiers horizontally (Starter ₹500, Creator ₹1,000, Pro ₹1,500)
/// and opens 180 Pay directly in-app via [startPlanCheckout].
class FeatureLockView extends ConsumerStatefulWidget {
  const FeatureLockView({super.key});

  static (String, String) copyFor(LockReason? reason) => switch (reason) {
        LockReason.subscriptionExpired => (
            '3-Day Free Trial Expired',
            'Pick a monthly plan below to continue creating, editing, and scheduling with Trimqa.'
          ),
        LockReason.accountSuspended => (
            'Account Suspended',
            'This account has been suspended. Contact Trimqa support to restore access.'
          ),
        LockReason.adminDisabled => (
            'Temporarily Unavailable',
            'Trimqa has been disabled by the platform administrator. Please check back later.'
          ),
        _ => (
            'Choose Your Trimqa Plan',
            'Compare Starter (₹500), Creator (₹1,000), and Pro (₹1,500) side by side.'
          ),
      };

  @override
  ConsumerState<FeatureLockView> createState() => _FeatureLockViewState();
}

class _FeatureLockViewState extends ConsumerState<FeatureLockView> with WidgetsBindingObserver {
  String? _activeCheckoutPlanId;
  bool _isLoadingExtraCheckout = false;
  bool _isCancelling = false;
  String? _pendingCheckoutSessionId;
  final Set<String> _selectedPausedProjectIds = {};
  Timer? _countdownTimer;
  DateTime? _trackedExpiryTarget;
  bool _expiryRefreshDispatched = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final reason = ref.read(sessionProvider).valueOrNull?.entitlement.lockReason;
      if (reason == LockReason.appNotEnabled ||
          reason == LockReason.accountSuspended ||
          reason == LockReason.adminDisabled) {
        return;
      }
      ref.read(sessionProvider.notifier).refreshEntitlement();
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _syncCountdownTimer(CreatorBillingStatus? billing) {
    final DateTime? target = billing != null && billing.canAccess
        ? (billing.isTrial ? billing.trialEndDate : (billing.hasActivePlan ? billing.subscriptionEndDate : null))
        : null;
    if (target == null) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
      _trackedExpiryTarget = null;
      _expiryRefreshDispatched = false;
      return;
    }
    if (_trackedExpiryTarget != target) {
      _trackedExpiryTarget = target;
      _expiryRefreshDispatched = false;
    }
    final remaining = target.difference(billing!.effectiveNow);
    if (remaining <= Duration.zero) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
      if (!_expiryRefreshDispatched) {
        _expiryRefreshDispatched = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(ref.read(sessionProvider.notifier).refreshEntitlement());
          }
        });
      }
      return;
    }
    _countdownTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    final sid = _pendingCheckoutSessionId;
    if (sid != null && sid.isNotEmpty) {
      ref.read(socialApiProvider).verifyBillingSession(sid).then((res) async {
        if (res['settled'] == true) {
          _pendingCheckoutSessionId = null;
          await ref.read(sessionProvider.notifier).refreshEntitlement();
          if (mounted) showSuccess(context, 'Payment confirmed. Creator access unlocked.');
        }
      }).catchError((_) {});
    } else {
      ref.read(sessionProvider.notifier).refreshEntitlement();
    }
  }

  String _formatDate(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final local = dt.toLocal();
    return '${months[local.month - 1]} ${local.day}, ${local.year}';
  }

  String _formatDateTimeLocal(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final local = dt.toLocal();
    final hour12 = local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '${months[local.month - 1]} ${local.day}, $hour12:$minute $period';
  }

  Future<void> _showCancelConfirmation(String planLabel, DateTime? expiresAt) async {
    bool confirmedNoRefund = false;
    final shouldCancel = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: AppTheme.error, size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Cancel $planLabel?',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.error.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.error.withValues(alpha: 0.35)),
                  ),
                  child: Text(
                    'No Refund Policy: If you cancel now, your money will NOT be refunded or returned.'
                    '${expiresAt != null ? ' You will keep access until ${_formatDate(expiresAt)}, and no future renewal will be charged.' : ''}',
                    style: TextStyle(fontSize: 13, color: AppTheme.textPrimary, height: 1.4),
                  ),
                ),
                const SizedBox(height: 12),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setSheetState(() => confirmedNoRefund = !confirmedNoRefund),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Checkbox(
                          key: const Key('billing.cancel.noRefundCheckbox'),
                          value: confirmedNoRefund,
                          activeColor: AppTheme.error,
                          onChanged: (v) => setSheetState(() => confirmedNoRefund = v == true),
                        ),
                        Expanded(
                          child: Text(
                            'I understand I will not get any refund if I cancel this plan.',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(sheetCtx).pop(false),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        child: const Text('Keep Plan'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        key: const Key('billing.cancel.confirmButton'),
                        onPressed: confirmedNoRefund ? () => Navigator.of(sheetCtx).pop(true) : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.error,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(48),
                        ),
                        child: const Text('Confirm Cancel'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (shouldCancel != true || !mounted) return;
    setState(() => _isCancelling = true);
    try {
      await ref.read(socialApiProvider).cancelBillingSubscription();
      await ref.read(sessionProvider.notifier).refreshEntitlement();
      if (mounted) {
        showInfo(context, 'Plan cancelled. No refund will be issued.', color: const Color(0xFFB45309), icon: Icons.info_outline_rounded);
      }
    } catch (e) {
      if (mounted) {
        showError(context, 'Could not cancel plan: $e');
      }
    } finally {
      if (mounted) setState(() => _isCancelling = false);
    }
  }

  Future<void> _handlePlanCheckout(String planId) async {
    if (_activeCheckoutPlanId != null) return;
    setState(() {
      _activeCheckoutPlanId = planId;
    });
    try {
      await startPlanCheckout(context, ref, planId: planId);
    } finally {
      if (mounted) {
        setState(() {
          _activeCheckoutPlanId = null;
        });
      }
    }
  }

  Future<void> _handleExtraProjectsCheckout(List<String> projectIds) async {
    if (_isLoadingExtraCheckout || projectIds.isEmpty) return;
    setState(() => _isLoadingExtraCheckout = true);
    try {
      final api = ref.read(socialApiProvider);
      final checkout = await api.createBillingCheckout(
        checkoutKind: 'extra_projects',
        projectIds: projectIds,
        returnUrl: AppConfig.oauthRedirectUri,
      );
      _pendingCheckoutSessionId = checkout.sessionId;
      if (!mounted) return;
      final paid = await PayBottomSheet.show(
        context,
        checkoutUrl: Uri.parse(checkout.checkoutUrl),
        returnUrl: AppConfig.oauthRedirectUri,
      );
      final sid = checkout.sessionId;
      if (sid != null && sid.isNotEmpty) {
        for (final delayMs in const [0, 1200, 2000, 3000]) {
          if (delayMs > 0) await Future<void>.delayed(Duration(milliseconds: delayMs));
          try {
            final res = await api.verifyBillingSession(sid);
            if (res['settled'] == true) {
              _pendingCheckoutSessionId = null;
              _selectedPausedProjectIds.clear();
              await ref.read(sessionProvider.notifier).refreshEntitlement();
              ref.invalidate(allProjectsProvider);
              ref.invalidate(projectListProvider);
              if (mounted) {
                showSuccess(
                  context,
                  'Reactivated ${projectIds.length} project${projectIds.length == 1 ? '' : 's'} immediately!',
                );
              }
              return;
            }
            final st = (res['status']?.toString() ?? '').toLowerCase();
            if (st == 'failed' || st == 'expired' || st == 'cancelled' || st == 'canceled') {
              break;
            }
          } catch (_) {}
        }
      }
      if (paid && mounted) {
        _selectedPausedProjectIds.clear();
        await ref.read(sessionProvider.notifier).refreshEntitlement();
        ref.invalidate(allProjectsProvider);
        ref.invalidate(projectListProvider);
      }
    } catch (e) {
      if (mounted) {
        showError(context, 'Could not start reactivation checkout: ${errorText(e)}');
      }
    } finally {
      if (mounted) setState(() => _isLoadingExtraCheckout = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider).valueOrNull;
    final ent = session?.entitlement;
    final billing = ent?.creatorBilling;
    _syncCountdownTimer(billing);

    final (defaultTitle, defaultBody) = FeatureLockView.copyFor(ent?.lockReason);

    final Duration? trialRemaining = billing?.isTrial == true ? billing!.remainingTrialDuration() : null;
    final bool trialExpiredLive = billing?.isTrial == true &&
        trialRemaining != null &&
        trialRemaining <= Duration.zero;
    final bool passExpiredLive = billing?.hasActivePlan == true &&
        billing?.subscriptionEndDate != null &&
        billing!.subscriptionEndDate!.difference(billing.effectiveNow) <= Duration.zero;
    final bool isLocked = !(ent?.hasSocial ?? true) ||
        (billing != null && !billing.canAccess) ||
        trialExpiredLive ||
        passExpiredLive;

    final hasActivePlan = billing?.hasActivePlan == true && !isLocked;
    final isTrialActive = billing?.isTrial == true &&
        !isLocked &&
        ((trialRemaining != null && trialRemaining > Duration.zero) ||
            (billing?.trialDaysRemaining ?? 0) > 0);

    String activeTrialTitle() {
      if (billing?.trialEndDate != null && trialRemaining != null) {
        return '${CreatorBillingStatus.formatExactRemaining(trialRemaining)} Left';
      }
      if (billing?.trialSecondsRemaining != null && trialRemaining != null) {
        return '${CreatorBillingStatus.formatExactRemaining(trialRemaining)} Left';
      }
      if (billing?.remainingLabel != null && billing!.remainingLabel!.trim().isNotEmpty) {
        final raw = billing.remainingLabel!.trim();
        return raw.toLowerCase().endsWith('left')
            ? '${raw.substring(0, raw.length - 4).trim()} Left'
            : raw;
      }
      final days = billing?.trialDaysRemaining ?? 0;
      return '$days Day${days == 1 ? '' : 's'} Left';
    }

    String activeTrialBody() {
      final remainingText = (billing?.trialEndDate != null && trialRemaining != null)
          ? CreatorBillingStatus.formatExactRemaining(trialRemaining)
          : (billing?.remainingLabel?.replaceAll(RegExp(r'\s*left$', caseSensitive: false), '').trim() ??
              '${billing?.trialDaysRemaining ?? 0}d');
      final endsAt = billing?.trialEndDate != null
          ? ' (ends ${_formatDateTimeLocal(billing!.trialEndDate!)})'
          : '';
      return 'Free trial time remaining: $remainingText$endsAt. All features are unlocked until your timer ends.';
    }

    final title = hasActivePlan
        ? (billing?.hasActiveSubscription == true ? 'Monthly Creator Plan' : 'Active Daily Pass')
        : (isTrialActive ? activeTrialTitle() : defaultTitle);
    final body = hasActivePlan
        ? (billing?.cancelAtPeriodEnd == true
            ? 'Cancellation is scheduled with no refund.'
            : 'You are currently on an active plan.')
        : (isTrialActive ? activeTrialBody() : (ent?.message ?? defaultBody));

    final String headerBadgeText;
    final Color headerBadgeColor;
    if (hasActivePlan) {
      headerBadgeText = 'TRIMQA CREATOR';
      headerBadgeColor = AppTheme.primary;
    } else if (isTrialActive) {
      final urgent = trialRemaining != null && trialRemaining.inHours < 24;
      headerBadgeText = urgent ? 'FREE TRIAL · ENDS SOON' : '3-DAY FREE TRIAL · ACTIVE';
      headerBadgeColor = urgent ? AppTheme.warning : AppTheme.primary;
    } else {
      headerBadgeText = 'SUBSCRIPTION REQUIRED';
      headerBadgeColor = AppTheme.error;
    }

    final canPop = !isLocked && Navigator.of(context).canPop();

    return PopScope(
      canPop: !isLocked,
      child: Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Column(
          children: [
            // Top Header: Back button ONLY while active; locked expired users stay on Subscription screen
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (canPop)
                    IconButton(
                      key: const Key('lock.backButton'),
                      icon: Icon(Icons.arrow_back_rounded, color: AppTheme.textPrimary),
                      onPressed: () => Navigator.of(context).pop(),
                    )
                  else
                    const SizedBox(width: 40),
                  if (!canPop)
                    TextButton.icon(
                      key: const Key('lock.signOutButton'),
                      onPressed: () => ref.read(sessionProvider.notifier).logout(),
                      icon: Icon(Icons.logout_rounded, size: 16, color: AppTheme.textMuted),
                      label: Text(
                        'Sign out',
                        style: TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    )
                  else
                    const SizedBox(width: 40),
                ],
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => ref.read(sessionProvider.notifier).refreshEntitlement(),
                color: AppTheme.primary,
                backgroundColor: AppTheme.surfaceElevated,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Top Brand Logo Icon & Badge
                Center(
                  child: Container(
                    width: 76,
                    height: 76,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppTheme.primary.withValues(alpha: 0.35),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.primary.withValues(alpha: 0.25),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Image.asset(
                      'assets/logo/brand_favicon_transparent.png',
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) => const Icon(
                        Icons.workspace_premium_rounded,
                        size: 36,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Creator Header
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(
                      color: headerBadgeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: headerBadgeColor.withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      headerBadgeText,
                      key: const Key('lock.statusBadge'),
                      style: TextStyle(
                        color: headerBadgeColor,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Title & Description
                Text(
                  title,
                  key: const Key('lock.title'),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textPrimary,
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  body,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppTheme.textSecondary,
                        height: 1.4,
                      ),
                  textAlign: TextAlign.center,
                ),

                if (session != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    session.user.email,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: AppTheme.textMuted,
                        ),
                    textAlign: TextAlign.center,
                  ),
                ],

                const SizedBox(height: 18),

                // Active plan summary + horizontal 3-plan selector
                if (hasActivePlan && billing != null) ...[
                  _buildActivePlanFullPage(billing),
                  const SizedBox(height: 22),
                ],
                _buildHorizontalPlansSection(
                  currentPlanId: hasActivePlan ? billing?.effectivePlanId : null,
                ),
                if (billing != null &&
                    billing.pausedExtraProjectsCount > 0 &&
                    billing.projectsBilling.any((p) => p.isPaused && p.isExtra)) ...[
                  const SizedBox(height: 22),
                  _buildPausedProjectsReactivationSection(billing),
                ],
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    ],
  ),
),
),
);
  }

  Widget _buildPausedProjectsReactivationSection(CreatorBillingStatus billing) {
    final pausedExtra = billing.projectsBilling
        .where((p) => p.isPaused && p.isExtra && p.canSelectForPayment)
        .toList();
    if (pausedExtra.isEmpty) return const SizedBox.shrink();

    final pricePer = billing.extraProjectPriceInr;
    final allIds = pausedExtra.map((p) => p.projectId).toList();
    final validSelected = _selectedPausedProjectIds.where((id) => allIds.contains(id)).toList();
    final selectedAmount = validSelected.length * pricePer;
    final allAmount = pausedExtra.length * pricePer;

    return Column(
      key: const Key('billing.pausedProjectsSection'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(color: AppTheme.borderSubtle, height: 1),
        const SizedBox(height: 18),
        Row(
          children: [
            Icon(Icons.pause_circle_filled_rounded, color: AppTheme.warning, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Paused Extra Projects (${pausedExtra.length})',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
              ),
            ),
            Text(
              '₹$pricePer / mo each',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.warning),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Select any project(s) to reactivate now, or unlock all ${pausedExtra.length} paused projects at once. All calendars, posts & media are preserved.',
          style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.35),
        ),
        const SizedBox(height: 12),
        for (final proj in pausedExtra)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: _isLoadingExtraCheckout
                  ? null
                  : () {
                      setState(() {
                        if (_selectedPausedProjectIds.contains(proj.projectId)) {
                          _selectedPausedProjectIds.remove(proj.projectId);
                        } else {
                          _selectedPausedProjectIds.add(proj.projectId);
                        }
                      });
                    },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _selectedPausedProjectIds.contains(proj.projectId)
                        ? AppTheme.primary
                        : AppTheme.warning.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Checkbox(
                      key: Key('billing.pausedProject.${proj.projectId}'),
                      value: _selectedPausedProjectIds.contains(proj.projectId),
                      onChanged: _isLoadingExtraCheckout
                          ? null
                          : (checked) {
                              setState(() {
                                if (checked == true) {
                                  _selectedPausedProjectIds.add(proj.projectId);
                                } else {
                                  _selectedPausedProjectIds.remove(proj.projectId);
                                }
                              });
                            },
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            proj.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppTheme.textPrimary),
                          ),
                          Text(
                            'Paused — Pay ₹$pricePer/mo to reactivate',
                            style: TextStyle(fontSize: 11.5, color: AppTheme.warning),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: 6),
        if (validSelected.isNotEmpty)
          FilledButton(
            key: const Key('billing.paySelectedPausedBtn'),
            onPressed: _isLoadingExtraCheckout ? null : () => _handleExtraProjectsCheckout(validSelected),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(
              _isLoadingExtraCheckout
                  ? 'Opening Checkout...'
                  : 'Reactivate ${validSelected.length} Selected — ₹$selectedAmount/mo',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        if (pausedExtra.length > 1 || validSelected.isEmpty) ...[
          if (validSelected.isNotEmpty) const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('billing.payAllPausedBtn'),
            onPressed: _isLoadingExtraCheckout ? null : () => _handleExtraProjectsCheckout(allIds),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.warning,
              side: BorderSide(color: AppTheme.warning.withValues(alpha: 0.65)),
              minimumSize: const Size.fromHeight(46),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(
              _isLoadingExtraCheckout
                  ? 'Opening Checkout...'
                  : 'Pay All Paused (${pausedExtra.length}) — ₹$allAmount/mo',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildActivePlanFullPage(CreatorBillingStatus billing) {
    final isCancelled = billing.cancelAtPeriodEnd;
    final accentColor = isCancelled ? AppTheme.warning : AppTheme.success;
    final effectiveId = billing.effectivePlanId;
    final activeSpec = kTrimqaPlans.where((p) => p.id == effectiveId).firstOrNull;
    final planLabel = activeSpec != null
        ? 'Monthly Plan · ${activeSpec.name} (₹${formatInrPrice(activeSpec.priceInr)}/mo)'
        : (billing.hasActiveSubscription ? 'Monthly Plan' : 'Daily Pass');
    final priceTag = activeSpec != null
        ? '₹${formatInrPrice(activeSpec.priceInr)} / mo'
        : '${billing.passDaysRemaining} day${billing.passDaysRemaining == 1 ? '' : 's'} left';
    final DateTime? expiresAt = billing.subscriptionEndDate;
    final includedProjects = billing.effectiveIncludedProjects;
    final ent = billing.entitlements;

    return Column(
      key: const ValueKey('active_plan_card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(color: AppTheme.borderSubtle, height: 1),
        const SizedBox(height: 18),
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: accentColor.withValues(alpha: 0.45)),
              ),
              child: Text(
                isCancelled ? 'CANCELLED' : 'CURRENT PLAN',
                style: TextStyle(color: accentColor, fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.8),
              ),
            ),
            const Spacer(),
            Text(
              priceTag,
              style: TextStyle(color: accentColor, fontWeight: FontWeight.w800, fontSize: 15),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          planLabel,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
        ),
        const SizedBox(height: 6),
        Text(
          expiresAt != null
              ? '${isCancelled ? 'Access ends' : 'Current period ends'} on ${_formatDate(expiresAt)}.'
              : 'Your creator access is active.',
          style: TextStyle(fontSize: 14, color: AppTheme.textSecondary, height: 1.4),
        ),
        if (ent != null) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _PlanStatPill(
                label: '${ent.videosRemaining}/${ent.maxVideosPerMonth} AI videos left',
                color: AppTheme.primary,
              ),
              _PlanStatPill(
                label: '$includedProjects project${includedProjects == 1 ? '' : 's'} included',
                color: AppTheme.accent,
              ),
              _PlanStatPill(
                label: 'Max ${ent.maxVideoDurationSec ~/ 60}m${ent.maxVideoDurationSec % 60 > 0 ? ' ${ent.maxVideoDurationSec % 60}s' : ''} · ${ent.maxRevisionsPerVideo} rev',
                color: AppTheme.textSecondary,
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline_rounded, size: 17, color: AppTheme.textMuted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isCancelled
                    ? 'Your plan is cancelled and will not renew. No refund is issued.'
                    : 'Includes $includedProjects active project${includedProjects == 1 ? '' : 's'}. If you cancel this plan, you will NOT receive any refund.',
                style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.4),
              ),
            ),
          ],
        ),
        if (!isCancelled) ...[
          const SizedBox(height: 20),
          OutlinedButton.icon(
            key: const Key('billing.cancel.openSheetButton'),
            onPressed: _isCancelling ? null : () => _showCancelConfirmation(planLabel, expiresAt),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.error,
              side: BorderSide(color: AppTheme.error.withValues(alpha: 0.7)),
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: _isCancelling
                ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.error))
                : const Icon(Icons.cancel_outlined, size: 18),
            label: Text(_isCancelling ? 'Cancelling...' : 'Cancel Plan'),
          ),
        ],
      ],
    );
  }

  Widget _buildHorizontalPlansSection({String? currentPlanId}) {
    const rank = {'trial': 0, 'starter_500': 1, 'creator_1000': 2, 'pro_1500': 3};
    final currentRank = rank[currentPlanId] ?? 0;

    return Column(
      key: const ValueKey('unified_recharge_card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(color: AppTheme.borderSubtle, height: 1),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Text(
                currentPlanId != null ? 'Compare & Upgrade Plans' : 'Monthly Plans (Swipe to Compare)',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            Text(
              'Extra Project ₹650/mo',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Scroll horizontally across Starter (₹500), Creator (₹1,000), and Pro (₹1,500).',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          key: const Key('lock.plansRow'),
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (int i = 0; i < kTrimqaPlans.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                _buildPlanCard(
                  kTrimqaPlans[i],
                  isCurrentPlan: currentPlanId == kTrimqaPlans[i].id,
                  isHigherUpgrade: currentPlanId != null && (rank[kTrimqaPlans[i].id] ?? 0) > currentRank,
                  isLowerTier: currentPlanId != null && (rank[kTrimqaPlans[i].id] ?? 0) < currentRank,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.shield_outlined, size: 12, color: AppTheme.textMuted),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  'Opens in-app 180 Pay checkout · Instant activation',
                  style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPlanCard(
    TrimqaPlanSpec plan, {
    required bool isCurrentPlan,
    required bool isHigherUpgrade,
    required bool isLowerTier,
  }) {
    final isLoadingThis = _activeCheckoutPlanId == plan.id;
    final buttonDisabled = _activeCheckoutPlanId != null || isCurrentPlan;
    final priceStr = formatInrPrice(plan.priceInr);
    final buttonText = isLoadingThis
        ? 'Opening Checkout...'
        : isCurrentPlan
            ? 'Current Plan'
            : isHigherUpgrade
                ? 'Upgrade · ₹$priceStr/mo'
                : isLowerTier
                    ? 'Switch · ₹$priceStr/mo'
                    : 'Choose ${plan.name} · ₹$priceStr';

    return Container(
      key: Key('lock.planCard.${plan.id}'),
      width: 288,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isCurrentPlan
              ? AppTheme.success
              : plan.accentColor.withValues(alpha: plan.id == 'creator_1000' ? 0.85 : 0.45),
          width: isCurrentPlan || plan.id == 'creator_1000' ? 1.8 : 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: plan.accentColor.withValues(alpha: 0.10),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (isCurrentPlan ? AppTheme.success : plan.accentColor).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    isCurrentPlan ? 'ACTIVE' : plan.badge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: isCurrentPlan ? AppTheme.success : plan.accentColor,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                plan.projectsLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  plan.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '₹${formatInrPrice(plan.priceInr)}',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: plan.accentColor,
                ),
              ),
              Text(
                '/mo',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.background.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${plan.videosLabel} · ${plan.durationLabel}',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  '${plan.revisionsLabel} · ${plan.platformsLabel}',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final h in plan.highlights)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle_rounded, size: 15, color: plan.accentColor),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      h,
                      style: TextStyle(fontSize: 11.8, color: AppTheme.textPrimary, height: 1.3),
                    ),
                  ),
                ],
              ),
            ),
          for (final l in plan.lockedHighlights)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 15, color: AppTheme.textMuted),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      l,
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted, height: 1.3),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          FilledButton(
            key: Key('lock.planCta.${plan.id}'),
            onPressed: buttonDisabled ? null : () => _handlePlanCheckout(plan.id),
            style: FilledButton.styleFrom(
              backgroundColor: isCurrentPlan ? AppTheme.surface : plan.accentColor,
              foregroundColor: isCurrentPlan ? AppTheme.textSecondary : Colors.white,
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: isLoadingThis
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : Text(buttonText, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _PlanStatPill extends StatelessWidget {
  const _PlanStatPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
