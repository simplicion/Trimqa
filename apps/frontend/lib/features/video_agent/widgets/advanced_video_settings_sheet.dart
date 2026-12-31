import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/billing/plan_access_guard.dart';
import '../../../core/theme/app_theme.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'ai_provider_logo.dart';
import 'character_studio_sheet.dart';
import 'editing_style_sheet.dart';
import 'skills_picker_sheet.dart';

/// How the creator wants to seed the AI 2D Motion Studio render.
enum Create2dInputMode { video, script, voice }

const List<(String, String)> kBuiltInVideoStylePresets = [
  ('clean_white_orange', 'White & Orange (Default)'),
  ('kinetic_explainer', 'Kinetic Explainer'),
  ('3d_studio', '3D Studio (PBR)'),
  ('data_story', 'Animated Charts'),
  ('saas_demo', 'SaaS Product'),
  ('minimal_editorial', 'Editorial'),
];

/// Shared CLI Agent selector tile used by both Create 2D Studio and Revise sheets.
class VideoAgentEngineSelectorTile extends StatelessWidget {
  const VideoAgentEngineSelectorTile({
    super.key,
    required this.selectedProvider,
    required this.snapshot,
    required this.onTap,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
  });

  final VideoAgentProvider selectedProvider;
  final VideoAgentAccountsSnapshot snapshot;
  final VoidCallback onTap;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;

  @override
  Widget build(BuildContext context) {
    final acc = snapshot.accountFor(selectedProvider);
    final connectedCount = snapshot.accounts.where((a) => a.connected).length;
    final isExhausted = acc.connected && acc.isQuotaActivelyExhausted;
    final statusColor = !acc.connected
        ? textSecondary
        : (isExhausted ? AppTheme.warning : AppTheme.success);
    final subtitleText = !acc.connected
        ? 'Tap to search & connect an AI CLI engine'
        : isExhausted
            ? 'Credits exhausted · Auto-failover or switch ($connectedCount linked)'
            : '${acc.accountLabel?.trim().isNotEmpty == true ? acc.accountLabel!.trim() : "Ready"} · Auto-failover ($connectedCount linked)';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isExhausted ? AppTheme.warning.withValues(alpha: 0.65) : border,
          ),
        ),
        child: Row(
          children: [
            AiProviderLogo(
              provider: selectedProvider,
              size: 36,
              borderRadius: 10,
              dimmed: !acc.connected,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          selectedProvider.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          !acc.connected
                              ? 'Link'
                              : (isExhausted ? 'Quota Out' : (acc.isDefault ? 'Primary' : 'Auto')),
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textSecondary, fontSize: 11),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.search_rounded, size: 14, color: AppTheme.primary),
                  const SizedBox(width: 4),
                  Text(
                    'Switch',
                    style: TextStyle(
                      color: AppTheme.primary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared Advanced Settings modal bottom sheet for both creating and revising 2D/3D renders.
class AdvancedVideoSettingsSheet extends ConsumerStatefulWidget {
  const AdvancedVideoSettingsSheet({
    super.key,
    required this.inputMode,
    required this.aspectRatio,
    required this.durationSec,
    required this.stylePreset,
    required this.selectedCustomStyle,
    required this.voiceMode,
    required this.voiceId,
    required this.voiceStyleController,
    required this.selectedSkillIds,
    required this.enhanceMedia,
    required this.upscaleQuality,
    required this.stabilizeVolume,
    required this.speakingCharacter,
    required this.useStockImages,
    required this.useBackgroundMusic,
    required this.useSoundEffects,
    required this.useVideoEffects,
    required this.onAspectRatioChanged,
    required this.onDurationChanged,
    required this.onCustomStyleSelected,
    required this.onPresetStyleSelected,
    required this.onSkillsChanged,
    required this.onVoiceModeChanged,
    required this.onVoiceIdChanged,
    required this.onEnhanceMediaChanged,
    required this.onUpscaleQualityChanged,
    required this.onStabilizeVolumeChanged,
    required this.onSpeakingCharacterChanged,
    required this.onUseStockImagesChanged,
    required this.onUseBackgroundMusicChanged,
    required this.onUseSoundEffectsChanged,
    required this.onUseVideoEffectsChanged,
    this.builtInStylePresets = kBuiltInVideoStylePresets,
  });

  static Future<void> show(
    BuildContext context, {
    required Create2dInputMode inputMode,
    required String aspectRatio,
    required int? durationSec,
    required String stylePreset,
    required VideoAgentEditingStyle? selectedCustomStyle,
    required String voiceMode,
    required String voiceId,
    required TextEditingController voiceStyleController,
    required Set<String> selectedSkillIds,
    required bool enhanceMedia,
    required String upscaleQuality,
    required bool stabilizeVolume,
    required VideoAgentCharacter? speakingCharacter,
    required bool useStockImages,
    required bool useBackgroundMusic,
    required bool useSoundEffects,
    required bool useVideoEffects,
    required ValueChanged<String> onAspectRatioChanged,
    required ValueChanged<int?> onDurationChanged,
    required ValueChanged<VideoAgentEditingStyle> onCustomStyleSelected,
    required ValueChanged<String> onPresetStyleSelected,
    required ValueChanged<Set<String>> onSkillsChanged,
    required ValueChanged<String> onVoiceModeChanged,
    required ValueChanged<String> onVoiceIdChanged,
    required ValueChanged<bool> onEnhanceMediaChanged,
    required ValueChanged<String> onUpscaleQualityChanged,
    required ValueChanged<bool> onStabilizeVolumeChanged,
    required ValueChanged<VideoAgentCharacter?> onSpeakingCharacterChanged,
    required ValueChanged<bool> onUseStockImagesChanged,
    required ValueChanged<bool> onUseBackgroundMusicChanged,
    required ValueChanged<bool> onUseSoundEffectsChanged,
    required ValueChanged<bool> onUseVideoEffectsChanged,
    List<(String, String)> builtInStylePresets = kBuiltInVideoStylePresets,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => AdvancedVideoSettingsSheet(
        inputMode: inputMode,
        aspectRatio: aspectRatio,
        durationSec: durationSec,
        stylePreset: stylePreset,
        selectedCustomStyle: selectedCustomStyle,
        voiceMode: voiceMode,
        voiceId: voiceId,
        voiceStyleController: voiceStyleController,
        selectedSkillIds: selectedSkillIds,
        enhanceMedia: enhanceMedia,
        upscaleQuality: upscaleQuality,
        stabilizeVolume: stabilizeVolume,
        speakingCharacter: speakingCharacter,
        useStockImages: useStockImages,
        useBackgroundMusic: useBackgroundMusic,
        useSoundEffects: useSoundEffects,
        useVideoEffects: useVideoEffects,
        builtInStylePresets: builtInStylePresets,
        onAspectRatioChanged: onAspectRatioChanged,
        onDurationChanged: onDurationChanged,
        onCustomStyleSelected: onCustomStyleSelected,
        onPresetStyleSelected: onPresetStyleSelected,
        onSkillsChanged: onSkillsChanged,
        onVoiceModeChanged: onVoiceModeChanged,
        onVoiceIdChanged: onVoiceIdChanged,
        onEnhanceMediaChanged: onEnhanceMediaChanged,
        onUpscaleQualityChanged: onUpscaleQualityChanged,
        onStabilizeVolumeChanged: onStabilizeVolumeChanged,
        onSpeakingCharacterChanged: onSpeakingCharacterChanged,
        onUseStockImagesChanged: onUseStockImagesChanged,
        onUseBackgroundMusicChanged: onUseBackgroundMusicChanged,
        onUseSoundEffectsChanged: onUseSoundEffectsChanged,
        onUseVideoEffectsChanged: onUseVideoEffectsChanged,
      ),
    );
  }

  final Create2dInputMode inputMode;
  final String aspectRatio;
  final int? durationSec;
  final String stylePreset;
  final VideoAgentEditingStyle? selectedCustomStyle;
  final String voiceMode;
  final String voiceId;
  final TextEditingController voiceStyleController;
  final Set<String> selectedSkillIds;
  final bool enhanceMedia;
  final String upscaleQuality;
  final bool stabilizeVolume;
  final VideoAgentCharacter? speakingCharacter;
  final bool useStockImages;
  final bool useBackgroundMusic;
  final bool useSoundEffects;
  final bool useVideoEffects;
  final List<(String, String)> builtInStylePresets;
  final ValueChanged<String> onAspectRatioChanged;
  final ValueChanged<int?> onDurationChanged;
  final ValueChanged<VideoAgentEditingStyle> onCustomStyleSelected;
  final ValueChanged<String> onPresetStyleSelected;
  final ValueChanged<Set<String>> onSkillsChanged;
  final ValueChanged<String> onVoiceModeChanged;
  final ValueChanged<String> onVoiceIdChanged;
  final ValueChanged<bool> onEnhanceMediaChanged;
  final ValueChanged<String> onUpscaleQualityChanged;
  final ValueChanged<bool> onStabilizeVolumeChanged;
  final ValueChanged<VideoAgentCharacter?> onSpeakingCharacterChanged;
  final ValueChanged<bool> onUseStockImagesChanged;
  final ValueChanged<bool> onUseBackgroundMusicChanged;
  final ValueChanged<bool> onUseSoundEffectsChanged;
  final ValueChanged<bool> onUseVideoEffectsChanged;

  @override
  ConsumerState<AdvancedVideoSettingsSheet> createState() => _AdvancedVideoSettingsSheetState();
}

class _AdvancedVideoSettingsSheetState extends ConsumerState<AdvancedVideoSettingsSheet> {
  late String _aspectRatio = widget.aspectRatio;
  late int? _durationSec = widget.durationSec;
  late String _stylePreset = widget.stylePreset;
  late VideoAgentEditingStyle? _selectedCustomStyle = widget.selectedCustomStyle;
  late String _voiceMode = widget.voiceMode;
  late String _voiceId = widget.voiceId;
  late Set<String> _selectedSkillIds = Set<String>.from(widget.selectedSkillIds);
  late bool _enhanceMedia = widget.enhanceMedia;
  late String _upscaleQuality = widget.upscaleQuality;
  late bool _stabilizeVolume = widget.stabilizeVolume;
  late VideoAgentCharacter? _speakingCharacter = widget.speakingCharacter;
  late bool _useStockImages = widget.useStockImages;
  late bool _useBackgroundMusic = widget.useBackgroundMusic;
  late bool _useSoundEffects = widget.useSoundEffects;
  late bool _useVideoEffects = widget.useVideoEffects;

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    InputDecoration fieldDeco(String label, {String? hint}) => InputDecoration(
          labelText: label,
          hintText: hint,
          hintStyle: TextStyle(color: textSecondary, fontSize: 12),
          labelStyle: TextStyle(color: textSecondary, fontSize: 12),
          filled: true,
          fillColor: surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        );

    final rawStyles = ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];
    final visibleStyles = rawStyles.where((s) => !s.name.toLowerCase().contains('dark cyan')).toList();
    final safePreset = widget.builtInStylePresets.any((e) => e.$1 == _stylePreset)
        ? _stylePreset
        : widget.builtInStylePresets.first.$1;
    final currentStyleValue =
        _selectedCustomStyle != null && visibleStyles.any((s) => s.id == _selectedCustomStyle!.id)
            ? 'custom:${_selectedCustomStyle!.id}'
            : 'preset:$safePreset';

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.tune_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Advanced Settings',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('Done', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('videoAgent.adv.aspectRatio'),
                          initialValue: const ['original', '9:16', '16:9', '1:1'].contains(_aspectRatio)
                              ? _aspectRatio
                              : '9:16',
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 13),
                          decoration: fieldDeco('Aspect Ratio'),
                          items: const [
                            DropdownMenuItem(value: 'original', child: Text('Original (Match Clip)', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: '9:16', child: Text('9:16 (Reels/Shorts)', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: '16:9', child: Text('16:9 (YouTube)', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: '1:1', child: Text('1:1 (Square)', overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _aspectRatio = v);
                              widget.onAspectRatioChanged(v);
                            }
                          },
                        ),
                      ),
                      if (widget.inputMode == Create2dInputMode.script) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<int?>(
                            key: const Key('videoAgent.adv.targetLength'),
                            initialValue: const [null, 15, 30, 60, 90, 120, 180, 300].contains(_durationSec)
                                ? _durationSec
                                : null,
                            isExpanded: true,
                            dropdownColor: surface,
                            style: TextStyle(color: textPrimary, fontSize: 13),
                            decoration: fieldDeco('Target Length'),
                            items: const [
                              DropdownMenuItem<int?>(value: null, child: Text('Auto (Matches Script)', overflow: TextOverflow.ellipsis)),
                              DropdownMenuItem<int?>(value: 15, child: Text('15 seconds')),
                              DropdownMenuItem<int?>(value: 30, child: Text('30 seconds')),
                              DropdownMenuItem<int?>(value: 60, child: Text('60 seconds (1 min)')),
                              DropdownMenuItem<int?>(value: 90, child: Text('90 seconds')),
                              DropdownMenuItem<int?>(value: 120, child: Text('2 minutes')),
                              DropdownMenuItem<int?>(value: 180, child: Text('3 minutes')),
                              DropdownMenuItem<int?>(value: 300, child: Text('5 minutes (max)')),
                            ],
                            onChanged: (v) async {
                              final billing = readCreatorBilling(ref);
                              final maxDur = billing?.effectiveMaxDurationSec ?? 300;
                              if (v != null && v > maxDur) {
                                await showPlanUpgradeBottomSheet(
                                  context,
                                  ref,
                                  title: '3-Minute Videos Locked',
                                  message:
                                      'Your plan allows up to ${maxDur ~/ 60}m ${maxDur % 60}s per render. Upgrade to Creator (₹1,000/mo) for up to 3-minute videos.',
                                  requiredPlanId: 'creator_1000',
                                );
                                return;
                              }
                              setState(() => _durationSec = v);
                              widget.onDurationChanged(v);
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (widget.inputMode == Create2dInputMode.script) ...[
                    const SizedBox(height: 6),
                    Text(
                      _durationSec == null
                          ? 'Auto lets AI pace your video directly from your script.'
                          : 'Flexible guide: AI may trim 5–10s or extend up to +30s to deliver the full script cleanly.',
                      style: TextStyle(color: textSecondary, fontSize: 11),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('videoAgent.adv.editingStyle'),
                          initialValue: currentStyleValue,
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 13),
                          decoration: fieldDeco('Editing Style'),
                          items: [
                            for (final entry in widget.builtInStylePresets)
                              DropdownMenuItem(
                                value: 'preset:${entry.$1}',
                                child: Text(entry.$2, overflow: TextOverflow.ellipsis),
                              ),
                            for (final s in visibleStyles)
                              DropdownMenuItem(
                                value: 'custom:${s.id}',
                                child: Text('My: ${s.name}', overflow: TextOverflow.ellipsis),
                              ),
                            const DropdownMenuItem(
                              value: '__manage__',
                              child: Text('+ Manage / Create Style...', style: TextStyle(fontWeight: FontWeight.w600)),
                            ),
                          ],
                          onChanged: (val) async {
                            if (val == null) return;
                            if (val == '__manage__') {
                              final picked = await EditingStylesManagerSheet.show(
                                context,
                                selectedStyleId: _selectedCustomStyle?.id,
                              );
                              ref.invalidate(videoAgentStylesProvider);
                              if (picked != null && mounted) {
                                setState(() {
                                  _selectedCustomStyle = picked;
                                  _stylePreset = picked.name;
                                });
                                widget.onCustomStyleSelected(picked);
                              }
                              return;
                            }
                            if (val.startsWith('custom:')) {
                              final id = val.substring(7);
                              final found = visibleStyles.where((s) => s.id == id).firstOrNull;
                              if (found != null) {
                                setState(() {
                                  _selectedCustomStyle = found;
                                  _stylePreset = found.name;
                                });
                                widget.onCustomStyleSelected(found);
                              }
                            } else if (val.startsWith('preset:')) {
                              final preset = val.substring(7);
                              if (preset == '3d_studio' && !hasPlanFeature(ref, 'video_3d')) {
                                await guardPlanFeature(
                                  context,
                                  ref,
                                  featureKey: 'video_3d',
                                  title: '3D Studio Locked',
                                  message: '3D Studio videos unlock on Creator (₹1,000/mo) and Pro (₹1,500/mo).',
                                );
                                return;
                              }
                              setState(() {
                                _selectedCustomStyle = null;
                                _stylePreset = preset;
                              });
                              widget.onPresetStyleSelected(preset);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          key: const Key('videoAgent.adv.skillsPicker'),
                          onTap: () async {
                            final picked = await SkillsPickerSheet.show(
                              context,
                              initialSelectedIds: _selectedSkillIds,
                              enableCharacterSelection: widget.inputMode != Create2dInputMode.video,
                              selectedCharacter: _speakingCharacter,
                              onCharacterChanged: (c) {
                                if (mounted) setState(() => _speakingCharacter = c);
                                widget.onSpeakingCharacterChanged(c);
                              },
                            );
                            if (picked != null && mounted) {
                              setState(() => _selectedSkillIds = picked);
                              widget.onSkillsChanged(picked);
                            }
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: InputDecorator(
                            decoration: fieldDeco('Editing Skills').copyWith(
                              suffixIcon: Icon(Icons.arrow_drop_down_rounded, color: textSecondary),
                            ),
                            child: Builder(
                              builder: (_) {
                                final skills = ref.watch(videoAgentSkillsProvider).valueOrNull?.skills;
                                final baseCount = skills != null && skills.isNotEmpty
                                    ? skills.where((s) => s.isBase).length
                                    : 8;
                                return Text(
                                  '$baseCount Base + ${_selectedSkillIds.length}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: textPrimary, fontSize: 13),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (widget.inputMode != Create2dInputMode.video) ...[
                    const SizedBox(height: 10),
                    InkWell(
                      key: const Key('videoAgent.adv.speakingCharacter'),
                      onTap: () async {
                        final picked = await CharacterStudioSheet.show(
                          context,
                          selectedCharacterId: _speakingCharacter?.id,
                          selectionEnabled: true,
                        );
                        if (picked != null && mounted) {
                          setState(() => _speakingCharacter = picked);
                          widget.onSpeakingCharacterChanged(picked);
                        }
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _speakingCharacter != null
                                ? AppTheme.primary.withValues(alpha: 0.45)
                                : border,
                          ),
                        ),
                        child: Row(
                          children: [
                            if (_speakingCharacter != null)
                              CharacterRigAvatar(
                                visualSpec: _speakingCharacter!.visualSpecJson,
                                previewImageUrl: _speakingCharacter!.previewImageUrl,
                                size: 34,
                                borderRadius: 8,
                              )
                            else
                              Icon(Icons.face_retouching_natural_rounded, size: 20, color: AppTheme.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _speakingCharacter != null
                                        ? 'Speaking Character: ${_speakingCharacter!.name}'
                                        : 'Speaking Character (Optional)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    _speakingCharacter != null
                                        ? _speakingCharacter!.descriptionPrompt
                                        : 'Create, edit or assign an animated presenter for Script/Voice',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textSecondary, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            if (_speakingCharacter != null)
                              IconButton(
                                tooltip: 'Clear Character',
                                visualDensity: VisualDensity.compact,
                                icon: Icon(Icons.close_rounded, size: 17, color: textSecondary),
                                onPressed: () {
                                  setState(() => _speakingCharacter = null);
                                  widget.onSpeakingCharacterChanged(null);
                                },
                              )
                            else
                              Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.primary),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('videoAgent.adv.voiceover'),
                          initialValue: const ['ai_voice', 'original_audio', 'custom_audio', 'silent'].contains(_voiceMode)
                              ? _voiceMode
                              : 'ai_voice',
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 13),
                          decoration: fieldDeco('Voiceover'),
                          items: const [
                            DropdownMenuItem(value: 'ai_voice', child: Text('AI Voice (Free)')),
                            DropdownMenuItem(value: 'original_audio', child: Text('Keep Video Speech')),
                            DropdownMenuItem(value: 'custom_audio', child: Text('My Audio File')),
                            DropdownMenuItem(value: 'silent', child: Text('Music / Silent')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _voiceMode = v);
                              widget.onVoiceModeChanged(v);
                            }
                          },
                        ),
                      ),
                      if (_voiceMode == 'ai_voice') ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: const Key('videoAgent.adv.voiceActor'),
                            initialValue: kAllowedVideoVoiceIds.contains(_voiceId) ? _voiceId : 'auto',
                            isExpanded: true,
                            dropdownColor: surface,
                            style: TextStyle(color: textPrimary, fontSize: 13),
                            decoration: fieldDeco('Voice Actor'),
                            items: kVideoAgentVoices
                                .map((v) => DropdownMenuItem(
                                      value: v.id,
                                      child: Text(v.label, overflow: TextOverflow.ellipsis),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _voiceId = v);
                                widget.onVoiceIdChanged(v);
                              }
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_voiceMode == 'ai_voice' && (_voiceId == 'auto' || _voiceId.startsWith('gemini_'))) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: widget.voiceStyleController,
                      style: TextStyle(color: textPrimary, fontSize: 12.5),
                      decoration: fieldDeco(
                        'Gemini Voice Mood (optional)',
                        hint: 'e.g. calm confident narrator, punchy energetic hook',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _enhanceMedia ? AppTheme.primary.withValues(alpha: 0.45) : border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.auto_fix_high_rounded,
                              size: 18,
                              color: _enhanceMedia ? AppTheme.primary : textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Upscale & Clean Audio',
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    _enhanceMedia
                                        ? 'Sharper video & clean voice'
                                        : 'Keep original footage & audio',
                                    style: TextStyle(color: textSecondary, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              key: const Key('videoAgent.enhanceToggle'),
                              value: _enhanceMedia,
                              activeTrackColor: AppTheme.primary,
                              onChanged: (val) {
                                setState(() => _enhanceMedia = val);
                                widget.onEnhanceMediaChanged(val);
                              },
                            ),
                          ],
                        ),
                        if (_enhanceMedia) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Text(
                                'Quality:',
                                style: TextStyle(color: textSecondary, fontSize: 11.5, fontWeight: FontWeight.w500),
                              ),
                              const SizedBox(width: 8),
                              ChoiceChip(
                                key: const Key('videoAgent.upscale1080p'),
                                label: const Text('1080p HD'),
                                selected: _upscaleQuality == 'hd_1080',
                                onSelected: (_) {
                                  setState(() => _upscaleQuality = 'hd_1080');
                                  widget.onUpscaleQualityChanged('hd_1080');
                                },
                                selectedColor: AppTheme.primary,
                                backgroundColor: bg,
                                side: BorderSide(color: _upscaleQuality == 'hd_1080' ? AppTheme.primary : border),
                                labelStyle: TextStyle(
                                  color: _upscaleQuality == 'hd_1080' ? Colors.white : textPrimary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              const SizedBox(width: 6),
                              ChoiceChip(
                                key: const Key('videoAgent.upscale2k'),
                                label: const Text('2K QHD'),
                                selected: _upscaleQuality == 'uhd_2k',
                                onSelected: (_) {
                                  setState(() => _upscaleQuality = 'uhd_2k');
                                  widget.onUpscaleQualityChanged('uhd_2k');
                                },
                                selectedColor: AppTheme.primary,
                                backgroundColor: bg,
                                side: BorderSide(color: _upscaleQuality == 'uhd_2k' ? AppTheme.primary : border),
                                labelStyle: TextStyle(
                                  color: _upscaleQuality == 'uhd_2k' ? Colors.white : textPrimary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 6),
                        Divider(height: 12, color: border),
                        Row(
                          children: [
                            Icon(
                              Icons.graphic_eq_rounded,
                              size: 18,
                              color: _stabilizeVolume ? AppTheme.primary : textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Auto Volume Stabilization',
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    _stabilizeVolume
                                        ? 'Boosts quiet & tames loud audio to human level (-14 LUFS)'
                                        : 'Keep original clip volume levels',
                                    style: TextStyle(color: textSecondary, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              key: const Key('videoAgent.stabilizeVolumeToggle'),
                              value: _stabilizeVolume,
                              activeTrackColor: AppTheme.primary,
                              onChanged: (val) {
                                setState(() => _stabilizeVolume = val);
                                widget.onStabilizeVolumeChanged(val);
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Material(
                    color: surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                          child: Text(
                            'AI Stock Media & Effects (Optional)',
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        CheckboxListTile(
                          key: const Key('videoAgent.adv.useStockImages'),
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primary,
                          checkColor: Colors.white,
                          value: _useStockImages,
                          onChanged: (v) {
                            final next = v == true;
                            setState(() => _useStockImages = next);
                            widget.onUseStockImagesChanged(next);
                          },
                          title: Text('Use open-source stock images', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('AI searches Pexels & Pixabay photos only when scenes need them', style: TextStyle(color: textSecondary, fontSize: 11)),
                        ),
                        CheckboxListTile(
                          key: const Key('videoAgent.adv.useBackgroundMusic'),
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primary,
                          checkColor: Colors.white,
                          value: _useBackgroundMusic,
                          onChanged: (v) {
                            final next = v == true;
                            setState(() => _useBackgroundMusic = next);
                            widget.onUseBackgroundMusicChanged(next);
                          },
                          title: Text('Use background music', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('Ducked royalty-free music bed matched to video tone', style: TextStyle(color: textSecondary, fontSize: 11)),
                        ),
                        CheckboxListTile(
                          key: const Key('videoAgent.adv.useSoundEffects'),
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primary,
                          checkColor: Colors.white,
                          value: _useSoundEffects,
                          onChanged: (v) {
                            final next = v == true;
                            setState(() => _useSoundEffects = next);
                            widget.onUseSoundEffectsChanged(next);
                          },
                          title: Text('Use sound effects', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('Transition whooshes, clicks, pops & audio cues', style: TextStyle(color: textSecondary, fontSize: 11)),
                        ),
                        CheckboxListTile(
                          key: const Key('videoAgent.adv.useVideoEffects'),
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primary,
                          checkColor: Colors.white,
                          value: _useVideoEffects,
                          onChanged: (v) {
                            final next = v == true;
                            setState(() => _useVideoEffects = next);
                            widget.onUseVideoEffectsChanged(next);
                          },
                          title: Text('Use video effects', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('Dynamic camera punch-ins, stamps & motion overlays', style: TextStyle(color: textSecondary, fontSize: 11)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
