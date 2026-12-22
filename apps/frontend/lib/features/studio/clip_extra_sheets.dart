import 'package:flutter/material.dart';

import '../../core/native_engine/edit_ir.dart';
import '../../core/theme/app_theme.dart';
import 'studio_controller.dart';
import 'studio_tools.dart';
import 'timeline_ops.dart';

/// Clip Opacity (`0..100%`) sheet matching reference editor `05:30`.
class ClipOpacitySheet extends StatefulWidget {
  const ClipOpacitySheet({super.key, required this.c, required this.index, required this.onEdit});
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<ClipOpacitySheet> createState() => _ClipOpacitySheetState();
}

class _ClipOpacitySheetState extends State<ClipOpacitySheet> {
  late double _opacity = widget.c.ir!.clips[widget.index].opacity;
  bool _all = false;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text('Opacity', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text('${(_opacity * 100).round()}%', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primary)),
            ],
          ),
          Slider(
            key: const Key('opacity.slider'),
            value: _opacity.clamp(0.0, 1.0),
            min: 0,
            max: 1,
            divisions: 100,
            onChanged: (v) => setState(() => _opacity = v),
          ),
          if (widget.c.ir!.clips.length > 1)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Apply to all clips'),
              value: _all,
              onChanged: (v) => setState(() => _all = v),
            ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('opacity.apply'),
            onPressed: () {
              Navigator.of(context).pop();
              widget.onEdit(
                (ir) => TimelineOps.setClipOpacity(ir, _opacity, index: _all ? null : widget.index),
                done: 'Opacity set to ${(_opacity * 100).round()}%',
              );
            },
            child: const Text('Apply'),
          ),
        ],
      );
}

/// Slip source window inside a clip's fixed timeline duration (reference editor `00:15`).
class ClipSlipSheet extends StatefulWidget {
  const ClipSlipSheet({super.key, required this.c, required this.index, required this.onEdit});
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<ClipSlipSheet> createState() => _ClipSlipSheetState();
}

class _ClipSlipSheetState extends State<ClipSlipSheet> {
  late final EditIrClip _clip = widget.c.ir!.clips[widget.index];
  late final int _srcLen = _clip.sourceEndMs - _clip.sourceStartMs;
  late final int _fileLen = widget.c.ir!.sources
          .where((s) => s.assetId == _clip.assetId)
          .firstOrNull
          ?.durationMs ??
      _clip.sourceEndMs;
  late double _startMs = _clip.sourceStartMs.toDouble();

  @override
  Widget build(BuildContext context) {
    final maxStart = (_fileLen - _srcLen).clamp(0, _fileLen).toDouble();
    final canSlip = maxStart >= 100;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Slip source window', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          canSlip
              ? 'Moves which part of the recording plays without changing clip length on the timeline.'
              : 'No spare footage outside this clip range to slip into.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 12),
        if (canSlip) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('In: ${(_startMs / 1000).toStringAsFixed(2)}s'),
              Text('Out: ${((_startMs + _srcLen) / 1000).toStringAsFixed(2)}s'),
            ],
          ),
          Slider(
            key: const Key('slip.slider'),
            value: _startMs.clamp(0.0, maxStart),
            min: 0,
            max: maxStart,
            onChanged: (v) => setState(() => _startMs = v),
          ),
        ],
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('slip.apply'),
          onPressed: !canSlip
              ? () => Navigator.of(context).pop()
              : () {
                  final delta = (_startMs.round() - _clip.sourceStartMs);
                  Navigator.of(context).pop();
                  widget.onEdit(
                    (ir) => TimelineOps.slipClip(ir, widget.index, delta),
                    done: 'Clip window slipped',
                  );
                },
          child: Text(canSlip ? 'Apply Slip' : 'Close'),
        ),
      ],
    );
  }
}

/// Real DSP Audio FX preset sheet (`audioFx` on `EditIrClip` → `AudioFxProcessor` in Media3).
class ClipAudioFxSheet extends StatefulWidget {
  const ClipAudioFxSheet({super.key, required this.c, required this.index, required this.onEdit});
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<ClipAudioFxSheet> createState() => _ClipAudioFxSheetState();
}

class _ClipAudioFxSheetState extends State<ClipAudioFxSheet> {
  late String _fx = widget.c.ir!.clips[widget.index].audioFx;
  bool _all = false;

  static const _icons = <String, IconData>{
    'none': Icons.volume_up_rounded,
    'radio': Icons.radio_rounded,
    'telephone': Icons.call_rounded,
    'echo': Icons.graphic_eq_rounded,
    'deep': Icons.record_voice_over_rounded,
    'bright': Icons.auto_awesome_rounded,
    'hall': Icons.surround_sound_rounded,
  };

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Audio FX', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Processed directly on-device during export (zero cloud upload).', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in audioFxTypes.entries)
                ChoiceChip(
                  key: Key('audioFx.${e.key}'),
                  avatar: Icon(_icons[e.key] ?? Icons.graphic_eq_rounded, size: 16),
                  label: Text(e.value),
                  selected: _fx == e.key,
                  onSelected: (_) => setState(() => _fx = e.key),
                ),
            ],
          ),
          if (widget.c.ir!.clips.length > 1)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Apply to all clips'),
              value: _all,
              onChanged: (v) => setState(() => _all = v),
            ),
          const SizedBox(height: 10),
          FilledButton(
            key: const Key('audioFx.apply'),
            onPressed: () {
              Navigator.of(context).pop();
              widget.onEdit(
                (ir) => TimelineOps.setClipAudioFx(ir, _fx, index: _all ? null : widget.index),
                done: 'Audio FX set to ${audioFxTypes[_fx]}',
              );
            },
            child: const Text('Apply Audio FX'),
          ),
        ],
      );
}

/// Interactive numeric Transform sheet (`X`, `Y`, `Scale`, `Rotation`, `Mirror`, `Reset`) matching reference `05:25`.
class ClipTransformSheet extends StatefulWidget {
  const ClipTransformSheet({super.key, required this.c, required this.index, required this.onEdit});
  final StudioController c;
  final int index;
  final EditFn onEdit;

  @override
  State<ClipTransformSheet> createState() => _ClipTransformSheetState();
}

class _ClipTransformSheetState extends State<ClipTransformSheet> {
  late final EditIrClip _clip = widget.c.ir!.clips[widget.index];
  late double _zoom = _clip.crop == null ? 1.0 : (1.0 / _clip.crop!.width.clamp(0.25, 1.0)).clamp(1.0, 3.0);
  late double _panX = _clip.crop == null ? 0.5 : (_clip.crop!.x + _clip.crop!.width / 2).clamp(0.0, 1.0);
  late double _panY = _clip.crop == null ? 0.5 : (_clip.crop!.y + _clip.crop!.height / 2).clamp(0.0, 1.0);
  late int _rot = _clip.rotationDeg;
  late bool _flipH = _clip.flipH;

  @override
  Widget build(BuildContext context) {
    final w = (1.0 / _zoom).clamp(0.33, 1.0);
    final h = w;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('Transform', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const Spacer(),
            TextButton(
              onPressed: () => setState(() {
                _zoom = 1.0;
                _panX = 0.5;
                _panY = 0.5;
                _rot = 0;
                _flipH = false;
              }),
              child: const Text('Reset'),
            ),
          ],
        ),
        Text('Scale: ${(_zoom * 100).round()}% · X: ${(_panX * 100).round()} · Y: ${(_panY * 100).round()} · Rot: $_rot°',
            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary, fontFeatures: const [FontFeature.tabularFigures()])),
        const SizedBox(height: 8),
        Row(children: [
          const SizedBox(width: 56, child: Text('Scale', style: TextStyle(fontSize: 12))),
          Expanded(child: Slider(value: _zoom, min: 1.0, max: 3.0, onChanged: (v) => setState(() => _zoom = v))),
        ]),
        Row(children: [
          const SizedBox(width: 56, child: Text('X', style: TextStyle(fontSize: 12))),
          Expanded(child: Slider(value: _panX, min: 0.0, max: 1.0, onChanged: _zoom <= 1.01 ? null : (v) => setState(() => _panX = v))),
        ]),
        Row(children: [
          const SizedBox(width: 56, child: Text('Y', style: TextStyle(fontSize: 12))),
          Expanded(child: Slider(value: _panY, min: 0.0, max: 1.0, onChanged: _zoom <= 1.01 ? null : (v) => setState(() => _panY = v))),
        ]),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => setState(() => _rot = (_rot + 90) % 360),
                icon: const Icon(Icons.rotate_90_degrees_cw_rounded, size: 17),
                label: Text('Rotate $_rot°'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => setState(() => _flipH = !_flipH),
                icon: const Icon(Icons.flip_rounded, size: 17),
                label: Text(_flipH ? 'Mirrored' : 'Mirror'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton(
          key: const Key('transform.apply'),
          onPressed: () {
            final crop = _zoom <= 1.01
                ? null
                : EditIrCrop(
                    x: (_panX - w / 2).clamp(0.0, 1.0 - w),
                    y: (_panY - h / 2).clamp(0.0, 1.0 - h),
                    width: w,
                    height: h,
                  );
            Navigator.of(context).pop();
            widget.onEdit(
              (ir) {
                final cur = ir.clips[widget.index];
                final next = EditIrClip(
                  id: cur.id,
                  assetId: cur.assetId,
                  sourceStartMs: cur.sourceStartMs,
                  sourceEndMs: cur.sourceEndMs,
                  timelineStartMs: cur.timelineStartMs,
                  timelineEndMs: cur.timelineEndMs,
                  speed: cur.speed,
                  volumeDb: cur.volumeDb,
                  crop: crop,
                  filter: cur.filter,
                  transitionIn: cur.transitionIn,
                  rotationDeg: _rot,
                  flipH: _flipH,
                  audioFadeInMs: cur.audioFadeInMs,
                  audioFadeOutMs: cur.audioFadeOutMs,
                  voiceCleanup: cur.voiceCleanup,
                  process: cur.process,
                  cropKeyframes: cur.cropKeyframes,
                  audioLeadMs: cur.audioLeadMs,
                  audioLagMs: cur.audioLagMs,
                  opacity: cur.opacity,
                  audioFx: cur.audioFx,
                );
                return ir.copyWith(clips: [...ir.clips]..[widget.index] = next);
              },
              done: 'Transform updated',
            );
          },
          child: const Text('Apply Transform'),
        ),
      ],
    );
  }
}
