import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/creator_billing.dart';
import '../../features/auth/auth_provider.dart';
import '../../features/projects/project_provider.dart';
import '../config/app_config.dart';
import '../network/api_exception.dart';
import '../payment/pay_bottom_sheet.dart';
import '../providers.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Formats an INR amount with thousands separator (e.g. `1000 -> "1,000"`).
String formatInrPrice(int amount) {
  final s = amount.toString();
  if (s.length <= 3) return s;
  return '${s.substring(0, s.length - 3)},${s.substring(s.length - 3)}';
}

/// Descriptor for the 3 Trimqa monthly pricing plans displayed horizontally across paywall & upgrade surfaces.
class TrimqaPlanSpec {
  const TrimqaPlanSpec({
    required this.id,
    required this.name,
    required this.priceInr,
    required this.badge,
    required this.accentColor,
    required this.projectsLabel,
    required this.videosLabel,
    required this.durationLabel,
    required this.revisionsLabel,
    required this.platformsLabel,
    required this.highlights,
    this.lockedHighlights = const [],
  });

  final String id; // 'starter_500' | 'creator_1000' | 'pro_1500'
  final String name;
  final int priceInr;
  final String badge;
  final Color accentColor;
  final String projectsLabel;
  final String videosLabel;
  final String durationLabel;
  final String revisionsLabel;
  final String platformsLabel;
  final List<String> highlights;
  final List<String> lockedHighlights;
}

const List<TrimqaPlanSpec> kTrimqaPlans = [
  TrimqaPlanSpec(
    id: 'starter_500',
    name: 'Starter',
    priceInr: 499,
    badge: 'SOLO CREATOR',
    accentColor: Color(0xFF38BDF8),
    projectsLabel: '1 Project',
    videosLabel: '35 AI Videos / mo',
    durationLabel: 'Max 1m 30s',
    revisionsLabel: '1 Revision / video',
    platformsLabel: 'Any 1 Platform',
    highlights: [
      '35 Short Videos / mo (Normal, 2D & Captions, max 90s each)',
      '35 Carousels & 35 Text Posts / mo',
      '1 Project · Any 1 Connected Platform',
      '1 Content Calendar · 1 Revision per video',
      'AI Command Center, URL Import & Teleprompter',
      'Comment Funnel Auto-DM, Trend Lab & Manual Share',
    ],
  ),
  TrimqaPlanSpec(
    id: 'creator_1000',
    name: 'Creator',
    priceInr: 999,
    badge: 'ALL FEATURES',
    accentColor: Color(0xFFEA580C),
    projectsLabel: '1 Project',
    videosLabel: '45 AI Videos / mo',
    durationLabel: 'Max 3m 00s',
    revisionsLabel: '3 Revisions / video',
    platformsLabel: 'All Platforms',
    highlights: [
      'Everything in Starter, plus:',
      '45 AI Videos / mo (Normal, 2D, 3D & Captions, max 3 min)',
      'Unlimited Content Calendars · 3 Revisions per video',
      'All Social Platforms Connected on 1 Brand Project',
      'Shared Content, Direct Auto-Post & Autopilot',
      'Existing Post Auto-DM, Full Trend Lab · Extra projects ₹650',
    ],
  ),
  TrimqaPlanSpec(
    id: 'pro_1500',
    name: 'Pro',
    priceInr: 1499,
    badge: '2 PROJECTS · SAVE ₹150',
    accentColor: Color(0xFF22C55E),
    projectsLabel: '2 Projects',
    videosLabel: '80 AI Videos / mo',
    durationLabel: 'Max 3m 00s',
    revisionsLabel: '3 Revisions / video',
    platformsLabel: 'All Platforms',
    highlights: [
      'Everything in Starter & Creator, plus:',
      '2 Isolated Projects Included (Save ₹150 / mo)',
      '80 AI Videos / mo (45 + 35 bundled, max 3 min)',
      '3 Revisions per video · Unlimited Carousels & Calendars',
      'Every Extra ₹650 Project adds +35 AI Videos / mo',
      'Full AI Studio (Normal, 2D & 3D), Autopilot & Priority Render Queue',
    ],
  ),
];

CreatorBillingStatus? readCreatorBilling(WidgetRef ref) =>
    ref.read(sessionProvider).valueOrNull?.entitlement.creatorBilling;

CreatorBillingStatus? watchCreatorBilling(WidgetRef ref) =>
    ref.watch(sessionProvider).valueOrNull?.entitlement.creatorBilling;

/// Synchronous check against the signed-in user's centralized [PlanEntitlements].
/// Returns true only when billing status is uninitialized (e.g. isolated unit tests without session).
bool hasPlanFeature(WidgetRef ref, String featureKey) {
  final billing = readCreatorBilling(ref);
  if (billing == null) return true;
  return billing.hasFeature(featureKey);
}

/// Checks [featureKey]; if locked on the active plan, opens the in-app Upgrade Bottom Sheet cleanly and returns false.
Future<bool> guardPlanFeature(
  BuildContext context,
  WidgetRef ref, {
  required String featureKey,
  required String title,
  String? message,
  String? recommendedPlanId,
}) async {
  if (hasPlanFeature(ref, featureKey)) return true;
  final billing = readCreatorBilling(ref);
  final targetPlan = recommendedPlanId ??
      ((featureKey == 'extra_projects' &&
              (billing?.effectivePlanId == 'starter_500' || billing?.effectivePlanId == 'trial'))
          ? 'pro_1500'
          : 'creator_1000');
  await showPlanUpgradeBottomSheet(
    context,
    ref,
    title: title,
    message: message ??
        'This feature unlocks on Creator (₹999/mo) and Pro (₹1,499/mo with 2 projects).',
    requiredPlanId: targetPlan,
    featureKey: featureKey,
  );
  return false;
}

/// Inspects an HTTP/Dio error and automatically opens the Upgrade Bottom Sheet when backend returned `403 PLAN_*`.
Future<bool> handlePlanLockError(
  BuildContext context,
  WidgetRef ref,
  Object error,
) async {
  if (error is ApiException && error.isPlanLocked) {
    await showPlanUpgradeBottomSheet(
      context,
      ref,
      title: _titleForCodeOrFeature(error.code, error.lockedFeature),
      message: error.message,
      requiredPlanId: error.requiredPlanId ?? 'creator_1000',
      featureKey: error.lockedFeature,
    );
    return true;
  }
  return false;
}

String _titleForCodeOrFeature(String? code, String? feature) {
  if (code == 'PLAN_QUOTA_EXCEEDED') return 'Monthly Video Limit Reached';
  if (code == 'PLAN_DURATION_EXCEEDED') return 'Video Duration Limit';
  if (code == 'PLAN_REVISION_LIMIT_REACHED') return 'Revision Limit Reached';
  return switch (feature) {
    'video_3d' => '3D AI Videos Locked',
    'carousel_brand_custom' => 'Brand Custom Carousel Templates Locked',
    'auto_post' => 'Auto-Posting & Schedule Locked',
    'autopilot' || 'content_automation' => 'Automations Locked',
    'shared_content' => 'Shared Content Locked',
    'engagement_existing_post' => 'Existing Post Automation Locked',
    'trend_draft_from_idea' => 'Draft from Idea Locked',
    'trend_generate_identity' => 'Generate from Identity Locked',
    'multi_platform' => 'Multiple Platforms Locked',
    'extra_projects' => 'Project Limit Reached',
    'delete_created_video' => 'Created Videos Cannot Be Deleted',
    _ => 'Upgrade Required',
  };
}

/// Executes 180 Pay checkout for [planId] (`starter_500`, `creator_1000`, `pro_1500`) and refreshes session.
Future<bool> startPlanCheckout(
  BuildContext context,
  WidgetRef ref, {
  required String planId,
}) async {
  final api = ref.read(socialApiProvider);
  try {
    final checkout = await api.createBillingCheckout(
      type: 'monthly',
      planId: planId,
      days: 30,
      returnUrl: AppConfig.oauthRedirectUri,
    );
    if (!context.mounted) return false;
    final uri = Uri.parse(checkout.checkoutUrl);
    final paid = await PayBottomSheet.show(
      context,
      checkoutUrl: uri,
      returnUrl: AppConfig.oauthRedirectUri,
    );
    final sid = checkout.sessionId;
    var verified = paid;
    if (sid != null && sid.isNotEmpty) {
      for (final delayMs in const [0, 1000, 1500, 2000, 3000]) {
        if (delayMs > 0) await Future<void>.delayed(Duration(milliseconds: delayMs));
        try {
          final res = await api.verifyBillingSession(sid);
          if (res['settled'] == true) {
            verified = true;
            break;
          }
          final st = (res['status']?.toString() ?? '').toLowerCase();
          if (st == 'failed' || st == 'expired' || st == 'cancelled' || st == 'canceled') {
            verified = false;
            break;
          }
        } catch (_) {}
      }
    }
    await ref.read(sessionProvider.notifier).refreshEntitlement();
    ref.invalidate(allProjectsProvider);
    ref.invalidate(projectListProvider);
    if (verified && context.mounted) {
      final refreshedBilling = ref.read(sessionProvider).valueOrNull?.entitlement.creatorBilling;
      final successMsg = (refreshedBilling?.isTrial == true || checkout.trialDays > 0)
          ? '48-Hour Trial Active! Your Trimqa access is now unlocked.'
          : 'Plan activated! New features and limits are now active.';
      showSuccess(context, successMsg);
    }
    return verified;
  } catch (e) {
    if (e.toString().contains('http')) {
      try {
        final fallback = await api.createBillingCheckout(
          type: 'monthly',
          planId: planId,
          days: 30,
          returnUrl: AppConfig.oauthRedirectUri,
        );
        final uri = Uri.parse(fallback.checkoutUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          return false;
        }
      } catch (_) {}
    }
    if (context.mounted) showError(context, 'Could not start upgrade checkout: ${errorText(e)}');
    return false;
  }
}

/// Unified In-App Upgrade Bottom Sheet shown when tapping any locked feature, exceeding duration/quota, or hitting 403 PLAN_*.
Future<bool> showPlanUpgradeBottomSheet(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required String message,
  String requiredPlanId = 'creator_1000',
  String? featureKey,
}) async {
  final billing = readCreatorBilling(ref);
  final currentPlanId = billing?.effectivePlanId ?? 'starter_500';
  final upgraded = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => _PlanUpgradeSheetBody(
      title: title,
      message: message,
      currentPlanId: currentPlanId,
      recommendedPlanId: requiredPlanId,
      onSelectPlan: (selectedId) async {
        final ok = await startPlanCheckout(sheetCtx, ref, planId: selectedId);
        if (ok && sheetCtx.mounted) {
          Navigator.of(sheetCtx).pop(true);
        }
      },
    ),
  );
  return upgraded == true;
}

class _PlanUpgradeSheetBody extends StatefulWidget {
  const _PlanUpgradeSheetBody({
    required this.title,
    required this.message,
    required this.currentPlanId,
    required this.recommendedPlanId,
    required this.onSelectPlan,
  });

  final String title;
  final String message;
  final String currentPlanId;
  final String recommendedPlanId;
  final Future<void> Function(String planId) onSelectPlan;

  @override
  State<_PlanUpgradeSheetBody> createState() => _PlanUpgradeSheetBodyState();
}

class _PlanUpgradeSheetBodyState extends State<_PlanUpgradeSheetBody> {
  String? _busyPlanId;

  @override
  Widget build(BuildContext context) {
    final upgradePlans = kTrimqaPlans.where((p) {
      if (widget.currentPlanId == 'creator_1000') return p.id == 'pro_1500';
      return p.id == 'creator_1000' || p.id == 'pro_1500';
    }).toList();

    return SafeArea(
      child: Container(
        padding: AppSpacing.sheetPadding,
        decoration: AppDecorations.sheet(),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AppSheetGrabHandle(),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: AppDecorations.iconBadge(AppTheme.primary, radius: 12),
                    child: Icon(Icons.workspace_premium_rounded, color: AppTheme.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, style: AppTextStyles.sheetTitle(AppTheme.textPrimary)),
                        const SizedBox(height: 2),
                        Text(
                          'Upgrade your plan to unlock immediately',
                          style: AppTextStyles.caption(AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _busyPlanId != null ? null : () => Navigator.of(context).pop(false),
                    icon: Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: AppRadius.mdAll,
                  border: Border.all(color: AppTheme.border),
                ),
                child: Text(
                  widget.message,
                  style: TextStyle(fontSize: 13, color: AppTheme.textPrimary, height: 1.38),
                ),
              ),
              const SizedBox(height: 14),
              for (final plan in upgradePlans) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: AppRadius.mdAll,
                    border: Border.all(
                      color: plan.id == widget.recommendedPlanId
                          ? plan.accentColor
                          : AppTheme.border,
                      width: plan.id == widget.recommendedPlanId ? 1.5 : 1,
                    ),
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
                                color: plan.accentColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                plan.badge,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: plan.accentColor,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '₹${formatInrPrice(plan.priceInr)}/mo',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${plan.name} · ${plan.projectsLabel} · ${plan.videosLabel}',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${plan.durationLabel} · ${plan.revisionsLabel} · ${plan.platformsLabel}',
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 10),
                      FilledButton(
                        key: Key('upgradeSheet.select.${plan.id}'),
                        style: FilledButton.styleFrom(
                          backgroundColor: plan.accentColor,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(44),
                          shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
                        ),
                        onPressed: _busyPlanId != null
                            ? null
                            : () async {
                                setState(() => _busyPlanId = plan.id);
                                await widget.onSelectPlan(plan.id);
                                if (mounted) setState(() => _busyPlanId = null);
                              },
                        child: Text(
                          _busyPlanId == plan.id
                              ? 'Opening Checkout…'
                              : 'Upgrade to ${plan.name} — ₹${formatInrPrice(plan.priceInr)}/mo',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
