import 'dart:math' as math;

import '../../../core/native_engine/media_engine_service.dart';
import '../../../core/network/audio_transcription_service.dart';
import '../../director/ai_director_service.dart';

/// Pure timeline operations synchronized with `pro_video_editor`'s multi-clip
/// segment architecture: Split, Duplicate, Delete, Cut Silence, Speed, Volume,
/// Fade In/Out, Mirror, Crop, Rotation, Opacity, Adjust/Filter, and Extract Audio.
class ProClipsSync {
  ProClipsSync._();

  static EditIrClip _copyClip(
    EditIrClip c, {
    String? id,
    int? sourceStartMs,
    int? sourceEndMs,
    int? timelineStartMs,
    int? timelineEndMs,
    double? speed,
    double? volumeDb,
    EditIrCrop? crop,
    bool clearCrop = false,
    EditIrFilter? filter,
    bool clearFilter = false,
    int? rotationDeg,
    bool? flipH,
    int? audioFadeInMs,
    int? audioFadeOutMs,
    double? opacity,
    String? audioFx,
    bool? voiceCleanup,
  }) =>
      EditIrClip(
        id: id ?? c.id,
        assetId: c.assetId,
        sourceStartMs: sourceStartMs ?? c.sourceStartMs,
        sourceEndMs: sourceEndMs ?? c.sourceEndMs,
        timelineStartMs: timelineStartMs ?? c.timelineStartMs,
        timelineEndMs: timelineEndMs ?? c.timelineEndMs,
        speed: speed ?? c.speed,
        volumeDb: volumeDb ?? c.volumeDb,
        crop: clearCrop ? null : (crop ?? c.crop),
        filter: clearFilter ? null : (filter ?? c.filter),
        transitionIn: c.transitionIn,
        rotationDeg: rotationDeg ?? c.rotationDeg,
        flipH: flipH ?? c.flipH,
        audioFadeInMs: audioFadeInMs ?? c.audioFadeInMs,
        audioFadeOutMs: audioFadeOutMs ?? c.audioFadeOutMs,
        voiceCleanup: voiceCleanup ?? c.voiceCleanup,
        process: c.process,
        cropKeyframes: clearCrop ? const [] : c.cropKeyframes,
        audioLeadMs: c.audioLeadMs,
        audioLagMs: c.audioLagMs,
        opacity: opacity ?? c.opacity,
        audioFx: audioFx ?? c.audioFx,
      );

  static MobileEditIr _repackTimeline(MobileEditIr ir, List<EditIrClip> raw) {
    if (raw.isEmpty) {
      throw MediaEngineException('INVALID_EDIT', 'At least one clip is required.');
    }
    var cursor = 0;
    final packed = <EditIrClip>[];
    for (final c in raw) {
      final srcDur = math.max(100, c.sourceEndMs - c.sourceStartMs);
      final tlDur = math.max(100, (srcDur / c.speed).round());
      packed.add(_copyClip(
        c,
        timelineStartMs: cursor,
        timelineEndMs: cursor + tlDur,
      ));
      cursor += tlDur;
    }
    return ir.copyWith(clips: packed, durationMs: cursor);
  }

  /// Splits the clip under [timelineMs] into two contiguous clips.
  static MobileEditIr splitClipAtMs(MobileEditIr ir, int timelineMs) {
    final idx = ir.clips.indexWhere(
      (c) => timelineMs > c.timelineStartMs + 150 && timelineMs < c.timelineEndMs - 150,
    );
    if (idx < 0) {
      throw MediaEngineException('INVALID_EDIT', 'Move the playhead inside a clip (away from edges) to split.');
    }
    final c = ir.clips[idx];
    final relSourceOffset = ((timelineMs - c.timelineStartMs) * c.speed).round();
    final splitSrc = (c.sourceStartMs + relSourceOffset).clamp(c.sourceStartMs + 100, c.sourceEndMs - 100);
    final part1 = _copyClip(c, sourceEndMs: splitSrc, audioFadeOutMs: 0);
    final part2 = _copyClip(
      c,
      id: '${c.id}_2_${DateTime.now().millisecondsSinceEpoch % 10000}',
      sourceStartMs: splitSrc,
      audioFadeInMs: 0,
    );
    final next = [...ir.clips]
      ..removeAt(idx)
      ..insertAll(idx, [part1, part2]);
    return _repackTimeline(ir, next);
  }

  /// Duplicates clip [index] directly after itself.
  static MobileEditIr duplicateClipAt(MobileEditIr ir, int index) {
    if (index < 0 || index >= ir.clips.length) {
      throw MediaEngineException('INVALID_EDIT', 'No clip selected.');
    }
    final c = ir.clips[index];
    final copy = _copyClip(
      c,
      id: '${c.id}_copy_${DateTime.now().millisecondsSinceEpoch % 10000}',
    );
    final next = [...ir.clips]..insert(index + 1, copy);
    return _repackTimeline(ir, next);
  }

  /// Deletes clip [index] and ripples remaining clips.
  static MobileEditIr deleteClipAt(MobileEditIr ir, int index) {
    if (ir.clips.length <= 1) {
      throw MediaEngineException('INVALID_EDIT', 'Cannot delete the only clip on the timeline.');
    }
    if (index < 0 || index >= ir.clips.length) return ir;
    final removed = ir.clips[index];
    final removedDur = removed.timelineEndMs - removed.timelineStartMs;
    final next = [...ir.clips]..removeAt(index);
    final shiftedCaptions = <EditIrCaption>[];
    for (final cap in ir.captions) {
      if (cap.endMs <= removed.timelineStartMs) {
        shiftedCaptions.add(cap);
      } else if (cap.startMs >= removed.timelineEndMs) {
        shiftedCaptions.add(_shiftCaption(cap, -removedDur));
      } else if (cap.kind == 'title') {
        shiftedCaptions.add(cap);
      }
    }
    return _repackTimeline(ir.copyWith(captions: shiftedCaptions), next);
  }

  /// Preview summary of detected pauses suitable for 1-tap Cut Silence.
  static ({int cutCount, int savedMs, List<({int startMs, int endMs})> timelineRanges}) planSilenceCuts(
    MobileEditIr ir, {
    List<SilenceRange>? silences,
    List<TranscriptWord>? words,
    int minGapMs = 450,
    int breathPadMs = 90,
  }) {
    final ranges = <({int startMs, int endMs})>[];
    if (words != null && words.length >= 2) {
      for (var i = 1; i < words.length; i++) {
        final gap = words[i].startMs - words[i - 1].endMs;
        if (gap >= minGapMs) {
          final s = words[i - 1].endMs + breathPadMs;
          final e = words[i].startMs - breathPadMs;
          if (e - s >= 120) ranges.add((startMs: s, endMs: e));
        }
      }
    }
    if (ranges.isEmpty && silences != null) {
      for (final sil in silences) {
        if (sil.endMs - sil.startMs >= minGapMs) {
          final s = sil.startMs + breathPadMs;
          final e = sil.endMs - breathPadMs;
          if (e - s >= 120) ranges.add((startMs: s, endMs: e));
        }
      }
    }
    var saved = 0;
    for (final r in ranges) {
      saved += r.endMs - r.startMs;
    }
    return (cutCount: ranges.length, savedMs: saved, timelineRanges: ranges);
  }

  /// Ripple-cuts dead air intervals and shifts word/caption timings cleanly.
  static MobileEditIr cutSilences(
    MobileEditIr ir,
    List<({int startMs, int endMs})> rawCuts,
  ) {
    if (rawCuts.isEmpty) return ir;
    final cuts = [...rawCuts]..sort((a, b) => a.startMs.compareTo(b.startMs));
    final nextClips = <EditIrClip>[];
    for (final c in ir.clips) {
      var cursorTl = c.timelineStartMs;
      var cursorSrc = c.sourceStartMs;
      for (final cut in cuts) {
        if (cut.endMs <= cursorTl || cut.startMs >= c.timelineEndMs) continue;
        final cutStart = cut.startMs.clamp(cursorTl, c.timelineEndMs);
        final cutEnd = cut.endMs.clamp(cursorTl, c.timelineEndMs);
        if (cutStart > cursorTl + 120) {
          final srcEnd = (cursorSrc + ((cutStart - cursorTl) * c.speed).round())
              .clamp(cursorSrc + 80, c.sourceEndMs);
          nextClips.add(_copyClip(
            c,
            id: '${c.id}_s${nextClips.length + 1}',
            sourceStartMs: cursorSrc,
            sourceEndMs: srcEnd,
          ));
        }
        cursorSrc = (cursorSrc + ((cutEnd - cursorTl) * c.speed).round())
            .clamp(c.sourceStartMs, c.sourceEndMs);
        cursorTl = cutEnd;
      }
      if (c.timelineEndMs - cursorTl > 120 && c.sourceEndMs - cursorSrc > 80) {
        nextClips.add(_copyClip(
          c,
          id: '${c.id}_s${nextClips.length + 1}',
          sourceStartMs: cursorSrc,
          sourceEndMs: c.sourceEndMs,
        ));
      }
    }
    if (nextClips.isEmpty) return ir;

    int mapTime(int t) {
      var removed = 0;
      for (final cut in cuts) {
        if (t <= cut.startMs) break;
        if (t >= cut.endMs) {
          removed += cut.endMs - cut.startMs;
        } else {
          removed += t - cut.startMs;
          break;
        }
      }
      return math.max(0, t - removed);
    }

    final mappedCaptions = [
      for (final cap in ir.captions)
        EditIrCaption(
          id: cap.id,
          kind: cap.kind,
          startMs: mapTime(cap.startMs),
          endMs: math.max(mapTime(cap.startMs) + 120, mapTime(cap.endMs)),
          text: cap.text,
          words: [
            for (final w in cap.words)
              EditIrWord(
                text: w.text,
                startMs: mapTime(w.startMs),
                endMs: math.max(mapTime(w.startMs) + 50, mapTime(w.endMs)),
              ),
          ],
          style: cap.style,
          language: cap.language,
        ),
    ];

    return _repackTimeline(ir.copyWith(captions: mappedCaptions), nextClips);
  }

  static MobileEditIr setClipSpeed(MobileEditIr ir, int index, double speed) {
    final s = speed.clamp(0.25, 4.0);
    return _updateSingleClip(ir, index, (c) => _copyClip(c, speed: s), repack: true);
  }

  static MobileEditIr setClipVolume(MobileEditIr ir, int index, double volumeDb) {
    final v = volumeDb.clamp(-60.0, 12.0);
    return _updateSingleClip(ir, index, (c) => _copyClip(c, volumeDb: v));
  }

  static MobileEditIr setClipAudioFades(
    MobileEditIr ir,
    int index, {
    required int fadeInMs,
    required int fadeOutMs,
  }) {
    final c = ir.clips[index];
    final half = math.max(0, (c.timelineEndMs - c.timelineStartMs) ~/ 2);
    return _updateSingleClip(
      ir,
      index,
      (cur) => _copyClip(
        cur,
        audioFadeInMs: fadeInMs.clamp(0, half),
        audioFadeOutMs: fadeOutMs.clamp(0, half),
      ),
    );
  }

  static MobileEditIr toggleClipMirror(MobileEditIr ir, int index) =>
      _updateSingleClip(ir, index, (c) => _copyClip(c, flipH: !c.flipH));

  static MobileEditIr rotateClip90(MobileEditIr ir, int index) =>
      _updateSingleClip(ir, index, (c) => _copyClip(c, rotationDeg: (c.rotationDeg + 90) % 360));

  static MobileEditIr setClipCrop(MobileEditIr ir, EditIrCrop? crop, {int? index}) =>
      _updateClips(ir, index, (c) => _copyClip(c, crop: crop, clearCrop: crop == null));

  static MobileEditIr setClipOpacity(MobileEditIr ir, double opacity, {int? index}) {
    final o = opacity.clamp(0.0, 1.0);
    return _updateClips(ir, index, (c) => _copyClip(c, opacity: o));
  }

  static MobileEditIr setClipFilter(MobileEditIr ir, EditIrFilter? filter, {int? index}) =>
      _updateClips(
        ir,
        index,
        (c) => _copyClip(
          c,
          filter: filter,
          clearFilter: filter == null || filter.isNeutral,
        ),
      );

  /// Detaches clip [index]'s sound to the voiceover track and mutes the source clip.
  static MobileEditIr extractClipAudio(MobileEditIr ir, int index, {String? extractedAssetId}) {
    if (index < 0 || index >= ir.clips.length) return ir;
    final c = ir.clips[index];
    final voId = 'extracted_${c.id}_${DateTime.now().millisecondsSinceEpoch}';
    final muted = _copyClip(c, volumeDb: -60.0, audioFx: 'none', voiceCleanup: false);
    final extracted = EditIrVoiceover(
      id: voId,
      assetId: extractedAssetId ?? c.assetId,
      timelineStartMs: c.timelineStartMs,
      durationMs: c.timelineEndMs - c.timelineStartMs,
      sourceStartMs: c.sourceStartMs,
      volumeDb: c.volumeDb,
      fadeInMs: c.audioFadeInMs,
      fadeOutMs: c.audioFadeOutMs,
    );
    return ir.copyWith(
      clips: [...ir.clips]..[index] = muted,
      audio: EditIrAudio(
        originalVolumeDb: ir.audio.originalVolumeDb,
        music: ir.audio.music,
        sfx: ir.audio.sfx,
        voiceovers: [...ir.audio.voiceovers, extracted],
        speechRangesMs: ir.audio.speechRangesMs,
      ),
    );
  }

  /// Adds an image/video overlay layer at timeline coordinates.
  static MobileEditIr addOverlay(
    MobileEditIr ir, {
    required Map<String, dynamic> source,
    required String mediaType,
    required int startMs,
    required int durationMs,
    String layout = 'pip',
    String fit = 'cover',
    double x = 0.65,
    double y = 0.14,
    double scale = 0.34,
    double opacity = 1.0,
    String? shape,
    String? greenScreen,
  }) {
    final s = startMs.clamp(0, math.max(0, ir.durationMs - 200)).toInt();
    final e = (s + math.max(500, durationMs)).clamp(s + 200, ir.durationMs).toInt();
    final isCutaway = layout == 'fullscreen';
    final ov = EditIrOverlay(
      id: 'ov_${DateTime.now().millisecondsSinceEpoch}',
      source: {
        ...source,
        'layout': layout,
      },
      mediaType: mediaType,
      timelineStartMs: s,
      timelineEndMs: e,
      fit: fit,
      opacity: opacity.clamp(0.05, 1.0),
      layer: isCutaway
          ? EditIrLayer(mode: 'cutaway', x: 0.5, y: 0.5, scale: 1.0)
          : EditIrLayer(mode: 'overlay', x: x.clamp(0.0, 1.0), y: y.clamp(0.0, 1.0), scale: scale.clamp(0.15, 1.0)),
      mask: shape == 'circle'
          ? EditIrMask.circle
          : (shape == 'rounded' ? EditIrMask.rounded : null),
      chromaKey: greenScreen == 'green'
          ? EditIrChromaKey.green
          : (greenScreen == 'blue' ? EditIrChromaKey.blue : null),
    );
    return ir.copyWith(overlays: [...ir.overlays, ov]);
  }

  static MobileEditIr addVoiceover(
    MobileEditIr ir, {
    required String assetId,
    required int atMs,
    required int durationMs,
    double volumeDb = 0,
    int fadeInMs = 80,
    int fadeOutMs = 120,
  }) {
    final start = atMs.clamp(0, math.max(0, ir.durationMs - 100)).toInt();
    final dur = math.max(250, durationMs);
    final vo = EditIrVoiceover(
      id: 'vo_${DateTime.now().millisecondsSinceEpoch}',
      assetId: assetId,
      timelineStartMs: start,
      durationMs: dur,
      volumeDb: volumeDb.clamp(-60.0, 12.0),
      fadeInMs: fadeInMs,
      fadeOutMs: fadeOutMs,
    );
    return ir.copyWith(
      audio: EditIrAudio(
        originalVolumeDb: ir.audio.originalVolumeDb,
        music: ir.audio.music,
        sfx: ir.audio.sfx,
        voiceovers: [...ir.audio.voiceovers, vo],
        speechRangesMs: ir.audio.speechRangesMs,
      ),
    );
  }

  static MobileEditIr addSfx(
    MobileEditIr ir, {
    required Map<String, dynamic> source,
    required int startMs,
    int? durationMs,
    double volumeDb = -6,
    String? credit,
  }) {
    final sfx = EditIrSfx(
      id: 'sfx_${DateTime.now().millisecondsSinceEpoch}',
      timelineStartMs: startMs.clamp(0, math.max(0, ir.durationMs - 100)).toInt(),
      source: source,
      durationMs: durationMs ?? 1200,
      volumeDb: volumeDb.clamp(-40.0, 12.0),
      credit: credit,
    );
    return ir.copyWith(
      audio: EditIrAudio(
        originalVolumeDb: ir.audio.originalVolumeDb,
        music: ir.audio.music,
        sfx: [...ir.audio.sfx, sfx],
        voiceovers: ir.audio.voiceovers,
        speechRangesMs: ir.audio.speechRangesMs,
      ),
    );
  }

  static MobileEditIr _updateSingleClip(
    MobileEditIr ir,
    int index,
    EditIrClip Function(EditIrClip c) fn, {
    bool repack = false,
  }) {
    if (index < 0 || index >= ir.clips.length) return ir;
    final list = [...ir.clips]..[index] = fn(ir.clips[index]);
    return repack ? _repackTimeline(ir, list) : ir.copyWith(clips: list);
  }

  static MobileEditIr _updateClips(
    MobileEditIr ir,
    int? index,
    EditIrClip Function(EditIrClip c) fn,
  ) {
    final list = [
      for (var i = 0; i < ir.clips.length; i++)
        if (index == null || i == index) fn(ir.clips[i]) else ir.clips[i],
    ];
    return ir.copyWith(clips: list);
  }

  /// Maps a playback position in the primary source video ([sourceMs]) to the
  /// compacted timeline position across contiguous clips, or clamps to the
  /// closest clip boundary when inside an excised gap.
  static int timelineMsForSource(MobileEditIr ir, int sourceMs, {String? assetId}) {
    final targetAsset = assetId ?? ir.clips.firstOrNull?.assetId;
    for (final c in ir.clips) {
      if (targetAsset != null && c.assetId != targetAsset) continue;
      if (sourceMs >= c.sourceStartMs && sourceMs <= c.sourceEndMs) {
        final offset = ((sourceMs - c.sourceStartMs) / c.speed).round();
        return (c.timelineStartMs + offset).clamp(c.timelineStartMs, c.timelineEndMs);
      }
    }
    return sourceMs.clamp(0, ir.durationMs);
  }

  /// Returns the clip covering [sourceMs] on the active asset, or null if inside an excised cut.
  static EditIrClip? clipAtSourceMs(MobileEditIr ir, int sourceMs, {String? assetId}) {
    final targetAsset = assetId ?? ir.clips.firstOrNull?.assetId;
    for (final c in ir.clips) {
      if (targetAsset != null && c.assetId != targetAsset) continue;
      if (sourceMs >= c.sourceStartMs && sourceMs <= c.sourceEndMs) return c;
    }
    return null;
  }

  /// If [sourceMs] has reached or entered a cut gap (or end of the kept clips),
  /// returns the next valid `sourceStartMs` to jump to, or `-1` to wrap back to
  /// the first clip's start. Returns `null` when playback is cleanly inside a kept clip.
  static int? nextSourceJumpMs(MobileEditIr ir, int sourceMs, {String? assetId}) {
    final targetAsset = assetId ?? ir.clips.firstOrNull?.assetId;
    final matching = [
      for (final c in ir.clips)
        if (targetAsset == null || c.assetId == targetAsset) c,
    ];
    if (matching.isEmpty) return null;
    for (final c in matching) {
      if (sourceMs >= c.sourceStartMs && sourceMs < c.sourceEndMs - 40) {
        return null;
      }
    }
    final nextAfter = matching.where((c) => c.sourceStartMs > sourceMs).firstOrNull;
    if (nextAfter != null) return nextAfter.sourceStartMs;
    return -1;
  }

  static EditIrCaption _shiftCaption(EditIrCaption c, int deltaMs) => EditIrCaption(
        id: c.id,
        kind: c.kind,
        startMs: math.max(0, c.startMs + deltaMs),
        endMs: math.max(120, c.endMs + deltaMs),
        text: c.text,
        words: [
          for (final w in c.words)
            EditIrWord(
              text: w.text,
              startMs: math.max(0, w.startMs + deltaMs),
              endMs: math.max(50, w.endMs + deltaMs),
            ),
        ],
        style: c.style,
        language: c.language,
      );
}
