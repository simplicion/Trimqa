import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/payment/pay_bottom_sheet.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/creator_billing.dart';
import '../auth/auth_provider.dart';
import '../auth/auth_repository.dart';
import '../projects/project_provider.dart';

/// Shown when the creator needs to recharge custom days or unlock the monthly plan.
/// Opens the 180 Pay checkout directly in-app via PayBottomSheet and verifies
/// settlement with the backend so access unlocks immediately on payment & app launch.
class FeatureLockView extends ConsumerStatefulWidget {
  const FeatureLockView({super.key});

  static (String, String) copyFor(LockReason? reason) => switch (reason) {
        LockReason.subscriptionExpired => (
            '3-Day Free Trial Expired',
            'Slide to choose custom days or drag to 28-30 days for the ₹1,499/month plan.'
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
            'Unlock Trimqa',
            'Choose custom days or slide all the way to 30 days for ₹1,499/month.'
          ),
      };

  @override
  ConsumerState<FeatureLockView> createState() => _FeatureLockViewState();
}

class _FeatureLockViewState extends ConsumerState<FeatureLockView> with WidgetsBindingObserver {
  int _selectedDays = 7;
  bool _isLoadingCheckout = false;
  bool _isLoadingExtraCheckout = false;
  bool _isCancelling = false;
  String? _pendingCheckoutSessionId;
  final Set<String> _selectedExtraProjectIds = <String>{};
  bool _initializedExtraSelection = false;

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
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    final sid = _pendingCheckoutSessionId;
    if (sid != null && sid.isNotEmpty) {
      ref.read(socialApiProvider).verifyBillingSession(sid).then((res) async {
        if (res['settled'] == true) {
          _pendingCheckoutSessionId = null;
          _initializedExtraSelection = false;
          _selectedExtraProjectIds.clear();
          await ref.read(sessionProvider.notifier).refreshEntitlement();
          ref.invalidate(allProjectsProvider);
          ref.invalidate(projectListProvider);
          if (mounted) showSuccess(context, 'Payment confirmed. Creator access unlocked.');
        }
      }).catchError((_) {});
    } else {
      ref.read(sessionProvider.notifier).refreshEntitlement();
    }
  }

  bool get _isMonthlyTier => _selectedDays >= 28;

  String _formatDate(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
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

  int _calculateRechargeAmount(int days) {
    if (days >= 28) return 1499;
    return ((days * 1499) / 28).round().clamp(54, 1499);
  }

  Future<void> _handleCheckout() async {
    final isMonthly = _isMonthlyTier;
    final type = isMonthly ? 'monthly' : 'recharge';
    final days = isMonthly ? 30 : _selectedDays;

    setState(() {
      _isLoadingCheckout = true;
    });

    CreatorCheckoutResult? checkout;
    try {
      final api = ref.read(socialApiProvider);
      checkout = await api.createBillingCheckout(
        type: type,
        days: days,
        returnUrl: AppConfig.oauthRedirectUri,
      );
      _pendingCheckoutSessionId = checkout.sessionId;

      final uri = Uri.parse(checkout.checkoutUrl);

      if (!mounted) return;

      // Open in-app 180 Pay bottom sheet directly (Web in-DOM or Mobile in-app WebView)
      final paid = await PayBottomSheet.show(
        context,
        checkoutUrl: uri,
        returnUrl: AppConfig.oauthRedirectUri,
      );

      // Verify 180 Pay session settlement server-side (even if user dismissed WebView
      // slightly early right after paying, polling confirms real settlement cleanly).
      final sid = checkout.sessionId;
      var verifiedPaid = paid;
      if (sid != null && sid.isNotEmpty) {
        const pollDelaysMs = [0, 1000, 1500, 2000, 3000, 4000, 5000];
        for (var attempt = 0; attempt < pollDelaysMs.length; attempt++) {
          if (pollDelaysMs[attempt] > 0) {
            await Future<void>.delayed(Duration(milliseconds: pollDelaysMs[attempt]));
          }
          try {
            final res = await api.verifyBillingSession(sid);
            if (res['settled'] == true) {
              verifiedPaid = true;
              _pendingCheckoutSessionId = null;
              break;
            }
            final st = (res['status']?.toString() ?? '').toLowerCase();
            if (st == 'failed' || st == 'expired' || st == 'cancelled' || st == 'canceled') {
              verifiedPaid = false;
              _pendingCheckoutSessionId = null;
              break;
            }
          } catch (_) {}
        }
      }

      if (verifiedPaid) {
        if (mounted) {
          showSuccess(context, 'Payment confirmed. Creator access unlocked.');
        }
      } else if (paid && sid != null && sid.isNotEmpty) {
        if (mounted) {
          showInfo(context, 'Payment submitted. Verification is still syncing — pull down in a moment if needed.', color: AppTheme.primary);
        }
      }
      await ref.read(sessionProvider.notifier).refreshEntitlement();
    } catch (e) {
      // Only fall back to external browser if creating checkout succeeded or wasn't opened in-app yet
      try {
        final fallbackCheckout = checkout ??
            await ref.read(socialApiProvider).createBillingCheckout(
              type: type,
              days: days,
              returnUrl: AppConfig.oauthRedirectUri,
            );
        final uri = Uri.parse(fallbackCheckout.checkoutUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          if (mounted) {
            showInfo(context, 'Payment page opened. Return to the app to verify automatically.', color: AppTheme.primary);
          }
        }
      } catch (fallbackErr) {
        if (mounted) {
          showError(context, 'Could not start checkout: $e');
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingCheckout = false;
        });
      }
    }
  }

  Future<void> _handleExtraProjectsCheckout({
    required String checkoutKind,
    List<String>? projectIds,
    int? slotCount,
  }) async {
    setState(() => _isLoadingExtraCheckout = true);
    CreatorCheckoutResult? checkout;
    try {
      final api = ref.read(socialApiProvider);
      checkout = await api.createBillingCheckout(
        checkoutKind: checkoutKind,
        projectIds: projectIds,
        slotCount: slotCount,
        returnUrl: AppConfig.oauthRedirectUri,
      );
      _pendingCheckoutSessionId = checkout.sessionId;
      final uri = Uri.parse(checkout.checkoutUrl);
      if (!mounted) return;

      final paid = await PayBottomSheet.show(
        context,
        checkoutUrl: uri,
        returnUrl: AppConfig.oauthRedirectUri,
      );

      final sid = checkout.sessionId;
      var verifiedPaid = paid;
      if (sid != null && sid.isNotEmpty) {
        const pollDelaysMs = [0, 1000, 1500, 2000, 3000, 4000];
        for (var attempt = 0; attempt < pollDelaysMs.length; attempt++) {
          if (pollDelaysMs[attempt] > 0) {
            await Future<void>.delayed(Duration(milliseconds: pollDelaysMs[attempt]));
          }
          try {
            final res = await api.verifyBillingSession(sid);
            if (res['settled'] == true) {
              verifiedPaid = true;
              _pendingCheckoutSessionId = null;
              break;
            }
            final st = (res['status']?.toString() ?? '').toLowerCase();
            if (st == 'failed' || st == 'expired' || st == 'cancelled' || st == 'canceled') {
              verifiedPaid = false;
              _pendingCheckoutSessionId = null;
              break;
            }
          } catch (_) {}
        }
      }

      if (verifiedPaid) {
        _initializedExtraSelection = false;
        _selectedExtraProjectIds.clear();
        await ref.read(sessionProvider.notifier).refreshEntitlement();
        ref.invalidate(allProjectsProvider);
        ref.invalidate(projectListProvider);
        if (mounted) {
          final count = projectIds?.length ?? slotCount ?? 1;
          showSuccess(
            context,
            checkoutKind == 'new_extra_slot'
                ? 'Extra project slot unlocked! You can now create a new project.'
                : 'Reactivated $count project${count == 1 ? '' : 's'} immediately.',
          );
        }
      } else if (paid && sid != null && sid.isNotEmpty && mounted) {
        showInfo(
          context,
          'Payment submitted. Verification is syncing — pull down to refresh in a moment.',
          color: AppTheme.primary,
        );
      }
    } catch (e) {
      if (mounted) showError(context, 'Could not complete project checkout: $e');
    } finally {
      if (mounted) setState(() => _isLoadingExtraCheckout = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider).valueOrNull;
    final ent = session?.entitlement;
    final billing = ent?.creatorBilling;
    final (defaultTitle, defaultBody) = FeatureLockView.copyFor(ent?.lockReason);

    final hasActivePlan = billing?.hasActivePlan == true;
    final title = hasActivePlan
        ? (billing?.hasActiveSubscription == true ? 'Monthly Creator Plan' : 'Active Daily Pass')
        : (billing?.isTrial == true && billing?.trialDaysRemaining != 0
            ? '3-Day Free Trial'
            : defaultTitle);
    final body = hasActivePlan
        ? (billing?.cancelAtPeriodEnd == true
            ? 'Cancellation is scheduled with no refund.'
            : 'You are currently on an active plan.')
        : (ent?.message ?? defaultBody);

    final rechargeCost = _calculateRechargeAmount(_selectedDays);
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Column(
          children: [
            // Top Header: Back button when opened from Profile, Sign out when locked
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (canPop)
                    IconButton(
                      icon: Icon(Icons.arrow_back_rounded, color: AppTheme.textPrimary),
                      onPressed: () => Navigator.of(context).pop(),
                    )
                  else
                    const SizedBox(width: 40),
                  if (!canPop)
                    TextButton.icon(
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
                      color: AppTheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppTheme.primary.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      'TRIMQA CREATOR',
                      style: TextStyle(
                        color: AppTheme.primary,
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

                // Active plan summary + Cancel (no refund) OR 1–30 day slider when inactive
                if (hasActivePlan && billing != null)
                  _buildActivePlanCard(billing)
                else
                  _buildUnifiedPlanCard(rechargeCost),
                if (billing != null) ...[
                  const SizedBox(height: 16),
                  _buildProjectsBillingCard(billing),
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
);
  }

  Widget _buildActivePlanCard(dynamic billing) {
    final isMonthly = billing.hasActiveSubscription == true;
    final isCancelled = billing.cancelAtPeriodEnd == true;
    final accentColor = isCancelled ? AppTheme.warning : AppTheme.success;
    final planLabel = isMonthly ? 'Monthly Plan (₹1,499/mo)' : 'Daily Pass';
    final DateTime? expiresAt = billing.subscriptionEndDate as DateTime?;
    final int daysLeft = billing.passDaysRemaining as int;

    return Container(
      key: const ValueKey('active_plan_card'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accentColor.withValues(alpha: 0.65), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
                isMonthly ? '₹1,499 / mo' : '$daysLeft day${daysLeft == 1 ? '' : 's'} left',
                style: TextStyle(color: accentColor, fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            planLabel,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 6),
          Text(
            expiresAt != null
                ? '${isCancelled ? 'Access ends' : 'Current period ends'} on ${_formatDate(expiresAt)}.'
                : 'Your creator access is active.',
            style: TextStyle(fontSize: 13.5, color: AppTheme.textSecondary, height: 1.35),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 17, color: AppTheme.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isCancelled
                        ? 'Your plan is cancelled and will not renew. No refund is issued.'
                        : 'If you cancel this plan, you will NOT receive any refund.',
                    style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
          if (!isCancelled) ...[
            const SizedBox(height: 18),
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
      ),
    );
  }

  Widget _buildProjectsBillingCard(CreatorBillingStatus billing) {
    final allProjects = billing.projectsBilling;
    final pausedExtra = allProjects.where((p) => p.canSelectForPayment).toList();
    if (!_initializedExtraSelection && pausedExtra.isNotEmpty) {
      _selectedExtraProjectIds
        ..clear()
        ..addAll(pausedExtra.map((p) => p.projectId));
      _initializedExtraSelection = true;
    }

    final validSelected = pausedExtra
        .where((p) => _selectedExtraProjectIds.contains(p.projectId))
        .map((p) => p.projectId)
        .toList();
    final selectedCost = validSelected.length * billing.extraProjectPriceInr;

    return Container(
      key: const ValueKey('projects_billing_card'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: pausedExtra.isNotEmpty
              ? AppTheme.warning.withValues(alpha: 0.55)
              : AppTheme.borderSubtle,
          width: 1.3,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.workspaces_rounded,
                size: 18,
                color: pausedExtra.isNotEmpty ? AppTheme.warning : AppTheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Projects & Extra Slots',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${billing.baseIncludedProjects} Included · ₹${billing.extraProjectPriceInr}/extra',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Your base plan includes ${billing.baseIncludedProjects} active projects. Add unlimited extra projects at ₹${billing.extraProjectPriceInr}/month each.',
            style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.35),
          ),
          if (billing.unclaimedExtraSlotsCount > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.success.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.success.withValues(alpha: 0.35)),
              ),
              child: Text(
                '${billing.unclaimedExtraSlotsCount} paid extra project slot${billing.unclaimedExtraSlotsCount == 1 ? '' : 's'} ready to use when creating a new project.',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.success),
              ),
            ),
          ],
          if (allProjects.isNotEmpty) ...[
            const SizedBox(height: 12),
            if (pausedExtra.length > 1)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Select projects to reactivate (${validSelected.length}/${pausedExtra.length})',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (validSelected.length == pausedExtra.length) {
                          _selectedExtraProjectIds.clear();
                        } else {
                          _selectedExtraProjectIds
                            ..clear()
                            ..addAll(pausedExtra.map((p) => p.projectId));
                        }
                      });
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(validSelected.length == pausedExtra.length ? 'Clear' : 'Select All'),
                  ),
                ],
              ),
            const SizedBox(height: 6),
            for (final p in allProjects)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: p.isPaused
                        ? AppTheme.warning.withValues(alpha: 0.45)
                        : AppTheme.borderSubtle,
                  ),
                ),
                child: Row(
                  children: [
                    if (p.canSelectForPayment)
                      Checkbox(
                        key: Key('billing.extraProjectCheckbox.${p.projectId}'),
                        value: _selectedExtraProjectIds.contains(p.projectId),
                        onChanged: _isLoadingExtraCheckout
                            ? null
                            : (checked) {
                                setState(() {
                                  if (checked == true) {
                                    _selectedExtraProjectIds.add(p.projectId);
                                  } else {
                                    _selectedExtraProjectIds.remove(p.projectId);
                                  }
                                });
                              },
                        visualDensity: VisualDensity.compact,
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(right: 10, left: 4),
                        child: Icon(
                          p.isActive ? Icons.check_circle_rounded : Icons.pause_circle_outline_rounded,
                          size: 18,
                          color: p.isActive ? AppTheme.success : AppTheme.warning,
                        ),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            p.slotKind == 'base'
                                ? (p.isActive ? 'Included in Base Plan' : 'Paused (Base Plan expired)')
                                : p.isActive
                                    ? 'Extra Project · Active${p.extraAccessExpiresAt != null ? ' until ${_formatDate(p.extraAccessExpiresAt!)}' : ''}'
                                    : 'Project is paused · Pay ₹${billing.extraProjectPriceInr}/mo to reactivate',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: p.isPaused ? AppTheme.warning : AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: (p.isActive ? AppTheme.success : AppTheme.warning).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        p.isActive
                            ? (p.slotKind == 'base' ? 'BASE' : 'ACTIVE')
                            : 'PAUSED',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: p.isActive ? AppTheme.success : AppTheme.warning,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (pausedExtra.isNotEmpty) ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('billing.paySelectedExtraBtn'),
              onPressed: (_isLoadingExtraCheckout || validSelected.isEmpty)
                  ? null
                  : () => _handleExtraProjectsCheckout(
                        checkoutKind: 'extra_projects',
                        projectIds: validSelected,
                      ),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.warning,
                foregroundColor: Colors.black,
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: _isLoadingExtraCheckout
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                    )
                  : const Icon(Icons.bolt_rounded, size: 18),
              label: Text(
                validSelected.isEmpty
                    ? 'Select at least 1 paused project'
                    : 'Pay ₹$selectedCost to Reactivate ${validSelected.length} Project${validSelected.length == 1 ? '' : 's'}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('billing.addExtraSlotBtn'),
            onPressed: _isLoadingExtraCheckout
                ? null
                : () => _handleExtraProjectsCheckout(
                      checkoutKind: 'new_extra_slot',
                      slotCount: 1,
                    ),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.primary,
              side: BorderSide(color: AppTheme.primary.withValues(alpha: 0.45)),
              minimumSize: const Size.fromHeight(42),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.add_circle_outline_rounded, size: 17),
            label: Text('Unlock +1 Extra Project Slot (₹${billing.extraProjectPriceInr}/mo)'),
          ),
        ],
      ),
    );
  }

  Widget _buildUnifiedPlanCard(int rechargeCost) {
    final isMonthly = _isMonthlyTier;
    final activeColor = isMonthly ? AppTheme.primary : AppTheme.accent;
    final priceLabel = isMonthly ? '₹1,499 / mo' : '₹$rechargeCost';
    final slideLabel = isMonthly
        ? 'Slide for Monthly — ₹1,499/mo'
        : 'Slide to Pay — ₹$rechargeCost';

    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      key: const ValueKey('unified_recharge_card'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: activeColor.withValues(alpha: 0.7), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: activeColor.withValues(alpha: 0.12),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: activeColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: activeColor.withValues(alpha: 0.45)),
                  ),
                  child: Text(
                    isMonthly ? 'MONTHLY PLAN' : 'PAY AS YOU GO',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: activeColor,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  isMonthly ? '30 Days Full Access' : '~ ₹54 / day',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: activeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            isMonthly ? 'Monthly Creator Plan' : 'Recharge & Use Pass',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.bold,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            isMonthly
                ? 'Full unlimited studio access unlocked at ₹1,499 per month.'
                : 'Choose custom days below, or slide up to 28-30 days for the ₹1,499/month plan.',
            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.35),
          ),
          const SizedBox(height: 14),

          // Days Slider (1 to 30 days)
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: activeColor,
              inactiveTrackColor: AppTheme.border,
              thumbColor: Colors.white,
              overlayColor: activeColor.withValues(alpha: 0.22),
              trackHeight: 7,
              thumbShape: _GlowingSliderThumbShape(ringColor: activeColor),
            ),
            child: Slider(
              key: const Key('lock.daysSlider'),
              value: _selectedDays.toDouble(),
              min: 1,
              max: 30,
              divisions: 29,
              onChanged: (val) {
                setState(() {
                  _selectedDays = val.round();
                });
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    '1 Day (₹54)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '30 Days (₹1,499/mo)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Summary Box (shows selected days OR automatic Monthly Plan at 28-30 days)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: activeColor.withValues(alpha: 0.25)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isMonthly ? 'Monthly Plan' : 'Custom Access',
                        style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isMonthly
                            ? '30 Days Full Access'
                            : '$_selectedDays Day${_selectedDays > 1 ? 's' : ''} Access',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  priceLabel,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: activeColor,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          _SlideToPayButton(
            label: slideLabel,
            hint: isMonthly
                ? 'Slide handle right or tap to subscribe at ₹1,499/month'
                : 'Slide handle right or tap to activate $_selectedDays-day pass',
            accentColor: activeColor,
            isLoading: _isLoadingCheckout,
            onSlideComplete: _handleCheckout,
          ),
          const SizedBox(height: 10),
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
      ),
    );
  }
}

class _GlowingSliderThumbShape extends SliderComponentShape {
  const _GlowingSliderThumbShape({required this.ringColor});

  final Color ringColor;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(24, 24);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    canvas.drawCircle(
      center,
      13,
      Paint()..color = ringColor.withValues(alpha: 0.22),
    );
    canvas.drawCircle(
      center,
      9.5,
      Paint()..color = ringColor,
    );
    canvas.drawCircle(
      center,
      5.5,
      Paint()..color = Colors.white,
    );
  }
}

/// Interactive "Slide to Subscribe / Recharge" slider button.
/// Supports smooth dragging with mouse or touch, progress fill, glowing handle,
/// shimmering chevrons, tap fallback, and haptic feedback.
class _SlideToPayButton extends StatefulWidget {
  const _SlideToPayButton({
    required this.label,
    required this.hint,
    required this.accentColor,
    required this.isLoading,
    required this.onSlideComplete,
  });

  final String label;
  final String hint;
  final Color accentColor;
  final bool isLoading;
  final VoidCallback onSlideComplete;

  @override
  State<_SlideToPayButton> createState() => _SlideToPayButtonState();
}

class _SlideToPayButtonState extends State<_SlideToPayButton>
    with TickerProviderStateMixin {
  late final AnimationController _animController;
  late final AnimationController _shimmerController;
  late Animation<double> _slideAnimation;
  double _dragPosition = 0.0;
  bool _isCompleted = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )..addListener(() {
        setState(() {
          _dragPosition = _slideAnimation.value;
        });
      });

    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _animController.dispose();
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _SlideToPayButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isLoading && oldWidget.isLoading && _isCompleted) {
      _resetSlider();
    }
  }

  void _resetSlider() {
    if (mounted) {
      setState(() {
        _isCompleted = false;
        _dragPosition = 0.0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const double trackHeight = 52.0;
    const double knobSize = 44.0;
    const double knobMargin = 4.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final maxDrag = (constraints.maxWidth - knobSize - (knobMargin * 2))
                .clamp(0.0, double.infinity);
            final progress =
                maxDrag > 0 ? (_dragPosition / maxDrag).clamp(0.0, 1.0) : 0.0;

            return GestureDetector(
              onHorizontalDragUpdate: widget.isLoading || _isCompleted
                  ? null
                  : (details) {
                      if (_animController.isAnimating) _animController.stop();
                      setState(() {
                        _dragPosition =
                            (_dragPosition + details.delta.dx).clamp(0.0, maxDrag);
                      });
                    },
              onHorizontalDragEnd: widget.isLoading || _isCompleted
                  ? null
                  : (details) {
                      final currProgress =
                          maxDrag > 0 ? (_dragPosition / maxDrag) : 0.0;
                      if (currProgress >= 0.78) {
                        setState(() {
                          _dragPosition = maxDrag;
                          _isCompleted = true;
                        });
                        HapticFeedback.mediumImpact();
                        widget.onSlideComplete();
                      } else {
                        _slideAnimation = Tween<double>(
                          begin: _dragPosition,
                          end: 0.0,
                        ).animate(
                          CurvedAnimation(
                            parent: _animController,
                            curve: Curves.easeOutCubic,
                          ),
                        );
                        _animController.forward(from: 0.0);
                      }
                    },
              onTap: widget.isLoading || _isCompleted
                  ? null
                  : () {
                      _slideAnimation = Tween<double>(
                        begin: _dragPosition,
                        end: maxDrag,
                      ).animate(
                        CurvedAnimation(
                          parent: _animController,
                          curve: Curves.easeInOutCubic,
                        ),
                      );
                      _animController.forward(from: 0.0).then((_) {
                        if (mounted) {
                          setState(() {
                            _isCompleted = true;
                          });
                          HapticFeedback.mediumImpact();
                          widget.onSlideComplete();
                        }
                      });
                    },
              child: Container(
                height: trackHeight,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Color.lerp(
                    widget.accentColor.withValues(alpha: 0.12),
                    widget.accentColor.withValues(alpha: 0.28),
                    progress,
                  ),
                  borderRadius: BorderRadius.circular(trackHeight / 2),
                  border: Border.all(
                    color: widget.accentColor
                        .withValues(alpha: 0.4 + (0.4 * progress)),
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: widget.accentColor
                          .withValues(alpha: 0.15 + (0.2 * progress)),
                      blurRadius: 14,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    // Filled track behind knob
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: (knobMargin + _dragPosition + (knobSize / 2))
                          .clamp(0.0, constraints.maxWidth),
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(trackHeight / 2),
                          gradient: LinearGradient(
                            colors: [
                              widget.accentColor.withValues(alpha: 0.3),
                              widget.accentColor.withValues(alpha: 0.65),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Centered Text Label & Shimmer Chevrons
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 54, right: 16),
                        child: AnimatedBuilder(
                          animation: _shimmerController,
                          builder: (context, child) {
                            final shimmerVal = _shimmerController.value;
                            return Opacity(
                              opacity:
                                  (1.0 - (progress * 1.6)).clamp(0.0, 1.0),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Text(
                                      widget.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        letterSpacing: 0.2,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: List.generate(3, (i) {
                                      final chevronOpacity =
                                          ((shimmerVal + (i * 0.25)) % 1.0);
                                      return Opacity(
                                        opacity: (0.35 + (0.65 * chevronOpacity))
                                            .clamp(0.0, 1.0),
                                        child: Icon(
                                          Icons.chevron_right_rounded,
                                          size: 16,
                                          color: widget.accentColor,
                                        ),
                                      );
                                    }),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),

                    // Draggable Knob / Handle
                    Positioned(
                      left: knobMargin + _dragPosition,
                      top: knobMargin,
                      child: Container(
                        width: knobSize,
                        height: knobSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [
                              Color.lerp(widget.accentColor, Colors.white, 0.28)!,
                              widget.accentColor,
                            ],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.45),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: widget.accentColor.withValues(alpha: 0.55),
                              blurRadius: 12,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Center(
                          child: widget.isLoading
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  _isCompleted
                                      ? Icons.check_rounded
                                      : Icons.arrow_forward_rounded,
                                  size: 21,
                                  color: Colors.white,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),

        const SizedBox(height: 8),

        // Hint under slider
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.swipe_right_alt_rounded,
                size: 13, color: AppTheme.textMuted),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                widget.hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: AppTheme.textMuted,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
