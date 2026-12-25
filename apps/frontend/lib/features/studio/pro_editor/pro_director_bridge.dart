import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pro_video_editor/pro_video_editor.dart';

import '../../../core/media/asset_cache.dart';
import '../../../core/native_engine/edit_ir.dart';

/// Bridges AI Director's `MobileEditIr` + `proEngine` state directly to EVERY
/// native model and hardware pipeline of `hm21/pro_video_editor`.
class ProDirectorBridge {
  const ProDirectorBridge._();

  // ── 1. 21 GPU VideoEffects (with beat triggers, fades, shape masks, curves) ──
  static List<VideoEffect> extractEffects(
    MobileEditIr? ir, {
    List<int> beatsMs = const [],
    Duration totalDuration = Duration.zero,
  }) {
    if (ir == null) return const [];
    final out = <VideoEffect>[];
    final beatTriggers = [for (final b in beatsMs) Duration(milliseconds: b)];

    final proEffects = ((ir.proEngine?['effects'] as List?) ?? const []).whereType<Map>();
    for (final raw in proEffects) {
      final name = raw['effect']?.toString() ?? 'vignette';
      final intensity = ((raw['intensity'] as num?)?.toDouble() ?? 0.7).clamp(0.0, 1.0);
      final s = raw['startSec'] is num ? Duration(milliseconds: ((raw['startSec'] as num) * 1000).round()) : null;
      final e = raw['endSec'] is num ? Duration(milliseconds: ((raw['endSec'] as num) * 1000).round()) : null;
      final fi = raw['fadeInSec'] is num ? Duration(milliseconds: ((raw['fadeInSec'] as num) * 1000).round()) : Duration.zero;
      final fo = raw['fadeOutSec'] is num ? Duration(milliseconds: ((raw['fadeOutSec'] as num) * 1000).round()) : Duration.zero;
      final onBeats = raw['fireOnBeats'] == true && beatTriggers.isNotEmpty;
      final triggers = onBeats ? beatTriggers : const <Duration>[];
      final maskMap = raw['shapeMask'];
      final shapeMask = maskMap is Map ? _parseShapeMask(maskMap.cast<String, dynamic>()) : null;

      final fx = _mapNamedEffect(
        name,
        intensity: intensity,
        startTime: s,
        endTime: e ?? (s != null && totalDuration > s ? totalDuration : null),
        fadeIn: fi,
        fadeOut: fo,
        triggers: triggers,
        shapeMask: shapeMask,
      );
      if (fx != null) out.add(fx);
    }

    for (final e in ir.effects) {
      final s = Duration(milliseconds: e.startMs);
      final end = Duration(milliseconds: e.endMs);
      final mapped = switch (e.type) {
        'shake' => VideoEffect.shake(intensity: e.intensity, startTime: s, endTime: end),
        'zoom_pulse' => VideoEffect.zoomPulse(intensity: e.intensity, startTime: s, endTime: end),
        'flash' => VideoEffect.negativeFlash(intensity: e.intensity, startTime: s, endTime: end),
        'vignette' => VideoEffect.vignette(intensity: e.intensity, startTime: s, endTime: end),
        _ => null,
      };
      if (mapped != null) out.add(mapped);
    }
    return out;
  }

  static VideoEffect? _mapNamedEffect(
    String name, {
    required double intensity,
    Duration? startTime,
    Duration? endTime,
    Duration fadeIn = Duration.zero,
    Duration fadeOut = Duration.zero,
    List<Duration> triggers = const [],
    LayerShapeMask? shapeMask,
  }) {
    final type = VideoEffectType.values.where((v) => v.name == name).firstOrNull;
    if (type == null) return null;
    return VideoEffect(
      type: type,
      intensity: intensity,
      startTime: startTime,
      endTime: endTime,
      fadeIn: fadeIn,
      fadeOut: fadeOut,
      triggers: triggers,
      shapeMask: shapeMask,
    );
  }

  // ── 2. 20 GPU ClipTransitions ────────────────────────────────────────────────
  static ClipTransition? extractPrimaryTransition(MobileEditIr? ir) {
    final list = ((ir?.proEngine?['transitions'] as List?) ?? const []).whereType<Map>();
    final last = list.lastOrNull;
    if (last == null) return null;
    final rawType = last['transitionType']?.toString() ?? 'dissolve';
    final durMs = (((last['durationSec'] as num?)?.toDouble() ?? 0.5) * 1000).round().clamp(100, 3000);
    final duration = Duration(milliseconds: durMs);
    final type = ClipTransitionType.values.where((v) => v.name == rawType).firstOrNull ?? ClipTransitionType.dissolve;
    return ClipTransition(type: type, duration: duration);
  }

  // ── 3. Hardware ChromaKey (Green / Blue / White / AutoDetect / Custom) ───────
  static ChromaKey? extractChromaKey(MobileEditIr? ir) {
    final ck = ir?.proEngine?['chromaKey'];
    if (ck is! Map) return null;
    final preset = ck['preset']?.toString() ?? 'autoDetect';
    if (preset == 'off') return null;
    final bgColor = _parseHex(ck['backgroundHex']?.toString()) ?? const Color(0xFF000000);
    final sim = ((ck['similarity'] as num?)?.toDouble() ?? 0.35).clamp(0.01, 1.0);
    final sm = ((ck['smoothness'] as num?)?.toDouble() ?? 0.12).clamp(0.0, 1.0);
    final spill = ((ck['spill'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0);
    return switch (preset) {
      'green' || 'autoDetect' => ChromaKey.greenScreen(similarity: sim, smoothness: sm, spill: spill, backgroundColor: bgColor),
      'blue' => ChromaKey.blueScreen(similarity: sim, smoothness: sm, spill: spill, backgroundColor: bgColor),
      'white' => ChromaKey(color: const Color(0xFFF5F5F5), similarity: sim, smoothness: sm, spill: spill, backgroundColor: bgColor),
      _ => ChromaKey(
          color: _parseHex(ck['keyColorHex']?.toString()) ?? const Color(0xFF00FF00),
          similarity: sim,
          smoothness: sm,
          spill: spill,
          backgroundColor: bgColor,
        ),
    };
  }

  static Future<ChromaKey?> resolveChromaKey(MobileEditIr? ir, EditorVideo? video) async {
    final ck = ir?.proEngine?['chromaKey'];
    if (ck is! Map) return null;
    final preset = ck['preset']?.toString() ?? 'autoDetect';
    if (preset == 'off') return null;
    if (preset == 'autoDetect' && video != null) {
      final bgColor = _parseHex(ck['backgroundHex']?.toString()) ?? const Color(0xFF000000);
      try {
        return await ChromaKey.autoDetect(video, backgroundColor: bgColor);
      } catch (_) {}
    }
    return extractChromaKey(ir);
  }

  // ── 4. Speed, Speed Ramps, Reverse, Frame Blending, Optical Stabilization ────
  static ({
    double? playbackSpeed,
    VideoSpeedRamp? speedRamp,
    bool reverseVideo,
    bool frameBlending,
    double? stabilizationStrength,
  }) extractMotionConfig(MobileEditIr? ir, Duration clipDuration) {
    final m = ir?.proEngine?['motion'];
    double? speed = ir?.clips.firstOrNull?.speed;
    if (speed != null && (speed - 1.0).abs() < 0.01) speed = null;
    if (m is! Map) {
      return (playbackSpeed: speed, speedRamp: null, reverseVideo: false, frameBlending: false, stabilizationStrength: null);
    }
    if (m['playbackSpeed'] is num) {
      speed = (m['playbackSpeed'] as num).toDouble().clamp(0.1, 8.0);
    }
    VideoSpeedRamp? ramp;
    final preset = m['speedRampPreset']?.toString();
    if (preset != null && preset != 'none' && clipDuration > const Duration(seconds: 2)) {
      ramp = _buildSpeedRamp(preset);
      speed = null;
    }
    return (
      playbackSpeed: speed,
      speedRamp: ramp,
      reverseVideo: m['reverseVideo'] == true,
      frameBlending: m['frameBlending'] == true,
      stabilizationStrength: (m['stabilizationStrength'] as num?)?.toDouble(),
    );
  }

  static VideoSpeedRamp _buildSpeedRamp(String preset) {
    return switch (preset) {
      'hero' => const VideoSpeedRamp([
          VideoSpeedRampPoint(position: 0.0, speed: 1.4),
          VideoSpeedRampPoint(position: 0.25, speed: 0.4),
          VideoSpeedRampPoint(position: 0.75, speed: 0.4),
          VideoSpeedRampPoint(position: 1.0, speed: 1.5),
        ]),
      'bullet' => const VideoSpeedRamp([
          VideoSpeedRampPoint(position: 0.0, speed: 1.0),
          VideoSpeedRampPoint(position: 0.25, speed: 0.25),
          VideoSpeedRampPoint(position: 0.5, speed: 0.25),
          VideoSpeedRampPoint(position: 1.0, speed: 2.0),
        ]),
      'flash_in' => const VideoSpeedRamp([
          VideoSpeedRampPoint(position: 0.0, speed: 2.5),
          VideoSpeedRampPoint(position: 0.25, speed: 1.0),
          VideoSpeedRampPoint(position: 1.0, speed: 1.0),
        ]),
      'flash_out' => const VideoSpeedRamp([
          VideoSpeedRampPoint(position: 0.0, speed: 1.0),
          VideoSpeedRampPoint(position: 0.75, speed: 1.0),
          VideoSpeedRampPoint(position: 1.0, speed: 2.5),
        ]),
      _ => const VideoSpeedRamp([
          VideoSpeedRampPoint(position: 0.0, speed: 1.8),
          VideoSpeedRampPoint(position: 0.5, speed: 0.8),
          VideoSpeedRampPoint(position: 1.0, speed: 1.8),
        ]),
    };
  }

  // ── 5. Audio Equalizer, LUFS Ceiling & Multi-Track Mixing + AudioDucking ───
  static ({
    AudioEqualizer? equalizer,
    double? maxLoudnessLufs,
    bool autoDuck,
    double duckVolume,
    double musicSpeed,
  }) extractAudioMaster(MobileEditIr? ir) {
    final a = ir?.proEngine?['audioMaster'];
    if (a is! Map) {
      final hasDuck = ir?.audio.music.any((m) => m.duck?.enabled == true) == true;
      return (equalizer: null, maxLoudnessLufs: null, autoDuck: hasDuck, duckVolume: 0.25, musicSpeed: 1.0);
    }
    AudioEqualizer? eq;
    final preset = a['equalizerPreset']?.toString();
    if (preset == 'voice_clarity') {
      eq = const AudioEqualizer(bands: [
        AudioEqualizerBand(type: AudioEqualizerBandType.lowShelf, frequency: 110, gain: -4.0),
        AudioEqualizerBand(type: AudioEqualizerBandType.peak, frequency: 2800, gain: 4.5, q: 1.2),
      ]);
    } else if (preset == 'bass_boost') {
      eq = const AudioEqualizer(bands: [
        AudioEqualizerBand(type: AudioEqualizerBandType.lowShelf, frequency: 90, gain: 6.0),
      ]);
    } else if (preset == 'warm_podcast') {
      eq = const AudioEqualizer(bands: [
        AudioEqualizerBand(type: AudioEqualizerBandType.lowShelf, frequency: 140, gain: 3.5),
        AudioEqualizerBand(type: AudioEqualizerBandType.peak, frequency: 4200, gain: -2.0, q: 1.0),
      ]);
    } else if (preset == 'bright_crisp') {
      eq = const AudioEqualizer(bands: [
        AudioEqualizerBand(type: AudioEqualizerBandType.highShelf, frequency: 6000, gain: 4.0),
      ]);
    }
    return (
      equalizer: eq,
      maxLoudnessLufs: (a['maxLoudnessLufs'] as num?)?.toDouble(),
      autoDuck: a['autoDuckUnderVoice'] == true || ir?.audio.music.any((m) => m.duck?.enabled == true) == true,
      duckVolume: ((a['duckMinVolume'] as num?)?.toDouble() ?? 0.25).clamp(0.05, 1.0),
      musicSpeed: ((a['musicPlaybackSpeed'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0),
    );
  }

  /// Resolves IR music/sfx/voiceover entries into `VideoAudioTrack`s with fades, EQ & optional `AudioDucking`.
  static Future<List<VideoAudioTrack>> buildAudioTracks(
    MobileEditIr? ir, {
    required String mainVideoPath,
    required Map<String, String> sourcePaths,
    required Duration videoDuration,
  }) async {
    if (ir == null) return const [];
    final audioCfg = extractAudioMaster(ir);
    final tracks = <VideoAudioTrack>[];

    Future<String?> resolveAudioSource(Map<String, dynamic> src, String kind) async {
      final localId = src['assetId']?.toString();
      if (localId != null && sourcePaths.containsKey(localId)) {
        return sourcePaths[localId];
      }
      final url = src['url']?.toString();
      if (url != null && url.startsWith('http')) {
        try {
          return await AssetCache.instance.ensure(url, kind: AssetKind.audio);
        } catch (_) {}
      }
      return null;
    }

    AudioVolumeCurve? duckCurve;
    if (audioCfg.autoDuck && File(mainVideoPath).existsSync()) {
      try {
        duckCurve = await AudioDucking(volume: audioCfg.duckVolume).analyze(
          [VideoAudioTrack(path: mainVideoPath, startTime: Duration.zero, endTime: videoDuration)],
          videoDuration: videoDuration,
        );
      } catch (_) {}
    }

    for (final m in ir.audio.music) {
      final p = await resolveAudioSource(m.source, 'music');
      if (p == null) continue;
      final vol = math.pow(10, m.volumeDb / 20).toDouble().clamp(0.0, 2.0);
      tracks.add(VideoAudioTrack(
        path: p,
        volume: vol,
        playbackSpeed: audioCfg.musicSpeed,
        loop: true,
        startTime: Duration(milliseconds: m.timelineStartMs),
        endTime: Duration(milliseconds: m.timelineEndMs),
        fadeInDuration: Duration(milliseconds: m.fadeInMs),
        fadeOutDuration: Duration(milliseconds: m.fadeOutMs),
        volumeCurve: duckCurve,
      ));
    }

    for (final s in ir.audio.sfx) {
      final p = await resolveAudioSource(s.source, 'sfx');
      if (p == null) continue;
      final vol = math.pow(10, s.volumeDb / 20).toDouble().clamp(0.0, 2.0);
      tracks.add(VideoAudioTrack(
        path: p,
        volume: vol,
        startTime: Duration(milliseconds: s.timelineStartMs),
        endTime: s.durationMs != null ? Duration(milliseconds: s.timelineStartMs + s.durationMs!) : null,
      ));
    }
    return tracks;
  }

  // ── 6. Layer FX: AudioVisualizer, Censor (Blur/Pixelate), Frosted Glass ──────
  /// Builds `ImageLayer`s from `ir.proEngine['layerFx']` for preview and `VideoRenderData.imageLayers`.
  static Future<List<ImageLayer>> extractLayerFxLayers(
    MobileEditIr? ir, {
    required Size canvasSize,
    String? audioSourcePath,
    Duration videoDuration = Duration.zero,
  }) async {
    final list = ((ir?.proEngine?['layerFx'] as List?) ?? const []).whereType<Map>();
    if (list.isEmpty) return const [];
    final out = <ImageLayer>[];

    AudioLevelEnvelope? envelope;
    final hasViz = list.any((e) => e['kind'] == 'audioVisualizer');
    if (hasViz && audioSourcePath != null && File(audioSourcePath).existsSync() && videoDuration > Duration.zero) {
      try {
        envelope = await AudioLevelEnvelope.ofTracks(
          [VideoAudioTrack(path: audioSourcePath, startTime: Duration.zero, endTime: videoDuration)],
          videoDuration: videoDuration,
          levelsPerSecond: 30,
        );
      } catch (_) {}
    }

    for (final raw in list) {
      final kind = raw['kind']?.toString() ?? 'audioVisualizer';
      final x = ((raw['x'] as num?)?.toDouble() ?? 0.5).clamp(0.05, 0.95);
      final y = ((raw['y'] as num?)?.toDouble() ?? 0.78).clamp(0.05, 0.95);
      final wFrac = ((raw['width'] as num?)?.toDouble() ?? 0.76).clamp(0.08, 1.0);
      final hFrac = ((raw['height'] as num?)?.toDouble() ?? 0.14).clamp(0.05, 1.0);
      final boxW = (canvasSize.width * wFrac).roundToDouble();
      final boxH = (canvasSize.height * hFrac).roundToDouble();
      final offset = Offset(
        (canvasSize.width * x - boxW / 2).clamp(0.0, canvasSize.width - boxW),
        (canvasSize.height * y - boxH / 2).clamp(0.0, canvasSize.height - boxH),
      );
      final startTime = raw['startSec'] is num ? Duration(milliseconds: ((raw['startSec'] as num) * 1000).round()) : null;
      final endTime = raw['endSec'] is num ? Duration(milliseconds: ((raw['endSec'] as num) * 1000).round()) : null;
      final intensity = ((raw['intensity'] as num?)?.toDouble() ?? 0.7).clamp(0.0, 1.0);
      final blendMode = LayerBlendMode.fromName(raw['blendMode']);
      final shape = raw['shape'] is String ? _parseShapeMask({'shape': raw['shape']}) : null;

      if (kind == 'audioVisualizer') {
        final vizStyle = switch (raw['visualizerStyle']?.toString()) {
          'mirroredBars' => AudioVisualizerStyle.mirroredBars,
          'wave' => AudioVisualizerStyle.wave,
          'circularBars' => AudioVisualizerStyle.circle,
          'equalizerBlocks' => AudioVisualizerStyle.blocks,
          'blob' => AudioVisualizerStyle.blob,
          _ => AudioVisualizerStyle.bars,
        };
        const bands = 24;
        final levels = _buildVisualizerBands(envelope, videoDuration, bands: bands, fps: 30);
        out.add(ImageLayer.audioVisualizer(
          visualizer: LayerAudioVisualizer(
            style: vizStyle,
            bandCount: bands,
            levels: levels,
            framesPerSecond: 30,
            color: _parseHex(raw['colorHex']?.toString()) ?? Colors.white,
          ),
          offset: offset,
          size: Size(boxW, boxH),
          startTime: startTime,
          endTime: endTime,
          blendMode: blendMode,
        ));
      } else if (kind == 'censor') {
        final maskPng = await _renderSolidMaskPng(Size(boxW, boxH), radius: math.min(boxW, boxH) * 0.16);
        final censor = raw['censorMode']?.toString() == 'pixelate'
            ? LayerCensor.pixelate(blockSize: (12 + intensity * 36).roundToDouble())
            : LayerCensor.blur(sigma: 10 + intensity * 34);
        out.add(ImageLayer(
          image: EditorLayerImage.memory(maskPng),
          offset: offset,
          size: Size(boxW, boxH),
          censor: censor,
          startTime: startTime,
          endTime: endTime,
          shapeMask: shape,
        ));
      } else if (kind == 'glass') {
        final glassMap = await _renderGlassMapPng(Size(boxW, boxH), bevel: 8);
        out.add(ImageLayer(
          image: EditorLayerImage.memory(glassMap),
          offset: offset,
          size: Size(boxW, boxH),
          glass: LayerGlass(
            refraction: -10 - intensity * 14,
            bevel: 8,
            blur: 1.5 + intensity * 4,
            dispersion: 0.25,
          ),
          startTime: startTime,
          endTime: endTime,
          shapeMask: shape,
        ));
      }
    }
    return out;
  }

  static Float32List _buildVisualizerBands(
    AudioLevelEnvelope? envelope,
    Duration videoDuration, {
    required int bands,
    required int fps,
  }) {
    final frames = math.max(30, (videoDuration.inMilliseconds * fps / 1000).ceil().clamp(30, 9000));
    final out = Float32List(frames * bands);
    for (var f = 0; f < frames; f++) {
      final t = Duration(milliseconds: (f * 1000 / fps).round());
      final env = envelope != null ? envelope.levelAt(t).clamp(0.08, 1.0) : (0.35 + 0.35 * math.sin(f * 0.35).abs());
      for (var b = 0; b < bands; b++) {
        final harmonic = 0.55 + 0.45 * math.sin((b + 1) * 0.7 + f * 0.28).abs();
        out[f * bands + b] = (env * harmonic).clamp(0.05, 1.0).toDouble();
      }
    }
    return out;
  }

  static Future<Uint8List> _renderSolidMaskPng(Size size, {double radius = 24}) async {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec, Offset.zero & size);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    final img = await rec.endRecording().toImage(size.width.round().clamp(8, 2048), size.height.round().clamp(8, 2048));
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return bd!.buffer.asUint8List();
  }

  static Future<Uint8List> _renderGlassMapPng(Size size, {double bevel = 8}) async {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec, Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF000000));
    final inner = Rect.fromLTWH(bevel, bevel, math.max(8, size.width - bevel * 2), math.max(8, size.height - bevel * 2));
    canvas.drawRRect(
      RRect.fromRectAndRadius(inner, const Radius.circular(24)),
      Paint()..color = const Color(0xFFFF8800),
    );
    final img = await rec.endRecording().toImage(size.width.round().clamp(16, 2048), size.height.round().clamp(16, 2048));
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return bd!.buffer.asUint8List();
  }

  // ── 7. Multi-Track Spatial VideoComposition (PiP / Split / Greenscreen Overlay) ──
  /// Builds `VideoComposition` when `ir.proEngine['composition']` or secondary video B-roll exists,
  /// enabling native Picture-in-Picture, split screens, and chroma-key over video backdrop.
  static VideoComposition? buildComposition({
    required MobileEditIr? ir,
    required EditorVideo primaryVideo,
    required Size canvasSize,
    required Map<String, String> sourcePaths,
    double? playbackSpeed,
    VideoSpeedRamp? speedRamp,
    bool reverseVideo = false,
    bool frameBlending = false,
    ClipTransition? transition,
    AudioEqualizer? equalizer,
    VideoStabilization? stabilization,
    ChromaKey? chromaKey,
  }) {
    final compList = ((ir?.proEngine?['composition'] as List?) ?? const []).whereType<Map>().toList();
    if (compList.isEmpty) return null;

    final baseLayer = VideoLayer(
      clips: [
        VideoSegment(
          video: primaryVideo,
          equalizer: equalizer,
          playbackSpeed: playbackSpeed,
          speedRamp: speedRamp,
          reverseVideo: reverseVideo,
          frameBlending: frameBlending,
          transition: transition,
          stabilization: stabilization,
        ),
      ],
    );

    final layers = <VideoLayer>[baseLayer];
    for (final raw in compList) {
      final preset = raw['layoutPreset']?.toString() ?? 'pip';
      final assetId = raw['assetId']?.toString();
      final overlayPath = (assetId != null && sourcePaths.containsKey(assetId))
          ? sourcePaths[assetId]!
          : null;
      final segVideo = overlayPath != null ? EditorVideo.file(overlayPath) : primaryVideo;
      final wFrac = ((raw['width'] as num?)?.toDouble() ?? (preset == 'pip' ? 0.34 : 1.0)).clamp(0.1, 1.0);
      final hFrac = ((raw['height'] as num?)?.toDouble() ?? (preset == 'splitTopBottom' ? 0.5 : (preset == 'pip' ? 0.34 : 1.0))).clamp(0.1, 1.0);
      final xFrac = ((raw['x'] as num?)?.toDouble() ?? (preset == 'pip' ? 0.62 : 0.0)).clamp(0.0, 0.95);
      final yFrac = ((raw['y'] as num?)?.toDouble() ?? (preset == 'splitTopBottom' ? 0.5 : (preset == 'pip' ? 0.05 : 0.0))).clamp(0.0, 0.95);
      final opacity = ((raw['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0);
      final blend = LayerBlendMode.fromName(raw['blendMode']);
      final fit = raw['fit']?.toString() == 'contain' ? SegmentFit.contain : SegmentFit.cover;
      final shapeMask = raw['shape'] is String ? _parseShapeMask({'shape': raw['shape']}) : null;

      layers.add(VideoLayer(
        clips: [VideoSegment(video: segVideo)],
        opacity: opacity,
        blendMode: blend,
        shapeMask: shapeMask,
        chromaKey: preset == 'greenscreenOverlay' ? (chromaKey ?? const ChromaKey.greenScreen()) : null,
        transform: SegmentTransform(
          offset: Offset(canvasSize.width * xFrac, canvasSize.height * yFrac),
          size: Size(canvasSize.width * wFrac, canvasSize.height * hFrac),
          fit: fit,
        ),
      ));
    }
    return VideoComposition(canvasSize: canvasSize, layers: layers);
  }

  // ── 8. Export Presets & Helpers ──────────────────────────────────────────────
  static ({
    VideoQualityPreset? qualityPreset,
    int? bitrateBps,
    int? maxFps,
    int? constantFps,
    bool toneMapHdr,
    bool optimizeForNetwork,
  }) extractExportSettings(MobileEditIr? ir) {
    final ec = ir?.proEngine?['exportConfig'];
    if (ec is! Map) {
      return (
        qualityPreset: null,
        bitrateBps: null,
        maxFps: null,
        constantFps: null,
        toneMapHdr: false,
        optimizeForNetwork: true,
      );
    }
    final mbps = (ec['bitrateMbps'] as num?)?.toDouble();
    return (
      qualityPreset: extractQualityPreset(ir),
      bitrateBps: mbps != null ? (mbps * 1000000).round().clamp(500000, 80000000) : null,
      maxFps: (ec['maxFrameRate'] as num?)?.round(),
      constantFps: (ec['constantFrameRate'] as num?)?.round(),
      toneMapHdr: ec['toneMapHdrToSdr'] == true,
      optimizeForNetwork: ec['optimizeForStreaming'] != false,
    );
  }

  static VideoQualityPreset? extractQualityPreset(MobileEditIr? ir) {
    final p = ir?.proEngine?['exportConfig']?['qualityPreset']?.toString();
    return switch (p) {
      'p4k' => VideoQualityPreset.k4,
      'p1440' => VideoQualityPreset.p1080High,
      'p1080' => VideoQualityPreset.p1080,
      'p720' => VideoQualityPreset.p720,
      'p480' => VideoQualityPreset.p480,
      _ => null,
    };
  }

  static LayerShapeMask _parseShapeMask(Map<String, dynamic> map) {
    final shape = switch (map['shape']?.toString()) {
      'roundedRect' || 'rectangle' => LayerShapeMaskShape.rectangle,
      'heart' => LayerShapeMaskShape.heart,
      'star' => LayerShapeMaskShape.star,
      'triangle' => LayerShapeMaskShape.triangle,
      'diamond' => LayerShapeMaskShape.diamond,
      'hexagon' => LayerShapeMaskShape.hexagon,
      'speechBubble' => LayerShapeMaskShape.speechBubble,
      _ => LayerShapeMaskShape.ellipse,
    };
    return LayerShapeMask(
      shape: shape,
      invert: map['inverted'] == true,
      feather: ((map['softness'] as num?)?.toDouble() ?? 0.05).clamp(0.0, 1.0),
      cornerRadius: shape == LayerShapeMaskShape.rectangle ? 0.16 : 0.0,
    );
  }

  static Color? _parseHex(String? hex) {
    if (hex == null || !hex.startsWith('#')) return null;
    final clean = hex.replaceFirst('#', '');
    if (clean.length == 6) {
      final v = int.tryParse('FF$clean', radix: 16);
      return v == null ? null : Color(v);
    }
    return null;
  }
}
