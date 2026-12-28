import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/config/app_config.dart';
import '../../core/content_languages.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/social_api_client.dart';
import '../../core/payment/pay_bottom_sheet.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/brand_voice.dart';
import '../../data/models/project.dart';
import '../../data/repositories/brand_catalog_repository.dart';
import '../auth/auth_provider.dart';
import 'brand_input_widgets.dart';
import 'brand_voice_form.dart';
import 'project_provider.dart';

/// Playful 3-step bottom-sheet flow for creating and locking in a brand-new Project:
///   Step 1: Project Name, Profile Picture / Logo, Primary & Secondary Colors -> creates project (`projectSetupCompleted: false, setupStep: 2`)
///   Step 2 (Unskippable): Content Languages, 160+ Industries, What You Do & Who You Help (100-1000), 45+ Tones
///   Step 3 (Unskippable): 150+ Primary Goals, Target Audience (100-1000), 1,050+ Content Pillars, Words/Vibes to Avoid (10-100)
class ProjectCreationSheetFlow {
  ProjectCreationSheetFlow._();

  static WeakReference<BuildContext>? _openStep1Context;
  static DateTime? _openingStep1At;

  static bool get _isStep1Mounted {
    final ctx = _openStep1Context?.target;
    if (ctx != null && ctx.mounted) return true;
    final at = _openingStep1At;
    return at != null && DateTime.now().difference(at) < const Duration(seconds: 2);
  }

  /// Opens Step 1 bottom sheet cleanly, then chains immediately into Step 2 -> Step 3.
  static Future<Project?> show(BuildContext context, WidgetRef ref) async {
    if (_isStep1Mounted || !context.mounted) return null;
    _openingStep1At = DateTime.now();
    Project? created;
    try {
      created = await AppBottomSheet.show<Project>(
        context: context,
        title: 'Create New Project',
        subtitle: 'Step 1 of 3 · Name & signature look',
        icon: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppTheme.primary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 18),
        ),
        builder: (sheetCtx) {
          _openingStep1At = null;
          _openStep1Context = WeakReference(sheetCtx);
          return _Step1CreateProjectSheet(parentRef: ref);
        },
      );
    } finally {
      _openingStep1At = null;
      _openStep1Context = null;
    }
    if (created != null && context.mounted) {
      await ProjectSetupCompletionSheet.show(
        context,
        ref,
        project: created,
        initialStep: 2,
        fromStep1Handoff: true,
      );
    }
    return created;
  }
}

class _Step1CreateProjectSheet extends ConsumerStatefulWidget {
  const _Step1CreateProjectSheet({required this.parentRef});

  final WidgetRef parentRef;

  @override
  ConsumerState<_Step1CreateProjectSheet> createState() =>
      _Step1CreateProjectSheetState();
}

class _Step1CreateProjectSheetState
    extends ConsumerState<_Step1CreateProjectSheet> {
  final _name = TextEditingController();
  String? _primaryHex = '#4F46E5';
  String? _secondaryHex = '#06B6D4';
  String? _pickedLogoPath;
  String _tz = 'UTC';
  bool _saving = false;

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

  Color _parseColor(String? hex, Color fallback) {
    if (hex == null) return fallback;
    final clean = hex.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final val = int.tryParse('FF$clean', radix: 16);
      if (val != null) return Color(val);
    }
    return fallback;
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'NP';
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length.clamp(0, 2)).toUpperCase();
    }
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  Future<void> _pickLogo() async {
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (file == null || !mounted) return;
      setState(() => _pickedLogoPath = file.path);
    } catch (e) {
      if (mounted) showError(context, 'Could not select image: $e');
    }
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
          if (st == 'failed' ||
              st == 'expired' ||
              st == 'cancelled' ||
              st == 'canceled') {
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

  Future<void> _submit() async {
    final name = _name.text.trim();
    if (name.length < 2) {
      showError(context, 'Give your project a name (at least 2 characters).');
      return;
    }

    setState(() => _saving = true);
    final input = CreateProjectInput(
      name: name,
      description: '',
      socialServices: const ['content_calendar', 'short_form_video', 'publishing'],
      brandVoice: BrandVoice(
        projectId: '',
        primaryColor: _primaryHex,
        secondaryColor: _secondaryHex,
        accentColor: _secondaryHex,
      ),
      connectedAccountIds: const [],
      settings: ProjectSettings(
        approvalRequired: false,
        defaultTimezone: _tz,
        projectSetupCompleted: false,
        setupStep: 2,
      ),
    );

    Project? project;
    try {
      project = await ref.read(socialApiProvider).createProject(input);
    } on ApiException catch (e) {
      if ((e.code == 'PROJECT_LIMIT_REACHED' ||
              e.code == 'EXTRA_PROJECT_PAYMENT_REQUIRED') &&
          mounted) {
        final unlock = await confirm(
          context,
          title: 'Unlock Extra Project (₹$kExtraProjectPriceInr/mo)',
          message:
              'Your base plan includes $kMaxProjectsPerUser active projects. Pay ₹$kExtraProjectPriceInr/month to unlock and create "$name" right now.',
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
      } catch (e) {
        if (mounted) {
          showError(
            context,
            'Project created, but logo upload failed: ${errorText(e)}',
          );
        }
      }
    }

    ProjectSetupCompletionSheet.markHandingOff();
    ref.invalidate(allProjectsProvider);
    ref.invalidate(projectListProvider);
    await ref.read(sessionProvider.notifier).refreshEntitlement();
    await ref.read(activeProjectIdProvider.notifier).select(project.id);
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.pop(context, project);
  }

  @override
  Widget build(BuildContext context) {
    final existingCount = ref.watch(allProjectsProvider).valueOrNull?.length ?? 0;
    final unclaimedSlots = ref
            .watch(sessionProvider)
            .valueOrNull
            ?.entitlement
            .creatorBilling
            ?.unclaimedExtraSlotsCount ??
        0;
    final needsExtraPayment =
        existingCount >= kMaxProjectsPerUser && unclaimedSlots == 0;

    final primaryColor = _parseColor(_primaryHex, AppTheme.primary);
    final secondaryColor = _parseColor(_secondaryHex, AppTheme.accent);
    final previewTitle =
        _name.text.trim().isEmpty ? 'Your Next Big Brand' : _name.text.trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SetupProgressHeader(currentStep: 1),
        const SizedBox(height: 14),
        if (needsExtraPayment)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: AppTheme.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
            ),
            child: Text(
              'Base plan covers $kMaxProjectsPerUser projects. Project #${existingCount + 1} prompts for ₹$kExtraProjectPriceInr/month via 180 Pay.',
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        else if (existingCount >= kMaxProjectsPerUser && unclaimedSlots > 0)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: AppTheme.success.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.success.withValues(alpha: 0.35)),
            ),
            child: Text(
              'You have $unclaimedSlots paid extra project slot${unclaimedSlots == 1 ? '' : 's'} ready — no extra charge needed.',
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.success,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),

        // Live Signature Brand Preview Card + Logo picker
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              colors: [
                primaryColor.withValues(alpha: 0.22),
                secondaryColor.withValues(alpha: 0.16),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: primaryColor.withValues(alpha: 0.45)),
          ),
          child: Row(
            children: [
              InkWell(
                key: const Key('newProject.logoPicker'),
                onTap: _saving ? null : _pickLogo,
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        gradient: _pickedLogoPath == null
                            ? LinearGradient(colors: [primaryColor, secondaryColor])
                            : null,
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _pickedLogoPath != null
                          ? (kIsWeb
                              ? Image.network(_pickedLogoPath!, fit: BoxFit.cover)
                              : Image.file(File(_pickedLogoPath!), fit: BoxFit.cover))
                          : Center(
                              child: Text(
                                _initials(_name.text),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                    ),
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: primaryColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: AppTheme.surface, width: 1.5),
                        ),
                        child: const Icon(
                          Icons.camera_alt_rounded,
                          size: 11,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      previewTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    InkWell(
                      onTap: _saving ? null : _pickLogo,
                      child: Text(
                        _pickedLogoPath != null
                            ? 'Logo uploaded · Tap to swap'
                            : 'Tap badge to upload logo / avatar',
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
              if (_pickedLogoPath != null)
                IconButton(
                  tooltip: 'Remove logo',
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 18, color: AppTheme.textMuted),
                  onPressed: _saving ? null : () => setState(() => _pickedLogoPath = null),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        TextField(
          key: const Key('newProject.nameField'),
          controller: _name,
          textCapitalization: TextCapitalization.words,
          enabled: !_saving,
          onChanged: (_) => setState(() {}),
          decoration: fieldDecoration(
            'Project or brand name *',
            hint: 'e.g. Acme Studio or Dr. Riya Wellness',
          ),
        ),
        const SizedBox(height: 14),

        Text(
          'Signature Brand Colors',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _ColorTile(
              key: const Key('newProject.primaryColorCard'),
              label: 'Primary Color',
              hex: _primaryHex,
              fallback: AppTheme.primary,
              onTap: _saving
                  ? null
                  : () => showBrandColorPickerSheet(
                        context,
                        title: 'Select Primary Color',
                        currentColorHex: _primaryHex,
                        onClear: () => setState(() => _primaryHex = null),
                        onSelectHex: (hex) => setState(() => _primaryHex = hex),
                      ),
            ),
            const SizedBox(width: 10),
            _ColorTile(
              key: const Key('newProject.secondaryColorCard'),
              label: 'Secondary Color',
              hex: _secondaryHex,
              fallback: AppTheme.accent,
              onTap: _saving
                  ? null
                  : () => showBrandColorPickerSheet(
                        context,
                        title: 'Select Secondary Color',
                        currentColorHex: _secondaryHex,
                        onClear: () => setState(() => _secondaryHex = null),
                        onSelectHex: (hex) => setState(() => _secondaryHex = hex),
                      ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        SizedBox(
          height: 48,
          child: FilledButton(
            key: const Key('newProject.step1Submit'),
            onPressed: _saving ? null : _submit,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    needsExtraPayment
                        ? 'Unlock Slot (₹$kExtraProjectPriceInr) & Continue'
                        : 'Save Look & Pick Your Vibe →',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
          ),
        ),
      ],
    );
  }
}

/// Strictly unskippable Steps 2 & 3 completion sheet.
/// Automatically re-appears if an incomplete project (`projectSetupCompleted == false`) is opened.
class ProjectSetupCompletionSheet extends ConsumerStatefulWidget {
  const ProjectSetupCompletionSheet({
    super.key,
    required this.project,
    this.initialStep = 2,
  });

  final Project project;
  final int initialStep;

  static WeakReference<BuildContext>? _openSheetContext;
  static DateTime? _openingAt;

  static void markHandingOff() {
    _openingAt = DateTime.now();
  }

  static bool get isAnySheetOpen {
    final ctx = _openSheetContext?.target;
    if (ctx != null && ctx.mounted) return true;
    final at = _openingAt;
    return at != null && DateTime.now().difference(at) < const Duration(seconds: 2);
  }

  /// Enforces completion whenever [project] has pending Steps 2/3.
  static Future<void> ensureShownIfNeeded(
    BuildContext context,
    WidgetRef ref,
    Project? project, {
    bool tourActive = false,
  }) async {
    if (project == null || !project.needsSetupCompletion || tourActive) return;
    if (isAnySheetOpen || ProjectCreationSheetFlow._isStep1Mounted || !context.mounted) {
      return;
    }
    await show(
      context,
      ref,
      project: project,
      initialStep: project.pendingSetupStep,
    );
  }

  static Future<bool?> show(
    BuildContext context,
    WidgetRef ref, {
    required Project project,
    int? initialStep,
    bool fromStep1Handoff = false,
  }) async {
    final alreadyMounted = _openSheetContext?.target?.mounted ?? false;
    if (alreadyMounted || (!fromStep1Handoff && isAnySheetOpen) || !context.mounted) {
      return null;
    }
    _openingAt = DateTime.now();
    final step = (initialStep ?? project.pendingSetupStep).clamp(2, 3);
    try {
      return await AppBottomSheet.show<bool>(
        context: context,
        isDismissible: false,
        enableDrag: false,
        showHandle: false,
        showCloseButton: false,
        title: 'Finish "${project.name}" Setup',
        subtitle: 'Complete this quick 2-minute blueprint to unlock your workspace',
        icon: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppTheme.primary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.bolt_rounded, color: AppTheme.primary, size: 18),
        ),
        builder: (sheetCtx) {
          _openingAt = null;
          _openSheetContext = WeakReference(sheetCtx);
          return ProjectSetupCompletionSheet(
            project: project,
            initialStep: step,
          );
        },
      );
    } finally {
      _openingAt = null;
      _openSheetContext = null;
    }
  }

  @override
  ConsumerState<ProjectSetupCompletionSheet> createState() =>
      _ProjectSetupCompletionSheetState();
}

class _ProjectSetupCompletionSheetState
    extends ConsumerState<ProjectSetupCompletionSheet> {
  late int _step = widget.initialStep.clamp(2, 3);
  bool _loadingVoice = true;
  bool _saving = false;
  BrandCatalogData _catalog = BrandCatalogRepository.fallbackData;

  late BrandVoice _voice =
      widget.project.brandVoice ?? BrandVoice(projectId: widget.project.id);
  late ProjectContentLanguages _languages = _voice.contentLanguages;
  late List<String> _industries = splitList(_voice.industry ?? '');
  late final _positioningCtl = TextEditingController(text: _voice.mission ?? '');
  late List<String> _tones = splitList(_voice.tone);

  late List<String> _goals = splitList(_voice.primaryGoal ?? '');
  late final _audienceCtl = TextEditingController(text: _voice.targetAudience);
  late List<String> _pillars = List<String>.from(_voice.contentPillars);
  late final _restrictedCtl = TextEditingController(text: _voice.restrictedGuidelines);

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    final catalogFuture = BrandCatalogRepository.load();
    BrandVoice? serverVoice;
    try {
      serverVoice = await ref.read(socialApiProvider).getBrandVoice(widget.project.id);
    } catch (_) {}
    final loadedCatalog = await catalogFuture;
    if (!mounted) return;
    setState(() {
      _catalog = loadedCatalog;
      if (serverVoice != null) {
        _voice = serverVoice;
        _languages = serverVoice.contentLanguages;
        if (_industries.isEmpty) _industries = splitList(serverVoice.industry ?? '');
        if (_positioningCtl.text.trim().isEmpty && (serverVoice.mission ?? '').isNotEmpty) {
          _positioningCtl.text = serverVoice.mission!;
        }
        if (_tones.isEmpty) _tones = splitList(serverVoice.tone);
        if (_goals.isEmpty) _goals = splitList(serverVoice.primaryGoal ?? '');
        if (_audienceCtl.text.trim().isEmpty && serverVoice.targetAudience.isNotEmpty) {
          _audienceCtl.text = serverVoice.targetAudience;
        }
        if (_pillars.isEmpty) _pillars = List<String>.from(serverVoice.contentPillars);
        if (_restrictedCtl.text.trim().isEmpty && serverVoice.restrictedGuidelines.isNotEmpty) {
          _restrictedCtl.text = serverVoice.restrictedGuidelines;
        }
      }
      _loadingVoice = false;
    });
  }

  @override
  void dispose() {
    _positioningCtl.dispose();
    _audienceCtl.dispose();
    _restrictedCtl.dispose();
    super.dispose();
  }

  BrandVoice _buildCurrentVoice() {
    final restricted = _restrictedCtl.text.trim();
    return _voice.copyWith(
      industry: _industries.isEmpty ? null : _industries.join(', '),
      mission: _positioningCtl.text.trim().isEmpty ? null : _positioningCtl.text.trim(),
      tone: _tones.join(', '),
      primaryGoal: _goals.isEmpty ? null : _goals.join(', '),
      targetAudience: _audienceCtl.text.trim(),
      contentPillars: _pillars,
      forbiddenWords: restricted.isEmpty ? const [] : [restricted],
      contentLanguages: _languages,
      metadata: {
        ..._voice.metadata,
        if (restricted.isNotEmpty) 'restrictedGuidelines': restricted,
      },
    );
  }

  String? _validateStep2() {
    if (_industries.isEmpty) {
      return 'Pick at least 1 Industry (or add your own custom niche).';
    }
    final pitchLen = _positioningCtl.text.trim().length;
    if (pitchLen < 100 || pitchLen > 1000) {
      return 'What You Do & Who You Help must be 100 to 1000 characters ($pitchLen now).';
    }
    if (_tones.isEmpty) {
      return 'Choose at least 1 Tone of Voice.';
    }
    return null;
  }

  String? _validateStep3() {
    if (_goals.isEmpty) {
      return 'Select at least 1 Primary Social Goal.';
    }
    final audLen = _audienceCtl.text.trim().length;
    if (audLen < 100 || audLen > 1000) {
      return 'Target Audience must be 100 to 1000 characters ($audLen now).';
    }
    if (_pillars.isEmpty) {
      return 'Pick at least 1 Content Pillar (or add a custom pillar).';
    }
    final resLen = _restrictedCtl.text.trim().length;
    if (resLen < 10 || resLen > 100) {
      return 'Words / Vibes to Avoid must be 10 to 100 characters ($resLen now).';
    }
    return null;
  }

  Future<void> _saveStep2AndAdvance() async {
    final err = _validateStep2();
    if (err != null) {
      showError(context, err);
      return;
    }
    setState(() => _saving = true);
    final updatedVoice = _buildCurrentVoice();
    final api = ref.read(socialApiProvider);
    final ok = await guarded(
      context,
      () => api.saveBrandVoiceSetup(
        widget.project.id,
        updatedVoice,
        completeSetup: false,
        setupStep: 3,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok == null) return;
    _voice = updatedVoice;
    ref.invalidate(allProjectsProvider);
    ref.invalidate(projectDetailProvider(widget.project.id));
    ref.invalidate(brandVoiceProvider(widget.project.id));
    setState(() => _step = 3);
  }

  Future<void> _completeStep3() async {
    final err = _validateStep3();
    if (err != null) {
      showError(context, err);
      return;
    }
    setState(() => _saving = true);
    final updatedVoice = _buildCurrentVoice();
    final api = ref.read(socialApiProvider);
    final ok = await guarded(
      context,
      () => api.saveBrandVoiceSetup(
        widget.project.id,
        updatedVoice,
        completeSetup: true,
        setupStep: 3,
      ),
    );
    if (ok == null) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    try {
      await api.updateProject(widget.project.id, {
        'socialSettings': {
          'projectSetupCompleted': true,
          'setupStep': 3,
        },
      });
    } catch (_) {}

    ref.invalidate(allProjectsProvider);
    ref.invalidate(projectListProvider);
    ref.invalidate(projectDetailProvider(widget.project.id));
    ref.invalidate(brandVoiceProvider(widget.project.id));
    try {
      await ref.read(allProjectsProvider.future);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _saving = false);
    showInfo(context, '${widget.project.name} is ready for liftoff!');
    Navigator.pop(context, true);
  }

  void _applyTemplate(TextEditingController ctl, String template) {
    final current = ctl.text.trim();
    if (current.isEmpty) {
      ctl.text = template;
    } else if (!current.endsWith('.')) {
      ctl.text = '$current. $template';
    } else {
      ctl.text = '$current $template';
    }
    ctl.selection = TextSelection.collapsed(offset: ctl.text.length);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SetupProgressHeader(currentStep: _step),
          const SizedBox(height: 14),
          if (_loadingVoice)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_step == 2)
            _buildStep2(context)
          else
            _buildStep3(context),
        ],
      ),
    );
  }

  Widget _buildStep2(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StepFunBanner(
          emoji: '🎙️',
          title: 'Step 2 · Niche, Language & Voice',
          subtitle:
              'Tell Trimqa what language you create in and the voice your audience loves.',
        ),
        const SizedBox(height: 14),

        Text(
          'Content Languages',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Material(
          color: AppTheme.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: AppTheme.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final entry in [
                ('video', 'Videos & Reels', Icons.videocam_rounded, _languages.video),
                (
                  'carousel',
                  'Carousels',
                  Icons.view_carousel_rounded,
                  _languages.carousel,
                ),
                ('textPost', 'Text Posts', Icons.notes_rounded, _languages.textPost),
              ])
                ListTile(
                  key: Key('setup.lang.${entry.$1}'),
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  leading: Icon(entry.$3, size: 18, color: AppTheme.primary),
                  title: Text(
                    entry.$2,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.$4.displayLabel,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.primary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded,
                          size: 18, color: AppTheme.textMuted),
                    ],
                  ),
                  onTap: _saving
                      ? null
                      : () async {
                          final picked = await showContentLanguagePickerSheet(
                            context,
                            title: '${entry.$2} Language',
                            initial: entry.$4,
                          );
                          if (picked == null || !mounted) return;
                          setState(() {
                            _languages = switch (entry.$1) {
                              'video' => _languages.copyWith(video: picked),
                              'carousel' => _languages.copyWith(carousel: picked),
                              _ => _languages.copyWith(textPost: picked),
                            };
                          });
                        },
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        Text(
          'Industry * (${_catalog.industries.length}+ curated or custom)',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        MultiSelectIndustryDropdown(
          options: _catalog.industries,
          selected: _industries,
          onChanged: (next) => setState(() => _industries = next),
        ),
        const SizedBox(height: 14),

        Text(
          'What You Do & Who You Help *',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _FormulaChip(
              label: '+ Founder Pitch',
              onTap: () => _applyTemplate(
                _positioningCtl,
                'We help ambitious founders and operators turn everyday lessons into high-trust short-form content and inbound demand without spending hours editing.',
              ),
            ),
            _FormulaChip(
              label: '+ Educator Hook',
              onTap: () => _applyTemplate(
                _positioningCtl,
                'We break down complex playbooks into clear, practical 60-second frameworks so busy professionals can apply them the same day.',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _MeteredTextField(
          fieldKey: const Key('setup.positioningField'),
          controller: _positioningCtl,
          label: 'Your positioning & superpower (100–1000 chars) *',
          hint:
              'e.g. We help busy SaaS founders turn messy customer stories into crisp 45-second authority videos that book demos daily.',
          minChars: 100,
          maxChars: 1000,
          minLines: 3,
          maxLines: 5,
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 14),

        Text(
          'Tone of Voice * (${_catalog.tones.length}+ voices or custom)',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        SearchableMultiSelectField(
          fieldKey: const Key('setup.toneField'),
          label: 'Tone of voice *',
          sheetTitle: 'Pick Your Tone of Voice',
          hint: 'How should scripts & captions sound?',
          customHint: 'Search tones or add your own...',
          sheetIcon: Icons.record_voice_over_outlined,
          options: _catalog.tones,
          selected: _tones,
          onChanged: (next) => setState(() => _tones = next),
        ),
        const SizedBox(height: 18),

        SizedBox(
          height: 48,
          child: FilledButton(
            key: const Key('setup.step2Next'),
            onPressed: _saving ? null : _saveStep2AndAdvance,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text(
                    'Next: Goals & Content Pillars →',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildStep3(BuildContext context) {
    final prioritizedPillars = _catalog.pillarsForIndustries(_industries);
    final nicheHint = _industries.isNotEmpty
        ? 'Top pillars for ${_industries.first} · ${prioritizedPillars.length}+ options'
        : '${prioritizedPillars.length}+ viral content pillars';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StepFunBanner(
          emoji: '🚀',
          title: 'Step 3 · Strategy, Pillars & Guardrails',
          subtitle:
              'Final check! Lock your goals, audience, 1,000+ pillar library, and off-limits vibes.',
        ),
        const SizedBox(height: 14),

        Text(
          'Primary Social Goals * (${_catalog.goals.length}+ researched or custom)',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        SearchableMultiSelectField(
          fieldKey: const Key('setup.goalField'),
          label: 'Primary social goal *',
          sheetTitle: 'Select Social Goals',
          hint: 'What wins matter most right now?',
          customHint: 'Search goals or add custom...',
          sheetIcon: Icons.flag_outlined,
          options: _catalog.goals,
          selected: _goals,
          onChanged: (next) => setState(() => _goals = next),
        ),
        const SizedBox(height: 14),

        Text(
          'Target Audience *',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _FormulaChip(
              label: '+ B2B Buyers',
              onTap: () => _applyTemplate(
                _audienceCtl,
                'Founders, marketing leads, and revenue operators at growing companies looking for practical automation systems that save team hours every week.',
              ),
            ),
            _FormulaChip(
              label: '+ Everyday Consumers',
              onTap: () => _applyTemplate(
                _audienceCtl,
                'Ambitious young professionals aged 22–38 who watch fast mobile reels for smart daily upgrades, honest reviews, and relatable stories.',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _MeteredTextField(
          fieldKey: const Key('setup.audienceField'),
          controller: _audienceCtl,
          label: 'Describe your dream viewer or buyer (100–1000 chars) *',
          hint:
              'Who is scrolling and stopping for your posts? Mention role, pains, desires, and objections.',
          minChars: 100,
          maxChars: 1000,
          minLines: 3,
          maxLines: 5,
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 14),

        Text(
          'Content Pillars & Core Topics *',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        SearchableMultiSelectField(
          fieldKey: const Key('setup.pillarsField'),
          label: 'Content pillars & core topics *',
          sheetTitle: 'Explore Content Pillars',
          hint: nicheHint,
          customHint: 'Search ${prioritizedPillars.length}+ pillars or add custom...',
          sheetIcon: Icons.view_column_outlined,
          options: prioritizedPillars,
          selected: _pillars,
          onChanged: (next) => setState(() => _pillars = next),
        ),
        const SizedBox(height: 14),

        Text(
          'Words & Vibes to Avoid *',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        _MeteredTextField(
          fieldKey: const Key('setup.restrictedField'),
          controller: _restrictedCtl,
          label: 'No-go words, claims or cringe topics (10–100 chars) *',
          hint: 'e.g. No fake urgency, get-rich-quick promises, or competitor bashing.',
          minChars: 10,
          maxChars: 100,
          minLines: 2,
          maxLines: 3,
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 18),

        Row(
          children: [
            OutlinedButton(
              onPressed: _saving ? null : () => setState(() => _step = 2),
              child: const Text('← Back'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 48,
                child: FilledButton(
                  key: const Key('setup.completeBtn'),
                  onPressed: _saving ? null : _completeStep3,
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Complete & Launch Project',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SetupProgressHeader extends StatelessWidget {
  const _SetupProgressHeader({required this.currentStep});

  final int currentStep;

  @override
  Widget build(BuildContext context) {
    final labels = const ['Look', 'Voice', 'Strategy'];
    return Row(
      children: [
        for (var i = 1; i <= 3; i++) ...[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  height: 5,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(99),
                    color: i <= currentStep ? AppTheme.primary : AppTheme.border,
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    Icon(
                      i < currentStep
                          ? Icons.check_circle_rounded
                          : (i == currentStep
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_unchecked_rounded),
                      size: 13,
                      color: i <= currentStep ? AppTheme.primary : AppTheme.textMuted,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '$i. ${labels[i - 1]}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: i == currentStep
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: i <= currentStep
                              ? AppTheme.textPrimary
                              : AppTheme.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (i < 3) const SizedBox(width: 8),
        ],
      ],
    );
  }
}

class _StepFunBanner extends StatelessWidget {
  const _StepFunBanner({
    required this.emoji,
    required this.title,
    required this.subtitle,
  });

  final String emoji;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.primary.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.primary.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ColorTile extends StatelessWidget {
  const _ColorTile({
    super.key,
    required this.label,
    required this.hex,
    required this.fallback,
    this.onTap,
  });

  final String label;
  final String? hex;
  final Color fallback;
  final VoidCallback? onTap;

  Color? _parse(String? h) {
    if (h == null) return null;
    final clean = h.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final v = int.tryParse('FF$clean', radix: 16);
      if (v != null) return Color(v);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final color = _parse(hex);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: color != null
                  ? color.withValues(alpha: 0.55)
                  : AppTheme.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: color ?? fallback.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      hex ?? 'Pick hex',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormulaChip extends StatelessWidget {
  const _FormulaChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: AppTheme.primary,
        ),
      ),
      backgroundColor: AppTheme.primary.withValues(alpha: 0.08),
      side: BorderSide(color: AppTheme.primary.withValues(alpha: 0.25)),
      onPressed: onTap,
    );
  }
}

class _MeteredTextField extends StatelessWidget {
  const _MeteredTextField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.hint,
    required this.minChars,
    required this.maxChars,
    required this.minLines,
    required this.maxLines,
    required this.onChanged,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final String hint;
  final int minChars;
  final int maxChars;
  final int minLines;
  final int maxLines;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final len = controller.text.trim().length;
    final met = len >= minChars && len <= maxChars;
    final color = len == 0
        ? AppTheme.textMuted
        : (met ? AppTheme.success : AppTheme.warning);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: fieldKey,
          controller: controller,
          minLines: minLines,
          maxLines: maxLines,
          maxLength: maxChars,
          onChanged: (_) => onChanged(),
          decoration: fieldDecoration(label, hint: hint).copyWith(counterText: ''),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                met ? '$minChars–$maxChars chars ready' : 'Min $minChars chars needed',
                style: TextStyle(fontSize: 11, color: color),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$len / $maxChars',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
