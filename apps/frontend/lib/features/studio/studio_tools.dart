import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/media/asset_cache.dart';
import '../../core/native_engine/edit_ir.dart';
import '../../core/native_engine/color_grade.dart';
import '../../core/network/audio_transcription_service.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../director/ai_director_service.dart';
import '../projects/project_provider.dart';
import 'adjustment_presets_store.dart';
import 'caption_catalog.dart';
import 'caption_find_replace_sheet.dart';
import 'caption_fonts.dart';
import 'caption_gallery.dart';
import 'caption_languages.dart';
import 'caption_motion_picker.dart';
import 'caption_setup_sheet.dart';
import 'caption_template_apply.dart';
import 'human_editor_recipes.dart';
import 'secondary_captions_sheet.dart';
import 'caption_templates_panel.dart';
import 'caption_tools.dart';
import 'clip_extra_sheets.dart';
import 'color_graded.dart';
import 'doodle_canvas_sheet.dart';
import 'pro_color_widgets.dart';
import 'studio_controller.dart';
import 'studio_feature_flags.dart';
import 'sticker_maker.dart';
import 'motion_graphics_sheet.dart';
import 'studio_session_screen.dart' show timecode;
import 'text_motion.dart';
import 'text_templates.dart';
import 'timeline_ops.dart';
import 'vector_stickers.dart';
import 'video_thumbnails.dart';

enum StudioTool {
  director('AI Director', Icons.auto_awesome_rounded),
  captions('Captions', Icons.closed_caption_rounded),
  text('Text', Icons.title_rounded),
  trim('Trim', Icons.straighten_rounded),
  music('Music', Icons.music_note_rounded),
  voiceover('Voiceover', Icons.mic_rounded),
  broll('B-roll', Icons.layers_rounded),
  zoom('Zoom', Icons.zoom_in_rounded),
  filter('Filters', Icons.filter_vintage_rounded),
  adjust('Adjust', Icons.tune_rounded),
  effects('Effects', Icons.auto_fix_high_rounded),
  doodles('Doodles', Icons.gesture_rounded),
  transition('Transition', Icons.compare_rounded),
  speed('Speed', Icons.speed_rounded),
  volume('Volume', Icons.volume_up_rounded),
  opacity('Opacity', Icons.opacity_rounded),
  slip('Slip', Icons.swap_horizontal_circle_outlined),
  audioFx('Audio FX', Icons.graphic_eq_rounded),
  transform('Transform', Icons.transform_rounded),
  extractAudio('Extract', Icons.audiotrack_rounded),
  cutout('Cutout', Icons.person_remove_rounded),
  mask('Mask', Icons.filter_b_and_w_outlined),
  replace('Replace', Icons.switch_video_rounded),
  cleanup('Clean up', Icons.cleaning_services_rounded),
  library('Library', Icons.library_add_rounded),
  sticker('Stickers', Icons.emoji_emotions_rounded),
  cards('Cards', Icons.auto_awesome_motion_rounded),
  canvas('Canvas', Icons.crop_rounded),
  rotate('Rotate', Icons.rotate_90_degrees_cw_rounded),
  duplicate('Duplicate', Icons.copy_all_rounded),
  freeze('Freeze', Icons.pause_circle_outline_rounded),
  stabilize('Stabilise', Icons.video_stable_rounded),
  order('Reorder', Icons.swap_horiz_rounded),
  delete('Delete', Icons.delete_outline_rounded);

  const StudioTool(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef EditFn = void Function(
  MobileEditIr Function(MobileEditIr) op, {
  String? done,
});

/// Filter looks the renderer supports (contract §3.2) with their colour multipliers.
final filterLooks = <String, EditIrFilter>{
  'Vivid': EditIrFilter(
    preset: 'VIVID',
    brightness: 1.03,
    contrast: 1.1,
    saturation: 1.3,
  ),
  'Cinematic': EditIrFilter(
    preset: 'CINEMATIC_TEAL_ORANGE',
    brightness: 0.98,
    contrast: 1.15,
    saturation: 1.05,
  ),
  'Warm': EditIrFilter(
    preset: 'VINTAGE_WARM',
    brightness: 1.02,
    contrast: 0.95,
    saturation: 0.9,
  ),
  'Mono': EditIrFilter(
    preset: 'NOIR_BW',
    brightness: 1.0,
    contrast: 1.2,
    saturation: 0,
  ),
  'Neon': EditIrFilter(
    preset: 'CYBER_NEON',
    brightness: 1.0,
    contrast: 1.15,
    saturation: 1.45,
  ),
  'Glow': EditIrFilter(
    preset: 'GLOW',
    brightness: 1.08,
    contrast: 0.92,
    saturation: 1.05,
  ),
  'Retro': EditIrFilter(
    preset: 'VINTAGE_WARM',
    brightness: 1.04,
    contrast: 0.88,
    saturation: 0.8,
  ),
  'Cool': EditIrFilter(
    preset: 'CYBER_NEON',
    brightness: 0.98,
    contrast: 1.08,
    temperature: -0.3,
    saturation: 0.95,
  ),
};

Future<void> showStudioTool(
  BuildContext context,
  StudioTool tool,
  StudioController c, {
  required EditFn onEdit,
}) {
  if (c.ir == null) return Future.value();
  if (tool == StudioTool.doodles) {
    return showDoodleCanvasSheet(context, c, onEdit: onEdit);
  }
  final ir = c.ir!;
  final selected = c.selectedClip;
  final rawIndex =
      selected ??
      (ir.clips.isNotEmpty ? TimelineOps.clipIndexAt(ir, c.playheadMs) : 0);
  final clipIndex = ir.clips.isEmpty
      ? 0
      : rawIndex.clamp(0, ir.clips.length - 1);
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.96,
      builder: (sheetCtx, scrollController) {
        final cs = Theme.of(sheetCtx).colorScheme;
        return Material(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scrollController,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      MediaQuery.of(sheetCtx).viewInsets.bottom + 16,
                    ),
                    child: switch (tool) {
                      StudioTool.trim => _TrimSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.delete => _DeleteSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.cleanup => _CleanupSheet(c: c, onEdit: onEdit),
                      StudioTool.duplicate => _DuplicateSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.freeze => _FreezeSheet(c: c),
                      StudioTool.stabilize => _StabilizeSheet(c: c, index: clipIndex),
                      StudioTool.order => _OrderSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.speed => _SpeedSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.volume => _VolumeSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.opacity => ClipOpacitySheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.slip => ClipSlipSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.audioFx => ClipAudioFxSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.transform => ClipTransformSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.extractAudio => _QuickActionSheet(
                        title: 'Extract Audio',
                        message: 'Detaches clip ${clipIndex + 1}\'s sound onto the voiceover track and mutes the video clip so you can trim, move, or add FX separately.',
                        actionLabel: 'Extract audio',
                        onConfirm: () {
                          _close(sheetCtx);
                          onEdit((ir) => TimelineOps.extractClipAudio(ir, clipIndex), done: 'Audio extracted to track');
                        },
                      ),
                      StudioTool.cutout => ClipCutoutMaskSheet(c: c, onEdit: onEdit, initialTab: 0),
                      StudioTool.mask => ClipCutoutMaskSheet(c: c, onEdit: onEdit, initialTab: 1),
                      StudioTool.replace => _ReplaceClipSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.canvas => _CanvasSheet(c: c, onEdit: onEdit),
                      StudioTool.rotate => _RotateSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.filter => _FilterSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.adjust => _AdjustSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.effects => SizedBox(height: MediaQuery.of(sheetCtx).size.height * 0.65, child: _EffectsTab(c: c, onEdit: onEdit)),
                      StudioTool.doodles => const SizedBox.shrink(),
                      StudioTool.text => _TextSheet(c: c, onEdit: onEdit, captionId: c.selectedCaption?.id),
                      StudioTool.captions => _CaptionsSheet(c: c, onEdit: onEdit),
                      StudioTool.music => _MusicSheet(c: c, onEdit: onEdit),
                      StudioTool.voiceover => _VoiceoverSheet(c: c),
                      StudioTool.zoom => _ZoomSheet(c: c, onEdit: onEdit),
                      StudioTool.broll => _BrollSheet(c: c, onEdit: onEdit),
                      StudioTool.sticker => _StickerSheet(c: c, onEdit: onEdit),
                      StudioTool.cards => MotionGraphicsSheet(c: c, onEdit: onEdit),
                      StudioTool.transition => _TransitionSheet(c: c, index: clipIndex, onEdit: onEdit),
                      StudioTool.library => _LibrarySheet(c: c, onEdit: onEdit),
                      StudioTool.director => const SizedBox.shrink(),
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

// ── shared bits ──────────────────────────────────────────────────────────────

class _Title extends StatelessWidget {
  const _Title(this.text, {this.subtitle});
  final String text;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 18),
        ),
        if (subtitle != null)
          Text(subtitle!, style: Theme.of(context).textTheme.labelSmall),
      ],
    ),
  );
}

/// "This clip / All clips" switch for per-clip tools.
class _Scope extends StatelessWidget {
  const _Scope({
    required this.all,
    required this.onChanged,
    required this.index,
    required this.count,
  });
  final bool all;
  final ValueChanged<bool> onChanged;
  final int index;
  final int count;

  @override
  Widget build(BuildContext context) => count < 2
      ? SizedBox.shrink()
      : Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text('Clip ${index + 1}')),
              ButtonSegment(value: true, label: Text('All clips')),
            ],
            selected: {all},
            onSelectionChanged: (s) => onChanged(s.first),
          ),
        );
}

void _close(BuildContext context) {
  if (Navigator.of(context).canPop()) Navigator.of(context).pop();
}

// ── clip tools ───────────────────────────────────────────────────────────────

class _TrimSheet extends StatefulWidget {
  const _TrimSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<_TrimSheet> createState() => _TrimSheetState();
}

class _TrimSheetState extends State<_TrimSheet> {
  late final EditIrClip clip = widget.c.ir!.clips[widget.index];

  /// Length of this clip's own file (not the first video's: added clips, stills and processed copies differ).
  late final int srcLen = () {
    final own =
        widget.c.ir!.sources
            .where((s) => s.assetId == clip.assetId)
            .firstOrNull
            ?.durationMs ??
        clip.sourceEndMs;
    // A still can hold for any length; offer up to twice its current hold (at least 10 s).
    if (widget.c.isStillAsset(clip.assetId))
      return math.min(own, math.max(clip.sourceEndMs * 2, 10000));
    return math.max(own, clip.sourceEndMs);
  }();
  late RangeValues v = RangeValues(
    clip.sourceStartMs.toDouble(),
    clip.sourceEndMs.toDouble(),
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Title(
        'Trim clip ${widget.index + 1}',
        subtitle: 'Drag the handles to set where this clip starts and ends in the original video.',
      ),
      RangeSlider(
        values: v,
        min: 0,
        max: srcLen.toDouble(),
        divisions: (srcLen / 100).clamp(1, 2000).round(),
        labels: RangeLabels(timecode(v.start.round()), timecode(v.end.round())),
        onChanged: (r) => setState(() => v = r),
      ),
      Text(
        '${timecode(v.start.round())} → ${timecode(v.end.round())}  (${((v.end - v.start) / 1000).toStringAsFixed(1)}s)',
        textAlign: TextAlign.center,
        style: TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      ),
      SizedBox(height: 16),
      FilledButton(
        onPressed: () {
          _close(context);
          widget.onEdit(
            (ir) => TimelineOps.trim(
              ir,
              widget.index,
              sourceStartMs: v.start.round(),
              sourceEndMs: v.end.round(),
            ),
          );
        },
        child: Text('Apply trim'),
      ),
    ],
  );
}

class _DuplicateSheet extends StatelessWidget {
  const _DuplicateSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  Widget build(BuildContext context) {
    final clip = c.ir!.clips[index];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          'Duplicate',
          subtitle: 'The copy goes right after the clip; everything after it moves later.',
        ),
        ListTile(
          leading: Icon(Icons.copy_all_rounded),
          title: Text('Duplicate clip ${index + 1}'),
          subtitle: Text(
            '${timecode(clip.timelineStartMs)} – ${timecode(clip.timelineEndMs)}',
          ),
          onTap: () {
            _close(context);
            onEdit(
              (ir) => TimelineOps.duplicateClip(ir, index),
              done: 'Clip duplicated',
            );
          },
        ),
      ],
    );
  }
}

/// Stabilise: shaky handheld footage is steadied on the phone (slight zoom hides the moved edges).
class _StabilizeSheet extends StatefulWidget {
  const _StabilizeSheet({required this.c, required this.index});
  final StudioController c;
  final int index;

  @override
  State<_StabilizeSheet> createState() => _StabilizeSheetState();
}

class _StabilizeSheetState extends State<_StabilizeSheet> {
  double strength = 1;
  bool busy = false;

  Future<void> _go() async {
    setState(() => busy = true);
    try {
      await widget.c.stabilizeClip(widget.index, strength: strength);
      if (!mounted) return;
      _close(context);
      showSuccess(context, 'Clip ${widget.index + 1} stabilised');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Title(
        'Stabilise clip ${widget.index + 1}',
        subtitle: 'Smooths out hand shake. The picture is zoomed in slightly to hide the moving edges.',
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final (label, s) in const [
            ('Light', 0.5),
            ('Recommended', 1.0),
            ('Smoothest', 2.0),
          ])
            ChoiceChip(
              label: Text(label),
              selected: strength == s,
              onSelected: busy ? null : (_) => setState(() => strength = s),
            ),
        ],
      ),
      SizedBox(height: 12),
      SizedBox(
        height: 48,
        child: FilledButton.icon(
          onPressed: busy ? null : _go,
          icon: Icon(Icons.video_stable_rounded),
          label: Text(busy ? 'Stabilising on this phone…' : 'Stabilise'),
        ),
      ),
    ],
  );
}

/// Freeze frame: holds the exact frame under the playhead; everything after moves later.
class _FreezeSheet extends StatefulWidget {
  const _FreezeSheet({required this.c});
  final StudioController c;

  @override
  State<_FreezeSheet> createState() => _FreezeSheetState();
}

class _FreezeSheetState extends State<_FreezeSheet> {
  int seconds = 2;
  bool busy = false;

  Future<void> _freeze() async {
    setState(() => busy = true);
    try {
      await widget.c.freezeFrame(durationMs: seconds * 1000);
      if (!mounted) return;
      _close(context);
      showSuccess(context, 'Frame frozen for $seconds s');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Title(
        'Freeze frame',
        subtitle:
            'Holds the frame at ${timecode(widget.c.playheadMs)}. Trim the still later to change how long it holds.',
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final s in const [1, 2, 3, 5])
            ChoiceChip(
              label: Text('$s s'),
              selected: seconds == s,
              onSelected: busy ? null : (_) => setState(() => seconds = s),
            ),
        ],
      ),
      SizedBox(height: 12),
      SizedBox(
        height: 48,
        child: FilledButton.icon(
          onPressed: busy ? null : _freeze,
          icon: Icon(Icons.pause_circle_outline_rounded),
          label: Text(busy ? 'Capturing the frame…' : 'Freeze frame'),
        ),
      ),
    ],
  );
}

class _DeleteSheet extends StatelessWidget {
  const _DeleteSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  Widget build(BuildContext context) {
    final clip = c.ir!.clips[index];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          'Delete',
          subtitle: 'Everything after the deleted part moves up; captions, music and B-roll stay in sync.',
        ),
        ListTile(
          leading: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
          title: Text('Delete clip ${index + 1}'),
          subtitle: Text(
            '${timecode(clip.timelineStartMs)} – ${timecode(clip.timelineEndMs)}',
          ),
          enabled: c.ir!.clips.length > 1,
          onTap: () {
            _close(context);
            onEdit(
              (ir) => TimelineOps.deleteClip(ir, index),
              done: 'Clip deleted',
            );
          },
        ),
        ListTile(
          leading: Icon(Icons.first_page_rounded),
          title: Text('Delete everything before the playhead'),
          enabled: c.playheadMs > TimelineOps.minClipMs,
          onTap: () {
            _close(context);
            onEdit((ir) => TimelineOps.removeRange(ir, 0, c.playheadMs));
          },
        ),
        ListTile(
          leading: Icon(Icons.last_page_rounded),
          title: Text('Delete everything after the playhead'),
          enabled: c.ir!.durationMs - c.playheadMs > TimelineOps.minClipMs,
          onTap: () {
            _close(context);
            onEdit(
              (ir) => TimelineOps.removeRange(ir, c.playheadMs, ir.durationMs),
            );
          },
        ),
      ],
    );
  }
}

class _OrderSheet extends StatelessWidget {
  const _OrderSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  Widget build(BuildContext context) {
    final n = c.ir!.clips.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          'Reorder clip ${index + 1} of $n',
          subtitle: n < 2
              ? 'Split the video first to get clips to reorder.'
              : null,
        ),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: index == 0
                    ? null
                    : () {
                        _close(context);
                        c.select(index - 1);
                        onEdit(
                          (ir) => TimelineOps.moveClip(ir, index, index - 1),
                        );
                      },
                icon: Icon(Icons.arrow_back_rounded),
                label: Text('Earlier'),
              ),
            ),
            SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: index >= n - 1
                    ? null
                    : () {
                        _close(context);
                        c.select(index + 1);
                        onEdit(
                          (ir) => TimelineOps.moveClip(ir, index, index + 1),
                        );
                      },
                icon: Icon(Icons.arrow_forward_rounded),
                label: Text('Later'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SpeedSheet extends StatefulWidget {
  const _SpeedSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<_SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends State<_SpeedSheet> {
  late double speed = widget.c.ir!.clips[widget.index].speed;
  bool all = false;
  bool busy = false;

  static const _speedBadges = [
    (
      rate: 0.5,
      label: '0.5x',
      name: 'Slow-Mo',
      icon: Icons.slow_motion_video_rounded,
      color: Color(0xFF38BDF8),
    ),
    (
      rate: 0.75,
      label: '0.75x',
      name: 'Chill',
      icon: Icons.motion_photos_paused_rounded,
      color: Color(0xFF2DD4BF),
    ),
    (
      rate: 1.0,
      label: '1.0x',
      name: 'Normal',
      icon: Icons.play_arrow_rounded,
      color: Color(0xFF34D399),
    ),
    (
      rate: 1.25,
      label: '1.25x',
      name: 'Paced',
      icon: Icons.directions_walk_rounded,
      color: Color(0xFFA3E635),
    ),
    (
      rate: 1.5,
      label: '1.5x',
      name: 'Punchy',
      icon: Icons.bolt_rounded,
      color: Color(0xFFFBBF24),
    ),
    (
      rate: 2.0,
      label: '2.0x',
      name: 'Fast',
      icon: Icons.fast_forward_rounded,
      color: Color(0xFFFB923C),
    ),
    (
      rate: 3.0,
      label: '3.0x',
      name: 'Hyper',
      icon: Icons.rocket_launch_rounded,
      color: Color(0xFFA855F7),
    ),
  ];

  static const _rampPresets = [
    (
      key: 'hero',
      label: 'Hero Slow-Mo',
      icon: Icons.show_chart_rounded,
      desc: 'Normal → Slow drop → Normal',
    ),
    (
      key: 'montage',
      label: 'Montage',
      icon: Icons.timeline_rounded,
      desc: 'Fast burst → Normal pace',
    ),
    (
      key: 'bullet',
      label: 'Bullet Time',
      icon: Icons.camera_rounded,
      desc: 'Instant dramatic freeze',
    ),
    (
      key: 'flash_in',
      label: 'Flash In',
      icon: Icons.trending_up_rounded,
      desc: 'Accelerates into cut',
    ),
    (
      key: 'flash_out',
      label: 'Flash Out',
      icon: Icons.trending_down_rounded,
      desc: 'Decelerates from cut',
    ),
  ];

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _Title(
        'Video Speed & Ramping',
        subtitle: 'Pitch correction enabled automatically',
      ),
      _Scope(
        all: all,
        onChanged: (v) => setState(() => all = v),
        index: widget.index,
        count: widget.c.ir!.clips.length,
      ),
      const SizedBox(height: 10),

      // Visual Speed Badges Strip
      SizedBox(
        height: 72,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _speedBadges.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (ctx, i) {
            final b = _speedBadges[i];
            final isSelected = (speed - b.rate).abs() < 0.05;
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => speed = b.rate),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 70,
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected
                      ? b.color.withValues(alpha: 0.15)
                      : AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected ? b.color : AppTheme.border,
                    width: isSelected ? 2 : 1,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      b.icon,
                      size: 20,
                      color: isSelected ? b.color : AppTheme.textSecondary,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      b.label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.w600,
                        color: isSelected ? b.color : AppTheme.textPrimary,
                      ),
                    ),
                    Text(
                      b.name,
                      style: TextStyle(
                        fontSize: 9,
                        color: isSelected ? b.color : AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 12),

      Row(
        children: [
          Text(
            'Continuous Speed: ${speed.toStringAsFixed(2)}x',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          Text(
            speed < 1.0
                ? 'Slow-motion'
                : (speed > 1.0 ? 'Accelerated' : 'Normal'),
            style: TextStyle(
              fontSize: 12,
              color: speed != 1.0 ? AppTheme.primary : AppTheme.textMuted,
            ),
          ),
        ],
      ),
      Slider(
        value: speed,
        min: 0.25,
        max: 4,
        divisions: 75,
        label: '${speed.toStringAsFixed(2)}x',
        onChanged: (v) => setState(() => speed = (v * 100).round() / 100),
      ),

      FilledButton(
        onPressed: () {
          _close(context);
          widget.onEdit(
            (ir) => TimelineOps.setSpeed(
              ir,
              speed,
              index: all ? null : widget.index,
            ),
            done: 'Speed set to ${speed.toStringAsFixed(2)}x',
          );
        },
        child: Text('Apply ${speed.toStringAsFixed(2)}x Speed'),
      ),
      const SizedBox(height: 12),

      OutlinedButton.icon(
        onPressed: busy
            ? null
            : () async {
                setState(() => busy = true);
                try {
                  await widget.c.reverseClip(widget.index);
                  if (context.mounted) {
                    _close(context);
                    showSuccess(
                      context,
                      'Clip ${widget.index + 1} now plays backwards',
                    );
                  }
                } catch (e) {
                  if (context.mounted) showError(context, e);
                } finally {
                  if (mounted) setState(() => busy = false);
                }
              },
        icon: const Icon(Icons.fast_rewind_rounded),
        label: Text(
          busy
              ? 'Reversing clip… (generating reversed track)'
              : 'Play this clip backwards (Reverse)',
        ),
      ),

      const SizedBox(height: 16),
      Text(
        'Speed Ramp Curves (This Clip)',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: AppTheme.textSecondary,
        ),
      ),
      const SizedBox(height: 8),

      SizedBox(
        height: 64,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _rampPresets.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (ctx, i) {
            final r = _rampPresets[i];
            return InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                _close(context);
                widget.onEdit(
                  (ir) => TimelineOps.speedRamp(ir, widget.index, r.key),
                  done: 'Speed ramp: ${r.label}',
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Row(
                  children: [
                    Icon(r.icon, size: 18, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          r.label,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          r.desc,
                          style: TextStyle(
                            fontSize: 9,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}

class _VolumeSheet extends StatefulWidget {
  const _VolumeSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<_VolumeSheet> createState() => _VolumeSheetState();
}

class _VolumeSheetState extends State<_VolumeSheet> {
  late double clipDb = widget.c.ir!.clips[widget.index].volumeDb.clamp(-60, 12);
  late double masterDb = widget.c.ir!.audio.originalVolumeDb.clamp(-60, 12);
  late double fadeIn = widget.c.ir!.clips[widget.index].audioFadeInMs / 1000;
  late double fadeOut = widget.c.ir!.clips[widget.index].audioFadeOutMs / 1000;
  late bool cleanup = widget.c.ir!.clips[widget.index].voiceCleanup;
  bool all = false;
  int _tab = 0; // 0=Volume, 1=Enhance, 2=Fade, 3=Auto

  String _fmt(double db) =>
      db <= -60 ? 'Muted' : '${db >= 0 ? '+' : ''}${db.toStringAsFixed(0)} dB';

  Widget _tabBtn(int idx, String label, IconData icon) => Expanded(
    child: InkWell(
      key: Key('audio.tab.$idx'),
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _tab = idx),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: _tab == idx ? AppTheme.primary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: _tab == idx ? AppTheme.primary : AppTheme.textMuted),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: _tab == idx ? FontWeight.w700 : FontWeight.w500,
                color: _tab == idx ? AppTheme.textPrimary : AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Expanded(child: _Title('Audio')),
          IconButton.filled(
            key: const Key('audio.apply'),
            tooltip: 'Apply audio changes',
            onPressed: () {
              _close(context);
              final index = all ? null : widget.index;
              widget.onEdit(
                (ir) => TimelineOps.setVoiceCleanup(
                  TimelineOps.setClipAudioFades(
                    TimelineOps.setOriginalVolume(
                      TimelineOps.setClipVolume(ir, clipDb, index: index),
                      masterDb,
                    ),
                    fadeInMs: (fadeIn * 1000).round(),
                    fadeOutMs: (fadeOut * 1000).round(),
                    index: index,
                  ),
                  cleanup,
                  index: index,
                ),
                done: 'Audio updated',
              );
            },
            icon: const Icon(Icons.check_rounded, size: 20),
          ),
        ],
      ),
      _Scope(
        all: all,
        onChanged: (v) => setState(() => all = v),
        index: widget.index,
        count: widget.c.ir!.clips.length,
      ),
      const SizedBox(height: 4),
      Row(
        children: [
          _tabBtn(0, 'Volume', Icons.volume_up_rounded),
          _tabBtn(1, 'Enhance', Icons.graphic_eq_rounded),
          _tabBtn(2, 'Fade', Icons.gradient_rounded),
          _tabBtn(3, 'Auto', Icons.auto_fix_high_rounded),
        ],
      ),
      const SizedBox(height: 14),
      if (_tab == 0) ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Clip volume'),
            Text(_fmt(clipDb), style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primary)),
          ],
        ),
        Slider(
          value: clipDb,
          min: -60,
          max: 12,
          divisions: 72,
          onChanged: (v) => setState(() => clipDb = v.roundToDouble()),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Whole video voice level'),
            Text(_fmt(masterDb), style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primary)),
          ],
        ),
        Slider(
          value: masterDb,
          min: -60,
          max: 12,
          divisions: 72,
          onChanged: (v) => setState(() => masterDb = v.roundToDouble()),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => clipDb = -60),
            icon: const Icon(Icons.volume_off_rounded, size: 17),
            label: const Text('Mute clip'),
          ),
        ),
      ] else if (_tab == 1) ...[
        SwitchListTile(
          key: const Key('audio.voiceCleanup'),
          contentPadding: EdgeInsets.zero,
          value: cleanup,
          onChanged: (v) => setState(() => cleanup = v),
          title: const Text('Reduce background noise'),
          subtitle: const Text(
            'Cuts rumble, hiss and hum between words. Applied in the exported video.',
          ),
        ),
      ] else if (_tab == 2) ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Fade in'),
            Text(fadeIn == 0 ? 'Off' : '${fadeIn.toStringAsFixed(1)} s', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primary)),
          ],
        ),
        Slider(
          value: fadeIn.clamp(0, 3),
          min: 0,
          max: 3,
          divisions: 30,
          onChanged: (v) => setState(() => fadeIn = v),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Fade out'),
            Text(fadeOut == 0 ? 'Off' : '${fadeOut.toStringAsFixed(1)} s', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primary)),
          ],
        ),
        Slider(
          value: fadeOut.clamp(0, 3),
          min: 0,
          max: 3,
          divisions: 30,
          onChanged: (v) => setState(() => fadeOut = v),
        ),
      ] else ...[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Auto-balance clip loudness',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              const SizedBox(height: 4),
              Text(
                'Brings all non-muted clips to a consistent 0 dB target and enables voice cleanup.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('audio.autoBalance'),
                onPressed: () {
                  _close(context);
                  widget.onEdit(
                    (ir) => TimelineOps.setVoiceCleanup(
                      TimelineOps.autoBalanceClipVolumes(ir),
                      true,
                    ),
                    done: 'Audio balanced across clips',
                  );
                },
                icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                label: const Text('Auto-balance project audio'),
              ),
            ],
          ),
        ),
      ],
    ],
  );
}

class _CanvasSheet extends StatefulWidget {
  const _CanvasSheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  State<_CanvasSheet> createState() => _CanvasSheetState();
}

class _CanvasSheetState extends State<_CanvasSheet> {
  late String aspect = widget.c.ir!.canvas.aspect;
  late bool fill =
      widget.c.ir!.clips.first.crop != null ||
      TimelineOps.centerCrop(
            widget.c.ir!.sources.firstOrNull?.width ?? 0,
            widget.c.ir!.sources.firstOrNull?.height ?? 0,
            widget.c.ir!.canvas,
          ) ==
          null;

  static const _aspectConfigs = [
    (
      ratio: '9:16',
      title: '9:16 Vertical',
      subtitle: 'Reels · Shorts · TikTok',
      icon: Icons.smartphone_rounded,
      w: 26.0,
      h: 46.0,
    ),
    (
      ratio: '16:9',
      title: '16:9 Landscape',
      subtitle: 'YouTube · Desktop',
      icon: Icons.tv_rounded,
      w: 46.0,
      h: 26.0,
    ),
    (
      ratio: '1:1',
      title: '1:1 Square',
      subtitle: 'Instagram Post',
      icon: Icons.crop_square_rounded,
      w: 34.0,
      h: 34.0,
    ),
    (
      ratio: '4:5',
      title: '4:5 Portrait',
      subtitle: 'Instagram Feed',
      icon: Icons.portrait_rounded,
      w: 30.0,
      h: 38.0,
    ),
  ];

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _Title(
        'Canvas & Aspect Ratio',
        subtitle: 'Choose video dimensions for your target platform',
      ),
      const SizedBox(height: 8),

      // Visual Aspect Ratio Mockups Grid
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.85,
        children: [
          for (final cfg in _aspectConfigs)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => aspect = cfg.ratio),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: aspect == cfg.ratio
                      ? AppTheme.primary.withValues(alpha: 0.12)
                      : AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: aspect == cfg.ratio
                        ? AppTheme.primary
                        : AppTheme.border,
                    width: aspect == cfg.ratio ? 2 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    // Visual Canvas Silhouette
                    Container(
                      width: 48,
                      height: 52,
                      alignment: Alignment.center,
                      child: Container(
                        width: cfg.w,
                        height: cfg.h,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: aspect == cfg.ratio
                                ? AppTheme.primary
                                : AppTheme.textSecondary,
                            width: 1.5,
                          ),
                          color: aspect == cfg.ratio
                              ? AppTheme.primary.withValues(alpha: 0.3)
                              : AppTheme.border.withValues(alpha: 0.3),
                        ),
                        child: Icon(
                          cfg.icon,
                          size: 14,
                          color: aspect == cfg.ratio
                              ? AppTheme.primary
                              : AppTheme.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            cfg.title,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: aspect == cfg.ratio
                                  ? AppTheme.primary
                                  : AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cfg.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: AppTheme.textMuted,
                            ),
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
      const SizedBox(height: 14),

      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(
            value: true,
            label: Text('Fill (Smart Crop)'),
            icon: Icon(Icons.crop_rounded),
          ),
          ButtonSegment(
            value: false,
            label: Text('Fit (Add Bars)'),
            icon: Icon(Icons.fit_screen_rounded),
          ),
        ],
        selected: {fill},
        onSelectionChanged: (s) => setState(() => fill = s.first),
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: () {
          _close(context);
          widget.onEdit(
            (ir) => TimelineOps.setAspect(
              ir,
              aspect,
              fill: fill,
              focus: widget.c.faceFocus,
            ),
          );
        },
        child: Text('Apply $aspect Canvas'),
      ),
    ],
  );
}

class _RotateSheet extends StatefulWidget {
  const _RotateSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<_RotateSheet> createState() => _RotateSheetState();
}

class _RotateSheetState extends State<_RotateSheet> {
  bool all = true;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _Title('Rotate & flip'),
      _Scope(
        all: all,
        onChanged: (v) => setState(() => all = v),
        index: widget.index,
        count: widget.c.ir!.clips.length,
      ),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () {
                _close(context);
                widget.onEdit(
                  (ir) =>
                      TimelineOps.rotate(ir, index: all ? null : widget.index),
                );
              },
              icon: Icon(Icons.rotate_90_degrees_cw_rounded),
              label: Text('Rotate 90°'),
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () {
                _close(context);
                widget.onEdit(
                  (ir) => TimelineOps.rotate(
                    ir,
                    index: all ? null : widget.index,
                    rotate90: false,
                    toggleFlip: true,
                  ),
                );
              },
              icon: Icon(Icons.flip_rounded),
              label: Text('Flip'),
            ),
          ),
        ],
      ),
    ],
  );
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  bool all = true;
  late EditIrFilter? _selectedFilter = widget.c.ir!.clips[widget.index].filter;
  String? _userFramePath;

  @override
  void initState() {
    super.initState();
    _loadClipFrame();
  }

  Future<void> _loadClipFrame() async {
    final ir = widget.c.ir;
    if (ir == null || ir.clips.isEmpty) return;
    final clip = ir.clips[widget.index.clamp(0, ir.clips.length - 1)];
    final path = widget.c.pathForAsset(clip.assetId) ?? widget.c.sourcePath;
    if (path == null) return;
    if (widget.c.isStillAsset(clip.assetId)) {
      if (mounted) setState(() => _userFramePath = path);
      return;
    }
    final frame = await VideoThumbnails.frameFor(path, atMs: clip.sourceStartMs);
    if (mounted && frame != null) setState(() => _userFramePath = frame);
  }

  Widget _previewThumb(String name) => _userFramePath != null
      ? Image.file(
          File(_userFramePath!),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackFilterThumb(name),
        )
      : _fallbackFilterThumb(name);

  @override
  Widget build(BuildContext context) {
    final currentPreset = _selectedFilter?.preset;
    final totalClips = widget.c.ir!.clips.length;

    final filterItems = [
      (
        name: 'Original',
        filter: null as EditIrFilter?,
        desc: 'Clean natural look',
      ),
      for (final e in filterLooks.entries)
        (
          name: e.key,
          filter: e.value as EditIrFilter?,
          desc: _filterDesc(e.key),
        ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Visual Color Filters',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontSize: 18),
                ),
                Text(
                  'Tap to see real-time color grading',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
            if (_selectedFilter != null)
              TextButton.icon(
                onPressed: () {
                  setState(() => _selectedFilter = null);
                  widget.onEdit(
                    (ir) => TimelineOps.setFilter(
                      ir,
                      null,
                      index: all ? null : widget.index,
                    ),
                    done: 'Filter removed',
                  );
                },
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 16,
                  color: AppTheme.textSecondary,
                ),
                label: Text(
                  'Reset',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _Scope(
          all: all,
          onChanged: (v) => setState(() => all = v),
          index: widget.index,
          count: totalClips,
        ),
        const SizedBox(height: 8),

        // Visual Filter Cards Strip
        SizedBox(
          height: 124,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: filterItems.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (ctx, i) {
              final item = filterItems[i];
              final isSelected = item.filter == null
                  ? currentPreset == null
                  : currentPreset == item.filter?.preset;

              final matrix = item.filter == null
                  ? null
                  : gradeMatrix(item.filter!);

              return GestureDetector(
                onTap: () {
                  setState(() => _selectedFilter = item.filter);
                  widget.onEdit(
                    (ir) => TimelineOps.setFilter(
                      ir,
                      item.filter,
                      index: all ? null : widget.index,
                    ),
                    done: item.filter == null
                        ? 'Filter cleared'
                        : '${item.name} filter applied',
                  );
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 76,
                      height: 94,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSelected
                              ? AppTheme.primary
                              : AppTheme.border,
                          width: isSelected ? 2.5 : 1,
                        ),
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: AppTheme.primary.withValues(
                                    alpha: 0.4,
                                  ),
                                  blurRadius: 10,
                                  spreadRadius: 1,
                                ),
                              ]
                            : null,
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (matrix != null)
                              ColorFiltered(
                                colorFilter: ColorFilter.matrix(matrix),
                                child: _previewThumb(item.name),
                              )
                            else
                              _previewThumb(item.name),
                            Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              height: 28,
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: [
                                      Colors.black.withValues(alpha: 0.8),
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (isSelected)
                              Positioned(
                                top: 4,
                                right: 4,
                                child: Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primary,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.check,
                                    size: 12,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.name,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.w500,
                        color: isSelected
                            ? AppTheme.primary
                            : AppTheme.textPrimary,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),

        const SizedBox(height: 14),
        FilledButton(
          onPressed: () => _close(context),
          child: Text(
            all
                ? 'Done (Applied to all $totalClips clips)'
                : 'Done (Applied to Clip ${widget.index + 1})',
          ),
        ),
      ],
    );
  }

  static String _filterDesc(String name) => switch (name) {
    'Vivid' => 'Punchy saturation & contrast',
    'Cinematic' => 'Hollywood Teal & Orange grade',
    'Warm' => 'Golden hour amber sunlight',
    'Mono' => 'High-contrast noir black & white',
    'Neon' => 'Cyberpunk electric magenta & cyan',
    'Glow' => 'Dreamy soft bloom diffusion',
    'Retro' => '70s nostalgic film fade',
    'Cool' => 'Crisp arctic tone',
    _ => 'Custom grade',
  };

  Widget _fallbackFilterThumb(String label) {
    final colors = switch (label) {
      'Vivid' => [const Color(0xFFFF5252), const Color(0xFFFFD740)],
      'Cinematic' => [const Color(0xFF00E5FF), const Color(0xFFFF6D00)],
      'Warm' => [const Color(0xFFFFB300), const Color(0xFFE65100)],
      'Mono' => [const Color(0xFF424242), const Color(0xFFE0E0E0)],
      'Neon' => [const Color(0xFFE040FB), const Color(0xFF00E5FF)],
      'Glow' => [const Color(0xFFFFF9C4), const Color(0xFFFFAB91)],
      'Retro' => [const Color(0xFF8D6E63), const Color(0xFFFFCC80)],
      'Cool' => [const Color(0xFF00B0FF), const Color(0xFF80D8FF)],
      _ => [const Color(0xFF37474F), const Color(0xFF78909C)],
    };
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.palette_rounded,
          color: Colors.white.withValues(alpha: 0.6),
          size: 20,
        ),
      ),
    );
  }
}

class _AdjustSheet extends StatefulWidget {
  const _AdjustSheet({
    required this.c,
    required this.index,
    required this.onEdit,
  });
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<_AdjustSheet> createState() => _AdjustSheetState();
}

class _AdjustSheetState extends State<_AdjustSheet> {
  late EditIrFilter f =
      widget.c.ir!.clips[widget.index].filter ?? EditIrFilter();
  bool all = true;
  int _tab = 0; // 0=Adjust, 1=WB, 2=Style, 3=Saved
  List<SavedAdjustmentPreset> _saved = const [];
  String? _previewFrame;

  @override
  void initState() {
    super.initState();
    _loadSaved();
    _loadPreviewFrame();
  }

  Future<void> _loadPreviewFrame() async {
    final ir = widget.c.ir;
    if (ir == null || ir.clips.isEmpty) return;
    final clip = ir.clips[widget.index.clamp(0, ir.clips.length - 1)];
    final path = widget.c.pathForAsset(clip.assetId) ?? widget.c.sourcePath;
    if (path == null) return;
    if (widget.c.isStillAsset(clip.assetId)) {
      if (mounted) setState(() => _previewFrame = path);
      return;
    }
    final frame = await VideoThumbnails.frameFor(path, atMs: clip.sourceStartMs);
    if (mounted && frame != null) setState(() => _previewFrame = frame);
  }

  Future<void> _loadSaved() async {
    final loaded = await AdjustmentPresetsStore.load();
    if (mounted) setState(() => _saved = loaded);
  }

  Future<void> _saveCurrentPreset() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _SaveAdjustmentDialog(),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final next = await AdjustmentPresetsStore.save(name, f);
    if (mounted) {
      setState(() => _saved = next);
      showSuccess(context, 'Saved adjustment "$name".');
    }
  }

  /// [v] shown as -100..+100 around [neutral] inside a crisp pill readout.
  Widget _slider(
    String label,
    double v,
    double neutral,
    double span,
    ValueChanged<double> on, {
    bool oneSided = false,
  }) {
    final shown = ((v - neutral) / span * 100).round();
    final formatted = '${shown > 0 && !oneSided ? '+' : ''}$shown';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: shown == 0 ? AppTheme.border : AppTheme.primary),
              ),
              child: Text(
                formatted,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: shown == 0 ? AppTheme.textSecondary : AppTheme.primary,
                ),
              ),
            ),
          ],
        ),
        Slider(
          value: v.clamp(oneSided ? neutral : neutral - span, neutral + span),
          min: oneSided ? neutral : neutral - span,
          max: neutral + span,
          divisions: oneSided ? 20 : 40,
          onChanged: on,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          TextButton.icon(
            key: const Key('adjust.savePreset'),
            onPressed: f.isNeutral ? null : _saveCurrentPreset,
            icon: const Icon(Icons.bookmark_border_rounded, size: 17),
            label: const Text('Save adjustment', style: TextStyle(fontSize: 12.5)),
          ),
          const Spacer(),
          IconButton.filled(
            key: const Key('adjust.apply'),
            tooltip: 'Apply adjustment',
            onPressed: () {
              _close(context);
              final next = f;
              widget.onEdit(
                (ir) => TimelineOps.setFilter(
                  ir,
                  next.isNeutral ? null : next,
                  index: all ? null : widget.index,
                ),
                done: 'Color adjustment applied',
              );
            },
            icon: const Icon(Icons.check_rounded, size: 20),
          ),
        ],
      ),
      _Scope(
        all: all,
        onChanged: (v) => setState(() => all = v),
        index: widget.index,
        count: widget.c.ir!.clips.length,
      ),
      if (_previewFrame != null) ...[
        const SizedBox(height: 6),
        Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 140,
              height: 82,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColorGraded(
                    filter: f,
                    child: ColorFiltered(
                      colorFilter: ColorFilter.matrix(gradeMatrix(f)),
                      child: Image.file(
                        File(_previewFrame!),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(color: AppTheme.surfaceElevated),
                      ),
                    ),
                  ),
                  if (f.vignette > 0)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            radius: 0.85,
                            colors: [
                              Colors.transparent,
                              Colors.black.withValues(alpha: (f.vignette * 0.85).clamp(0.0, 1.0)),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
      const SizedBox(height: 6),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (i, lbl) in [
              (0, 'Adjust'),
              (1, 'WB'),
              (2, 'HSL'),
              (3, 'Style'),
              (4, 'Wheels'),
              (5, 'Curves'),
              (6, 'Saved (${_saved.length})'),
            ])
              InkWell(
                key: Key('adjust.tab.$i'),
                onTap: () => setState(() => _tab = i),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: _tab == i ? AppTheme.primary : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                  child: Text(
                    lbl,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: _tab == i ? FontWeight.w700 : FontWeight.w500,
                      color: _tab == i ? AppTheme.textPrimary : AppTheme.textMuted,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (_tab == 0) ...[
        _slider('Exposure', f.exposure, 0, 1, (v) => setState(() => f = f.copyWith(exposure: v))),
        _slider('Brightness', f.brightness, 1, 1, (v) => setState(() => f = f.copyWith(brightness: v))),
        _slider('Contrast', f.contrast, 1, 1, (v) => setState(() => f = f.copyWith(contrast: v))),
        _slider('Highlights', f.highlights, 0, 1, (v) => setState(() => f = f.copyWith(highlights: v))),
        _slider('Shadows', f.shadows, 0, 1, (v) => setState(() => f = f.copyWith(shadows: v))),
        _slider('Whites', f.whites, 0, 1, (v) => setState(() => f = f.copyWith(whites: v))),
        _slider('Saturation', f.saturation, 1, 1, (v) => setState(() => f = f.copyWith(saturation: v))),
        _slider('Vibrance', f.vibrance, 0, 1, (v) => setState(() => f = f.copyWith(vibrance: v))),
      ] else if (_tab == 1) ...[
        _slider('Temperature', f.temperature, 0, 1, (v) => setState(() => f = f.copyWith(temperature: v))),
        _slider('Tint', f.tint, 0, 1, (v) => setState(() => f = f.copyWith(tint: v))),
      ] else if (_tab == 2) ...[
        ProHslEditor(filter: f, onChanged: (next) => setState(() => f = next)),
      ] else if (_tab == 3) ...[
        _slider('Sharpen', f.sharpen, 0, 1, (v) => setState(() => f = f.copyWith(sharpen: v)), oneSided: true),
        _slider('Vignette', f.vignette, 0, 1, (v) => setState(() => f = f.copyWith(vignette: v)), oneSided: true),
        _slider('Fade', f.fade, 0, 1, (v) => setState(() => f = f.copyWith(fade: v)), oneSided: true),
        _slider('Noise reduction', f.noiseReduction, 0, 1, (v) => setState(() => f = f.copyWith(noiseReduction: v)), oneSided: true),
      ] else if (_tab == 4) ...[
        ProColorWheelsEditor(filter: f, onChanged: (next) => setState(() => f = next)),
      ] else if (_tab == 5) ...[
        ProCurvesEditor(filter: f, onChanged: (next) => setState(() => f = next)),
      ] else ...[
        if (_saved.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'No saved adjustments yet. Tune your look and tap "Save adjustment".',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in _saved)
                InputChip(
                  label: Text(p.name),
                  onPressed: () => setState(() => f = p.filter),
                  onDeleted: () async {
                    final next = await AdjustmentPresetsStore.remove(p.id);
                    if (mounted) setState(() => _saved = next);
                  },
                ),
            ],
          ),
      ],
      const SizedBox(height: 8),
      OutlinedButton(
        onPressed: () => setState(() => f = EditIrFilter(preset: f.preset)),
        child: const Text('Reset'),
      ),
    ],
  );
}

/// Records a voiceover from the playhead. The recording is placed where it started; music ducks under it on export.
class _VoiceoverSheet extends StatefulWidget {
  const _VoiceoverSheet({required this.c});
  final StudioController c;

  @override
  State<_VoiceoverSheet> createState() => _VoiceoverSheetState();
}

class _VoiceoverSheetState extends State<_VoiceoverSheet> {
  final _narration = TextEditingController();
  final _teleprompter = TextEditingController();
  bool _showTeleprompter = false;
  Timer? _tick;
  DateTime? _since;
  bool _busy = false;

  Future<void> _speak() => _run(() async {
    await widget.c.addNarration(_narration.text);
    if (mounted) {
      _close(context);
      showSuccess(context, 'AI voice added');
    }
  });

  @override
  void dispose() {
    _narration.dispose();
    _teleprompter.dispose();
    _tick?.cancel();
    // Closing the sheet mid-recording discards it rather than leaving the microphone on.
    if (widget.c.recordingVoiceover) unawaited(widget.c.cancelVoiceover());
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() => _run(() async {
    await widget.c.startVoiceover();
    _since = DateTime.now();
    _tick = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => setState(() {}),
    );
  });

  Future<void> _stop() => _run(() async {
    _tick?.cancel();
    await widget.c.stopVoiceover();
    if (mounted) {
      _close(context);
      showSuccess(context, 'Voiceover added');
    }
  });

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final recording = c.recordingVoiceover;
    final elapsed = _since == null
        ? 0
        : DateTime.now().difference(_since!).inMilliseconds;
    final count = c.ir?.audio.voiceovers.length ?? 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          'Voiceover',
          subtitle: recording
              ? 'Recording from ${timecode(c.voiceoverStartMs ?? 0)}…'
              : 'Records from the playhead (${timecode(c.playheadMs)}) while the video plays (muted).',
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('voiceover.teleprompterToggle'),
            onPressed: () => setState(() => _showTeleprompter = !_showTeleprompter),
            icon: Icon(_showTeleprompter ? Icons.visibility_off_outlined : Icons.description_outlined, size: 16),
            label: Text(_showTeleprompter ? 'Hide script' : 'Add script while recording'),
          ),
        ),
        if (_showTeleprompter) ...[
          TextField(
            key: const Key('voiceover.teleprompterField'),
            controller: _teleprompter,
            minLines: 3,
            maxLines: 6,
            decoration: fieldDecoration('Add your script here…'),
          ),
          const SizedBox(height: 10),
        ],
        if (recording)
          Text(
            timecode(elapsed),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium
                ?.copyWith(color: AppTheme.error),
          ),
        const SizedBox(height: 10),
        Center(
          child: SizedBox(
            width: 72,
            height: 72,
            child: FilledButton(
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: EdgeInsets.zero,
                backgroundColor: AppTheme.error,
              ),
              onPressed: _busy ? null : (recording ? _stop : _start),
              child: Icon(recording ? Icons.stop_rounded : Icons.mic_rounded, size: 32, color: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          recording ? 'Tap to stop & add' : 'Tap to record',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
        if (recording)
          TextButton(
            onPressed: _busy ? null : () => _run(c.cancelVoiceover),
            child: Text('Discard'),
          ),
        if (!recording) ...[
          Divider(height: 28),
          Text(
            "Or type it and let the phone's AI voice read it",
            style: TextStyle(color: AppTheme.textSecondary),
          ),
          SizedBox(height: 8),
          TextField(
            controller: _narration,
            minLines: 2,
            maxLines: 4,
            maxLength: 400,
            decoration: fieldDecoration('Narration text'),
          ),
          SizedBox(
            height: 48,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _speak,
              icon: Icon(Icons.record_voice_over_rounded),
              label: Text(_busy ? 'Generating voice…' : 'Generate AI voice'),
            ),
          ),
        ],
        if (!recording && count > 0)
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              '$count voiceover${count == 1 ? '' : 's'} on the timeline. Tap one on the Voiceover track to move, trim, change its volume or delete it.',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

/// Emoji stickers drawn on the phone; each is placed at the playhead as a floating layer (drag it on the preview).
class _StickerSheet extends StatefulWidget {
  const _StickerSheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  State<_StickerSheet> createState() => _StickerSheetState();
}

class _StickerSheetState extends State<_StickerSheet> {
  String? _busy;
  final _q = TextEditingController();
  List<StockPhotoResult>? _found;
  Object? _error;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _search(); // popular 3D stickers
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search([String? q]) async {
    if (q != null) _q.text = q;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final r = await widget.c.director.searchStickers(_q.text.trim());
      if (mounted) setState(() => _found = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// 3D sticker: downloaded first (progress on the tile), then placed like any sticker.
  Future<void> _add3d(StockPhotoResult s) async {
    setState(() => _busy = s.url);
    try {
      await AssetCache.instance.ensure(s.url, kind: AssetKind.image);
      if (!mounted) return;
      if (s.attribution != null) widget.c.mediaCredits[s.url] = s.attribution!;
      _close(context);
      widget.onEdit(
        (ir) => TimelineOps.addSticker(
          ir,
          {'kind': 'url', 'url': s.url, 'query': s.title},
          startMs: widget.c.playheadMs,
          avoidFace: TimelineOps.faceOnCanvas(
            ir,
            widget.c.faces,
            widget.c.playheadMs,
          ),
        ),
        done: 'Sticker added. Drag it on the preview to move it.',
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _add(String emoji) async {
    setState(() => _busy = emoji);
    try {
      final docs = await getApplicationDocumentsDirectory();
      final name = emoji.runes.map((r) => r.toRadixString(16)).join('_');
      final path = await renderEmojiSticker(
        emoji,
        '${docs.path}/stickers/emoji_$name.png',
      );
      final source = widget.c.localOverlaySource(path, label: 'Sticker $emoji');
      if (!mounted) return;
      _close(context);
      widget.onEdit(
        (ir) => TimelineOps.addSticker(
          ir,
          source,
          startMs: widget.c.playheadMs,
          avoidFace: TimelineOps.faceOnCanvas(
            ir,
            widget.c.faces,
            widget.c.playheadMs,
          ),
        ),
        done: 'Sticker added. Drag it on the preview to move it.',
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  String _vecCat = 'Arrows';

  Future<void> _addVector(VectorStickerDef def) async {
    setState(() => _busy = def.id);
    try {
      final bytes = await renderVectorStickerPng(def);
      final dir = await getApplicationDocumentsDirectory();
      final outDir = Directory('${dir.path}/studio_stickers');
      if (!outDir.existsSync()) outDir.createSync(recursive: true);
      final file = File('${outDir.path}/${def.id}_${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes, flush: true);
      final assetId = 'vstk_${def.id}_${DateTime.now().millisecondsSinceEpoch}';
      widget.c.sourcePaths[assetId] = file.path;
      if (!mounted) return;
      _close(context);
      widget.onEdit(
        (ir) => TimelineOps.addSticker(
          ir,
          {'kind': 'asset', 'assetId': assetId},
          startMs: widget.c.playheadMs,
          avoidFace: TimelineOps.faceOnCanvas(ir, widget.c.faces, widget.c.playheadMs),
        ),
        done: '${def.label} added.',
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _q.text.trim().toLowerCase();
    final vecItems = vectorStickers.where((v) {
      if (query.isNotEmpty) {
        return '${v.label} ${v.category} ${v.id}'.toLowerCase().contains(query);
      }
      return v.category == _vecCat;
    }).toList();
    return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Title(
        'Stickers',
        subtitle:
            'Added at ${timecode(widget.c.playheadMs)} for 2.5 s. Drag or resize on the preview.',
      ),
      Text('Vector stickers (Offline)', style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 6),
      SizedBox(
        height: 32,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final cat in vectorStickerCategories)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(cat, style: const TextStyle(fontSize: 11.5)),
                  selected: _vecCat == cat,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _vecCat = cat),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 74,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final v in vecItems)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: InkWell(
                  key: Key('sticker.vec.${v.id}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: _busy == null ? () => _addVector(v) : null,
                  child: Container(
                    width: 68,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Expanded(child: CustomPaint(size: const Size(40, 40), painter: VectorStickerPainter(v))),
                        Text(v.label.split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9.5)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Text('3D stickers', style: Theme.of(context).textTheme.labelLarge),
      SizedBox(height: 6),
      TextField(
        controller: _q,
        textInputAction: TextInputAction.search,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _search(),
        decoration:
            fieldDecoration(
              'Search 3D stickers',
              hint: 'fire, rocket, money, trophy…',
            ).copyWith(
              suffixIcon: IconButton(
                tooltip: 'Search',
                icon: Icon(Icons.search_rounded),
                onPressed: () => _search(),
              ),
            ),
      ),
      SizedBox(height: 8),
      if (_searching)
        SizedBox(
          height: 120,
          child: UniversalSkeleton(type: SkeletonType.activity, itemCount: 1),
        ),
      if (_error != null && !_searching)
        ErrorView(error: _error!, compact: true, onRetry: _search),
      if (!_searching && _error == null && (_found?.isEmpty ?? false))
        EmptyView(
          icon: Icons.emoji_emotions_outlined,
          title: 'No 3D stickers found',
          message: 'Try one simple word, or use an emoji below.',
          actionLabel: 'Show popular',
          onAction: () => _search(''),
        ),
      if (!_searching && (_found?.isNotEmpty ?? false))
        SizedBox(
          height: 132,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final s in _found!)
                Padding(
                  padding: EdgeInsets.only(right: 6),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _busy == null ? () => _add3d(s) : null,
                    child: SizedBox(
                      width: 96,
                      child: Column(
                        children: [
                          SizedBox(
                            width: 88,
                            height: 88,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Opacity(
                                  opacity: _busy == s.url ? 0.4 : 1,
                                  child: Image.network(
                                    s.thumbnailUrl,
                                    cacheWidth: 200,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, _, _) => Icon(
                                      Icons.broken_image_rounded,
                                      color: AppTheme.textMuted,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  child: AssetDownloadBadge(url: s.url),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            s.title,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      SizedBox(height: 12),
      Text('Callout Badges', style: Theme.of(context).textTheme.labelLarge),
      SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final e in stickerEmojis)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: _busy == null ? () => _add(e) : null,
              // The sticker being drawn dims until it is placed.
              child: Opacity(
                opacity: _busy == e ? 0.3 : 1,
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Text(
                    e,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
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

// ── overlays & audio ─────────────────────────────────────────────────────────

class _TextSheet extends StatefulWidget {
  const _TextSheet({required this.c, required this.onEdit, this.captionId});
  final StudioController c;
  final EditFn onEdit;
  final String? captionId;

  @override
  State<_TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<_TextSheet> {
  /// The title / caption being edited; null = adding a new title.
  late final EditIrCaption? _existing = () {
    final id = widget.captionId ?? widget.c.selectedItemId;
    if (id == null) return null;
    return widget.c.ir?.captions.where((c) => c.id == id).firstOrNull;
  }();

  bool get _isCaption => _existing?.kind == 'caption';

  /// Style the edit starts from: the item's own (so keys this sheet does not show — preset, weight, wrap width,
  /// outline colour, padding — are kept), or the title preset for new text.
  late final Map<String, dynamic> _initialStyle = normaliseCaptionStyle(
    _existing?.style ?? TimelineOps.captionStyle('TITLE', positionY: 0.25),
  );

  late final _text = TextEditingController(text: _existing?.text ?? '');
  late final int _initialMs = _existing == null
      ? 3000
      : _existing.endMs - _existing.startMs;
  late double seconds = (_initialMs / 1000).clamp(_minSeconds, _maxSeconds);
  late double? y = (_initialStyle['positionY'] as num?)?.toDouble() ?? 0.25;
  late final double x = (_initialStyle['positionX'] as num?)?.toDouble() ?? 0.5;

  late String _fontFamily = (_initialStyle['fontFamily'] as String?) ?? 'Inter';

  /// Canvas pixels (contract §3.4): 72 px is about 7% of a 1080-wide frame.
  late double _fontSize =
      ((_initialStyle['fontSizePx'] as num?)?.toDouble() ?? 72).clamp(
        _minFont,
        _maxFont,
      );
  late String _textColor = _hex6(_initialStyle['textColor']) ?? '#FFFFFF';
  late String? _bgColor =
      (_initialStyle['background'] as Map?)?['color'] as String?;
  late int _strokeWidth =
      (_initialStyle['strokeWidthPx'] as num?)?.round() ?? 0;
  late bool _shadow = _initialStyle['shadow'] != false;
  late bool _glow = _initialStyle['glow'] == true;
  late String _animation = (_initialStyle['animation'] as String?) ?? 'none';
  late String? _enter = (_initialStyle['enter'] as Map?)?['type'] as String?;
  late String? _exit = (_initialStyle['exit'] as Map?)?['type'] as String?;
  late String? _loop = (_initialStyle['loop'] as Map?)?['type'] as String?;

  static const _minFont = 24.0, _maxFont = 240.0;
  static const _minSeconds = 0.5, _maxSeconds = 30.0;

  static const _emojis = [
    'HOT',
    'NEW',
    'PRO',
    'TIP',
    'TOP',
    'WIN',
    '100%',
    'LIVE',
    'VIP',
    'NOW',
  ];
  static const _fonts = [
    'Inter',
    'Anton',
    'Montserrat',
    'Poppins',
    'Syne',
    'Outfit',
    'Roboto',
    'Bebas Neue',
  ];
  static const _textColors = [
    ('#FFFFFF', 'White'),
    ('#FFE600', 'Yellow'),
    ('#22D3EE', 'Cyan'),
    ('#4ADE80', 'Green'),
    ('#F472B6', 'Pink'),
    ('#FB923C', 'Orange'),
    ('#000000', 'Black'),
    ('#EF4444', 'Red'),
  ];

  /// Box colours in the contract's #RRGGBBAA order (alpha last), as the renderer reads them.
  static const _bgColors = [
    (null, 'None'),
    ('#000000B3', 'Black'),
    ('#FFFFFFCC', 'White'),
    ('#22D3EE4D', 'Cyan'),
    ('#EF444480', 'Red'),
  ];

  /// Word highlighting (captions); motion lives in the In / Out / Loop pickers below.
  static const _animations = [
    ('none', 'None'),
    ('word_pop', 'Word Pop'),
    ('karaoke', 'Karaoke'),
    ('word_box', 'Word Box'),
    ('word_reveal', 'Word Reveal'),
  ];

  static const _positions = [(0.18, 'Top'), (0.5, 'Center'), (0.82, 'Bottom')];

  /// '#RRGGBB' from a contract colour (#RRGGBB / #RRGGBBAA), or null when it is not one.
  static String? _hex6(Object? v) {
    if (v is! String) return null;
    final h = v.trim().replaceFirst('#', '');
    if ((h.length != 6 && h.length != 8) || int.tryParse(h, radix: 16) == null)
      return null;
    return '#${h.substring(0, 6).toUpperCase()}';
  }

  static Color _swatch(String hex) =>
      Color(int.parse('FF${hex.substring(1, 7)}', radix: 16));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _insertEmoji(String emoji) {
    final cur = _text.text;
    final pos = _text.selection.baseOffset;
    if (pos >= 0 && pos <= cur.length) {
      _text.text = cur.substring(0, pos) + emoji + cur.substring(pos);
      _text.selection = TextSelection.collapsed(offset: pos + emoji.length);
    } else {
      _text.text = cur + emoji;
      _text.selection = TextSelection.collapsed(offset: _text.text.length);
    }
    setState(() {});
  }

  /// The edited style on top of the starting one. Every key this sheet controls is written explicitly (null clears
  /// it), so turning something off really turns it off.
  Map<String, dynamic> _buildStyle() {
    final bg = _initialStyle['background'];
    return {
      ..._initialStyle,
      'fontFamily': _fontFamily,
      'fontSizePx': _fontSize.roundToDouble(),
      'textColor': _textColor,
      // A title has no spoken words: its "highlight" is its own colour. Captions keep their highlight colour.
      if (!_isCaption) 'highlightColor': _textColor,
      'positionX': x,
      'positionY':
          y ?? (_initialStyle['positionY'] as num?)?.toDouble() ?? 0.25,
      'background': _bgColor == null
          ? null
          : {if (bg is Map) ...bg.cast<String, dynamic>(), 'color': _bgColor},
      'strokeWidthPx': _strokeWidth,
      'strokeColor': _initialStyle['strokeColor'] ?? '#000000',
      'shadow': _shadow,
      'glow': _glow,
      'animation': _animation,
      'enter': _enter == null
          ? null
          : {'type': _enter, 'durationMs': _enter == 'typewriter' ? 1200 : 400},
      'exit': _exit == null ? null : {'type': _exit, 'durationMs': 400},
      'loop': _loop == null ? null : {'type': _loop, 'periodMs': 1200},
    };
  }

  void _submit() {
    final t = _text.text.trim();
    if (t.isEmpty) {
      showError(
        context,
        _isCaption ? 'Type the caption first.' : 'Type some text first.',
      );
      return;
    }
    final style = _buildStyle();
    final ex = _existing;
    final ms = (seconds * 1000).round();
    _close(context);
    if (ex != null) {
      // Text, look and length in one step, so a single Undo restores the item as it was.
      widget.onEdit((ir) {
        var out = TimelineOps.editText(ir, ex.id, text: t, style: style);
        if ((ms - _initialMs).abs() >= 50) {
          out = TimelineOps.setItemRange(
            out,
            _isCaption ? TrackKind.captions : TrackKind.text,
            ex.id,
            ex.startMs,
            ex.startMs + ms,
          );
        }
        return out;
      }, done: _isCaption ? 'Caption updated' : 'Text updated');
    } else {
      widget.onEdit(
        (ir) => TimelineOps.addText(
          ir,
          t,
          startMs: widget.c.playheadMs,
          durationMs: ms,
          style: style,
        ),
        done: 'Text added. Drag it on the video to move it.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final titles = widget.c.ir!.captions
        .where((c) => c.kind == 'text')
        .toList();
    final previewStyle = _buildStyle();
    final ex = _existing;

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          _Title(
            ex == null
                ? 'Add text'
                : (_isCaption ? 'Edit caption' : 'Edit text'),
            subtitle: ex == null
                ? 'Starts at ${timecode(widget.c.playheadMs)}. Drag it on the video to position it.'
                : '${timecode(ex.startMs)} – ${timecode(ex.endMs)}. Drag it on the video to position it.',
          ),

          // Live Text Preview Box
          Container(
            height: 72,
            margin: EdgeInsets.only(bottom: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.black45,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                _text.text.isEmpty ? 'Sample Text' : _text.text,
                textAlign: TextAlign.center,
                style: CaptionFonts.textStyle(
                  previewStyle,
                  // Canvas pixels shown at roughly phone-preview size.
                  fontSize: (_fontSize / 3).clamp(12, 32).toDouble(),
                  color: _swatch(_textColor),
                  shadows: [
                    if (_glow)
                      Shadow(blurRadius: 16, color: _swatch(_textColor)),
                    if (_shadow || _strokeWidth > 0) ...[
                      Shadow(blurRadius: 4, color: Colors.black),
                      Shadow(blurRadius: 1, color: Colors.black),
                    ],
                  ],
                ),
              ),
            ),
          ),

          // Text Field
          TextField(
            controller: _text,
            autofocus: ex == null,
            minLines: 1,
            maxLines: 3,
            onChanged: (_) => setState(() {}),
            decoration: fieldDecoration(
              _isCaption ? 'Caption text' : 'Text content',
              hint: 'Type your title, hook, or text…',
            ),
          ),
          SizedBox(height: 8),

          // Quick Callouts
          Row(
            children: [
              Icon(
                Icons.bolt_rounded,
                size: 16,
                color: AppTheme.textSecondary,
              ),
              SizedBox(width: 6),
              Text(
                'Quick Callouts',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final em in _emojis)
                  Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _insertEmoji(em),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          em,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(height: 12),

          // Google Font Family
          Text(
            'Font Style',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: AppTheme.textSecondary,
            ),
          ),
          SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in {..._fonts, _fontFamily})
                  Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(f),
                      selected: _fontFamily == f,
                      onSelected: (_) => setState(() => _fontFamily = f),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(height: 12),

          // Text Colors
          Text(
            'Text Color',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: AppTheme.textSecondary,
            ),
          ),
          SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (hex, label) in _textColors)
                  Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Semantics(
                      button: true,
                      selected: _textColor == hex,
                      label: 'Text colour $label',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => setState(() => _textColor = hex),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: _swatch(hex),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _textColor == hex
                                  ? AppTheme.primary
                                  : AppTheme.border,
                              width: _textColor == hex ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(height: 12),

          // Highlight / Background
          Text(
            'Highlight Box',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: AppTheme.textSecondary,
            ),
          ),
          SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final (hex, label) in _bgColors)
                ChoiceChip(
                  label: Text(label),
                  selected: _bgColor == hex,
                  onSelected: (_) => setState(() => _bgColor = hex),
                ),
            ],
          ),
          SizedBox(height: 12),

          // Word highlighting
          Text(
            'Word highlight',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: AppTheme.textSecondary,
            ),
          ),
          SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final (animKey, animLabel) in _animations)
                ChoiceChip(
                  label: Text(animLabel),
                  selected: _animation == animKey,
                  onSelected: (_) => setState(() => _animation = animKey),
                ),
            ],
          ),
          SizedBox(height: 12),

          // Motion: the same In / Out / Loop the export renders.
          for (final (label, types, value, set) in [
            ('In', textEnterTypes, _enter, (String? v) => _enter = v),
            ('Out', textExitTypes, _exit, (String? v) => _exit = v),
            ('Loop', textLoopTypes, _loop, (String? v) => _loop = v),
          ]) ...[
            Text(
              'Animation: $label',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppTheme.textSecondary,
              ),
            ),
            SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text('None'),
                  selected: value == null,
                  onSelected: (_) => setState(() => set(null)),
                ),
                for (final t in types)
                  ChoiceChip(
                    label: Text(textMotionLabels[t] ?? t),
                    selected: value == t,
                    onSelected: (_) => setState(() => set(t)),
                  ),
              ],
            ),
            SizedBox(height: 12),
          ],

          // Effects: Stroke, Shadow, Glow
          Text(
            'Effects & Styling',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: AppTheme.textSecondary,
            ),
          ),
          SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              FilterChip(
                label: Text('Drop Shadow'),
                selected: _shadow,
                onSelected: (v) => setState(() => _shadow = v),
              ),
              FilterChip(
                label: Text('Neon Glow'),
                selected: _glow,
                onSelected: (v) => setState(() => _glow = v),
              ),
              for (final (w, label) in const [
                (0, 'No Stroke'),
                (6, 'Outline'),
                (10, 'Thick outline'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _strokeWidth == w,
                  onSelected: (_) => setState(() => _strokeWidth = w),
                ),
            ],
          ),
          SizedBox(height: 12),

          // Font Size & Duration
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Size: ${_fontSize.round()}px',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    Slider(
                      value: _fontSize,
                      min: _minFont,
                      max: _maxFont,
                      divisions: ((_maxFont - _minFont) / 4).round(),
                      onChanged: (v) => setState(() => _fontSize = v),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Duration: ${seconds.toStringAsFixed(1)}s',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    Slider(
                      value: seconds,
                      min: _minSeconds,
                      max: _maxSeconds,
                      divisions: ((_maxSeconds - _minSeconds) * 2).round(),
                      onChanged: (v) => setState(() => seconds = v),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: 8),

          // Vertical Position Quick Buttons (a position dragged on the video selects none of them)
          Text(
            'Vertical Position',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: AppTheme.textSecondary,
            ),
          ),
          SizedBox(height: 6),
          SegmentedButton<double>(
            segments: [
              for (final (v, label) in _positions)
                ButtonSegment(value: v, label: Text(label)),
            ],
            selected: {
              for (final (v, _) in _positions)
                if (y != null && (y! - v).abs() < 0.01) v,
            },
            emptySelectionAllowed: true,
            onSelectionChanged: (v) {
              if (v.isNotEmpty) setState(() => y = v.first);
            },
          ),
          SizedBox(height: 16),

          // Apply / Add Button
          FilledButton.icon(
            icon: Icon(ex != null ? Icons.check_rounded : Icons.add_rounded),
            label: Text(
              ex != null
                  ? (_isCaption ? 'Update caption' : 'Update text')
                  : 'Add text to video',
            ),
            onPressed: _submit,
          ),
          if (ex != null) ...[
            SizedBox(height: 8),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppTheme.error),
              icon: Icon(Icons.delete_outline_rounded),
              label: Text(
                _isCaption ? 'Delete this caption' : 'Delete this text',
              ),
              onPressed: () {
                _close(context);
                widget.onEdit(
                  (ir) => TimelineOps.removeCaption(ir, ex.id),
                  done: _isCaption ? 'Caption deleted' : 'Text deleted',
                );
              },
            ),
          ],

          if (titles.isNotEmpty) ...[
            SizedBox(height: 16),
            SectionHeader('On this video'),
            for (final t in titles)
              ListTile(
                dense: true,
                selected: t.id == ex?.id,
                title: Text(
                  t.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text('${timecode(t.startMs)} – ${timecode(t.endMs)}'),
                onTap: t.id == ex?.id
                    ? null
                    : () {
                        // Edit another title: reopen the sheet on it (from the editor's navigator: this sheet closes).
                        final nav = Navigator.of(context);
                        widget.c.selectTrackItem(t.id, TrackKind.text);
                        widget.c.seek(t.startMs);
                        nav.pop();
                        showStudioTool(
                          nav.context,
                          StudioTool.text,
                          widget.c,
                          onEdit: widget.onEdit,
                        );
                      },
                trailing: IconButton(
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: AppTheme.error,
                  ),
                  onPressed: () {
                    _close(context);
                    widget.onEdit(
                      (ir) => TimelineOps.removeCaption(ir, t.id),
                      done: 'Text deleted',
                    );
                  },
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// One-tap cleanup from the transcript: cut pauses, cut filler words. Both work on every clip, in any order.
class _CleanupSheet extends StatefulWidget {
  const _CleanupSheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  State<_CleanupSheet> createState() => _CleanupSheetState();
}

class _CleanupSheetState extends State<_CleanupSheet> {
  int gapMs = 500;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final ready =
        c.transcriptState == TranscriptState.ready && c.words.isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          'Clean up',
          subtitle: ready
              ? 'Cuts follow the transcript (${c.words.length} words). Undo brings everything back.'
              : c.transcriptState == TranscriptState.running
              ? 'Waiting for the transcript…'
              : 'Cleanup needs a transcript. ${errorText(c.transcriptError ?? '')}',
        ),
        Text(
          'Pauses longer than',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final ms in const [300, 500, 800, 1200])
              ChoiceChip(
                label: Text('${(ms / 1000).toStringAsFixed(1)} s'),
                selected: gapMs == ms,
                onSelected: (_) => setState(() => gapMs = ms),
              ),
          ],
        ),
        SizedBox(height: 8),
        SizedBox(
          height: 48,
          child: FilledButton.icon(
            onPressed: !ready
                ? null
                : () {
                    _close(context);
                    widget.onEdit(
                      (ir) => TimelineOps.removePauses(
                        ir,
                        c.words,
                        minGapMs: gapMs,
                      ),
                      done: 'Pauses removed',
                    );
                  },
            icon: Icon(Icons.content_cut_rounded),
            label: Text('Remove pauses'),
          ),
        ),
        SizedBox(height: 8),
        SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            onPressed: !ready
                ? null
                : () {
                    _close(context);
                    widget.onEdit(
                      (ir) => TimelineOps.removeFillers(ir, c.words),
                      done: 'Filler words removed',
                    );
                  },
            icon: Icon(Icons.record_voice_over_rounded),
            label: Text('Remove filler words (um, uh, you know…)'),
          ),
        ),
        if (!ready && c.transcriptState == TranscriptState.failed)
          TextButton(onPressed: c.transcribe, child: Text('Retry transcript')),
      ],
    );
  }
}

class _CaptionsSheet extends StatefulWidget {
  const _CaptionsSheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  State<_CaptionsSheet> createState() => _CaptionsSheetState();
}

class _CaptionsSheetState extends State<_CaptionsSheet> {
  /// Starts on the style the captions already use (or previously picked template), so selection persists.
  late String preset = () {
    final current = widget.c.ir!.captions
        .where((x) => x.kind == 'caption')
        .firstOrNull;
    final fromCap = current == null ? null : (CaptionTemplateApply.templateOf(current.style)?.id ?? current.style['preset']);
    final saved = widget.c.selectedCaptionTemplateId;
    if (saved != null && (CaptionCatalog.byId(saved) != null || TimelineOps.captionPresets.containsKey(saved))) {
      return saved;
    }
    if (fromCap is String && (CaptionCatalog.byId(fromCap) != null || TimelineOps.captionPresets.containsKey(fromCap))) {
      return fromCap;
    }
    return 'IMPACT_BOLD';
  }();
  int words = 3;

  /// Null keeps the preset's own highlight colour.
  String? color;
  double y = 0.72;
  double? _fontSizePx;
  bool _removeFillers = true;
  bool _smartPacing = true;
  bool _stressEmphasis = true;
  bool _autoEmojis = false;
  bool _autoGenerating = false;

  MobileEditIr _buildAutoCaptionsIr(MobileEditIr ir, List<TranscriptWord> transcriptWords, {
    required String chosenPreset,
    required int chosenWords,
    required String? chosenColor,
    required double chosenY,
    required double? chosenFontSize,
    required bool keywords,
    required bool autoEmojis,
    required bool removeFillers,
    required bool smartPacing,
  }) {
    var out = TimelineOps.autoCaptions(
      ir,
      transcriptWords,
      preset: chosenPreset,
      wordsPerCaption: chosenWords,
      highlightColor: chosenColor,
      positionY: chosenY,
      fontSizePx: chosenFontSize,
      breakOnSilenceMs: smartPacing ? 350 : 600,
      maxDurationMs: smartPacing ? 3200 : 6000,
      maxCharsPerSecond: smartPacing ? 24.0 : 40.0,
      removeFillers: removeFillers,
      preRollMs: 45,
    );
    if (keywords) out = TimelineOps.enhanceCaptions(out);
    if (_stressEmphasis) {
      final speechPeaks = CaptionTools.vocalStressPeaksFromWords(transcriptWords);
      if (speechPeaks.isNotEmpty) {
        out = TimelineOps.highlightStressedWords(out, speechPeaks);
      }
    }
    if (autoEmojis) out = CaptionTools.insertAutoEmojis(out);
    final tpl = CaptionCatalog.byId(chosenPreset);
    if (tpl != null) {
      final detected = widget.c.transcript?.language;
      final lang = detected != null && detected != 'und' ? detected : widget.c.spokenLanguage;
      final baseOv = widget.c.pendingCaptionOverrides;
      final mergedOv = baseOv.merge(CaptionOverrides(
        colors: chosenColor != null ? {'active': chosenColor} : const {},
        sizePx: chosenFontSize,
      ));
      out = CaptionTemplateApply.applyTemplate(
        out,
        tpl.id,
        overrides: mergedOv,
        languageCode: lang,
      );
    }
    return out;
  }

  Future<void> _autoGenerate({bool? enhanceAudio, String? scriptMode}) async {
    final c = widget.c;
    final hasExisting = (c.ir?.captions.any((x) => x.kind == 'caption') ?? false);
    if (hasExisting) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Captions already generated'),
          content: const Text('Do you want to replace existing captions?'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep existing')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Replace')),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }
    setState(() => _autoGenerating = true);
    try {
      final settingsChanged =
          (enhanceAudio != null && enhanceAudio != c.captionEnhanceAudio) ||
          (scriptMode != null && scriptMode != c.captionScriptMode);
      if (c.transcriptState != TranscriptState.ready || settingsChanged) {
        if (c.transcriptState != TranscriptState.running) {
          await c.transcribe(enhanceAudio: enhanceAudio, scriptMode: scriptMode);
        } else {
          while (c.transcriptState == TranscriptState.running && mounted) {
            await Future.delayed(const Duration(milliseconds: 200));
          }
        }
      }
      if (!mounted) return;
      if (c.transcriptState == TranscriptState.ready && c.words.isNotEmpty) {
        _close(context);
        final keywords = _keywords;
        final autoEmojis = _autoEmojis;
        final chosenPreset = c.selectedCaptionTemplateId ?? preset;
        final chosenWords = words;
        final chosenColor = color;
        final chosenY = y;
        final chosenFontSize = _fontSizePx;
        final removeFillers = _removeFillers;
        final smartPacing = _smartPacing;
        widget.onEdit(
          (ir) => _buildAutoCaptionsIr(
            ir,
            c.words,
            chosenPreset: chosenPreset,
            chosenWords: chosenWords,
            chosenColor: chosenColor,
            chosenY: chosenY,
            chosenFontSize: chosenFontSize,
            keywords: keywords,
            autoEmojis: autoEmojis,
            removeFillers: removeFillers,
            smartPacing: smartPacing,
          ),
          done: 'Auto-generated captions added!',
        );
      } else if (c.transcriptState == TranscriptState.failed) {
        if (mounted) {
          showError(context, 'Transcription failed: ${errorText(c.transcriptError ?? '')}');
        }
      }
    } finally {
      if (mounted) setState(() => _autoGenerating = false);
    }
  }

  /// Convert captions: target language, script, and the request state.
  String? _convertTo;
  bool _roman = false;
  bool _converting = false;
  Object? _convertError;

  Future<void> _convert() async {
    final target = _convertTo;
    if (target == null || _converting) return;
    setState(() {
      _converting = true;
      _convertError = null;
    });
    try {
      final texts = await widget.c.translateCaptions(
        target,
        script: _roman ? 'roman' : 'native',
      );
      if (!mounted) return;
      _close(context);
      widget.onEdit(
        (ir) => TimelineOps.retextCaptions(ir, texts),
        done:
            'Captions converted to ${CaptionLanguages.nameOf(target)}${_roman ? ' (Roman letters)' : ''}',
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _converting = false;
          _convertError = e;
        });
      }
    }
  }

  /// Auto key-word emphasis applied when captions are added or regenerated.
  bool _keywords = true;

  /// Captions picked in the list below: templates and Customize then change only these (empty = all captions).
  final Set<String> _selected = {};

  /// Brand kit colours of the project (offered first in Customize), when a brand kit is loaded.
  List<String> _brandColors() {
    final pid = widget.c.projectId;
    if (pid == null) return const [];
    try {
      final v = ProviderScope.containerOf(context, listen: false).read(brandVoiceProvider(pid)).valueOrNull;
      return [
        for (final h in [v?.primaryColor, v?.accentColor])
          if (BrandLook.hex6(h) != null) BrandLook.hex6(h)!,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _openTemplates() async {
    final ids = _speech.map((x) => x.id).toSet();
    final scope = _selected.intersection(ids);
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.80,
        minChildSize: 0.45,
        maxChildSize: 0.96,
        builder: (sheetCtx, scrollController) {
          final cs = Theme.of(sheetCtx).colorScheme;
          return Material(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: scrollController,
                      padding: const EdgeInsets.all(16),
                      child: CaptionTemplatesPanel(
                        controller: widget.c,
                        onEdit: widget.onEdit,
                        captionIds: scope.isEmpty ? null : scope,
                        brandColors: _brandColors(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted) {
      setState(() {
        final saved = widget.c.selectedCaptionTemplateId;
        if (saved != null) preset = saved;
      });
    }
  }

  /// A caption typed by hand at the playhead (works without a transcript).
  final _manual = TextEditingController();

  void _addManual() {
    final c = widget.c;
    final t = _manual.text.trim();
    if (t.isEmpty) {
      showError(context, 'Type the caption first.');
      return;
    }
    final hasSpeech = c.ir!.captions.any((x) => x.kind == 'caption');
    // About 0.45 s per word, like natural speech, between 1.2 s and 5 s.
    final ms = (t.split(RegExp(r'\s+')).length * 450).clamp(1200, 5000);
    final style = hasSpeech
        ? null
        : TimelineOps.captionStyle(
            preset,
            highlightColor: color,
            positionY: y,
            fontSizePx: _fontSizePx,
          );
    final at = c.playheadMs;
    _close(context);
    widget.onEdit(
      (ir) => TimelineOps.addCaption(
        ir,
        t,
        startMs: at,
        durationMs: ms,
        style: style,
      ),
      done: 'Caption added at ${timecode(at)}',
    );
  }

  /// Fix caption text: one field per speech caption while editing (caption id → controller).
  Map<String, TextEditingController>? _fixing;
  Object? _exportError;

  @override
  void dispose() {
    _manual.dispose();
    for (final t in _fixing?.values ?? const <TextEditingController>[]) {
      t.dispose();
    }
    super.dispose();
  }

  List<EditIrCaption> get _speech => [
    for (final x in widget.c.ir!.captions)
      if (x.kind == 'caption') x,
  ];

  void _startFixing() => setState(
    () => _fixing = {
      for (final x in _speech) x.id: TextEditingController(text: x.text),
    },
  );

  void _saveFixes() {
    final old = {for (final x in _speech) x.id: x.text};
    final changed = {
      for (final e in _fixing!.entries)
        if (e.value.text.trim().isNotEmpty && e.value.text.trim() != old[e.key])
          e.key: e.value.text.trim(),
    };
    _close(context);
    if (changed.isEmpty) return;
    widget.onEdit(
      (ir) => TimelineOps.retextCaptions(ir, changed),
      done:
          '${changed.length} caption${changed.length == 1 ? '' : 's'} corrected',
    );
  }

  /// Shares the captions as .srt, .vtt, and .ass files (written to the temp folder first).
  Future<void> _exportSubtitles() async {
    setState(() => _exportError = null);
    try {
      final dir = await getTemporaryDirectory();
      final ir = widget.c.ir!;
      final srt = await File('${dir.path}/captions.srt')
          .writeAsString(CaptionTools.toSrt(ir), flush: true);
      final vtt = await File('${dir.path}/captions.vtt')
          .writeAsString(CaptionTools.toVtt(ir), flush: true);
      final ass = await File('${dir.path}/captions.ass')
          .writeAsString(CaptionTools.toAss(ir), flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(srt.path, mimeType: 'application/x-subrip'),
            XFile(vtt.path, mimeType: 'text/vtt'),
            XFile(ass.path, mimeType: 'text/x-ssa'),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _exportError = e);
    }
  }

  Widget _fixBody(BuildContext context) {
    final caps = _speech;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          'Fix caption text',
          subtitle: 'Correct any word. Timings stay as they are.',
        ),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.5,
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: caps.length,
            itemBuilder: (context, i) {
              final cap = caps[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _fixing![cap.id],
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: timecode(cap.startMs),
                        isDense: true,
                      ),
                    ),
                    if (cap.words.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final (wIdx, word) in cap.words.indexed)
                            InkWell(
                              borderRadius: BorderRadius.circular(4),
                              onTap: () {
                                widget.onEdit(
                                  (ir) => TimelineOps.toggleWordHighlight(
                                    ir,
                                    cap.id,
                                    wIdx,
                                  ),
                                );
                                setState(() {});
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: word.highlight
                                      ? AppTheme.primary.withValues(alpha: 0.25)
                                      : Theme.of(context).colorScheme.surfaceContainer,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: word.highlight
                                        ? AppTheme.primary
                                        : Theme.of(context).colorScheme.outlineVariant,
                                    width: word.highlight ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (word.highlight) ...[
                                      Icon(
                                        Icons.star_rounded,
                                        size: 10,
                                        color: AppTheme.primary,
                                      ),
                                      const SizedBox(width: 2),
                                    ],
                                    Text(
                                      word.text,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: word.highlight
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                        color: word.highlight
                                            ? Theme.of(context).colorScheme.onSurface
                                            : Theme.of(context).colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
        SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            TextButton(
              onPressed: () => setState(() {
                for (final t in _fixing!.values) {
                  t.dispose();
                }
                _fixing = null;
              }),
              child: Text('Cancel'),
            ),
            FilledButton(
              onPressed: _saveFixes,
              child: Text('Save corrections'),
            ),
          ],
        ),
      ],
    );
  }

  // The sheet follows the controller: a new transcript (language change) updates it in place.
  @override
  Widget build(BuildContext context) => _fixing != null
      ? _fixBody(context)
      : ListenableBuilder(
          listenable: widget.c,
          builder: (context, _) => SingleChildScrollView(child: _body(context)),
        );

  Widget _body(BuildContext context) {
    final c = widget.c;
    final has = c.ir!.captions.any((x) => x.kind == 'caption');
    final ready = c.transcriptState == TranscriptState.ready;
    final running = c.transcriptState == TranscriptState.running;
    final detected = c.transcript?.language;
    final cs = Theme.of(context).colorScheme;
    final hasScriptFallback = (c.script?.trim().isNotEmpty ?? false) || (c.hook?.trim().isNotEmpty ?? false);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          'Captions',
          subtitle: ready
              ? 'Word-synced from the transcript (${c.words.length} words'
                    '${c.spokenLanguage == CaptionLanguages.auto && CaptionLanguages.isKnown(detected) ? ', detected ${CaptionLanguages.nameOf(detected!)}' : ''}).'
              : running
              ? 'Transcribing speech… Tip: Keep captions 3–4 words per line for maximum Reels retention.'
              : 'Auto captions need a transcript. ${errorText(c.transcriptError ?? '')}',
        ),
        // Kalakar-class quick actions strip: Setup/.srt, Find & Replace, In/Hold/Out, Masking Add-on
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ActionChip(
                key: const Key('captions.quickSetup'),
                avatar: const Icon(Icons.translate_rounded, size: 16),
                label: const Text('Language / .srt'),
                onPressed: () async {
                  final res = await showCaptionSetupSheet(
                    context,
                    initialLanguage: c.spokenLanguage == CaptionLanguages.auto ? 'hi' : c.spokenLanguage,
                    initialEnhanceAudio: c.captionEnhanceAudio,
                    initialAutoEmojis: _autoEmojis,
                  );
                  if (res == null || !mounted) return;
                  if (res.importedCaptions != null && res.importedCaptions!.isNotEmpty) {
                    if (!context.mounted) return;
                    _close(context);
                    widget.onEdit(
                      (ir) => ir.copyWith(
                        captions: [
                          for (final existing in ir.captions)
                            if (existing.kind != 'caption') existing,
                          ...res.importedCaptions!,
                        ],
                      ),
                      done: 'Imported ${res.importedCaptions!.length} .srt caption cues',
                    );
                  } else {
                    setState(() => _autoEmojis = res.autoEmojis);
                    await c.setSpokenLanguage(
                      res.languageCode,
                      scriptMode: res.scriptMode,
                      enhanceAudio: res.enhanceAudio,
                    );
                    if (!mounted) return;
                    await _autoGenerate(
                      enhanceAudio: res.enhanceAudio,
                      scriptMode: res.scriptMode,
                    );
                  }
                },
              ),
              if (has)
                ActionChip(
                  key: const Key('captions.findReplace'),
                  avatar: const Icon(Icons.find_replace_rounded, size: 16),
                  label: const Text('Find & Replace'),
                  onPressed: () => showCaptionFindReplaceSheet(
                    context,
                    ir: c.ir!,
                    onApply: (q, rep, cs) {
                      final out = replaceInCaptions(c.ir!, query: q, replacement: rep, caseSensitive: cs);
                      if (out.count > 0) {
                        widget.onEdit((_) => out.ir, done: 'Replaced ${out.count} occurrence${out.count == 1 ? '' : 's'}');
                      }
                    },
                  ),
                ),
              if (has)
                ActionChip(
                  key: const Key('captions.motionPicker'),
                  avatar: const Icon(Icons.animation_rounded, size: 16),
                  label: const Text('In / Hold / Out'),
                  onPressed: () => showCaptionMotionPickerSheet(
                    context,
                    initial: CaptionMotionSelection.fromStyle(_speech.firstOrNull?.style),
                    onApply: (sel) {
                      final patch = sel.toStylePatch();
                      widget.onEdit(
                        (ir) => ir.copyWith(
                          captions: [
                            for (final x in ir.captions)
                              if (x.kind == 'caption')
                                EditIrCaption(
                                  id: x.id,
                                  kind: x.kind,
                                  startMs: x.startMs,
                                  endMs: x.endMs,
                                  text: x.text,
                                  words: x.words,
                                  language: x.language,
                                  style: {
                                    ...x.style,
                                    for (final e in patch.entries)
                                      if (e.value != null) e.key: e.value,
                                  }..removeWhere((k, _) => (k == 'enter' && patch['enter'] == null) || (k == 'loop' && patch['loop'] == null) || (k == 'exit' && patch['exit'] == null)),
                                )
                              else
                                x,
                          ],
                        ),
                        done: 'Updated caption motion',
                      );
                    },
                  ),
                ),
              ActionChip(
                key: const Key('captions.recipes'),
                avatar: const Icon(Icons.auto_fix_high_rounded, size: 16),
                label: const Text('Edit Like…'),
                onPressed: () async {
                  final recipe = await showHumanEditorRecipesSheet(context);
                  if (recipe == null || !mounted) return;
                  final detected = c.transcript?.language;
                  final lang = detected != null && detected != 'und' ? detected : c.spokenLanguage;
                  final baseIr = c.ir;
                  if (baseIr == null) return;
                  final report = applyHumanEditorRecipe(
                    baseIr,
                    recipe,
                    words: c.words,
                    faces: c.previewFaceBoxes,
                    peakTimesMs: CaptionTools.vocalStressPeaksFromWords(c.words),
                    languageCode: lang,
                  );
                  widget.onEdit(
                    (_) => report.ir,
                    done: '${recipe.name} applied (craft score ${report.score}/100)',
                  );
                },
              ),
              if (c.words.length >= 6 && detectRetakes(c.words).isNotEmpty)
                ActionChip(
                  key: const Key('captions.cutRetakes'),
                  avatar: const Icon(Icons.content_cut_rounded, size: 16),
                  label: Text('Cut Retakes (${detectRetakes(c.words).length})'),
                  onPressed: () {
                    final retakes = detectRetakes(c.words);
                    widget.onEdit(
                      (ir) {
                        var next = ir;
                        for (final r in retakes.reversed) {
                          next = TimelineOps.removeRange(next, r.startMs, r.endMs);
                        }
                        return next;
                      },
                      done: 'Removed ${retakes.length} retake${retakes.length == 1 ? '' : 's'}',
                    );
                  },
                ),
              if (has && StudioFeatureFlags.secondaryCaptions)
                ActionChip(
                  key: const Key('captions.secondary'),
                  avatar: const Icon(Icons.subtitles_outlined, size: 16),
                  label: Text(
                    secondaryCaptionCount(c.ir!) > 0
                        ? 'Dual (${secondaryCaptionCount(c.ir!)})'
                        : 'Dual Captions',
                  ),
                  onPressed: () => showSecondaryCaptionsSheet(
                    context,
                    controller: c,
                    onEdit: widget.onEdit,
                  ),
                ),
              ActionChip(
                key: const Key('captions.behindSubject'),
                avatar: const Icon(Icons.accessibility_new_rounded, size: 16),
                label: Text(StudioFeatureFlags.subjectMasking ? 'Behind Subject' : 'Behind Subject · Soon'),
                onPressed: () => showInfo(
                  context,
                  'Captions Behind Subject runs in the cloud as a V1.2 Pro add-on so your phone stays fast and cool.',
                ),
              ),
            ],
          ),
        ),
        if (!has) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppTheme.primary.withValues(alpha: 0.18),
                  Colors.purpleAccent.withValues(alpha: 0.12),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.primary.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome, color: AppTheme.primary, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '1-Tap Auto Viral Captions',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Transcribes speech, syncs word timings with smart pacing, and applies your chosen template.',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _autoGenerating ? null : _autoGenerate,
                  icon: _autoGenerating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.bolt_rounded),
                  label: Text(
                    _autoGenerating
                        ? (running
                              ? 'Transcribing & syncing…'
                              : 'Generating captions…')
                        : 'Auto-Generate Captions Now',
                  ),
                ),
                if (c.transcriptState == TranscriptState.failed && hasScriptFallback) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('use-teleprompter-script'),
                    onPressed: () {
                      final txt = (c.script?.trim().isNotEmpty ?? false) ? c.script! : c.hook!;
                      c.attachScript(txt);
                    },
                    icon: const Icon(Icons.description_outlined, size: 18),
                    label: const Text('Use Teleprompter script instead'),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        // Manual captions: no transcript needed (silent reel, failed STT, or a line added by hand).
        Text(
          'Type a caption',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('manual-caption-input'),
                controller: _manual,
                minLines: 1,
                maxLines: 2,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _addManual(),
                decoration: fieldDecoration(
                  'Caption at ${timecode(c.playheadMs)}',
                  hint: 'What is said here…',
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              key: const ValueKey('manual-caption-add'),
              onPressed: _addManual,
              child: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Expanded(
              child: Text('Spoken language', overflow: TextOverflow.ellipsis),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: DropdownButton<String>(
                isExpanded: true,
                value: c.spokenLanguage,
                onChanged: running
                    ? null
                    : (v) => v == null ? null : c.setSpokenLanguage(v),
                items: [
                  for (final e in CaptionLanguages.spoken.entries)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (running)
          const SizedBox(
            height: 48,
            child: UniversalSkeleton(type: SkeletonType.activity),
          ),
        const SizedBox(height: 8),
        CaptionGallery(
          controller: c,
          selectedId: c.selectedCaptionTemplateId ?? preset,
          onSelect: (t) {
            setState(() => preset = t.id);
            c.setSelectedCaptionTemplate(t.id);
            if (has) {
              final ids = _speech.map((x) => x.id).toSet();
              final scope = _selected.intersection(ids);
              final detectedLang = c.transcript?.language;
              final lang = detectedLang != null && detectedLang != 'und' ? detectedLang : c.spokenLanguage;
              widget.onEdit(
                (ir) => TimelineOps.applyCaptionTemplate(
                  ir,
                  t.id,
                  captionIds: scope.isEmpty ? null : scope,
                  languageCode: lang,
                ),
                done: '${t.name} applied',
              );
            }
          },
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('open-caption-templates'),
          onPressed: _openTemplates,
          icon: const Icon(Icons.style_rounded),
          label: Text(
            _selected.isEmpty
                ? 'Templates & Customize (all captions)'
                : 'Templates & Customize (${_selected.length} selected)',
          ),
        ),
        SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Text('Highlight'),
              SizedBox(width: 8),
              ChoiceChip(
                label: Text('Preset'),
                selected: color == null,
                onSelected: (_) => setState(() => color = null),
              ),
              SizedBox(width: 8),
              for (final hex in [
                '#FFE600',
                '#22D3EE',
                '#4ADE80',
                '#F472B6',
                '#FFFFFF',
              ])
                Semantics(
                  button: true,
                  selected: color == hex,
                  label: 'Highlight $hex',
                  child: GestureDetector(
                    onTap: () => setState(() => color = hex),
                    child: Container(
                      width: 36,
                      height: 36,
                      margin: EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: Color(
                          int.parse('FF${hex.substring(1)}', radix: 16),
                        ),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color == hex
                              ? AppTheme.primary
                              : AppTheme.border,
                          width: color == hex ? 3 : 1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: 8),
        Text(
          'Caption font size',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        SizedBox(height: 4),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: Text('Preset default'),
                selected: _fontSizePx == null,
                onSelected: (_) => setState(() => _fontSizePx = null),
              ),
              SizedBox(width: 6),
              ChoiceChip(
                label: Text('Compact (42px)'),
                selected: _fontSizePx == 42.0,
                onSelected: (_) => setState(() => _fontSizePx = 42.0),
              ),
              SizedBox(width: 6),
              ChoiceChip(
                label: Text('Standard (56px)'),
                selected: _fontSizePx == 56.0,
                onSelected: (_) => setState(() => _fontSizePx = 56.0),
              ),
              SizedBox(width: 6),
              ChoiceChip(
                label: Text('Bold (70px)'),
                selected: _fontSizePx == 70.0,
                onSelected: (_) => setState(() => _fontSizePx = 70.0),
              ),
              SizedBox(width: 6),
              ChoiceChip(
                label: Text('Massive Viral (88px)'),
                selected: _fontSizePx == 88.0,
                onSelected: (_) => setState(() => _fontSizePx = 88.0),
              ),
            ],
          ),
        ),
        SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
              key: const ValueKey('captions-keywords'),
              label: const Text('Highlight key words'),
              selected: _keywords,
              onSelected: (v) => setState(() => _keywords = v),
            ),
            FilterChip(
              key: const ValueKey('captions-fillers'),
              label: const Text('Remove filler words'),
              selected: _removeFillers,
              onSelected: (v) => setState(() => _removeFillers = v),
            ),
            FilterChip(
              key: const ValueKey('captions-pacing'),
              label: const Text('Smart pacing (CPS)'),
              selected: _smartPacing,
              onSelected: (v) => setState(() => _smartPacing = v),
            ),
            FilterChip(
              key: const ValueKey('captions-stress'),
              label: const Text('Stress emphasis'),
              selected: _stressEmphasis,
              onSelected: (v) => setState(() => _stressEmphasis = v),
            ),
          ],
        ),
        Text('Words per caption: $words'),
        Slider(
          value: words.toDouble(),
          min: 1,
          max: 6,
          divisions: 5,
          onChanged: (v) => setState(() => words = v.round()),
        ),
        SegmentedButton<double>(
          segments: [
            ButtonSegment(value: 0.25, label: Text('Top')),
            ButtonSegment(value: 0.5, label: Text('Middle')),
            ButtonSegment(value: 0.72, label: Text('Bottom')),
          ],
          selected: {y},
          onSelectionChanged: (v) => setState(() => y = v.first),
        ),
        SizedBox(height: 12),
        if (has)
          FilledButton.icon(
            onPressed: () {
              _close(context);
              widget.onEdit(
                (ir) => TimelineOps.styleCaptions(
                  ir,
                  preset,
                  highlightColor: color,
                  positionY: y,
                  fontSizePx: _fontSizePx,
                ),
                done: 'Caption style applied to all captions',
              );
            },
            icon: Icon(Icons.format_paint_rounded),
            label: Text('Apply to all captions'),
          ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (has)
              TextButton(
                onPressed: () {
                  _close(context);
                  widget.onEdit(
                    (ir) => TimelineOps.clearCaptions(ir),
                    done: 'Captions removed',
                  );
                },
                child: Text('Remove', style: TextStyle(color: AppTheme.error)),
              ),
            if (!ready && c.transcriptState == TranscriptState.failed)
              TextButton(
                onPressed: c.transcribe,
                child: Text('Retry transcript'),
              ),
            (has ? OutlinedButton.new : FilledButton.new)(
              onPressed: !ready
                  ? null
                  : () {
                      _close(context);
                      final keywords = _keywords;
                      final chosenPreset = c.selectedCaptionTemplateId ?? preset;
                      final chosenWords = words;
                      final chosenColor = color;
                      final chosenY = y;
                      final chosenFontSize = _fontSizePx;
                      final removeFillers = _removeFillers;
                      final smartPacing = _smartPacing;
                      widget.onEdit(
                        (ir) => _buildAutoCaptionsIr(
                          ir,
                          c.words,
                          chosenPreset: chosenPreset,
                          chosenWords: chosenWords,
                          chosenColor: chosenColor,
                          chosenY: chosenY,
                          chosenFontSize: chosenFontSize,
                          keywords: keywords,
                          autoEmojis: _autoEmojis,
                          removeFillers: removeFillers,
                          smartPacing: smartPacing,
                        ),
                        done: 'Captions added',
                      );
                    },
              child: Text(has ? 'Regenerate from transcript' : 'Add captions'),
            ),
          ],
        ),
        if (has) ...[
          const Divider(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Tick lines to style only those; tap words to highlight',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                '${_speech.length} line${_speech.length == 1 ? '' : 's'}',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _speech.length,
              itemBuilder: (context, i) {
                final cap = _speech[i];
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: cs.outlineVariant,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SizedBox(
                            width: 28,
                            height: 24,
                            child: Checkbox(
                              key: ValueKey('select-caption-${cap.id}'),
                              value: _selected.contains(cap.id),
                              visualDensity: VisualDensity.compact,
                              onChanged: (v) => setState(
                                () => v == true ? _selected.add(cap.id) : _selected.remove(cap.id),
                              ),
                            ),
                          ),
                          Icon(
                            Icons.access_time_rounded,
                            size: 11,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            timecode(cap.startMs),
                            style: TextStyle(
                              fontSize: 10,
                              color: cs.onSurfaceVariant,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final (wIdx, word) in cap.words.indexed)
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                widget.onEdit(
                                  (ir) => TimelineOps.toggleWordHighlight(
                                    ir,
                                    cap.id,
                                    wIdx,
                                  ),
                                  done: word.highlight
                                      ? 'Removed highlight'
                                      : 'Word highlighted: ${word.text}',
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: word.highlight
                                      ? (color != null
                                            ? Color(
                                                int.parse(
                                                  'FF${color!.replaceFirst('#', '')}',
                                                  radix: 16,
                                                ),
                                              ).withValues(alpha: 0.25)
                                            : AppTheme.primary.withValues(
                                                alpha: 0.25,
                                              ))
                                      : cs.surface,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: word.highlight
                                        ? (color != null
                                              ? Color(
                                                  int.parse(
                                                    'FF${color!.replaceFirst('#', '')}',
                                                    radix: 16,
                                                  ),
                                                )
                                              : AppTheme.primary)
                                        : AppTheme.border,
                                    width: word.highlight ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (word.highlight) ...[
                                      Icon(
                                        Icons.star_rounded,
                                        size: 11,
                                        color: color != null
                                            ? Color(
                                                int.parse(
                                                  'FF${color!.replaceFirst('#', '')}',
                                                  radix: 16,
                                                ),
                                              )
                                            : AppTheme.primary,
                                      ),
                                      const SizedBox(width: 3),
                                    ],
                                    Text(
                                      word.text,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: word.highlight
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                        color: word.highlight
                                            ? Colors.white
                                            : AppTheme.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _startFixing,
                icon: Icon(Icons.edit_note_rounded),
                label: Text('Fix caption text'),
              ),
              OutlinedButton.icon(
                onPressed: _exportSubtitles,
                icon: const Icon(Icons.subtitles_rounded),
                label: const Text('Export .srt / .vtt / .ass'),
              ),
            ],
          ),
          if (_exportError != null) ...[
            Text(
              'The subtitle files could not be shared. ${errorText(_exportError!)}',
              style: TextStyle(color: AppTheme.error),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _exportSubtitles,
                  child: Text('Try again'),
                ),
                TextButton(
                  onPressed: () => setState(() => _exportError = null),
                  child: Text('Dismiss'),
                ),
              ],
            ),
          ],
          SizedBox(height: 8),
          Text(
            'Convert captions',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: AppTheme.textSecondary,
            ),
          ),
          Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: _convertTo,
                  hint: Text('Choose a language'),
                  onChanged: _converting
                      ? null
                      : (v) => setState(() => _convertTo = v),
                  items: [
                    for (final e in CaptionLanguages.targets.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                ),
              ),
              SizedBox(width: 8),
              FilterChip(
                label: Text('Roman letters'),
                selected: _roman,
                onSelected: _converting
                    ? null
                    : (v) => setState(() => _roman = v),
              ),
            ],
          ),
          if (_converting)
            SizedBox(
              height: 48,
              child: UniversalSkeleton(type: SkeletonType.activity),
            )
          else if (_convertError != null) ...[
            Text(
              errorText(_convertError!),
              style: TextStyle(color: AppTheme.error),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(onPressed: _convert, child: Text('Try again')),
                TextButton(
                  onPressed: () => setState(() => _convertError = null),
                  child: Text('Keep current captions'),
                ),
              ],
            ),
          ] else
            OutlinedButton.icon(
              onPressed: _convertTo == null ? null : _convert,
              icon: Icon(Icons.translate_rounded),
              label: Text('Convert captions'),
            ),
        ],
      ],
    );
  }
}

class _MusicWaveformVisualizer extends StatefulWidget {
  const _MusicWaveformVisualizer({required this.isPlaying, this.color});
  final bool isPlaying;
  final Color? color;

  @override
  State<_MusicWaveformVisualizer> createState() =>
      _MusicWaveformVisualizerState();
}

class _MusicWaveformVisualizerState extends State<_MusicWaveformVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeColor = widget.color ?? AppTheme.primary;
    if (!widget.isPlaying) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final h in [6.0, 10.0, 4.0, 12.0, 8.0])
            Container(
              width: 2.5,
              height: h,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: AppTheme.textMuted,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      );
    }
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final v = _anim.value;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _bar(4 + 10 * v, activeColor),
            _bar(14 - 10 * v, activeColor),
            _bar(6 + 8 * ((v + 0.4) % 1.0), activeColor),
            _bar(12 - 7 * v, activeColor),
            _bar(5 + 9 * ((v + 0.7) % 1.0), activeColor),
          ],
        );
      },
    );
  }

  Widget _bar(double h, Color color) => Container(
    width: 2.5,
    height: h.clamp(3.0, 16.0),
    margin: const EdgeInsets.symmetric(horizontal: 1),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(2),
    ),
  );
}

class _MusicSheet extends ConsumerStatefulWidget {
  const _MusicSheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  ConsumerState<_MusicSheet> createState() => _MusicSheetState();
}

class _MusicSheetState extends ConsumerState<_MusicSheet> {
  late final EditIrMusic? m = widget.c.ir?.audio.music.firstOrNull;
  late double vol = m?.volumeDb ?? -16;
  late bool duck = m?.duck?.enabled ?? true;
  late bool fades = (m?.fadeInMs ?? 500) > 0;
  final _query = TextEditingController(text: 'upbeat');
  bool _busy = false;
  bool _searching = false;
  List<StockAudioResult>? _results;
  String? _previewingUrl;
  VideoPlayerController? _previewPlayer;

  static const _moodPresets = [
    (
      tag: 'upbeat',
      label: 'Upbeat',
      icon: Icons.bolt_rounded,
      color: Color(0xFFF59E0B),
    ),
    (
      tag: 'lo-fi',
      label: 'Lo-Fi',
      icon: Icons.coffee_rounded,
      color: Color(0xFFA78BFA),
    ),
    (
      tag: 'cinematic',
      label: 'Cinematic',
      icon: Icons.movie_filter_rounded,
      color: Color(0xFF38BDF8),
    ),
    (
      tag: 'ambient',
      label: 'Ambient',
      icon: Icons.nightlight_round,
      color: Color(0xFF818CF8),
    ),
    (
      tag: 'energetic',
      label: 'Energetic',
      icon: Icons.local_fire_department_rounded,
      color: Color(0xFFF43F5E),
    ),
    (
      tag: 'calm',
      label: 'Calm',
      icon: Icons.spa_rounded,
      color: Color(0xFF10B981),
    ),
    (
      tag: 'electronic',
      label: 'Electronic',
      icon: Icons.headphones_rounded,
      color: Color(0xFF06B6D4),
    ),
    (
      tag: 'acoustic',
      label: 'Acoustic',
      icon: Icons.music_note_rounded,
      color: Color(0xFFEAB308),
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchAudio(_query.text);
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _previewPlayer?.dispose();
    super.dispose();
  }

  Future<void> _togglePreview(String url) async {
    if (_previewingUrl == url) {
      if (_previewPlayer?.value.isPlaying ?? false) {
        await _previewPlayer?.pause();
      } else {
        await _previewPlayer?.play();
      }
      setState(() {});
      return;
    }

    await _previewPlayer?.dispose();
    _previewPlayer = null;
    setState(() => _previewingUrl = url);

    try {
      final player = VideoPlayerController.networkUrl(Uri.parse(url));
      _previewPlayer = player;
      await player.initialize();
      await player.play();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        setState(() {
          _previewingUrl = null;
          _previewPlayer = null;
        });
      }
    }
  }

  Future<void> _searchAudio(String mood) async {
    final q = mood.trim();
    if (q.isEmpty) return;
    setState(() => _searching = true);
    try {
      final res = await ref.read(aiDirectorServiceProvider).searchStockAudio(q);
      if (!mounted) return;
      setState(() {
        _results = res;
        _searching = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _searching = false);
    }
  }

  Future<void> _applyTrack(String url, String title, String? credit) async {
    await _previewPlayer?.dispose();
    _previewPlayer = null;
    // Online tracks are downloaded on native platforms; on web or when cache is not ready, use direct stream.
    if (url.startsWith('http') && AssetCache.instance.available) {
      try {
        await AssetCache.instance.ensure(url, kind: AssetKind.audio);
      } catch (e) {
        if (mounted) showError(context, e);
        return;
      }
    }
    if (credit != null && credit.isNotEmpty) {
      widget.c.mediaCredits[url] = credit;
    }
    if (!mounted) return;
    _close(context);
    widget.onEdit(
      (ir) => TimelineOps.setMusic(
        ir,
        url: url,
        title: title,
        volumeDb: vol,
        fadeInMs: fades ? 500 : 0,
        fadeOutMs: fades ? 1000 : 0,
        duckUnderSpeech: duck,
      ),
      done: 'Music added',
    );
  }

  Future<void> _upload() async {
    final files = await FilePicker.pickFiles(type: FileType.audio);
    final file = files.firstOrNull;
    final path = file?.path;
    if (file == null || path == null || !mounted) return;
    setState(() => _busy = true);
    List<int>? bytes;
    try {
      bytes = await XFile(path).readAsBytes();
    } catch (_) {}
    if (!mounted) return;
    final url = await guarded(
      context,
      () => ref
          .read(socialApiProvider)
          .uploadFile(path, fileBytes: bytes, filename: file.name),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (url != null) {
      _applyTrack(url, file.name, null);
    }
  }

  Widget _buildCurrentTrackCard(
    BuildContext context,
    EditIrMusic music,
    bool hasSpeech,
  ) {
    final currentTitle =
        music.source['title'] ??
        music.source['query'] ??
        'Background Soundtrack';
    final currentUrl = music.source['url'] as String?;
    final isPlayingCurrent =
        currentUrl != null &&
        _previewingUrl == currentUrl &&
        (_previewPlayer?.value.isPlaying ?? false);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppTheme.primary.withValues(alpha: 0.4),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primary.withValues(alpha: 0.1),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: currentUrl != null
                      ? IconButton(
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            isPlayingCurrent
                                ? Icons.pause_circle_filled_rounded
                                : Icons.play_circle_fill_rounded,
                            color: AppTheme.primary,
                            size: 28,
                          ),
                          onPressed: () => _togglePreview(currentUrl),
                        )
                      : Icon(
                          Icons.music_note_rounded,
                          color: AppTheme.primary,
                          size: 20,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.primary.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'TIMELINE SOUNDTRACK',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _MusicWaveformVisualizer(isPlaying: isPlayingCurrent),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      currentTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Remove soundtrack',
                onPressed: () {
                  _close(context);
                  widget.onEdit(
                    (ir) => TimelineOps.removeMusic(ir),
                    done: 'Music removed',
                  );
                },
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: AppTheme.error,
                  size: 20,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                Icons.volume_up_rounded,
                size: 16,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                'Volume: ${vol.toStringAsFixed(0)} dB',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
              Expanded(
                child: Slider(
                  value: vol,
                  min: -40,
                  max: 0,
                  divisions: 40,
                  onChanged: (v) {
                    setState(() => vol = v.roundToDouble());
                    widget.onEdit(
                      (ir) => TimelineOps.updateMusic(
                        ir,
                        volumeDb: vol,
                        duck: duck,
                        fadeInMs: fades ? 500 : 0,
                        fadeOutMs: fades ? 1000 : 0,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: duck && hasSpeech,
                  onChanged: hasSpeech
                      ? (v) {
                          setState(() => duck = v);
                          widget.onEdit(
                            (ir) => TimelineOps.updateMusic(
                              ir,
                              volumeDb: vol,
                              duck: duck,
                              fadeInMs: fades ? 500 : 0,
                              fadeOutMs: fades ? 1000 : 0,
                            ),
                          );
                        }
                      : null,
                  title: const Text(
                    'Speech Ducking',
                    style: TextStyle(fontSize: 12),
                  ),
                  subtitle: Text(
                    hasSpeech ? 'Lower under voice' : 'Needs speech transcript',
                    style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
                  ),
                ),
              ),
              Expanded(
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: fades,
                  onChanged: (v) {
                    setState(() => fades = v);
                    widget.onEdit(
                      (ir) => TimelineOps.updateMusic(
                        ir,
                        volumeDb: vol,
                        duck: duck,
                        fadeInMs: fades ? 500 : 0,
                        fadeOutMs: fades ? 1000 : 0,
                      ),
                    );
                  },
                  title: const Text(
                    'Fade in & out',
                    style: TextStyle(fontSize: 12),
                  ),
                  subtitle: Text(
                    'Smooth head & tail',
                    style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrackCard(StockAudioResult t) {
    final isPlaying =
        _previewingUrl == t.url && (_previewPlayer?.value.isPlaying ?? false);
    final durStr = t.durationSec != null
        ? '${(t.durationSec! / 60).floor()}:${(t.durationSec! % 60).round().toString().padLeft(2, '0')}'
        : '';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isPlaying
            ? AppTheme.primary.withValues(alpha: 0.1)
            : AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isPlaying
              ? AppTheme.primary.withValues(alpha: 0.5)
              : AppTheme.border,
        ),
      ),
      child: Row(
        children: [
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            icon: Icon(
              isPlaying
                  ? Icons.pause_circle_filled_rounded
                  : Icons.play_circle_fill_rounded,
              color: isPlaying ? AppTheme.success : AppTheme.primary,
              size: 34,
            ),
            onPressed: () => _togglePreview(t.url),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (isPlaying) ...[
                      const SizedBox(width: 6),
                      _MusicWaveformVisualizer(
                        isPlaying: true,
                        color: AppTheme.success,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.surface,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: AppTheme.borderSubtle),
                      ),
                      child: Text(
                        t.provider.toUpperCase(),
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                    if (durStr.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(
                        durStr,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AssetDownloadBadge(url: t.url),
              const SizedBox(width: 6),
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => _applyTrack(t.url, t.title, t.attribution),
                child: const Text(
                  'Use',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSpeech = widget.c.ir?.audio.speechRangesMs.isNotEmpty ?? false;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      child: ListView(
        shrinkWrap: true,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Music & Soundtracks',
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontSize: 18),
                  ),
                  Text(
                    m == null
                        ? 'Browse royalty-free background music or upload your own'
                        : 'Soundtrack active on video timeline',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => _close(context),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Active Music Card (if any)
          if (m != null) _buildCurrentTrackCard(context, m!, hasSpeech),

          // Search Input Row
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _query,
                  onSubmitted: _searchAudio,
                  decoration: fieldDecoration(
                    'Mood / Genre',
                    hint: 'upbeat, cinematic, lo-fi…',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _searching || _busy
                    ? null
                    : () => _searchAudio(_query.text),
                icon: const Icon(Icons.search_rounded, size: 18),
                label: const Text('Find'),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Visual Mood / Genre Preset Cards Strip
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: [
                for (final item in _moodPresets)
                  () {
                    final isSelected =
                        _query.text.trim().toLowerCase() == item.tag;
                    return GestureDetector(
                      onTap: () {
                        _query.text = item.tag;
                        _searchAudio(item.tag);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? item.color.withValues(alpha: 0.22)
                              : AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isSelected ? item.color : AppTheme.border,
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              item.icon,
                              size: 14,
                              color: isSelected
                                  ? item.color
                                  : AppTheme.textSecondary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              item.label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isSelected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                color: isSelected
                                    ? item.color
                                    : AppTheme.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }(),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Search Indicator / Results / Empty state
          if (_searching)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Searching soundtrack catalog…',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (_results != null) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Found ${_results!.length} royalty-free tracks:',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textSecondary,
                  ),
                ),
                Text(
                  'Pixabay · Freesound',
                  style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_results!.isEmpty)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'No tracks found for this mood. Try "energetic", "calm", or import your own audio.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              )
            else
              for (final track in _results!.take(20)) _buildTrackCard(track),
          ],

          const SizedBox(height: 10),

          // Upload own audio file
          OutlinedButton.icon(
            onPressed: _busy || _searching ? null : _upload,
            icon: const Icon(Icons.upload_file_rounded),
            label: const Text('Import my own audio file (MP3 / WAV)'),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }
}

class _ZoomSheet extends StatefulWidget {
  const _ZoomSheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  State<_ZoomSheet> createState() => _ZoomSheetState();
}

class _ZoomSheetState extends State<_ZoomSheet> {
  double scale = 1.3;
  double seconds = 1.5;

  @override
  Widget build(BuildContext context) {
    final zooms = widget.c.ir!.zooms;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          'Punch-in zoom',
          subtitle: 'At ${timecode(widget.c.playheadMs)}',
        ),
        Text('Zoom ${scale.toStringAsFixed(1)}x'),
        Slider(
          value: scale,
          min: 1.1,
          max: 2.0,
          divisions: 9,
          onChanged: (v) => setState(() => scale = v),
        ),
        Text('Hold ${seconds.toStringAsFixed(1)}s'),
        Slider(
          value: seconds,
          min: 0.5,
          max: 5,
          divisions: 9,
          onChanged: (v) => setState(() => seconds = v),
        ),
        FilledButton(
          onPressed: () {
            _close(context);
            widget.onEdit(
              (ir) => TimelineOps.addZoom(
                ir,
                startMs: widget.c.playheadMs,
                durationMs: (seconds * 1000).round(),
                scale: scale,
              ),
            );
          },
          child: Text('Add zoom'),
        ),
        for (final z in zooms)
          ListTile(
            dense: true,
            title: Text('${z.scale.toStringAsFixed(1)}x zoom'),
            subtitle: Text('${timecode(z.startMs)} – ${timecode(z.endMs)}'),
            trailing: IconButton(
              icon: Icon(Icons.delete_outline_rounded),
              onPressed: () {
                _close(context);
                widget.onEdit((ir) => TimelineOps.removeZoom(ir, z.id));
              },
            ),
          ),
      ],
    );
  }
}

class _BrollSheet extends ConsumerStatefulWidget {
  const _BrollSheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  ConsumerState<_BrollSheet> createState() => _BrollSheetState();
}

class _BrollSheetState extends ConsumerState<_BrollSheet> {
  final _query = TextEditingController(text: 'cinematic');
  double seconds = 3;
  bool _searching = false;
  bool _busy = false;
  List<StockVideoResult>? _results;

  static const _ideaChips = [
    'cinematic',
    'nature',
    'office',
    'city night',
    'technology',
    'people',
    'coffee',
    'coding',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchVideos(_query.text);
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _searchVideos(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    setState(() => _searching = true);
    try {
      final res = await ref
          .read(aiDirectorServiceProvider)
          .searchStockVideos(q);
      if (!mounted) return;
      setState(() {
        _results = res;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _searching = false);
      // The provider's real reason (keys, quota, offline) instead of a silent "no clips".
      showError(context, e);
    }
  }

  void _addClip(
    String url,
    String label, {
    String? credit,
    String? thumbnailUrl,
    String? previewUrl,
  }) {
    if (credit != null && credit.isNotEmpty)
      widget.c.mediaCredits[url] = credit;
    _close(context);
    final source = url.startsWith('http')
        ? {
            'kind': 'url',
            'url': url,
            'query': label,
            'thumbnailUrl': thumbnailUrl ?? previewUrl ?? url,
            'previewUrl': previewUrl ?? url,
          }
        : widget.c.localOverlaySource(url, label: label);
    widget.onEdit(
      (ir) => TimelineOps.addBroll(
        ir,
        source,
        startMs: widget.c.playheadMs,
        durationMs: (seconds * 1000).round(),
      ),
      done: 'B-roll added',
    );
  }

  Future<void> _downloadThenSelect(StockVideoResult v) async {
    if (!AssetCache.instance.isCached(v.downloadUrl)) {
      try {
        await AssetCache.instance.ensure(v.downloadUrl, kind: AssetKind.video);
      } catch (e) {
        if (mounted) showError(context, e);
        return;
      }
    }
    if (mounted) _onSelectClip(v);
  }

  void _onSelectClip(StockVideoResult v) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppTheme.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Insert Stock Video',
                style: Theme.of(ctx).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 4),
              Text(
                '${v.provider}: ${v.author ?? v.id}',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              SizedBox(height: 16),
              FilledButton.icon(
                icon: Icon(Icons.layers_rounded),
                label: Text('Add as B-roll Cutaway (Overlay)'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _addClip(
                    v.downloadUrl,
                    '${v.provider}: ${v.author ?? v.id}',
                    credit: v.attribution,
                    thumbnailUrl: v.thumbnailUrl,
                    previewUrl: v.previewUrl,
                  );
                },
              ),
              SizedBox(height: 8),
              OutlinedButton.icon(
                icon: Icon(Icons.movie_rounded),
                label: Text('Add to Main Timeline (Video Track)'),
                onPressed: () async {
                  // Sheets close before completion; errors surface through global snackbar.
                  Navigator.pop(ctx);
                  _close(context);
                  try {
                    // Already downloaded: the main track uses the phone's copy (no second download at export).
                    await widget.c.addVideoClip(
                      AssetCache.instance.cachedPath(v.downloadUrl) ??
                          v.downloadUrl,
                      label: '${v.provider}: ${v.author ?? v.id}',
                    );
                  } catch (e) {
                    showGlobalError('This video could not be added: ${errorText(e)}');
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _fromGallery() async {
    setState(() => _busy = true);
    final XFile? file;
    try {
      file = await ImagePicker().pickVideo(source: ImageSource.gallery);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (file == null || !mounted) return;
    final f = file;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppTheme.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Add Selected Video',
                style: Theme.of(ctx).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 4),
              Text(
                f.name,
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              SizedBox(height: 16),
              FilledButton.icon(
                icon: Icon(Icons.layers_rounded),
                label: Text('Add as B-roll Cutaway (Overlay)'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _addClip(
                    f.path,
                    f.name,
                    thumbnailUrl: f.path,
                    previewUrl: f.path,
                  );
                },
              ),
              SizedBox(height: 8),
              OutlinedButton.icon(
                icon: Icon(Icons.movie_rounded),
                label: Text('Add to Main Timeline'),
                onPressed: () async {
                  // Sheets close before completion; errors surface through global snackbar.
                  Navigator.pop(ctx);
                  _close(context);
                  try {
                    await widget.c.addVideoClip(f.path, label: f.name);
                  } catch (e) {
                    showGlobalError('This video could not be added: ${errorText(e)}');
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final overlays = widget.c.ir!.overlays;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          _Title(
            'B-roll Cutaways & Clips',
            subtitle:
                'Overlay from ${timecode(widget.c.playheadMs)} or add to main timeline.',
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _query,
                  onSubmitted: _searchVideos,
                  decoration: fieldDecoration(
                    'Search stock video',
                    hint: 'e.g. nature, cinematic, city…',
                  ),
                ),
              ),
              SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _searching || _busy
                    ? null
                    : () => _searchVideos(_query.text),
                icon: Icon(Icons.search_rounded, size: 18),
                label: Text('Find'),
              ),
            ],
          ),
          SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final tag in _ideaChips)
                  Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: ActionChip(
                      label: Text(tag, style: TextStyle(fontSize: 12)),
                      backgroundColor: _query.text.trim().toLowerCase() == tag
                          ? AppTheme.primary.withValues(alpha: 0.3)
                          : AppTheme.surfaceElevated,
                      side: BorderSide(
                        color: _query.text.trim().toLowerCase() == tag
                            ? AppTheme.primary
                            : AppTheme.border,
                      ),
                      onPressed: () {
                        _query.text = tag;
                        _searchVideos(tag);
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (_searching)
            SizedBox(
              height: 160,
              child: UniversalSkeleton(
                type: SkeletonType.activity,
                itemCount: 2,
              ),
            ),
          if (_results != null && !_searching) ...[
            SizedBox(height: 12),
            Text(
              'Found ${_results!.length} clips (Pexels & Pixabay):',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppTheme.textSecondary,
              ),
            ),
            SizedBox(height: 8),
            if (_results!.isEmpty)
              Container(
                padding: EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'No video clips found. Try another query like "city" or "drone".',
                  style: TextStyle(color: AppTheme.textMuted),
                ),
              )
            else
              SizedBox(
                height: math.min(
                  320.0,
                  ((_results!.length.clamp(0, 15) + 2) ~/ 3) * 155.0,
                ),
                child: GridView.builder(
                  physics: ClampingScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 0.72,
                  ),
                  itemCount: _results!.length.clamp(0, 15),
                  itemBuilder: (ctx, i) {
                    final v = _results![i];
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      // Download first (progress on the tile), then choose where it goes.
                      onTap: () => _downloadThenSelect(v),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (v.thumbnailUrl != null)
                              Image.network(
                                v.thumbnailUrl!,
                                cacheWidth: 360,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Container(
                                  color: AppTheme.surfaceElevated,
                                  child: Icon(
                                    Icons.videocam_rounded,
                                    color: AppTheme.textMuted,
                                  ),
                                ),
                              )
                            else
                              Container(
                                color: AppTheme.surfaceElevated,
                                child: Icon(
                                  Icons.videocam_rounded,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            // Gradient shadow
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 48,
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black87,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            // Provider badge
                            Positioned(
                              top: 4,
                              left: 4,
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  v.provider.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 8,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                            // Download state: cloud = not on the phone yet, ring = downloading, tick = ready.
                            Positioned(
                              top: 4,
                              right: 4,
                              child: AssetDownloadBadge(url: v.downloadUrl),
                            ),
                            // Duration
                            if (v.durationSec != null)
                              Positioned(
                                bottom: 4,
                                right: 4,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.7),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    '${v.durationSec!.round()}s',
                                    style: TextStyle(
                                      fontSize: 9,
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
              ),
          ],
          SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy || _searching ? null : _fromGallery,
            icon: Icon(Icons.video_library_rounded),
            label: Text('From my gallery / device'),
          ),
          if (_busy)
            Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(),
            ),
          SizedBox(height: 12),
          Text('Cutaway length: ${seconds.toStringAsFixed(1)}s'),
          Slider(
            value: seconds,
            min: 1,
            max: 10,
            divisions: 18,
            onChanged: (v) => setState(() => seconds = v),
          ),
          if (overlays.isNotEmpty) ...[
            SizedBox(height: 8),
            Text(
              'Active Overlays on Timeline',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppTheme.textSecondary,
              ),
            ),
            for (final o in overlays)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  o.isImage ? Icons.photo_rounded : Icons.layers_rounded,
                  color: AppTheme.accentBlue,
                ),
                title: Text(
                  '${o.source['query'] ?? o.source['kind']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${timecode(o.timelineStartMs)} – ${timecode(o.timelineEndMs)}',
                ),
                trailing: IconButton(
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: AppTheme.error,
                  ),
                  onPressed: () {
                    _close(context);
                    widget.onEdit((ir) => TimelineOps.removeOverlay(ir, o.id));
                  },
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _TransitionSheet extends StatefulWidget {
  const _TransitionSheet({required this.c, this.index, required this.onEdit});
  final StudioController c;
  final int? index;
  final EditFn onEdit;

  @override
  State<_TransitionSheet> createState() => _TransitionSheetState();
}

class _TransitionSheetState extends State<_TransitionSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat();

  int _durationMs = 400;
  bool _applyToAll = true;
  late String _selectedType;

  String? _frameA;
  String? _frameB;

  static const _transitions = [
    (
      type: 'CUT',
      label: 'Hard Cut',
      icon: Icons.content_cut_rounded,
      desc: 'Instant switch between clips',
      defaultMs: 0,
    ),
    (
      type: 'CROSSFADE',
      label: 'Crossfade',
      icon: Icons.animation_rounded,
      desc: 'Smooth alpha blend',
      defaultMs: 400,
    ),
    (
      type: 'DISSOLVE',
      label: 'Dissolve',
      icon: Icons.blur_on_rounded,
      desc: 'Soft-focus dissolve blend',
      defaultMs: 500,
    ),
    (
      type: 'DIP_BLACK',
      label: 'Fade Black',
      icon: Icons.dark_mode_rounded,
      desc: 'Cinematic dip through black',
      defaultMs: 500,
    ),
    (
      type: 'DIP_WHITE',
      label: 'Fade White',
      icon: Icons.light_mode_rounded,
      desc: 'Bright exposure flash cut',
      defaultMs: 400,
    ),
    (
      type: 'ZOOM_SWOOSH',
      label: 'Zoom Swoosh',
      icon: Icons.zoom_in_rounded,
      desc: 'Dynamic energetic push punch',
      defaultMs: 400,
    ),
    (
      type: 'ZOOM_OUT',
      label: 'Zoom Out',
      icon: Icons.zoom_out_map_rounded,
      desc: 'Wide angle pull-back reveal',
      defaultMs: 500,
    ),
    (
      type: 'GLITCH',
      label: 'Glitch',
      icon: Icons.electric_bolt_rounded,
      desc: 'Cyberpunk chromatic scanline jitter',
      defaultMs: 350,
    ),
  ];

  @override
  void initState() {
    super.initState();
    final firstTransition = widget.c.ir?.clips
        .skip(1)
        .firstOrNull
        ?.transitionIn;
    _selectedType = firstTransition?.type ?? 'CUT';
    _durationMs = firstTransition?.durationMs ?? 400;
    _loadAdjacentFrames();
  }

  Future<void> _loadAdjacentFrames() async {
    final ir = widget.c.ir;
    if (ir == null || ir.clips.isEmpty) return;
    final idxA = ((widget.index ?? 1) - 1).clamp(0, ir.clips.length - 1);
    final idxB = (idxA + 1).clamp(0, ir.clips.length - 1);
    final clipA = ir.clips[idxA];
    final clipB = ir.clips[idxB];
    final pA = widget.c.pathForAsset(clipA.assetId) ?? widget.c.sourcePath;
    final pB = widget.c.pathForAsset(clipB.assetId) ?? widget.c.sourcePath;
    String? fA = pA != null && widget.c.isStillAsset(clipA.assetId) ? pA : null;
    String? fB = pB != null && widget.c.isStillAsset(clipB.assetId) ? pB : null;
    if (fA == null && pA != null) {
      fA = await VideoThumbnails.frameFor(pA, atMs: (clipA.sourceEndMs - 150).clamp(clipA.sourceStartMs, clipA.sourceEndMs));
    }
    if (fB == null && pB != null) {
      fB = await VideoThumbnails.frameFor(pB, atMs: clipB.sourceStartMs);
    }
    if (mounted) {
      setState(() {
        _frameA = fA;
        _frameB = fB;
      });
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clipCount = widget.c.ir?.clips.length ?? 0;
    final hasMultipleClips = clipCount > 1;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Visual Transitions',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontSize: 18),
                ),
                Text(
                  hasMultipleClips
                      ? 'Live animated preview · Applied between clips'
                      : 'Split the video first: transitions go between cuts',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
            if (_selectedType != 'CUT')
              TextButton(
                onPressed: () {
                  setState(() => _selectedType = 'CUT');
                  widget.onEdit(
                    (ir) => TimelineOps.setTransition(
                      ir,
                      null,
                      index: _applyToAll ? null : widget.index,
                    ),
                    done: 'Transitions removed',
                  );
                },
                child: Text(
                  'Reset',
                  style: TextStyle(fontSize: 12, color: AppTheme.error),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),

        // Scope Selector
        if (hasMultipleClips)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: true,
                  label: Text('All cuts (${clipCount - 1})'),
                ),
                ButtonSegment(
                  value: false,
                  label: Text('Current cut (${(widget.index ?? 0) + 1})'),
                ),
              ],
              selected: {_applyToAll},
              onSelectionChanged: (s) => setState(() => _applyToAll = s.first),
            ),
          ),

        // Animated Visual Transition Cards Grid
        SizedBox(
          height: 290,
          child: GridView.builder(
            physics: const BouncingScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.35,
            ),
            itemCount: _transitions.length,
            itemBuilder: (ctx, i) {
              final t = _transitions[i];
              final isSelected = _selectedType == t.type;

              return InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: !hasMultipleClips
                    ? null
                    : () {
                        setState(() {
                          _selectedType = t.type;
                          if (t.defaultMs > 0) _durationMs = t.defaultMs;
                        });
                        final transition = t.type == 'CUT'
                            ? null
                            : EditIrTransition(
                                type: t.type,
                                durationMs: _durationMs,
                              );
                        widget.onEdit(
                          (ir) => TimelineOps.setTransition(
                            ir,
                            transition,
                            index: _applyToAll ? null : widget.index,
                          ),
                          done: '${t.label} applied',
                        );
                      },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSelected ? AppTheme.primary : AppTheme.border,
                      width: isSelected ? 2.5 : 1,
                    ),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: AppTheme.primary.withValues(alpha: 0.35),
                              blurRadius: 10,
                              spreadRadius: 1,
                            ),
                          ]
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Live Animated Micro-Transition View
                            Expanded(child: _buildAnimatedPreview(t.type)),
                            // Footer Label
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              color: Colors.black.withValues(alpha: 0.6),
                              child: Row(
                                children: [
                                  Icon(
                                    t.icon,
                                    size: 14,
                                    color: isSelected
                                        ? AppTheme.primary
                                        : Colors.white70,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      t.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: isSelected
                                            ? FontWeight.bold
                                            : FontWeight.w600,
                                        color: isSelected
                                            ? AppTheme.primary
                                            : Colors.white,
                                      ),
                                    ),
                                  ),
                                  if (t.defaultMs > 0)
                                    Text(
                                      '${t.defaultMs}ms',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: AppTheme.textMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (isSelected)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: AppTheme.primary,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.check,
                                size: 12,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),

        if (_selectedType != 'CUT') ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                'Duration: ${_durationMs}ms',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                '${(_durationMs / 1000).toStringAsFixed(2)}s',
                style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
              ),
            ],
          ),
          Slider(
            value: _durationMs.toDouble().clamp(200.0, 1000.0),
            min: 200,
            max: 1000,
            divisions: 16,
            onChanged: (v) {
              setState(() => _durationMs = v.round());
              final transition = EditIrTransition(
                type: _selectedType,
                durationMs: _durationMs,
              );
              widget.onEdit(
                (ir) => TimelineOps.setTransition(
                  ir,
                  transition,
                  index: _applyToAll ? null : widget.index,
                ),
              );
            },
          ),
        ],

        const SizedBox(height: 8),
        FilledButton(
          onPressed: () => _close(context),
          child: Text(hasMultipleClips ? 'Done' : 'Back to Studio'),
        ),
      ],
    );
  }

  Widget _buildAnimatedPreview(String type) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final v = _anim.value; // 0.0 .. 1.0

        // 3-phase cycle:
        // 0.0 - 0.25: Scene A holds
        // 0.25 - 0.75: Transition executes (progress 0.0 .. 1.0)
        // 0.75 - 1.0: Scene B holds
        final double p;
        if (v < 0.25) {
          p = 0.0;
        } else if (v > 0.75) {
          p = 1.0;
        } else {
          p = (v - 0.25) / 0.50;
        }

        Widget sceneA = _frameA != null
            ? Image.file(
                File(_frameA!),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _sceneFallbackA(),
              )
            : _sceneFallbackA();
        Widget sceneB = _frameB != null
            ? Image.file(
                File(_frameB!),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _sceneFallbackB(),
              )
            : _sceneFallbackB();

        return Stack(
          fit: StackFit.expand,
          children: [
            // Base layer: Scene A
            sceneA,

            // Transition effect layer
            if (type == 'CUT')
              if (p >= 0.5) sceneB,

            if (type == 'CROSSFADE')
              Opacity(opacity: p.clamp(0.0, 1.0), child: sceneB),

            if (type == 'DISSOLVE')
              Opacity(opacity: p.clamp(0.0, 1.0), child: sceneB),

            if (type == 'DIP_BLACK') ...[
              if (p >= 0.5) sceneB,
              Container(
                color: Colors.black.withValues(
                  alpha: p < 0.5
                      ? (p * 2.0).clamp(0.0, 1.0)
                      : ((1.0 - p) * 2.0).clamp(0.0, 1.0),
                ),
              ),
            ],

            if (type == 'DIP_WHITE') ...[
              if (p >= 0.5) sceneB,
              Container(
                color: Colors.white.withValues(
                  alpha: p < 0.5
                      ? (p * 2.0).clamp(0.0, 1.0)
                      : ((1.0 - p) * 2.0).clamp(0.0, 1.0),
                ),
              ),
            ],

            if (type == 'ZOOM_SWOOSH')
              if (p < 0.5)
                Transform.scale(
                  scale: 1.0 + p * 1.5,
                  child: Opacity(
                    opacity: (1.0 - p * 1.8).clamp(0.0, 1.0),
                    child: sceneA,
                  ),
                )
              else
                Transform.scale(
                  scale: 1.6 - (p - 0.5) * 1.2,
                  child: Opacity(
                    opacity: ((p - 0.5) * 2.0).clamp(0.0, 1.0),
                    child: sceneB,
                  ),
                ),

            if (type == 'ZOOM_OUT')
              if (p < 0.5)
                Transform.scale(
                  scale: (1.0 - p * 0.5).clamp(0.5, 1.0),
                  child: Opacity(
                    opacity: (1.0 - p * 1.8).clamp(0.0, 1.0),
                    child: sceneA,
                  ),
                )
              else
                Transform.scale(
                  scale: (0.6 + (p - 0.5) * 0.8).clamp(0.6, 1.0),
                  child: Opacity(
                    opacity: ((p - 0.5) * 2.0).clamp(0.0, 1.0),
                    child: sceneB,
                  ),
                ),

            if (type == 'GLITCH') ...[
              if (p >= 0.5) sceneB,
              if (p > 0.3 && p < 0.7)
                Transform.translate(
                  offset: Offset(math.sin(p * 45) * 8.0, 0),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(
                        color: Colors.cyanAccent.withValues(alpha: 0.25),
                      ),
                      Positioned(
                        top: (p * 50) % 40,
                        left: 0,
                        right: 0,
                        height: 4,
                        child: Container(
                          color: const Color(0xFFFF00FF).withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _sceneFallbackA() => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(colors: [Color(0xFFE65100), Color(0xFFFFB74D)]),
    ),
    child: const Center(
      child: Icon(Icons.wb_sunny_rounded, color: Colors.white, size: 20),
    ),
  );

  Widget _sceneFallbackB() => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(colors: [Color(0xFF1A237E), Color(0xFF00E5FF)]),
    ),
    child: const Center(
      child: Icon(Icons.location_city_rounded, color: Colors.white, size: 20),
    ),
  );
}

/// A caption preset rendered as a live sample in its own font, colours, stroke, glow and pill.
class CaptionPresetCard extends StatelessWidget {
  const CaptionPresetCard({
    super.key,
    required this.name,
    required this.style,
    required this.selected,
    required this.onTap,
  });
  final String name;
  final Map<String, dynamic> style;
  final bool selected;
  final VoidCallback onTap;

  static Color _hex(Object? v, Color d) {
    if (v is! String) return d;
    final h = v.replaceFirst('#', '');
    if (h.length != 6 && h.length != 8) return d;
    final n = int.tryParse(
      h.length == 6 ? 'FF$h' : h.substring(6) + h.substring(0, 6),
      radix: 16,
    );
    return n == null ? d : Color(n);
  }

  @override
  Widget build(BuildContext context) {
    final text = _hex(style['textColor'], Colors.white);
    final hi = _hex(style['highlightColor'], Color(0xFFFFE600));
    final bg = style['background'] is Map
        ? _hex((style['background'] as Map)['color'], Colors.black54)
        : null;
    final stroke = (style['strokeWidthPx'] as num? ?? 0) > 0;
    final shadows = [
      if (style['glow'] == true) Shadow(blurRadius: 10, color: hi),
      if (style['shadow'] == true || stroke)
        Shadow(
          blurRadius: stroke ? 1.5 : 4,
          color: _hex(style['strokeColor'], Colors.black),
        ),
    ];
    String up(String s) => style['uppercase'] == true ? s.toUpperCase() : s;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Caption style $name',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 112,
          margin: EdgeInsets.only(right: 8),
          padding: EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppTheme.background,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppTheme.primary : AppTheme.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(
                child: Center(
                  child: Container(
                    padding: bg == null
                        ? null
                        : EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: bg == null
                        ? null
                        : BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                    child: FittedBox(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: '${up('Go')} '),
                            TextSpan(
                              text: up('viral'),
                              style: TextStyle(color: hi),
                            ),
                          ],
                        ),
                        style: CaptionFonts.textStyle(
                          style,
                          fontSize: 18,
                          color: text,
                          shadows: shadows,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Library: browse music, sound effects, stock video and text templates ─────

class _LibrarySheet extends StatelessWidget {
  const _LibrarySheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 7,
    child: SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(icon: Icon(Icons.cloud_upload_rounded), text: 'Uploads'),
              Tab(icon: Icon(Icons.movie_rounded), text: 'Video'),
              Tab(icon: Icon(Icons.photo_rounded), text: 'Photos'),
              Tab(icon: Icon(Icons.music_note_rounded), text: 'Music'),
              Tab(icon: Icon(Icons.graphic_eq_rounded), text: 'Sound FX'),
              Tab(icon: Icon(Icons.title_rounded), text: 'Text'),
              Tab(icon: Icon(Icons.auto_fix_high_rounded), text: 'Effects'),
            ],
          ),
          SizedBox(height: 12),
          Expanded(
            child: TabBarView(
              children: [
                _UploadsTab(c: c, onEdit: onEdit),
                _BrollSheet(c: c, onEdit: onEdit),
                _PhotosTab(c: c, onEdit: onEdit),
                _MusicSheet(c: c, onEdit: onEdit),
                _SfxTab(c: c, onEdit: onEdit),
                _TextTemplatesTab(c: c, onEdit: onEdit),
                _EffectsTab(c: c, onEdit: onEdit),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _UploadsTab extends ConsumerStatefulWidget {
  const _UploadsTab({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  ConsumerState<_UploadsTab> createState() => _UploadsTabState();
}

class _UploadsTabState extends ConsumerState<_UploadsTab> {
  Future<void> _uploadVideo() async {
    final f = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (f == null || !mounted) return;
    _chooseVideoPlacement(f.path, f.name);
  }

  void _chooseVideoPlacement(String path, String name) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppTheme.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Insert Video Clip',
                style: Theme.of(ctx).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 4),
              Text(
                name,
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              SizedBox(height: 16),
              FilledButton.icon(
                icon: Icon(Icons.movie_rounded),
                label: Text('Add to Main Video Timeline'),
                onPressed: () async {
                  // Sheets close before completion; errors surface through global snackbar.
                  Navigator.pop(ctx);
                  _close(context);
                  try {
                    await widget.c.addVideoClip(path, label: name);
                  } catch (e) {
                    showGlobalError('This video could not be added: ${errorText(e)}');
                  }
                },
              ),
              SizedBox(height: 8),
              OutlinedButton.icon(
                icon: Icon(Icons.layers_rounded),
                label: Text('Add as B-roll Cutaway (Overlay)'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _close(context);
                  final source = widget.c.localOverlaySource(path, label: name);
                  widget.onEdit(
                    (ir) => TimelineOps.addBroll(
                      ir,
                      source,
                      startMs: widget.c.playheadMs,
                      durationMs: 3000,
                    ),
                    done: 'B-roll added',
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _uploadPhoto() async {
    final f = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2160,
      maxHeight: 2160,
    );
    if (f == null || !mounted) return;
    _close(context);
    final source = widget.c.localOverlaySource(f.path, label: f.name);
    widget.onEdit(
      (ir) => TimelineOps.addBroll(
        ir,
        source,
        startMs: widget.c.playheadMs,
        durationMs: 3000,
        image: true,
      ),
      done: 'Photo overlay added',
    );
  }

  Future<void> _uploadAudio() async {
    final files = await FilePicker.pickFiles(type: FileType.audio);
    final file = files.firstOrNull;
    final path = file?.path;
    if (file == null || path == null || !mounted) return;
    _chooseAudioPlacement(path, file.name);
  }

  void _chooseAudioPlacement(String path, String name) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppTheme.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Insert Audio File',
                style: Theme.of(ctx).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 4),
              Text(
                name,
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              SizedBox(height: 16),
              FilledButton.icon(
                icon: Icon(Icons.music_note_rounded),
                label: Text('Set as Background Music Track'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _close(context);
                  // The file stays on the phone: the timeline (and the AI Director) only see an asset reference.
                  final source = widget.c.localMediaSource(path, label: name);
                  widget.onEdit(
                    (ir) =>
                        TimelineOps.setMusic(ir, source: source, title: name),
                    done: 'Background music updated',
                  );
                },
              ),
              SizedBox(height: 8),
              OutlinedButton.icon(
                icon: Icon(Icons.graphic_eq_rounded),
                label: Text('Insert as Sound Effect (SFX)'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _close(context);
                  final source = widget.c.localMediaSource(path, label: name);
                  // No length = the whole file plays (it used to be cut to 2 s).
                  widget.onEdit(
                    (ir) => TimelineOps.addSfx(
                      ir,
                      credit: name,
                      source: source,
                      startMs: widget.c.playheadMs,
                    ),
                    done: 'Sound effect added',
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        _Title(
          'Upload & Import Assets',
          subtitle: 'Import media from your device storage into this video.',
        ),
        ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: AppTheme.border),
          ),
          leading: Container(
            padding: EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.primary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.video_call_rounded, color: AppTheme.primary),
          ),
          title: Text(
            'Import Video Clip',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text('Add to timeline or overlay as B-roll cutaway'),
          trailing: Icon(Icons.chevron_right_rounded),
          onTap: _uploadVideo,
        ),
        SizedBox(height: 10),
        ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: AppTheme.border),
          ),
          leading: Container(
            padding: EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.accentBlue.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              Icons.add_photo_alternate_rounded,
              color: AppTheme.accentBlue,
            ),
          ),
          title: Text(
            'Import Photo',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text('Add full-screen or Picture-in-Picture photo overlay'),
          trailing: Icon(Icons.chevron_right_rounded),
          onTap: _uploadPhoto,
        ),
        SizedBox(height: 10),
        ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: AppTheme.border),
          ),
          leading: Container(
            padding: EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.success.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.audio_file_rounded, color: AppTheme.success),
          ),
          title: Text(
            'Import Audio Track',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text('Add custom music soundtrack or sound effect'),
          trailing: Icon(Icons.chevron_right_rounded),
          onTap: _uploadAudio,
        ),
      ],
    );
  }
}

class _SfxTab extends ConsumerStatefulWidget {
  const _SfxTab({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  ConsumerState<_SfxTab> createState() => _SfxTabState();
}

class _SfxTabState extends ConsumerState<_SfxTab> {
  static const suggestions = [
    'whoosh',
    'pop',
    'click',
    'swoosh',
    'ding',
    'bass drop',
    'camera shutter',
    'notification',
  ];
  final _q = TextEditingController();
  List<StockAudioResult>? _results;
  Object? _error;
  bool _searching = false;
  String? _previewing;
  VideoPlayerController? _player;

  @override
  void dispose() {
    _q.dispose();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _search([String? query]) async {
    final q = (query ?? _q.text).trim();
    if (q.isEmpty) return;
    _q.text = q;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(aiDirectorServiceProvider)
          .searchStockAudio(q, type: 'sfx');
      if (mounted)
        setState(() => _results = res.where((r) => r.kind != 'music').toList());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _preview(StockAudioResult r) async {
    final same = _previewing == r.url;
    await _player?.dispose();
    _player = null;
    if (same) return setState(() => _previewing = null);
    final p = VideoPlayerController.networkUrl(Uri.parse(r.url));
    _player = p;
    setState(() => _previewing = r.url);
    try {
      await p.initialize();
      if (mounted && _player == p) await p.play();
    } catch (_) {
      if (mounted) {
        setState(() => _previewing = null);
        showError(context, 'This sound could not be played. Try another one.');
      }
    }
  }

  Future<void> _add(StockAudioResult r) async {
    try {
      await AssetCache.instance.ensure(r.url, kind: AssetKind.audio);
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (!mounted) return;
    if (r.attribution != null && r.attribution!.isNotEmpty)
      widget.c.mediaCredits[r.url] = r.attribution!;
    final ms = r.durationSec == null ? null : (r.durationSec! * 1000).round();
    _close(context);
    widget.onEdit(
      (ir) => TimelineOps.addSfx(
        ir,
        url: r.url,
        startMs: widget.c.playheadMs,
        durationMs: ms,
        credit: r.attribution,
      ),
      done: 'Sound effect added at ${timecode(widget.c.playheadMs)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return ListView(
      children: [
        _Title(
          'Sound effects',
          subtitle: 'Added at the playhead (${timecode(widget.c.playheadMs)}).',
        ),
        TextField(
          controller: _q,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration:
              fieldDecoration(
                'Search sounds',
                hint: 'whoosh, pop, applause…',
              ).copyWith(
                suffixIcon: IconButton(
                  tooltip: 'Search',
                  icon: Icon(Icons.search_rounded),
                  onPressed: _search,
                ),
              ),
        ),
        SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final sgg in suggestions)
              ActionChip(label: Text(sgg), onPressed: () => _search(sgg)),
          ],
        ),
        SizedBox(height: 12),
        if (_searching)
          SizedBox(
            height: 160,
            child: UniversalSkeleton(type: SkeletonType.activity),
          ),
        if (_error != null && !_searching)
          ErrorView(error: _error!, compact: true, onRetry: _search),
        if (!_searching && _error == null && results != null && results.isEmpty)
          EmptyView(
            icon: Icons.graphic_eq_rounded,
            title: 'No sounds found',
            message: 'Try a simpler word like "whoosh" or "click".',
            actionLabel: 'Search "whoosh"',
            onAction: () => _search('whoosh'),
          ),
        if (!_searching && results != null)
          for (final r in results)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: IconButton(
                tooltip: _previewing == r.url ? 'Stop' : 'Preview',
                icon: Icon(
                  _previewing == r.url
                      ? Icons.stop_rounded
                      : Icons.play_arrow_rounded,
                ),
                onPressed: () => _preview(r),
              ),
              title: Text(
                r.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (r.durationSec != null)
                    '${r.durationSec!.toStringAsFixed(1)} s',
                  r.provider,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AssetDownloadBadge(url: r.url),
                  TextButton(onPressed: () => _add(r), child: Text('Add')),
                ],
              ),
            ),
      ],
    );
  }
}

class _TextTemplatesTab extends ConsumerStatefulWidget {
  const _TextTemplatesTab({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  ConsumerState<_TextTemplatesTab> createState() => _TextTemplatesTabState();
}

class _TextTemplatesTabState extends ConsumerState<_TextTemplatesTab> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  BrandLook _brand() {
    final pid = widget.c.projectId;
    if (pid == null) return BrandLook.none;
    final v = ref.watch(brandVoiceProvider(pid)).valueOrNull;
    if (v == null) return BrandLook.none;
    return BrandLook(
      font: v.font,
      primaryColor: v.primaryColor,
      accentColor: v.accentColor,
    );
  }

  void _add(TextTemplate t, BrandLook brand) {
    final words = _text.text.trim().isEmpty ? t.sample : _text.text.trim();
    _close(context);
    widget.onEdit(
      (ir) => TimelineOps.addText(
        ir,
        words,
        startMs: widget.c.playheadMs,
        durationMs: t.defaultSeconds * 1000,
        positionY: t.positionY,
        style: t.style(brand),
      ),
      done: '${t.name} added. Tap it on the timeline to edit.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final brand = _brand();
    return ListView(
      children: [
        _Title(
          'Text templates',
          subtitle: brand.font == null
              ? 'Tap a style to add it at the playhead.'
              : 'Using your brand font ${brand.font}.',
        ),
        TextField(
          controller: _text,
          decoration: fieldDecoration(
            'Your text',
            hint: 'Leave empty to use the sample',
          ),
        ),
        SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.6,
          children: [
            for (final t in TextTemplate.all)
              Semantics(
                button: true,
                label: 'Add ${t.name} text',
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _add(t, brand),
                  child: Ink(
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.border),
                    ),
                    padding: EdgeInsets.all(10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Center(
                            child: _TemplateSample(template: t, brand: brand),
                          ),
                        ),
                        Text(
                          t.name,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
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

/// Small approximation of a template (the export uses the full style).
class _TemplateSample extends StatelessWidget {
  const _TemplateSample({required this.template, required this.brand});
  final TextTemplate template;
  final BrandLook brand;

  static Color _hex(Object? v, Color d) {
    if (v is! String) return d;
    final h = v.replaceFirst('#', '');
    if (h.length != 6 && h.length != 8) return d;
    final n = int.tryParse(
      h.length == 6 ? 'FF$h' : h.substring(6) + h.substring(0, 6),
      radix: 16,
    );
    return n == null ? d : Color(n);
  }

  @override
  Widget build(BuildContext context) {
    final st = template.style(brand);
    final bg = st['background'] is Map
        ? _hex((st['background'] as Map)['color'], Colors.black)
        : null;
    final text = st['uppercase'] == true
        ? template.sample.toUpperCase()
        : template.sample;
    return Container(
      padding: bg == null
          ? EdgeInsets.zero
          : EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: bg == null
          ? null
          : BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize:
              ((st['fontSizePx'] as num?) ?? 64).toDouble().clamp(40, 180) / 5,
          fontWeight:
              FontWeight.values[(((st['fontWeight'] as num?) ?? 700).toInt() ~/
                          100 -
                      1)
                  .clamp(0, 8)],
          color: _hex(st['textColor'], Colors.white),
          shadows: st['shadow'] == true ? [Shadow(blurRadius: 3)] : null,
        ),
      ),
    );
  }
}

class _PhotosTab extends ConsumerStatefulWidget {
  const _PhotosTab({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  ConsumerState<_PhotosTab> createState() => _PhotosTabState();
}

class _PhotosTabState extends ConsumerState<_PhotosTab> {
  final _q = TextEditingController();
  List<StockPhotoResult>? _results;
  Object? _error;
  bool _busy = false;
  double _seconds = 3;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(aiDirectorServiceProvider)
          .searchStockPhotos(
            q,
            orientation: widget.c.ir!.canvas.width < widget.c.ir!.canvas.height
                ? 'portrait'
                : 'landscape',
          );
      if (mounted) setState(() => _results = res);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(String url, String label, String? credit) async {
    try {
      await AssetCache.instance.ensure(url, kind: AssetKind.image);
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (!mounted) return;
    if (credit != null && credit.isNotEmpty)
      widget.c.mediaCredits[url] = credit;
    _close(context);
    widget.onEdit(
      (ir) => TimelineOps.addBroll(
        ir,
        {'kind': 'url', 'url': url, 'query': label},
        startMs: widget.c.playheadMs,
        durationMs: (_seconds * 1000).round(),
        image: true,
      ),
      done: 'Photo added. Tap it on the timeline to adjust.',
    );
  }

  Future<void> _fromGallery() async {
    final f = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2160,
      maxHeight: 2160,
    );
    if (f == null || !mounted) return;
    setState(() => _busy = true);
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    final url = await guarded(
      context,
      () => ref
          .read(socialApiProvider)
          .uploadFile(f.path, fileBytes: bytes, filename: f.name),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (url != null) _add(url, 'my photo', null);
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return ListView(
      children: [
        _Title(
          'Photos',
          subtitle:
              'Shown full-screen at the playhead (${timecode(widget.c.playheadMs)}).',
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _q,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration:
                    fieldDecoration(
                      'Search free photos',
                      hint: 'coffee beans, city at night…',
                    ).copyWith(
                      suffixIcon: IconButton(
                        tooltip: 'Search',
                        icon: Icon(Icons.search_rounded),
                        onPressed: _search,
                      ),
                    ),
              ),
            ),
            SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'From my gallery',
              onPressed: _busy ? null : _fromGallery,
              icon: Icon(Icons.add_photo_alternate_rounded),
            ),
          ],
        ),
        Row(
          children: [
            Text(
              'Show for ${_seconds.toStringAsFixed(1)} s',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Expanded(
              child: Slider(
                value: _seconds,
                min: 1,
                max: 8,
                divisions: 14,
                onChanged: (v) => setState(() => _seconds = v),
              ),
            ),
          ],
        ),
        if (_busy)
          SizedBox(
            height: 160,
            child: UniversalSkeleton(type: SkeletonType.activity, itemCount: 2),
          ),
        if (_error != null && !_busy)
          ErrorView(error: _error!, compact: true, onRetry: _search),
        if (!_busy && _error == null && results != null && results.isEmpty)
          EmptyView(
            icon: Icons.photo_rounded,
            title: 'No photos found',
            message: 'Try another word, or add one from your gallery.',
            actionLabel: 'From my gallery',
            onAction: _fromGallery,
          ),
        if (!_busy && results != null && results.isNotEmpty)
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: NeverScrollableScrollPhysics(),
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            childAspectRatio: 0.75,
            children: [
              for (final p in results)
                Semantics(
                  button: true,
                  label: 'Add photo ${p.title}',
                  child: InkWell(
                    onTap: () => _add(p.url, p.title, p.attribution),
                    borderRadius: BorderRadius.circular(8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.network(
                            p.thumbnailUrl,
                            cacheWidth: 360,
                            fit: BoxFit.cover,
                            loadingBuilder: (_, child, prog) => prog == null
                                ? child
                                : Container(color: AppTheme.surfaceElevated),
                            errorBuilder: (_, _, _) => Container(
                              color: AppTheme.surfaceElevated,
                              child: Icon(Icons.broken_image_rounded),
                            ),
                          ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: AssetDownloadBadge(url: p.url),
                          ),
                        ],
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

class _EffectsTab extends StatefulWidget {
  const _EffectsTab({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  State<_EffectsTab> createState() => _EffectsTabState();
}

class _EffectsTabState extends State<_EffectsTab> {
  double _intensity = 0.6;
  String _query = '';
  String _category = 'All';
  final _searchCtl = TextEditingController();

  static const _icons = {
    'flash': Icons.flash_on_rounded,
    'fade_black': Icons.brightness_3_rounded,
    'fade_white': Icons.brightness_7_rounded,
    'negative_flash': Icons.invert_colors_rounded,
    'shake': Icons.vibration_rounded,
    'zoom_pulse': Icons.center_focus_strong_rounded,
    'black_white': Icons.filter_b_and_w_rounded,
    'vignette': Icons.vignette_rounded,
    'rgb_split': Icons.blur_linear_rounded,
    'film_grain': Icons.grain_rounded,
    'glitch_slice': Icons.broken_image_rounded,
    'blur_in': Icons.blur_on_rounded,
    'circle_in': Icons.circle_outlined,
    'rainbow_tint': Icons.looks_rounded,
  };

  static const _categories = ['All', 'In & Out', 'Motion', 'Styles'];

  String _catOf(String key) => switch (key) {
        'flash' || 'fade_black' || 'fade_white' || 'negative_flash' || 'blur_in' || 'circle_in' => 'In & Out',
        'shake' || 'zoom_pulse' || 'glitch_slice' => 'Motion',
        _ => 'Styles',
      };

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = EditIrEffect.types.entries.where((e) {
      if (_category != 'All' && _catOf(e.key) != _category) return false;
      if (_query.isNotEmpty) {
        final q = _query.toLowerCase();
        return '${e.key} ${e.value.$1} ${e.value.$2}'.toLowerCase().contains(q);
      }
      return true;
    }).toList();
    final activeEffects = widget.c.ir?.effects ?? const <EditIrEffect>[];

    return ListView(
      children: [
        _Title(
          'Effects',
          subtitle: 'Added at playhead (${timecode(widget.c.playheadMs)}). Tap on timeline to adjust timing.',
        ),
        TextField(
          key: const Key('effects.search'),
          controller: _searchCtl,
          onChanged: (v) => setState(() => _query = v.trim()),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search effects…',
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final cat in _categories)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(cat),
                  visualDensity: VisualDensity.compact,
                  selected: _category == cat,
                  onSelected: (_) => setState(() => _category = cat),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              'Strength ${(_intensity * 100).round()}%',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Expanded(
              child: Slider(
                value: _intensity,
                min: 0.1,
                max: 1,
                divisions: 9,
                onChanged: (v) => setState(() => _intensity = v),
              ),
            ),
          ],
        ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: 0.92,
          ),
          itemCount: filtered.length,
          itemBuilder: (_, idx) {
            final e = filtered[idx];
            return InkWell(
              key: Key('effects.add.${e.key}'),
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                _close(context);
                widget.onEdit(
                  (ir) => TimelineOps.addEffect(
                    ir,
                    e.key,
                    startMs: widget.c.playheadMs,
                    intensity: _intensity,
                  ),
                  done: '${e.value.$1} added',
                );
              },
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(_icons[e.key] ?? Icons.auto_fix_high_rounded, color: AppTheme.primary, size: 26),
                    const SizedBox(height: 6),
                    Text(
                      e.value.$1,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${(e.value.$3 / 1000).toStringAsFixed(1)}s',
                      style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        if (activeEffects.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('On timeline (${activeEffects.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          for (final ef in activeEffects)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(_icons[ef.type] ?? Icons.auto_fix_high_rounded, size: 18, color: AppTheme.primary),
              title: Text(ef.label),
              subtitle: Text('${timecode(ef.startMs)} – ${timecode(ef.endMs)} · ${(ef.intensity * 100).round()}%'),
              trailing: IconButton(
                tooltip: 'Remove effect',
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                onPressed: () {
                  widget.onEdit(
                    (ir) => ir.copyWith(effects: [for (final x in ir.effects) if (x.id != ef.id) x]),
                    done: '${ef.label} removed',
                  );
                  setState(() {});
                },
              ),
            ),
        ],
      ],
    );
  }
}

/// Small badge on an online asset tile: cloud (not downloaded), progress ring (downloading), tick (on the phone).
class AssetDownloadBadge extends StatelessWidget {
  const AssetDownloadBadge({super.key, required this.url});
  final String url;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, double>>(
        valueListenable: AssetCache.instance.progress,
        builder: (context, progress, _) {
          final p = progress[url];
          final cached = p == null && AssetCache.instance.isCached(url);
          return Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              shape: BoxShape.circle,
            ),
            padding: EdgeInsets.all(5),
            child: p != null
                ? CircularProgressIndicator(
                    strokeWidth: 2.5,
                    value: p < 0 ? null : p,
                    color: Colors.white,
                  )
                : Icon(
                    cached ? Icons.check_rounded : Icons.download_rounded,
                    size: 16,
                    color: cached ? AppTheme.success : Colors.white,
                  ),
          );
        },
      );
}

class _SaveAdjustmentDialog extends StatefulWidget {
  const _SaveAdjustmentDialog();

  @override
  State<_SaveAdjustmentDialog> createState() => _SaveAdjustmentDialogState();
}

class _SaveAdjustmentDialogState extends State<_SaveAdjustmentDialog> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save adjustment'),
    content: TextField(
      controller: _ctl,
      autofocus: true,
      decoration: const InputDecoration(
        labelText: 'Preset name',
        hintText: 'e.g. Warm Indoor',
        border: OutlineInputBorder(),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.of(context).pop(_ctl.text.trim()), child: const Text('Save')),
    ],
  );
}

class _QuickActionSheet extends StatelessWidget {
  const _QuickActionSheet({
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onConfirm,
  });
  final String title, message, actionLabel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(message, style: TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
          const SizedBox(height: 16),
          FilledButton(onPressed: onConfirm, child: Text(actionLabel)),
        ],
      );
}

class _ReplaceClipSheet extends StatefulWidget {
  const _ReplaceClipSheet({required this.c, required this.index, required this.onEdit});
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<_ReplaceClipSheet> createState() => _ReplaceClipSheetState();
}

class _ReplaceClipSheetState extends State<_ReplaceClipSheet> {
  bool _busy = false;

  Future<void> _pickVideo() async {
    setState(() => _busy = true);
    try {
      final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      final clip = widget.c.ir!.clips[widget.index];
      final oldLen = clip.sourceEndMs - clip.sourceStartMs;
      final assetId = 'rep_${DateTime.now().millisecondsSinceEpoch}';
      final vp = VideoPlayerController.file(File(picked.path));
      int durMs = oldLen;
      int w = widget.c.ir!.canvas.width;
      int h = widget.c.ir!.canvas.height;
      try {
        await vp.initialize();
        durMs = vp.value.duration.inMilliseconds.clamp(300, 3600000);
        if (vp.value.size.width > 0 && vp.value.size.height > 0) {
          w = vp.value.size.width.round();
          h = vp.value.size.height.round();
        }
      } finally {
        await vp.dispose();
      }
      widget.c.sourcePaths[assetId] = picked.path;
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onEdit(
        (ir) => TimelineOps.replaceClipSource(ir, widget.index, assetId: assetId, durationMs: durMs, width: w, height: h),
        done: 'Clip replaced',
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Replace clip', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            'Pick a new video to swap into this slot while keeping your filters, speed, opacity, and timeline position.',
            style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('replace.pickVideo'),
            onPressed: _busy ? null : _pickVideo,
            icon: _busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.video_library_rounded, size: 18),
            label: Text(_busy ? 'Loading…' : 'Choose video from gallery'),
          ),
        ],
      );
}
