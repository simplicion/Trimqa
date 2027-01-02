import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/billing/plan_access_guard.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'advanced_video_settings_sheet.dart';
import 'cli_agents_sheet.dart';
import 'editing_style_sheet.dart';

/// Full-featured Revise bottom sheet supporting both surgical frame tweaks and complete style/setting overhauls.
class ReviseVideoSheet extends ConsumerStatefulWidget {
  const ReviseVideoSheet({
    super.key,
    required this.job,
    this.projectId,
  });

  final VideoRenderJob job;
  final String? projectId;

  static Future<VideoRenderJob?> show(
    BuildContext context, {
    required VideoRenderJob job,
    String? projectId,
  }) {
    return showModalBottomSheet<VideoRenderJob>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => ReviseVideoSheet(job: job, projectId: projectId),
    );
  }

  @override
  ConsumerState<ReviseVideoSheet> createState() => _ReviseVideoSheetState();
}

class _ReviseVideoSheetState extends ConsumerState<ReviseVideoSheet> {
  static const _quickTweaks = [
    'Stronger 3s hook',
    'Larger high-contrast captions',
    'Faster scene pacing',
    'Warm bright palette',
    'Clean transitions & emphasis',
  ];

  final _promptController = TextEditingController();
  late final TextEditingController _voiceStyleController;

  late VideoAgentProvider _selectedProvider = widget.job.provider;
  late Create2dInputMode _inputMode;
  late String _aspectRatio;
  late int? _durationSec;
  late String _stylePreset;
  VideoAgentEditingStyle? _selectedCustomStyle;
  late String _voiceMode;
  late String _voiceId;
  late Set<String> _selectedSkillIds;
  late String _renderMode;
  late bool _enhanceMedia;
  late bool _denoiseVoice;
  late bool _enhanceBeauty;
  late String _upscaleQuality;
  late bool _stabilizeVolume;
  late bool _stabilizeVideo;
  late bool _useBrandIdentity;
  VideoAgentCharacter? _speakingCharacter;
  late bool _useStockImages;
  late bool _useBackgroundMusic;
  late bool _useSoundEffects;
  late bool _useVideoEffects;

  bool _customStyleCleared = false;
  bool _speakingCharCleared = false;
  bool _resolvedInitialCustomStyle = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final j = widget.job;
    _inputMode = switch (j.inputMode) {
      'video' => Create2dInputMode.video,
      'voice' || 'audio' => Create2dInputMode.voice,
      _ => Create2dInputMode.script,
    };
    _renderMode = j.renderMode;
    _aspectRatio = j.aspectRatio;
    _durationSec = j.durationSec;
    _stylePreset = kBuiltInVideoStylePresets.any((e) => e.$1 == j.stylePreset)
        ? j.stylePreset
        : kBuiltInVideoStylePresets.first.$1;
    _voiceMode = j.voiceMode;
    _voiceId = j.voiceId;
    _voiceStyleController = TextEditingController(text: j.voiceStyle);
    _selectedSkillIds = Set<String>.from(j.selectedSkillIds);
    _enhanceMedia = j.enhanceMedia;
    _denoiseVoice = j.denoiseVoice;
    _enhanceBeauty = j.enhanceBeauty;
    _upscaleQuality = j.upscaleQuality;
    _stabilizeVolume = j.stabilizeVolume;
    _stabilizeVideo = j.stabilizeVideo;
    _useBrandIdentity = j.useBrandIdentity;
    _speakingCharacter = j.speakingCharacter;
    _useStockImages = j.useStockImages;
    _useBackgroundMusic = j.useBackgroundMusic;
    _useSoundEffects = j.useSoundEffects;
    _useVideoEffects = j.useVideoEffects;
  }

  @override
  void dispose() {
    _promptController.dispose();
    _voiceStyleController.dispose();
    super.dispose();
  }

  bool get _hasSettingChanges {
    final j = widget.job;
    final origCustomId = j.styleId ?? '';
    final curCustomId = _customStyleCleared ? '' : (_selectedCustomStyle?.id ?? origCustomId);
    final origCharId = j.speakingCharacterId ?? '';
    final curCharId = _speakingCharCleared ? '' : (_speakingCharacter?.id ?? origCharId);
    return _aspectRatio != j.aspectRatio ||
        _durationSec != j.durationSec ||
        curCustomId != origCustomId ||
        (_selectedCustomStyle == null && _customStyleCleared && origCustomId.isNotEmpty) ||
        (_selectedCustomStyle == null && origCustomId.isEmpty && _stylePreset != j.stylePreset) ||
        _voiceMode != j.voiceMode ||
        _voiceId != j.voiceId ||
        _voiceStyleController.text.trim() != j.voiceStyle ||
        _selectedSkillIds.length != j.selectedSkillIds.length ||
        !_selectedSkillIds.containsAll(j.selectedSkillIds) ||
        _renderMode != j.renderMode ||
        _enhanceMedia != j.enhanceMedia ||
        _denoiseVoice != j.denoiseVoice ||
        _enhanceBeauty != j.enhanceBeauty ||
        _upscaleQuality != j.upscaleQuality ||
        _stabilizeVolume != j.stabilizeVolume ||
        _stabilizeVideo != j.stabilizeVideo ||
        _useBrandIdentity != j.useBrandIdentity ||
        curCharId != origCharId ||
        _useStockImages != j.useStockImages ||
        _useBackgroundMusic != j.useBackgroundMusic ||
        _useSoundEffects != j.useSoundEffects ||
        _useVideoEffects != j.useVideoEffects;
  }

  String _activeStyleDisplayName() {
    if (_selectedCustomStyle != null) return _selectedCustomStyle!.name;
    if (!_customStyleCleared && widget.job.styleId != null && (widget.job.customStyleName ?? '').isNotEmpty) {
      return widget.job.customStyleName!;
    }
    return kBuiltInVideoStylePresets
        .firstWhere((e) => e.$1 == _stylePreset, orElse: () => ('', _stylePreset))
        .$2;
  }

  String _voiceModeSummaryLabel() => switch (_voiceMode) {
        'original_audio' => 'Keep Video Speech',
        'custom_audio' => 'My Audio File',
        'silent' => 'Music / Silent',
        _ => 'AI Voice',
      };

  Future<void> _openEngineSelector() async {
    final effectiveProjectId = widget.projectId ?? widget.job.projectId ?? ref.read(activeVideoAgentProjectIdProvider);
    final picked = await CliAgentsManagerSheet.showSelector(
      context,
      projectId: effectiveProjectId,
      selectedProvider: _selectedProvider,
    );
    if (picked != null && mounted) {
      ref.invalidate(videoAgentAccountsProvider);
      setState(() => _selectedProvider = picked);
    }
  }

  Future<void> _openCustomizeSettings() async {
    await AdvancedVideoSettingsSheet.show(
      context,
      inputMode: _inputMode,
      aspectRatio: _aspectRatio,
      durationSec: _durationSec,
      stylePreset: _stylePreset,
      selectedCustomStyle: _selectedCustomStyle,
      voiceMode: _voiceMode,
      voiceId: _voiceId,
      voiceStyleController: _voiceStyleController,
      selectedSkillIds: _selectedSkillIds,
      enhanceMedia: _enhanceMedia,
      upscaleQuality: _upscaleQuality,
      stabilizeVolume: _stabilizeVolume,
      speakingCharacter: _speakingCharacter,
      useStockImages: _useStockImages,
      useBackgroundMusic: _useBackgroundMusic,
      useSoundEffects: _useSoundEffects,
      useVideoEffects: _useVideoEffects,
      onAspectRatioChanged: (v) => setState(() => _aspectRatio = v),
      onDurationChanged: (v) => setState(() => _durationSec = v),
      onCustomStyleSelected: (s) => setState(() {
        _selectedCustomStyle = s;
        _customStyleCleared = false;
        _stylePreset = s.name;
        if (s.defaultSkillIds.isNotEmpty) {
          _selectedSkillIds = {
            ..._selectedSkillIds,
            ...s.defaultSkillIds,
          };
        }
      }),
      onPresetStyleSelected: (preset) => setState(() {
        _selectedCustomStyle = null;
        _customStyleCleared = true;
        _stylePreset = preset;
        if (preset == '3d_studio') {
          _selectedSkillIds = {
            ..._selectedSkillIds,
            'builtin:3d-pbr-cinematic-engine',
          };
        }
      }),
      onSkillsChanged: (next) => setState(() => _selectedSkillIds = next),
      onVoiceModeChanged: (v) => setState(() => _voiceMode = v),
      onVoiceIdChanged: (v) => setState(() => _voiceId = v),
      onEnhanceMediaChanged: (v) => setState(() => _enhanceMedia = v),
      onUpscaleQualityChanged: (v) => setState(() => _upscaleQuality = v),
      onStabilizeVolumeChanged: (v) => setState(() => _stabilizeVolume = v),
      onSpeakingCharacterChanged: (c) => setState(() {
        _speakingCharacter = c;
        _speakingCharCleared = c == null;
      }),
      onUseStockImagesChanged: (v) => setState(() => _useStockImages = v),
      onUseBackgroundMusicChanged: (v) => setState(() => _useBackgroundMusic = v),
      onUseSoundEffectsChanged: (v) => setState(() => _useSoundEffects = v),
      onUseVideoEffectsChanged: (v) => setState(() => _useVideoEffects = v),
    );
  }

  Future<void> _submit() async {
    if (_busy) return;
    final billing = readCreatorBilling(ref);
    final maxRev = billing?.effectiveMaxRevisions ?? 3;
    if (widget.job.revisionCount >= maxRev) {
      await showPlanUpgradeBottomSheet(
        context,
        ref,
        title: 'Revision Limit Reached',
        message:
            'Your plan allows $maxRev revision${maxRev == 1 ? '' : 's'} per video. Upgrade to Creator (₹999/mo) or Pro (₹1,499/mo) for up to 3 revisions.',
        requiredPlanId: 'creator_1000',
      );
      return;
    }
    if ((_renderMode == '3d' || _stylePreset == '3d_studio') && !hasPlanFeature(ref, 'video_3d')) {
      final ok3d = await guardPlanFeature(
        context,
        ref,
        featureKey: 'video_3d',
        title: '3D AI Videos Locked',
        message: '3D Studio videos unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
      );
      if (!ok3d || !mounted) return;
    }
    final maxDur = billing?.effectiveMaxDurationSec ?? 180;
    if (_inputMode == Create2dInputMode.script && _durationSec != null && _durationSec! > maxDur) {
      await showPlanUpgradeBottomSheet(
        context,
        ref,
        title: 'Video Duration Limit',
        message:
            'Your current plan supports up to ${maxDur ~/ 60}m ${maxDur % 60}s per video. Upgrade to Creator (₹999/mo) for up to 3-minute videos.',
        requiredPlanId: 'creator_1000',
      );
      return;
    }

    final promptText = _promptController.text.trim();
    if (promptText.length < 3 && !_hasSettingChanges) {
      setState(() => _error = 'Describe the edit you want, or customize settings below.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final effectiveProjectId = widget.projectId ?? widget.job.projectId ?? ref.read(activeVideoAgentProjectIdProvider);
      final instructions = <String, dynamic>{
        'inputMode': _inputMode.name,
        'renderMode': _renderMode,
        'studioType': _renderMode == '3d' ? '3d' : '2d',
        'aspectRatio': _aspectRatio,
        'durationMode': _inputMode == Create2dInputMode.script && _durationSec != null ? 'flexible' : 'auto',
        if (_inputMode == Create2dInputMode.script && _durationSec != null) 'durationSec': _durationSec,
        'style': _selectedCustomStyle?.name ?? _stylePreset,
        'voiceMode': _voiceMode,
        'voiceId': _voiceId,
        'enhanceMedia': _enhanceMedia,
        'denoiseVoice': _denoiseVoice,
        'enhanceBeauty': _enhanceBeauty,
        'stabilizeVolume': _stabilizeVolume,
        'stabilizeVideo': _stabilizeVideo,
        'useBrandIdentity': _useBrandIdentity,
        'upscaleQuality': _upscaleQuality,
        'useStockImages': _useStockImages,
        'useBackgroundMusic': _useBackgroundMusic,
        'useSoundEffects': _useSoundEffects,
        'useVideoEffects': _useVideoEffects,
        'skillIds': _selectedSkillIds.toList(),
        if (_voiceMode == 'ai_voice' && (_voiceId == 'auto' || _voiceId.startsWith('gemini_')) && _voiceStyleController.text.trim().isNotEmpty)
          'voiceStyle': _voiceStyleController.text.trim(),
      };

      final effectivePrompt = promptText.isNotEmpty
          ? promptText
          : 'Revise video using updated customization settings (${_activeStyleDisplayName()}, $_aspectRatio).';

      final overlay = ref.read(optimisticVideoJobsOverlayForProjectProvider(effectiveProjectId ?? '').notifier);
      final optimisticEpoch = overlay.applyPatch(
        widget.job.id,
        widget.job.copyWith(
          provider: _selectedProvider,
          status: 'QUEUED',
          progressPercent: 4,
          progressMessage: 'Preparing v${widget.job.versionCount + 1} revision...',
          isRevisedOverride: true,
          versionCount: widget.job.versionCount + 1,
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      final VideoRenderJob created;
      try {
        created = await ref.read(videoAgentApiProvider).reviseJob(
              parentJobId: widget.job.id,
              prompt: effectivePrompt,
              provider: _selectedProvider,
              styleId: _customStyleCleared ? null : (_selectedCustomStyle?.id ?? widget.job.styleId),
              clearCustomStyle: _customStyleCleared,
              skillIds: _selectedSkillIds.toList(),
              speakingCharacterId: _speakingCharCleared ? null : _speakingCharacter?.id,
              clearSpeakingCharacter: _speakingCharCleared || _inputMode == Create2dInputMode.video,
              instructions: instructions,
              projectId: effectiveProjectId,
            );
      } catch (_) {
        overlay.rollback(widget.job.id, optimisticEpoch);
        rethrow;
      }

      // Swap parent card in-place on next grouped refresh; update optimistic patch to show immediate revision progress.
      overlay.commitSuccess(
        widget.job.id,
        optimisticEpoch,
        serverItem: created.copyWith(
          isRevisedOverride: true,
          versionNumber: widget.job.versionCount + 1,
          versionCount: widget.job.versionCount + 1,
          updatedAt: created.updatedAt ?? DateTime.now().toUtc(),
        ),
      );
      ref.invalidate(videoRenderJobsProvider);
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      final handled = await handlePlanLockError(context, ref, e);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = handled ? null : errorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final styles = ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];
    if (!_resolvedInitialCustomStyle && widget.job.styleId != null && styles.isNotEmpty) {
      _resolvedInitialCustomStyle = true;
      final matched = styles.where((s) => s.id == widget.job.styleId).firstOrNull;
      if (matched != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_customStyleCleared) {
            setState(() => _selectedCustomStyle = matched);
          }
        });
      }
    }

    final liveSnap = ref.watch(videoAgentAccountsProvider).valueOrNull ??
        const VideoAgentAccountsSnapshot(accounts: [], hasConnectedAgent: false);

    final summaryParts = <String>[
      _activeStyleDisplayName(),
      _aspectRatio,
      if (_inputMode == Create2dInputMode.script) (_durationSec == null ? 'Auto' : '~${_durationSec}s'),
      _voiceModeSummaryLabel(),
      if (_enhanceMedia) (_upscaleQuality == 'uhd_2k' ? '2K' : '1080p'),
    ];

    final hasCheckpoint = widget.job.hasSourceBundle;
    final edited = _hasSettingChanges;

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.auto_fix_high_rounded, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Revise with AI',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                  ),
                ),
                Container(
                  key: const Key('videoAgent.revise.checkpointBadge'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: (hasCheckpoint ? AppTheme.success : AppTheme.warning).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    hasCheckpoint ? 'Checkpoint Ready' : 'Full Rebuild',
                    style: TextStyle(
                      color: hasCheckpoint ? AppTheme.success : AppTheme.warning,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              hasCheckpoint
                  ? 'Minor edits patch your existing scenes & keep voice synced. Customize settings for style/format changes.'
                  : 'Original checkpoint was removed — revision will rebuild from your brief and settings.',
              style: TextStyle(fontSize: 12, color: textSecondary),
            ),
            const SizedBox(height: 12),
            VideoAgentEngineSelectorTile(
              key: const Key('videoAgent.revise.engineSelector'),
              selectedProvider: _selectedProvider,
              snapshot: liveSnap,
              onTap: _openEngineSelector,
              surface: surface,
              border: border,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('videoAgent.revise.promptField'),
              controller: _promptController,
              maxLines: 3,
              autofocus: true,
              style: TextStyle(color: textPrimary, fontSize: 13.5),
              decoration: InputDecoration(
                labelText: 'What should AI change?',
                labelStyle: TextStyle(color: textSecondary, fontSize: 12),
                hintText: 'e.g. Make the title 25% larger and highlight key words in warm gold...',
                hintStyle: TextStyle(color: textSecondary, fontSize: 12.5),
                filled: true,
                fillColor: surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 32,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _quickTweaks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final label = _quickTweaks[idx];
                  return ActionChip(
                    label: Text(label, style: TextStyle(fontSize: 11, color: textPrimary)),
                    backgroundColor: surface,
                    side: BorderSide(color: border),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final cur = _promptController.text.trim();
                      final next = cur.isEmpty ? label : '$cur, ${label.toLowerCase()}';
                      _promptController.text = next;
                      _promptController.selection = TextSelection.collapsed(offset: next.length);
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            InkWell(
              key: const Key('videoAgent.revise.templatesButton'),
              onTap: () async {
                final picked = await EditingStylesManagerSheet.show(
                  context,
                  selectedStyleId: _selectedCustomStyle?.id ?? widget.job.styleId,
                );
                if (picked != null && mounted) {
                  final chars = ref.read(videoAgentCharactersProvider).valueOrNull ?? const <VideoAgentCharacter>[];
                  final linkedChar = picked.linkedCharacterId != null
                      ? chars.where((c) => c.id == picked.linkedCharacterId).firstOrNull
                      : null;
                  final normalizedRm = picked.renderMode.toLowerCase();
                  setState(() {
                    _selectedCustomStyle = picked;
                    _customStyleCleared = false;
                    _renderMode = normalizedRm;
                    _stylePreset = picked.name;
                    _useBrandIdentity = picked.useBrandIdentity;
                    _enhanceMedia = picked.enhanceMedia;
                    _denoiseVoice = picked.denoiseVoice;
                    _enhanceBeauty = picked.enhanceBeauty;
                    _stabilizeVolume = picked.stabilizeVolume;
                    _stabilizeVideo = picked.stabilizeVideo;
                    _upscaleQuality = picked.upscaleQuality;
                    _useStockImages = picked.useStockImages;
                    _useBackgroundMusic = picked.useBackgroundMusic;
                    _useSoundEffects = picked.useSoundEffects;
                    _useVideoEffects = picked.useVideoEffects;
                    _selectedSkillIds = {
                      'builtin:reel-caption-sync-engine',
                      if (normalizedRm == '3d')
                        'builtin:3d-pbr-cinematic-engine'
                      else if (normalizedRm == '2d')
                        'builtin:2d-animation',
                      ...picked.defaultSkillIds,
                    };
                    if (_inputMode != Create2dInputMode.video &&
                        picked.preferredAspectRatio != null &&
                        const {'9:16', '16:9', '1:1'}.contains(picked.preferredAspectRatio)) {
                      _aspectRatio = picked.preferredAspectRatio!;
                    }
                    if (_inputMode == Create2dInputMode.script && picked.preferredDurationSec != null) {
                      _durationSec = picked.preferredDurationSec;
                    }
                    if (_inputMode == Create2dInputMode.script &&
                        picked.preferredVoiceMode != null &&
                        const {'ai_voice', 'silent'}.contains(picked.preferredVoiceMode)) {
                      _voiceMode = picked.preferredVoiceMode!;
                    }
                    if (picked.preferredVoiceId != null && kAllowedVideoVoiceIds.contains(picked.preferredVoiceId)) {
                      _voiceId = picked.preferredVoiceId!;
                    }
                    if (picked.preferredVoiceStyle != null) {
                      _voiceStyleController.text = picked.preferredVoiceStyle!.trim();
                    }
                    if (_inputMode != Create2dInputMode.video && picked.linkedCharacterId != null) {
                      _speakingCharacter = linkedChar;
                      _speakingCharCleared = false;
                    }
                  });
                }
              },
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _selectedCustomStyle != null ? AppTheme.primary.withValues(alpha: 0.45) : border,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome_mosaic_rounded, size: 18, color: AppTheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Template', style: TextStyle(color: textSecondary, fontSize: 11)),
                          Text(
                            _activeStyleDisplayName(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    Text('Switch', style: TextStyle(color: AppTheme.primary, fontSize: 12, fontWeight: FontWeight.w600)),
                    Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.primary),
                  ],
                ),
              ),
            ),
            InkWell(
              key: const Key('videoAgent.revise.customizeButton'),
              onTap: _openCustomizeSettings,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: edited ? AppTheme.primary.withValues(alpha: 0.65) : border,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.tune_rounded, size: 18, color: AppTheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  'Customize Settings',
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (edited) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primary.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Edited',
                                    style: TextStyle(
                                      color: AppTheme.primary,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            summaryParts.join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: textSecondary, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Customize',
                      style: TextStyle(
                        color: AppTheme.primary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.primary),
                  ],
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                key: const Key('videoAgent.revise.submitButton'),
                onPressed: _busy ? null : _submit,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.auto_fix_high_rounded),
                label: Text(
                  _busy ? 'Queuing Revision...' : 'Queue Revision Render',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
