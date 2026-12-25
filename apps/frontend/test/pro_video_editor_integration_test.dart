import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pro_video_editor/pro_video_editor.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_director_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  MobileEditIr sampleIr({Map<String, dynamic>? proEngine}) => MobileEditIr(
        projectId: 'p1',
        canvas: EditIrCanvas(aspect: '9:16', width: 1080, height: 1920, fps: 30),
        durationMs: 12000,
        clips: [
          EditIrClip(
            id: 'c1',
            assetId: 'primary',
            sourceStartMs: 0,
            sourceEndMs: 12000,
            timelineStartMs: 0,
            timelineEndMs: 12000,
          ),
        ],
        proEngine: proEngine,
      );

  group('ProDirectorBridge maps AI Director proEngine tools to ProVideoEditor models', () {
    test('maps named GPU effects with time spans, fades, and beat triggers', () {
      final ir = sampleIr(
        proEngine: {
          'effects': [
            {
              'effect': 'glitch',
              'intensity': 0.8,
              'startSec': 1.0,
              'endSec': 4.0,
              'fireOnBeats': true,
            },
            {
              'effect': 'vhs',
              'intensity': 0.5,
              'fadeInSec': 0.5,
              'fadeOutSec': 0.5,
            },
          ],
        },
      );
      final effects = ProDirectorBridge.extractEffects(
        ir,
        beatsMs: const [1200, 2400, 3600],
        totalDuration: const Duration(seconds: 12),
      );
      expect(effects.length, 2);
      expect(effects[0].intensity, closeTo(0.8, 0.001));
      expect(effects[0].triggers.length, 3);
      expect(effects[1].fadeIn, const Duration(milliseconds: 500));
    });

    test('maps primary GPU clip transition', () {
      final ir = sampleIr(
        proEngine: {
          'transitions': [
            {'transitionType': 'whipPan', 'durationSec': 0.45},
          ],
        },
      );
      final tr = ProDirectorBridge.extractPrimaryTransition(ir);
      expect(tr, isNotNull);
      expect(tr!.type, ClipTransitionType.whipPan);
      expect(tr.duration, const Duration(milliseconds: 450));
    });

    test('maps chroma key presets cleanly', () {
      final green = ProDirectorBridge.extractChromaKey(
        sampleIr(proEngine: {'chromaKey': {'preset': 'green', 'backgroundHex': '#101010'}}),
      );
      expect(green, isNotNull);

      final off = ProDirectorBridge.extractChromaKey(
        sampleIr(proEngine: {'chromaKey': {'preset': 'off'}}),
      );
      expect(off, isNull);
    });

    test('maps speed ramp & reverse motion without violating VideoSegment invariants', () {
      final ir = sampleIr(
        proEngine: {
          'motion': {
            'speedRampPreset': 'hero',
            'reverseVideo': false,
            'frameBlending': true,
            'stabilizationStrength': 0.7,
          },
        },
      );
      final m = ProDirectorBridge.extractMotionConfig(ir, const Duration(seconds: 12));
      expect(m.speedRamp, isNotNull);
      expect(m.playbackSpeed, isNull, reason: 'VideoSegment forbids playbackSpeed + speedRamp together');
      expect(m.frameBlending, isTrue);
      expect(m.stabilizationStrength, closeTo(0.7, 0.001));
    });

    test('maps multi-band audio EQ, LUFS target, auto-ducking & export config', () {
      final ir = sampleIr(
        proEngine: {
          'audioMaster': {
            'equalizerPreset': 'voice_clarity',
            'maxLoudnessLufs': -14.0,
            'autoDuckUnderVoice': true,
          },
          'exportConfig': {
            'qualityPreset': 'p4k',
            'bitrateMbps': 24,
            'maxFrameRate': 60,
            'toneMapHdrToSdr': true,
          },
        },
      );
      final audio = ProDirectorBridge.extractAudioMaster(ir);
      expect(audio.equalizer, isNotNull);
      expect(audio.equalizer!.bands.length, 2);
      expect(audio.maxLoudnessLufs, -14.0);
      expect(audio.autoDuck, isTrue);
      final exp = ProDirectorBridge.extractExportSettings(ir);
      expect(exp.qualityPreset, VideoQualityPreset.k4);
      expect(exp.bitrateBps, 24000000);
      expect(exp.maxFps, 60);
      expect(exp.toneMapHdr, isTrue);
    });

    test('builds ImageLayers for audioVisualizer, blur censor & frosted glass', () async {
      final ir = sampleIr(
        proEngine: {
          'layerFx': [
            {
              'kind': 'audioVisualizer',
              'visualizerStyle': 'bars',
              'x': 0.5,
              'y': 0.8,
              'width': 0.7,
              'height': 0.12,
              'colorHex': '#EA580C',
            },
            {
              'kind': 'censor',
              'censorMode': 'pixelate',
              'x': 0.5,
              'y': 0.45,
              'width': 0.3,
              'height': 0.2,
              'intensity': 0.8,
            },
            {
              'kind': 'glass',
              'x': 0.5,
              'y': 0.7,
              'width': 0.8,
              'height': 0.18,
              'intensity': 0.6,
            },
          ],
        },
      );
      final layers = await ProDirectorBridge.extractLayerFxLayers(
        ir,
        canvasSize: const Size(1080, 1920),
        videoDuration: const Duration(seconds: 6),
      );
      expect(layers.length, 3);
      expect(layers[0].audioVisualizer?.style, AudioVisualizerStyle.bars);
      expect(layers[1].censor?.type, LayerCensorType.pixelate);
      expect(layers[2].glass, isNotNull);
    });

    test('builds multi-layer VideoComposition for PiP / split / greenscreen overlays', () {
      final ir = sampleIr(
        proEngine: {
          'composition': [
            {
              'layoutPreset': 'pip',
              'x': 0.62,
              'y': 0.06,
              'width': 0.32,
              'height': 0.32,
              'shape': 'roundedRect',
            },
          ],
        },
      );
      final comp = ProDirectorBridge.buildComposition(
        ir: ir,
        primaryVideo: EditorVideo.file('/tmp/main.mp4'),
        canvasSize: const Size(1080, 1920),
        sourcePaths: const {'primary': '/tmp/main.mp4'},
      );
      expect(comp, isNotNull);
      expect(comp!.layers.length, 2);
      expect(comp.layers[1].shapeMask?.shape, LayerShapeMaskShape.rectangle);
    });
  });
}
