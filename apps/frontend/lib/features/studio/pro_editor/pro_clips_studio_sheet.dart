import 'package:flutter/material.dart';
import 'package:pro_video_editor/pro_video_editor.dart' as pro;

import '../../../core/native_engine/edit_ir.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../studio_controller.dart';
import 'pro_adjust_sheet.dart';
import 'pro_audio_studio_sheet.dart';
import 'pro_clips_sync.dart';
import 'pro_video_effects_sheet.dart';

/// Complete Multi-Clip Selector & Action Sheet exposing every clip-level control:
/// Split, Cut Silence, Volume, Speed, Fade Audio, Adjust, Filters, Effects,
/// Crop, Mirror, Opacity, Copy/Duplicate, Extract Audio, Sound Effects, Delete.
Future<void> showProClipsStudioSheet(
  BuildContext context,
  StudioController c, {
  VoidCallback? onOpenFilterEditor,
  VoidCallback? onOpenCropRotateEditor,
  VoidCallback? onOpenMultiClipManager,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121214),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ProClipsStudioSheet(
      controller: c,
      onOpenFilterEditor: onOpenFilterEditor,
      onOpenCropRotateEditor: onOpenCropRotateEditor,
      onOpenMultiClipManager: onOpenMultiClipManager,
    ),
  );
}

class _ProClipsStudioSheet extends StatefulWidget {
  const _ProClipsStudioSheet({
    required this.controller,
    this.onOpenFilterEditor,
    this.onOpenCropRotateEditor,
    this.onOpenMultiClipManager,
  });

  final StudioController controller;
  final VoidCallback? onOpenFilterEditor;
  final VoidCallback? onOpenCropRotateEditor;
  final VoidCallback? onOpenMultiClipManager;

  @override
  State<_ProClipsStudioSheet> createState() => _ProClipsStudioSheetState();
}

class _ProClipsStudioSheetState extends State<_ProClipsStudioSheet> {
  String? _inlinePanel; // 'volume' | 'speed' | 'fade' | 'opacity'
  bool _busy = false;

  StudioController get c => widget.controller;

  Future<void> _cutSilences() async {
    final ir = c.ir;
    if (ir == null) return;
    final plan = ProClipsSync.planSilenceCuts(
      ir,
      silences: c.silences,
      words: c.words,
    );
    if (plan.cutCount == 0) {
      showError(context, 'No long silent pauses detected in this clip.');
      return;
    }
    final savedSec = (plan.savedMs / 1000.0).toStringAsFixed(1);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121214),
        title: const Text('Cut Silences', style: TextStyle(color: Colors.white)),
        content: Text(
          'Found ${plan.cutCount} silent pause(s) totaling ${savedSec}s of dead air. Tighten the timeline cleanly while keeping natural breaths?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Cut ${savedSec}s'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    c.applyEdit(
      (cur) => ProClipsSync.cutSilences(cur, plan.timelineRanges),
      done: 'Cut ${plan.cutCount} silent pauses (-${savedSec}s)',
    );
    setState(() {});
    showSuccess(context, 'Removed ${plan.cutCount} silent gaps (-${savedSec}s)');
  }

  Widget _actionBtn({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
    bool danger = false,
  }) {
    final color = danger ? AppTheme.error : (active ? AppTheme.primary : Colors.white);
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 78,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: active ? AppTheme.primary.withValues(alpha: 0.16) : const Color(0xFF18181B),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: active ? AppTheme.primary : const Color(0xFF27272A)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ir = c.ir;
    final clips = ir?.clips ?? const <EditIrClip>[];
    final idx = c.selectedClipIndex;
    final clip = idx < clips.length ? clips[idx] : null;
    final silencePlan = ir != null
        ? ProClipsSync.planSilenceCuts(ir, silences: c.silences, words: c.words)
        : (cutCount: 0, savedMs: 0, timelineRanges: const <({int startMs, int endMs})>[]);

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 36, height: 4, decoration: BoxDecoration(color: const Color(0xFF3F3F46), borderRadius: BorderRadius.circular(4))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.movie_edit, color: AppTheme.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Clip Tools (${clips.length} clip${clips.length == 1 ? '' : 's'})', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  if (widget.onOpenMultiClipManager != null)
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        widget.onOpenMultiClipManager!();
                      },
                      icon: const Icon(Icons.add_to_queue_rounded, size: 16),
                      label: const Text('Add/Merge'),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFFA1A1AA)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF27272A)),
            if (clips.isNotEmpty)
              SizedBox(
                height: 64,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  scrollDirection: Axis.horizontal,
                  itemCount: clips.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final item = clips[i];
                    final selected = i == idx;
                    final durS = ((item.timelineEndMs - item.timelineStartMs) / 1000.0).toStringAsFixed(1);
                    return InkWell(
                      key: Key('proClips.chip.$i'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => setState(() => c.selectClip(i)),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: selected ? AppTheme.primary.withValues(alpha: 0.20) : const Color(0xFF18181B),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: selected ? AppTheme.primary : const Color(0xFF27272A), width: selected ? 1.5 : 1),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text('Clip ${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                            Text('${durS}s${(item.speed - 1.0).abs() > 0.01 ? ' · ${item.speed.toStringAsFixed(1)}x' : ''}', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 10.5)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (clip != null && _inlinePanel != null) ...[
              Container(
                margin: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF18181B),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.primary.withValues(alpha: 0.45)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_inlinePanel == 'volume') ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Clip ${idx + 1} Volume', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                          Text(clip.volumeDb <= -59 ? 'Muted' : '${clip.volumeDb.toStringAsFixed(0)} dB', style: TextStyle(color: AppTheme.primary)),
                        ],
                      ),
                      Slider(
                        activeColor: AppTheme.primary,
                        value: clip.volumeDb.clamp(-60.0, 12.0),
                        min: -60,
                        max: 12,
                        onChanged: (v) => setState(() => c.applyEdit((cur) => ProClipsSync.setClipVolume(cur, idx, v))),
                      ),
                    ] else if (_inlinePanel == 'speed') ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Clip ${idx + 1} Speed', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                          Text('${clip.speed.toStringAsFixed(2)}x', style: TextStyle(color: AppTheme.primary)),
                        ],
                      ),
                      Slider(
                        activeColor: AppTheme.primary,
                        value: clip.speed.clamp(0.25, 4.0),
                        min: 0.25,
                        max: 4.0,
                        divisions: 15,
                        onChanged: (v) => setState(() => c.applyEdit((cur) => ProClipsSync.setClipSpeed(cur, idx, v))),
                      ),
                    ] else if (_inlinePanel == 'fade') ...[
                      Text('Clip ${idx + 1} Audio Fades', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                      Row(children: [
                        const SizedBox(width: 60, child: Text('In', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12))),
                        Expanded(
                          child: Slider(
                            activeColor: AppTheme.primary,
                            value: (clip.audioFadeInMs / 1000.0).clamp(0.0, 3.0),
                            min: 0,
                            max: 3,
                            onChanged: (v) => setState(() => c.applyEdit((cur) => ProClipsSync.setClipAudioFades(cur, idx, fadeInMs: (v * 1000).round(), fadeOutMs: clip.audioFadeOutMs))),
                          ),
                        ),
                        Text('${(clip.audioFadeInMs / 1000).toStringAsFixed(1)}s', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ]),
                      Row(children: [
                        const SizedBox(width: 60, child: Text('Out', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12))),
                        Expanded(
                          child: Slider(
                            activeColor: AppTheme.primary,
                            value: (clip.audioFadeOutMs / 1000.0).clamp(0.0, 3.0),
                            min: 0,
                            max: 3,
                            onChanged: (v) => setState(() => c.applyEdit((cur) => ProClipsSync.setClipAudioFades(cur, idx, fadeInMs: clip.audioFadeInMs, fadeOutMs: (v * 1000).round()))),
                          ),
                        ),
                        Text('${(clip.audioFadeOutMs / 1000).toStringAsFixed(1)}s', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ]),
                    ] else if (_inlinePanel == 'opacity') ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Clip ${idx + 1} Opacity', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                          Text('${(clip.opacity * 100).round()}%', style: TextStyle(color: AppTheme.primary)),
                        ],
                      ),
                      Slider(
                        activeColor: AppTheme.primary,
                        value: clip.opacity.clamp(0.0, 1.0),
                        min: 0.0,
                        max: 1.0,
                        onChanged: (v) => setState(() => c.applyEdit((cur) => ProClipsSync.setClipOpacity(cur, v, index: idx))),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _actionBtn(
                      key: const Key('proClips.split'),
                      icon: Icons.content_cut_rounded,
                      label: 'Split',
                      onTap: () {
                        try {
                          c.applyEdit((cur) => ProClipsSync.splitClipAtMs(cur, c.playheadMs), done: 'Split clip at playhead');
                          setState(() {});
                          showSuccess(context, 'Split clip at playhead');
                        } catch (e) {
                          showError(context, '$e');
                        }
                      },
                    ),
                    _actionBtn(
                      key: const Key('proClips.cutSilence'),
                      icon: Icons.graphic_eq_rounded,
                      label: silencePlan.cutCount > 0 ? 'Silence (${silencePlan.cutCount})' : 'Cut Silence',
                      active: silencePlan.cutCount > 0,
                      onTap: _cutSilences,
                    ),
                    _actionBtn(
                      key: const Key('proClips.volume'),
                      icon: Icons.volume_up_rounded,
                      label: 'Volume',
                      active: _inlinePanel == 'volume',
                      onTap: () => setState(() => _inlinePanel = _inlinePanel == 'volume' ? null : 'volume'),
                    ),
                    _actionBtn(
                      key: const Key('proClips.speed'),
                      icon: Icons.speed_rounded,
                      label: 'Speed',
                      active: _inlinePanel == 'speed',
                      onTap: () => setState(() => _inlinePanel = _inlinePanel == 'speed' ? null : 'speed'),
                    ),
                    _actionBtn(
                      key: const Key('proClips.fadeAudio'),
                      icon: Icons.gradient_rounded,
                      label: 'Fade Audio',
                      active: _inlinePanel == 'fade',
                      onTap: () => setState(() => _inlinePanel = _inlinePanel == 'fade' ? null : 'fade'),
                    ),
                    _actionBtn(
                      key: const Key('proClips.opacity'),
                      icon: Icons.opacity_rounded,
                      label: 'Opacity',
                      active: _inlinePanel == 'opacity',
                      onTap: () => setState(() => _inlinePanel = _inlinePanel == 'opacity' ? null : 'opacity'),
                    ),
                    _actionBtn(
                      key: const Key('proClips.mirror'),
                      icon: Icons.flip_rounded,
                      label: clip?.flipH == true ? 'Unmirror' : 'Mirror',
                      active: clip?.flipH == true,
                      onTap: () {
                        c.applyEdit((cur) => ProClipsSync.toggleClipMirror(cur, idx), done: 'Toggled mirror');
                        setState(() {});
                      },
                    ),
                    _actionBtn(
                      key: const Key('proClips.crop'),
                      icon: Icons.crop_rotate_rounded,
                      label: 'Crop',
                      onTap: () {
                        Navigator.pop(context);
                        widget.onOpenCropRotateEditor?.call();
                      },
                    ),
                    _actionBtn(
                      key: const Key('proClips.adjust'),
                      icon: Icons.tune_rounded,
                      label: 'Adjust',
                      onTap: () {
                        Navigator.pop(context);
                        showProAdjustSheet(context, c, initialClipIndex: idx);
                      },
                    ),
                    _actionBtn(
                      key: const Key('proClips.filters'),
                      icon: Icons.filter_vintage_rounded,
                      label: 'Filters',
                      onTap: () {
                        Navigator.pop(context);
                        widget.onOpenFilterEditor?.call();
                      },
                    ),
                    _actionBtn(
                      key: const Key('proClips.effects'),
                      icon: Icons.auto_fix_high_rounded,
                      label: 'Effects',
                      onTap: () {
                        Navigator.pop(context);
                        showProVideoEffectsSheet(context, c);
                      },
                    ),
                    _actionBtn(
                      key: const Key('proClips.duplicate'),
                      icon: Icons.copy_all_rounded,
                      label: 'Copy',
                      onTap: () {
                        try {
                          c.applyEdit((cur) => ProClipsSync.duplicateClipAt(cur, idx), done: 'Duplicated clip ${idx + 1}');
                          setState(() {});
                          showSuccess(context, 'Duplicated clip ${idx + 1}');
                        } catch (e) {
                          showError(context, '$e');
                        }
                      },
                    ),
                    _actionBtn(
                      key: const Key('proClips.extractAudio'),
                      icon: Icons.audiotrack_rounded,
                      label: 'Extract Audio',
                      onTap: _busy
                          ? () {}
                          : () async {
                              setState(() => _busy = true);
                              try {
                                final outPath = await c.extractAudioFile(format: pro.AudioFormat.m4a);
                                final assetId = 'ext_${DateTime.now().millisecondsSinceEpoch}';
                                c.addSourcePath(assetId, outPath);
                                c.applyEdit(
                                  (cur) => ProClipsSync.extractClipAudio(cur, idx, extractedAssetId: assetId),
                                  done: 'Extracted audio',
                                );
                                if (context.mounted) showSuccess(context, 'Extracted audio to voiceover track');
                              } catch (e) {
                                if (context.mounted) showError(context, '$e');
                              } finally {
                                if (mounted) setState(() => _busy = false);
                              }
                            },
                    ),
                    _actionBtn(
                      key: const Key('proClips.sfx'),
                      icon: Icons.surround_sound_rounded,
                      label: 'Sound FX',
                      onTap: () {
                        Navigator.pop(context);
                        showProAudioStudioSheet(context, c, initialTab: 1);
                      },
                    ),
                    _actionBtn(
                      key: const Key('proClips.delete'),
                      icon: Icons.delete_outline_rounded,
                      label: 'Delete',
                      danger: true,
                      onTap: () {
                        try {
                          c.applyEdit((cur) => ProClipsSync.deleteClipAt(cur, idx), done: 'Deleted clip ${idx + 1}');
                          setState(() {});
                        } catch (e) {
                          showError(context, '$e');
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
