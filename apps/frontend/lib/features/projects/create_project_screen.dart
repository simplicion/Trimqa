import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/config/app_config.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/social_api_client.dart';
import '../../core/payment/pay_bottom_sheet.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/brand_voice.dart';
import '../../data/models/project.dart';
import '../auth/auth_provider.dart';
import 'brand_voice_form.dart';
import 'project_provider.dart';

/// New project wizard:
/// Full-page wizard: Project Name -> Mandatory Style DNA & Voice -> Create.
class CreateProjectScreen extends ConsumerStatefulWidget {
  const CreateProjectScreen({super.key});

  @override
  ConsumerState<CreateProjectScreen> createState() => _CreateProjectScreenState();
}

class _CreateProjectScreenState extends ConsumerState<CreateProjectScreen> {
  int _step = 0;
  bool _saving = false;
  final _name = TextEditingController();
  BrandVoice _voice = BrandVoice(projectId: '');
  String? _pickedLogoPath;
  String _tz = 'UTC';

  @override
  void initState() {
    super.initState();
    final local = DateTime.now().timeZoneName;
    _tz = timezoneOptions.firstWhere((t) => t.endsWith(local), orElse: () => 'UTC');
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _validateStep() {
    if (_step == 0) {
      if (_name.text.trim().length < 2) {
        return 'Enter a project name (at least 2 characters).';
      }
      return null;
    }
    return validateMandatoryBrandVoice(_voice);
  }

  Future<bool> _unlockExtraSlotViaCheckout() async {
    final api = ref.read(socialApiProvider);
    final checkout = await api.createBillingCheckout(
      checkoutKind: 'new_extra_slot',
      slotCount: 1,
      returnUrl: AppConfig.oauthRedirectUri,
    );
    if (!mounted) return false;
    final paid = await PayBottomSheet.show(
      context,
      checkoutUrl: Uri.parse(checkout.checkoutUrl),
      returnUrl: AppConfig.oauthRedirectUri,
    );
    final sid = checkout.sessionId;
    var settled = paid;
    if (sid != null && sid.isNotEmpty) {
      for (final delayMs in const [0, 1000, 1500, 2000, 3000]) {
        if (delayMs > 0) await Future<void>.delayed(Duration(milliseconds: delayMs));
        try {
          final res = await api.verifyBillingSession(sid);
          if (res['settled'] == true) {
            settled = true;
            break;
          }
          final st = (res['status']?.toString() ?? '').toLowerCase();
          if (st == 'failed' || st == 'expired' || st == 'cancelled' || st == 'canceled') {
            settled = false;
            break;
          }
        } catch (_) {}
      }
    }
    if (settled) {
      await ref.read(sessionProvider.notifier).refreshEntitlement();
    }
    return settled;
  }

  Future<void> _create() async {
    setState(() => _saving = true);
    final input = CreateProjectInput(
      name: _name.text.trim(),
      description: '',
      socialServices: const ['content_calendar', 'short_form_video', 'publishing'],
      brandVoice: _voice,
      connectedAccountIds: const [],
      settings: ProjectSettings(approvalRequired: false, defaultTimezone: _tz),
    );
    Project? project;
    try {
      project = await ref.read(socialApiProvider).createProject(input);
    } on ApiException catch (e) {
      if (e.isPlanLocked && mounted) {
        await handlePlanLockError(context, ref, e);
      } else if (e.code == 'PROJECT_LIMIT_REACHED' && mounted) {
        final includedLimit = readCreatorBilling(ref)?.effectiveIncludedProjects ?? 1;
        if (!hasPlanFeature(ref, 'extra_projects')) {
          await guardPlanFeature(
            context,
            ref,
            featureKey: 'extra_projects',
            title: 'Project Limit Reached',
            message:
                'Starter includes 1 project. Upgrade to Pro (₹1,500/mo) for 2 projects + 80 AI videos/mo.',
            recommendedPlanId: 'pro_1500',
          );
        } else {
          final unlock = await confirm(
            context,
            title: 'Unlock Extra Project (₹$kExtraProjectPriceInr/mo)',
            message:
                'Your plan includes $includedLimit active project${includedLimit == 1 ? '' : 's'}. Pay ₹$kExtraProjectPriceInr/month to unlock and create "${input.name}" right now.',
            action: 'Pay ₹$kExtraProjectPriceInr',
          );
          if (unlock == true && mounted) {
            final unlocked = await _unlockExtraSlotViaCheckout();
            if (unlocked && mounted) {
              project = await guarded(
                context,
                () => ref.read(socialApiProvider).createProject(input),
              );
            }
          }
        }
      } else if (mounted) {
        showError(context, errorText(e));
      }
    } catch (e) {
      if (mounted) showError(context, errorText(e));
    }
    if (!mounted) return;
    if (project == null) {
      setState(() => _saving = false);
      return;
    }

    if (_pickedLogoPath != null) {
      try {
        await ref.read(socialApiProvider).uploadBrandLogo(project.id, _pickedLogoPath!);
      } catch (_) {}
    }

    setState(() => _saving = false);
    ref.invalidate(allProjectsProvider);
    ref.invalidate(projectListProvider);
    await ref.read(sessionProvider.notifier).refreshEntitlement();
    await ref.read(activeProjectIdProvider.notifier).select(project.id);
    if (!mounted) return;
    showInfo(context, '${project.name} created');
    context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final existingCount = ref.watch(allProjectsProvider).valueOrNull?.length ?? 0;
    final billing = watchCreatorBilling(ref);
    final includedLimit = billing?.effectiveIncludedProjects ?? 1;
    final canAddExtra = hasPlanFeature(ref, 'extra_projects');
    final unclaimedSlots = billing?.unclaimedExtraSlotsCount ?? 0;
    final needsExtraSlotPayment = existingCount >= includedLimit && unclaimedSlots == 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('New Project'),
      ),
      body: Column(
        children: [
          if (needsExtraSlotPayment)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
              ),
              child: Text(
                canAddExtra
                    ? 'Your plan covers $includedLimit project${includedLimit == 1 ? '' : 's'}. Creating Project #${existingCount + 1} prompts for ₹$kExtraProjectPriceInr/month via 180 Pay (+35 videos/mo).'
                    : 'Starter includes 1 project. Upgrade to Pro (₹1,500/mo) to run 2 isolated projects.',
                style: TextStyle(fontSize: 12.5, color: AppTheme.textPrimary, fontWeight: FontWeight.w600),
              ),
            )
          else if (existingCount >= includedLimit && unclaimedSlots > 0)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.success.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.success.withValues(alpha: 0.35)),
              ),
              child: Text(
                'You have $unclaimedSlots paid extra project slot${unclaimedSlots == 1 ? '' : 's'} ready — no extra charge needed.',
                style: TextStyle(fontSize: 12.5, color: AppTheme.success, fontWeight: FontWeight.w600),
              ),
            ),
          Expanded(
            child: Stepper(
        currentStep: _step,
        onStepTapped: (i) => i < _step ? setState(() => _step = i) : null,
        onStepCancel: _step == 0 ? null : () => setState(() => _step--),
        onStepContinue: () {
          final err = _validateStep();
          if (err != null) return showError(context, err);
          if (_step < 1) {
            setState(() => _step++);
          } else {
            _create();
          }
        },
        controlsBuilder: (context, d) => Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                key: Key(d.stepIndex == 1 ? 'project.createBtn' : 'project.nextBtn'),
                onPressed: _saving ? null : d.onStepContinue,
                child: _saving && d.stepIndex == 1
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(d.stepIndex == 1 ? 'Create Project' : 'Next'),
              ),
              if (d.onStepCancel != null)
                TextButton(
                  onPressed: _saving ? null : d.onStepCancel,
                  child: const Text('Back'),
                ),
            ],
          ),
        ),
        steps: [
          Step(
            title: const Text('Project Details'),
            isActive: _step >= 0,
            content: TextField(
              key: const Key('project.nameField'),
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: fieldDecoration(
                'Project name *',
                hint: 'e.g. Studio Daily, Brand Growth',
              ),
            ),
          ),
          Step(
            title: const Text('Style DNA & Voice'),
            subtitle: const Text('All fields required'),
            isActive: _step >= 1,
            content: BrandVoiceForm(
              initial: _voice,
              showBrandTypeSelector: false,
              onChanged: (v) => _voice = v,
              onLogoPicked: (path) => setState(() => _pickedLogoPath = path),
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
