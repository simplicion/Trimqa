import 'dart:math' as math;

import '../../core/native_engine/edit_ir.dart';

/// Minimum fade on both sides of every clip-to-clip boundary so hard cuts do not click.
const double declickFadeMs = 10;

/// Clips shorter than this (timeline ms) get no de-click fade.
const double declickMinClipMs = 40;

/// Fade-in / fade-out (ms) of clip [index]'s own sound.
(double, double) clipPreviewFadesMs(MobileEditIr ir, int index) {
  if (index < 0 || index >= ir.clips.length) return (0, 0);
  final c = ir.clips[index];
  final next = index + 1 < ir.clips.length ? ir.clips[index + 1] : null;
  double half(EditIrTransition? t) =>
      t == null || t.type == 'CUT' ? 0 : t.durationMs / 2;
  var fadeIn = math.max(half(c.transitionIn), c.audioFadeInMs.toDouble());
  var fadeOut = math.max(half(next?.transitionIn), c.audioFadeOutMs.toDouble());
  final dur = (c.timelineEndMs - c.timelineStartMs).toDouble();
  final muted = c.volumeDb + ir.audio.originalVolumeDb <= -60;
  if (dur >= declickMinClipMs && !muted) {
    if (index > 0) fadeIn = math.max(fadeIn, declickFadeMs);
    if (next != null) fadeOut = math.max(fadeOut, declickFadeMs);
  }
  return (fadeIn, fadeOut);
}

/// Gain (0..1) of clip [index]'s own sound [relMs] into the clip.
double clipPreviewGainWithDeclick(MobileEditIr ir, int index, int relMs) {
  final c = ir.clips[index];
  if (c.volumeDb <= -60 || ir.audio.originalVolumeDb <= -60) return 0;
  final dur = (c.timelineEndMs - c.timelineStartMs).toDouble();
  final (fadeIn, fadeOut) = clipPreviewFadesMs(ir, index);
  double ramp(double t, double a, double b) =>
      b <= a ? (t >= a ? 1 : 0) : ((t - a) / (b - a)).clamp(0.0, 1.0);
  var g = math.pow(10, (c.volumeDb + ir.audio.originalVolumeDb) / 20).toDouble();
  if (fadeIn > 0) g *= ramp(relMs.toDouble(), 0, fadeIn);
  if (fadeOut > 0) g *= 1 - ramp(relMs.toDouble(), dur - fadeOut, dur);
  return g.clamp(0.0, 1.0);
}

/// Gain (0..1) at [timelineMs] across all clips on the timeline.
double timelineAudioGainAt(MobileEditIr ir, int timelineMs) {
  for (var i = 0; i < ir.clips.length; i++) {
    final c = ir.clips[i];
    if (timelineMs >= c.timelineStartMs && timelineMs <= c.timelineEndMs) {
      return clipPreviewGainWithDeclick(ir, i, timelineMs - c.timelineStartMs);
    }
  }
  return math.pow(10, ir.audio.originalVolumeDb / 20).toDouble().clamp(0.0, 1.0);
}
