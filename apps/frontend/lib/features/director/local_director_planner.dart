import 'dart:math' as math;

import '../../core/ai/agent_skill_packs.g.dart';
import '../../core/ai/ai_inference_router.dart';
import '../../core/native_engine/edit_ir.dart';
import '../../core/native_engine/pro_templates_catalog.dart';
import '../../core/network/audio_transcription_service.dart';
import '../studio/pro_editor/edit_templates.dart';
import 'ai_director_service.dart';

/// Plans AI Director edits via 180 Cloud AI using a scoped subset of operations
/// and compiles directly onto [MobileEditIr].
class LocalDirectorPlanner {
  LocalDirectorPlanner(this._router);

  final AiInferenceRouter _router;

  static const Map<String, Object?> _directorPlanSchema = {
    'type': 'object',
    'properties': {
      'reply': {'type': 'string'},
      'summary': {'type': 'string'},
      'operations': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'type': {
              'type': 'string',
              'enum': [
                'removeSilences',
                'autoCaptions',
                'styleCaption',
                'addZoom',
                'addText',
                'addScene2D',
                'applyProTemplate',
                'applyEditTemplate',
                'addSfx',
                'changeSpeed',
                'applyFilter',
                'adjustVolume',
                'setClipOpacity',
                'fadeClipAudio',
                'rotateClip',
                'detachAudio',
                'trimClip',
                'proEffect',
                'proTransition',
                'proChromaKey',
                'proMotionAndSpeed',
                'proAudioMaster',
                'proLayerFx',
                'proComposition',
                'proUtility',
                'proExportConfig',
              ],
            },
            'scene': {'type': 'object'},
            'templateId': {'type': 'string'},
            'hookText': {'type': 'string'},
            'title': {'type': 'string'},
            'hook': {'type': 'string'},
            'metricValue': {'type': 'string'},
            'sfxType': {'type': 'string'},
            'startSec': {'type': 'number'},
            'endSec': {'type': 'number'},
            'durationSec': {'type': 'number'},
            'scale': {'type': 'number'},
            'text': {'type': 'string'},
            'preset': {'type': 'string'},
            'speed': {'type': 'number'},
            'volumeDb': {'type': 'number'},
            'opacity': {'type': 'number'},
            'brightness': {'type': 'number'},
            'contrast': {'type': 'number'},
            'saturation': {'type': 'number'},
            'exposure': {'type': 'number'},
            'highlights': {'type': 'number'},
            'shadows': {'type': 'number'},
            'whites': {'type': 'number'},
            'blacks': {'type': 'number'},
            'clarity': {'type': 'number'},
            'vibrance': {'type': 'number'},
            'temperature': {'type': 'number'},
            'tint': {'type': 'number'},
            'sharpen': {'type': 'number'},
            'vignette': {'type': 'number'},
            'fade': {'type': 'number'},
            'noiseReduction': {'type': 'number'},
            'flipH': {'type': 'boolean'},
            'rotationDeg': {'type': 'number'},
            'fadeInSec': {'type': 'number'},
            'fadeOutSec': {'type': 'number'},
            'clipId': {'type': 'string'},
            'startTrimSec': {'type': 'number'},
            'endTrimSec': {'type': 'number'},
            'effect': {'type': 'string'},
            'intensity': {'type': 'number'},
            'fireOnBeats': {'type': 'boolean'},
            'transitionType': {'type': 'string'},
            'direction': {'type': 'string'},
            'playbackSpeed': {'type': 'number'},
            'speedRampPreset': {'type': 'string'},
            'reverseVideo': {'type': 'boolean'},
            'frameBlending': {'type': 'boolean'},
            'stabilizationStrength': {'type': 'number'},
            'equalizerPreset': {'type': 'string'},
            'maxLoudnessLufs': {'type': 'number'},
            'autoDuckUnderVoice': {'type': 'boolean'},
            'kind': {'type': 'string'},
            'visualizerStyle': {'type': 'string'},
            'censorMode': {'type': 'string'},
            'shape': {'type': 'string'},
            'blendMode': {'type': 'string'},
            'colorHex': {'type': 'string'},
            'x': {'type': 'number'},
            'y': {'type': 'number'},
            'width': {'type': 'number'},
            'height': {'type': 'number'},
            'layoutPreset': {'type': 'string'},
            'action': {'type': 'string'},
            'splitAtSec': {'type': 'number'},
            'qualityPreset': {'type': 'string'},
            'bitrateMbps': {'type': 'number'},
            'toneMapHdrToSdr': {'type': 'boolean'},
            'reason': {'type': 'string'},
          },
          'required': ['type'],
        },
      },
    },
    'required': ['reply', 'summary', 'operations'],
  };

  Future<DirectorResponse> plan({
    required String prompt,
    required List<DirectorTurn> history,
    required MediaAnalysis media,
    required MobileEditIr currentIr,
  }) async {
    final scopedOps = _scopeOperationsForPrompt(prompt);
    final transcriptSnippet = media.words
        .take(60)
        .map((w) => '${(w.startMs / 1000).toStringAsFixed(1)}s:${w.text}')
        .join(' ');
    final silencesSnippet = (media.silences ?? const [])
        .take(15)
        .map((s) =>
            '${(s.startMs / 1000).toStringAsFixed(1)}-${(s.endMs / 1000).toStringAsFixed(1)}s')
        .join(', ');
    final recentHistory = _buildChunkedHistory(history, prompt);

    final skillBlock = AgentSkillPacks.buildPromptBlock(
      format: 'director',
      maxSkills: 4,
    );
    final systemPrompt = '''
You are the Trimqa AI Video Director.
Do NOT use emojis anywhere in your reply or titles.
$skillBlock
Plan clean, creator-ready video edits using ONLY the allowed operations below:
${scopedOps.join(', ')}

Operation rules:
- removeSilences: removes silent gaps detected in the clip.
- autoCaptions: generates timed captions from the clip transcript; optional preset (SPOTLIGHT_WORD, CLEAN_MINIMAL, IMPACT_BOLD).
- styleCaption: updates caption preset (SPOTLIGHT_WORD, CLEAN_MINIMAL, IMPACT_BOLD).
- addZoom: punch-in zoom; requires startSec (>=0), durationSec (>0.3), scale (1.08..1.6).
- addText: title overlay; requires text, startSec (>=0), durationSec (>0.5).
- changeSpeed: clip playback speed (0.5..2.0).
- applyFilter: preset (NORMAL, CINEMATIC, WARM, COOL, BW, VIVID) plus optional brightness, contrast, saturation, exposure, highlights, shadows, whites, blacks, clarity, vibrance, temperature, tint, sharpen, vignette, fade, noiseReduction.
- setClipOpacity: opacity (0..1), clipId ('all' or clip id).
- rotateClip: rotationDeg (0/90/180/270), flipH (true/false to mirror), clipId.
- fadeClipAudio: fadeInSec, fadeOutSec, clipId.
- detachAudio: clipId (extracts clip audio onto standalone audio track and mutes video clip).
- adjustVolume: volumeDb (-24..6).
- trimClip: startTrimSec (>=0), endTrimSec (>=0).
- applyProTemplate: applies any minimalist Pro 2D template (templateId e.g. obsidian_minimal, warm_cream_editorial, swiss_mono_print, notion_linen, apple_keynote_clean, stripe_slate_precision, saas_demo_split, kinetic_diagram_flow), with optional title, hook, metricValue.
- applyEditTemplate: applies 1-tap Pro Edit Recipe (templateId in [clean_founder, fast_viral, podcast_gold, minimal_white_orange, cinematic_film]), optional hookText.
- addScene2D: free-hand 2D motion scene JSON (`scene`: {id, startMs, endMs, backdrop:{mode,primaryColor,accentColor}, videoSlot:{layout:fullscreen|split_bottom|split_top,splitRatio}, nodes:[{id,type:card|rect|circle|ring|arc|svgPath|line|arrow|text|typewriter|counter|barChart|lineChart|checklist|waveform|pillBadge,x,y,width,height,fill,stroke,text,pathData,fromValue,toValue,items,points,rows,enter:easeOutCubic|easeOutBack|spring}]}). You have FULL creative freedom to compose arbitrary diagrams, charts, custom vector pathData, split panels, and counters!
- addSfx: procedural sound cue at startSec; sfxType in [pop, click, whoosh, snap, chime].
- proEffect: GPU shader effect (effect in [glitch, rgbSplit, vhs, tvStatic, oldFilm, pixelate, pixelPulse, strobe, negativeFlash, vignette, blockGlitch, filmGrain, signalInterference, crt, shake, zoomPulse, mirror, kaleidoscope, splitScreen, wave, glow], intensity 0..1, optional startSec/endSec, fireOnBeats).
- proTransition: GPU transition (transitionType in [dissolve, fadeToBlack, fadeToWhite, slide, push, wipe, zoomIn, zoomOut, spin, whipPan, blur, glitch, flash, iris, stretch, lightLeak, clockWipe, diagonalWipe, flip, cube], durationSec).
- proChromaKey: green/blue/autoDetect/custom/off background removal.
- proMotionAndSpeed: speedRampPreset (montage, hero, bullet, flash_in, flash_out), playbackSpeed, reverseVideo, frameBlending, stabilizationStrength.
- proAudioMaster: equalizerPreset (flat, voice_clarity, bass_boost, warm_podcast, bright_crisp), maxLoudnessLufs, autoDuckUnderVoice.
- proLayerFx: layer FX (kind in [audioVisualizer, censor, glass, shapeMask, blendMode], visualizerStyle in [bars, mirroredBars, wave, circularBars, equalizerBlocks, blob], censorMode in [blur, pixelate], x/y/width/height/intensity/colorHex).
- proComposition: multi-layer PiP/split/greenscreenOverlay (layoutPreset in [pip, splitTopBottom, splitLeftRight, greenscreenOverlay, custom], x, y, width, height, blendMode).
- proUtility: action in [findLoopPoint, splitAtTimestamp, extractAudio, trackObject], splitAtSec.
- proExportConfig: qualityPreset (p4k, p1440, p1080, p720, p480), bitrateMbps, toneMapHdrToSdr.

Return ONLY valid JSON: {"reply":"...","summary":"...","operations":[...]}.
If the user is asking a question without requesting an edit, return operations: [].
''';

    final userPrompt = '''
Creator request: "$prompt"
Timeline: ${(currentIr.durationMs / 1000).toStringAsFixed(1)}s (${currentIr.canvas.aspect}), ${currentIr.clips.length} clip(s), ${currentIr.captions.length} caption(s), ${currentIr.zooms.length} zoom(s).
${silencesSnippet.isNotEmpty ? 'Silences: $silencesSnippet' : 'Silences: none detected'}
${transcriptSnippet.isNotEmpty ? 'Transcript sample: $transcriptSnippet' : 'Transcript: none'}
${recentHistory.isNotEmpty ? 'Recent turns:\n$recentHistory' : ''}
''';

    final routed = await _router.complete(
      task: 'director2d',
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
      jsonSchema: _directorPlanSchema,
      expectJson: true,
      temperature: 0.4,
      maxOutputTokens: 1600,
    );

    final json = AiInferenceRouter.decodeJsonObject(routed.text);
    final rawOps = ((json['operations'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();

    final applied = _applyOperationsLocally(
      ir: currentIr,
      ops: rawOps,
      media: media,
    );

    final baseReply = (json['reply']?.toString() ?? '').trim();
    final summary = (json['summary']?.toString() ??
            (applied.applied.isEmpty
                ? 'No timeline changes made.'
                : applied.applied.join(' · ')))
        .trim();

    final replyText = baseReply.isNotEmpty ? baseReply : summary;
    const plannerSource = 'cloud_ai';

    final warnings = <String>[
      'Planned by ${routed.engineLabel}.',
    ];

    return DirectorResponse(
      plannerSource: plannerSource,
      plannerReason: routed.engineLabel,
      summary: summary,
      reply: replyText,
      message: replyText,
      phase: 'done',
      operations: rawOps,
      appliedOperations: applied.applied,
      rejectedOperations: applied.rejected,
      warnings: warnings,
      requiresConfirmation: false,
      autoApplied: true,
      editIrJson: applied.ir.toJson(),
      editIr: applied.ir,
    );
  }

  static List<String> _scopeOperationsForPrompt(String prompt) {
    final p = prompt.toLowerCase();
    final ops = <String>{};
    if (p.contains('caption') || p.contains('subtitle') || p.contains('text')) {
      ops.addAll(['autoCaptions', 'styleCaption', 'addText']);
    }
    if (p.contains('silence') || p.contains('pause') || p.contains('trim') || p.contains('cut')) {
      ops.addAll(['removeSilences', 'trimClip']);
    }
    if (p.contains('zoom') || p.contains('punch') || p.contains('dynamic')) {
      ops.add('addZoom');
    }
    if (p.contains('color') || p.contains('filter') || p.contains('look') || p.contains('cinematic') || p.contains('chroma') || p.contains('green') || p.contains('blue') || p.contains('clarity') || p.contains('blacks') || p.contains('hsl') || p.contains('opacity') || p.contains('transparent')) {
      ops.addAll(['applyFilter', 'setClipOpacity', 'proChromaKey', 'applyEditTemplate']);
    }
    if (p.contains('mirror') || p.contains('flip') || p.contains('rotate')) {
      ops.add('rotateClip');
    }
    if (p.contains('speed') || p.contains('fast') || p.contains('slow') || p.contains('ramp') || p.contains('reverse') || p.contains('stabili')) {
      ops.addAll(['changeSpeed', 'proMotionAndSpeed']);
    }
    if (p.contains('volume') || p.contains('loud') || p.contains('audio') || p.contains('quiet') || p.contains('eq') || p.contains('duck') || p.contains('lufs') || p.contains('fade') || p.contains('extract') || p.contains('detach')) {
      ops.addAll(['adjustVolume', 'fadeClipAudio', 'detachAudio', 'proAudioMaster']);
    }
    if (p.contains('effect') || p.contains('glitch') || p.contains('vhs') || p.contains('glow') || p.contains('vignette') || p.contains('crt') || p.contains('shake') || p.contains('kaleidoscope') || p.contains('rgb') || p.contains('blur') || p.contains('pixelate') || p.contains('censor') || p.contains('glass') || p.contains('visualizer') || p.contains('mask')) {
      ops.addAll(['proEffect', 'proLayerFx']);
    }
    if (p.contains('transition') || p.contains('whip') || p.contains('dissolve') || p.contains('fade') || p.contains('wipe') || p.contains('iris') || p.contains('cube')) {
      ops.add('proTransition');
    }
    if (p.contains('pip') || p.contains('picture in picture') || p.contains('split') || p.contains('layer') || p.contains('overlay')) {
      ops.addAll(['proComposition', 'proUtility']);
    }
    if (p.contains('loop') || p.contains('track') || p.contains('extract') || p.contains('4k') || p.contains('export') || p.contains('hdr') || p.contains('fps')) {
      ops.addAll(['proUtility', 'proExportConfig']);
    }
    if (p.contains('2d') || p.contains('animat') || p.contains('chart') || p.contains('diagram') || p.contains('card') || p.contains('template') || p.contains('graphic') || p.contains('vector') || p.contains('svg') || p.contains('motion') || p.contains('recipe')) {
      ops.addAll(['addScene2D', 'applyProTemplate', 'applyEditTemplate', 'addSfx', 'proEffect', 'proLayerFx']);
    }
    if (ops.isEmpty) {
      return [
        'removeSilences',
        'autoCaptions',
        'styleCaption',
        'addZoom',
        'addText',
        'addScene2D',
        'applyProTemplate',
        'applyEditTemplate',
        'addSfx',
        'applyFilter',
        'changeSpeed',
        'adjustVolume',
        'proEffect',
        'proTransition',
        'proChromaKey',
        'proMotionAndSpeed',
        'proAudioMaster',
        'proLayerFx',
        'proComposition',
        'proUtility',
        'proExportConfig',
      ];
    }
    return ops.toList();
  }

  static ({MobileEditIr ir, List<String> applied, List<String> rejected})
      _applyOperationsLocally({
    required MobileEditIr ir,
    required List<Map<String, dynamic>> ops,
    required MediaAnalysis media,
  }) {
    var working = ir;
    final applied = <String>[];
    final rejected = <String>[];

    for (var i = 0; i < ops.length; i++) {
      final op = ops[i];
      final type = op['type']?.toString() ?? '';

      switch (type) {
        case 'addZoom':
          final startMs = (((op['startSec'] as num?)?.toDouble() ?? 0) * 1000)
              .round()
              .clamp(0, math.max(0, working.durationMs - 300))
              .toInt();
          final durMs = (((op['durationSec'] as num?)?.toDouble() ?? 1.5) * 1000)
              .round()
              .clamp(300, math.max(300, working.durationMs - startMs))
              .toInt();
          final scale = ((op['scale'] as num?)?.toDouble() ?? 1.25).clamp(1.05, 1.8).toDouble();
          final face = media.faces?.firstOrNull;
          final zoom = EditIrZoom(
            id: 'z_local_${DateTime.now().millisecondsSinceEpoch}_$i',
            startMs: startMs,
            endMs: startMs + durMs,
            scale: scale,
            centerX: face?.x ?? 0.5,
            centerY: face?.y ?? 0.45,
          );
          working = working.copyWith(zooms: [...working.zooms, zoom]);
          applied.add(
              'Added ${(scale).toStringAsFixed(2)}x zoom at ${(startMs / 1000).toStringAsFixed(1)}s');

        case 'autoCaptions':
          if (media.words.isEmpty) {
            rejected.add('autoCaptions: no transcript words available yet');
            break;
          }
          final preset = op['preset']?.toString() ?? 'SPOTLIGHT_WORD';
          final captions = _captionsFromWords(media.words, preset);
          final keptLocked = working.captions
              .where((c) => c.kind == 'title' || working.isLocked(c.id))
              .toList();
          working = working.copyWith(captions: [...keptLocked, ...captions]);
          applied.add('Generated ${captions.length} caption segments ($preset)');

        case 'styleCaption':
          final preset = op['preset']?.toString() ?? 'SPOTLIGHT_WORD';
          if (working.captions.isEmpty) {
            rejected.add('styleCaption: no captions on timeline');
            break;
          }
          final updated = [
            for (final c in working.captions)
              working.isLocked(c.id)
                  ? c
                  : EditIrCaption(
                      id: c.id,
                      kind: c.kind,
                      startMs: c.startMs,
                      endMs: c.endMs,
                      text: c.text,
                      words: c.words,
                      language: c.language,
                      style: {...c.style, 'preset': preset},
                    ),
          ];
          working = working.copyWith(captions: updated);
          applied.add('Styled captions with $preset');

        case 'addText':
          final text = (op['text']?.toString() ?? '').trim();
          if (text.isEmpty) {
            rejected.add('addText: empty text');
            break;
          }
          final startMs = (((op['startSec'] as num?)?.toDouble() ?? 0) * 1000)
              .round()
              .clamp(0, math.max(0, working.durationMs - 400))
              .toInt();
          final durMs = (((op['durationSec'] as num?)?.toDouble() ?? 2.5) * 1000)
              .round()
              .clamp(400, math.max(400, working.durationMs - startMs))
              .toInt();
          final title = EditIrCaption(
            id: 'txt_local_${DateTime.now().millisecondsSinceEpoch}_$i',
            kind: 'title',
            startMs: startMs,
            endMs: startMs + durMs,
            text: text,
            style: const {'preset': 'IMPACT', 'fontSizePx': 68},
          );
          working = working.copyWith(captions: [...working.captions, title]);
          applied.add('Added title "$text"');

        case 'applyFilter':
          final preset = (op['preset']?.toString() ?? 'NORMAL').toUpperCase();
          final baseF = _filterPreset(preset);
          final filter = baseF.copyWith(
            brightness: (op['brightness'] as num?)?.toDouble(),
            contrast: (op['contrast'] as num?)?.toDouble(),
            saturation: (op['saturation'] as num?)?.toDouble(),
            exposure: (op['exposure'] as num?)?.toDouble(),
            highlights: (op['highlights'] as num?)?.toDouble(),
            shadows: (op['shadows'] as num?)?.toDouble(),
            whites: (op['whites'] as num?)?.toDouble(),
            blacks: (op['blacks'] as num?)?.toDouble(),
            clarity: (op['clarity'] as num?)?.toDouble(),
            vibrance: (op['vibrance'] as num?)?.toDouble(),
            temperature: (op['temperature'] as num?)?.toDouble(),
            tint: (op['tint'] as num?)?.toDouble(),
            sharpen: (op['sharpen'] as num?)?.toDouble(),
            vignette: (op['vignette'] as num?)?.toDouble(),
            fade: (op['fade'] as num?)?.toDouble(),
            noiseReduction: (op['noiseReduction'] as num?)?.toDouble(),
          );
          final clips = [
            for (final c in working.clips)
              working.isLocked(c.id) ? c : _copyClip(c, filter: filter),
          ];
          working = working.copyWith(clips: clips);
          applied.add('Applied $preset adjustments');

        case 'setClipOpacity':
          final opacity = ((op['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0);
          final cid = op['clipId']?.toString() ?? 'all';
          working = working.copyWith(clips: [
            for (final c in working.clips)
              if (!working.isLocked(c.id) && (cid == 'all' || c.id == cid))
                _copyClip(c, opacity: opacity)
              else
                c,
          ]);
          applied.add('Set clip opacity to ${(opacity * 100).round()}%');

        case 'rotateClip':
          final cid = op['clipId']?.toString() ?? 'all';
          final flip = op['flipH'] as bool?;
          final rot = (op['rotationDeg'] as num?)?.round();
          working = working.copyWith(clips: [
            for (final c in working.clips)
              if (!working.isLocked(c.id) && (cid == 'all' || c.id == cid))
                _copyClip(
                  c,
                  flipH: flip ?? c.flipH,
                  rotationDeg: rot != null ? (rot % 360) : c.rotationDeg,
                )
              else
                c,
          ]);
          applied.add('Updated clip orientation / mirror');

        case 'fadeClipAudio':
          final cid = op['clipId']?.toString() ?? 'all';
          final fIn = (((op['fadeInSec'] as num?)?.toDouble() ?? 0.5) * 1000).round().clamp(0, 5000);
          final fOut = (((op['fadeOutSec'] as num?)?.toDouble() ?? 0.5) * 1000).round().clamp(0, 5000);
          working = working.copyWith(clips: [
            for (final c in working.clips)
              if (!working.isLocked(c.id) && (cid == 'all' || c.id == cid))
                _copyClip(c, audioFadeInMs: fIn, audioFadeOutMs: fOut)
              else
                c,
          ]);
          applied.add('Applied audio fades');

        case 'detachAudio':
          if (working.clips.isNotEmpty) {
            final target = working.clips.first;
            final vo = EditIrVoiceover(
              id: 'extracted_${target.id}_${DateTime.now().millisecondsSinceEpoch}',
              assetId: target.assetId,
              timelineStartMs: target.timelineStartMs,
              durationMs: target.timelineEndMs - target.timelineStartMs,
              sourceStartMs: target.sourceStartMs,
              volumeDb: target.volumeDb,
            );
            working = working.copyWith(
              clips: [_copyClip(target, volumeDb: -60.0), ...working.clips.skip(1)],
              audio: EditIrAudio(
                originalVolumeDb: working.audio.originalVolumeDb,
                music: working.audio.music,
                sfx: working.audio.sfx,
                voiceovers: [...working.audio.voiceovers, vo],
                speechRangesMs: working.audio.speechRangesMs,
              ),
            );
            applied.add('Extracted clip audio to voiceover track');
          }

        case 'changeSpeed':
          final speed = ((op['speed'] as num?)?.toDouble() ?? 1.15).clamp(0.5, 2.5);
          var cursor = 0;
          final clips = <EditIrClip>[];
          for (final c in working.clips) {
            if (working.isLocked(c.id)) {
              clips.add(c);
              cursor = math.max(cursor, c.timelineEndMs);
              continue;
            }
            final srcDur = math.max(100, c.sourceEndMs - c.sourceStartMs);
            final nextDur = math.max(100, (srcDur / speed).round());
            clips.add(_copyClip(
              c,
              speed: speed,
              timelineStartMs: cursor,
              timelineEndMs: cursor + nextDur,
            ));
            cursor += nextDur;
          }
          working = working.copyWith(
            clips: clips,
            durationMs: math.max(100, cursor),
          );
          applied.add('Set playback speed to ${speed.toStringAsFixed(2)}x');

        case 'adjustVolume':
          final db = ((op['volumeDb'] as num?)?.toDouble() ?? 0).clamp(-24.0, 6.0);
          final clips = [
            for (final c in working.clips)
              working.isLocked(c.id) ? c : _copyClip(c, volumeDb: db),
          ];
          working = working.copyWith(
            clips: clips,
            audio: EditIrAudio(
              originalVolumeDb: db,
              music: working.audio.music,
              sfx: working.audio.sfx,
              voiceovers: working.audio.voiceovers,
              speechRangesMs: working.audio.speechRangesMs,
            ),
          );
          applied.add('Adjusted voice volume to ${db.toStringAsFixed(1)} dB');

        case 'trimClip':
          if (working.clips.isEmpty) {
            rejected.add('trimClip: no clips on timeline');
            break;
          }
          final headMs =
              (((op['startTrimSec'] as num?)?.toDouble() ?? 0) * 1000).round();
          final tailMs =
              (((op['endTrimSec'] as num?)?.toDouble() ?? 0) * 1000).round();
          final first = working.clips.first;
          if (working.isLocked(first.id)) {
            rejected.add('trimClip: first clip is locked');
            break;
          }
          final newSrcStart = first.sourceStartMs + math.max(0, headMs).toInt();
          final newSrcEnd = first.sourceEndMs - math.max(0, tailMs).toInt();
          if (newSrcEnd - newSrcStart < 300) {
            rejected.add('trimClip: resulting clip would be too short');
            break;
          }
          final newDur = ((newSrcEnd - newSrcStart) / first.speed).round();
          final updatedFirst = _copyClip(
            first,
            sourceStartMs: newSrcStart,
            sourceEndMs: newSrcEnd,
            timelineStartMs: 0,
            timelineEndMs: newDur,
          );
          working = working.copyWith(
            clips: [updatedFirst, ...working.clips.skip(1)],
            durationMs: newDur,
          );
          applied.add('Trimmed clip');

        case 'addScene2D':
          final rawScene = op['scene'];
          if (rawScene is! Map) {
            rejected.add('addScene2D: missing scene object');
            break;
          }
          final scene = Scene2D.fromJson(rawScene.cast<String, dynamic>());
          final clippedEnd = math.min(working.durationMs, scene.endMs);
          if (scene.startMs >= working.durationMs || clippedEnd <= scene.startMs + 50) {
            rejected.add('addScene2D: invalid time range');
            break;
          }
          final normalized = Scene2D(
            id: scene.id,
            startMs: scene.startMs,
            endMs: clippedEnd,
            templateId: scene.templateId,
            role: scene.role,
            backdrop: scene.backdrop,
            videoSlot: scene.videoSlot,
            nodes: scene.nodes,
            safeZoneAvoidFace: scene.safeZoneAvoidFace,
            enter: scene.enter,
            exit: scene.exit,
          );
          final nextScenes = [
            for (final s in working.scenes2d)
              if (s.id != normalized.id) s,
            normalized,
          ]..sort((a, b) => a.startMs.compareTo(b.startMs));
          working = working.copyWith(scenes2d: nextScenes);
          applied.add('Added 2D scene "${normalized.id}"');

        case 'applyProTemplate':
          final tpl = ProTemplatesCatalog.byId(op['templateId']?.toString());
          final scenes = ProTemplatesCatalog.buildShowcaseScenes(
            templateId: tpl.id,
            title: (op['title']?.toString() ?? '').trim().isNotEmpty
                ? op['title'].toString().trim()
                : tpl.name,
            hook: (op['hook']?.toString() ?? '').trim().isNotEmpty
                ? op['hook'].toString().trim()
                : (media.words.take(8).map((w) => w.text).join(' ').isNotEmpty
                    ? media.words.take(8).map((w) => w.text).join(' ')
                    : tpl.name),
            metricValue: op['metricValue']?.toString() ?? '3.4x',
            hasSpeakerVideo: working.clips.isNotEmpty,
            totalDurationMs: math.max(8000, working.durationMs),
          );
          working = working.copyWith(
            canvas: EditIrCanvas(
              aspect: working.canvas.aspect,
              width: working.canvas.width,
              height: working.canvas.height,
              fps: working.canvas.fps,
              background: tpl.bg,
            ),
            scenes2d: scenes,
          );
          applied.add('Applied Pro Template "${tpl.name}"');

        case 'applyEditTemplate':
          final rid = op['templateId']?.toString() ?? 'clean_founder';
          final recipe = proEditRecipes.where((r) => r.id == rid).firstOrNull ?? proEditRecipes.first;
          working = recipe.apply(
            working,
            languageCode: working.captions.where((c) => c.language != null).firstOrNull?.language,
            hookText: op['hookText']?.toString(),
          );
          applied.add('Applied "${recipe.name}" Edit Template');

        case 'addSfx':
          final sfxType = (op['sfxType']?.toString() ?? 'pop').toLowerCase();
          final atMs = (((op['startSec'] as num?)?.toDouble() ?? 0) * 1000)
              .round()
              .clamp(0, math.max(0, working.durationMs - 100))
              .toInt();
          final sfx = EditIrSfx(
            id: 'sfx_${sfxType}_${DateTime.now().millisecondsSinceEpoch}_$i',
            timelineStartMs: atMs,
            source: {'kind': 'asset', 'assetId': 'sfx_$sfxType', 'query': sfxType},
            volumeDb: -5,
          );
          working = working.copyWith(
            audio: EditIrAudio(
              originalVolumeDb: working.audio.originalVolumeDb,
              music: working.audio.music,
              sfx: [...working.audio.sfx, sfx],
              voiceovers: working.audio.voiceovers,
              speechRangesMs: working.audio.speechRangesMs,
            ),
          );
          applied.add('Added $sfxType SFX at ${(atMs / 1000).toStringAsFixed(1)}s');

        case 'proEffect':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          final list = List<Map<String, dynamic>>.from(
            ((pro['effects'] as List?) ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()),
          );
          final effectName = op['effect']?.toString() ?? 'vignette';
          list.add({
            'effect': effectName,
            'intensity': ((op['intensity'] as num?)?.toDouble() ?? 0.7).clamp(0.0, 1.0),
            if (op['startSec'] != null) 'startSec': (op['startSec'] as num).toDouble(),
            if (op['endSec'] != null) 'endSec': (op['endSec'] as num).toDouble(),
            if (op['fireOnBeats'] == true) 'fireOnBeats': true,
          });
          pro['effects'] = list;
          working = working.copyWith(proEngine: pro);
          applied.add('Applied Pro effect $effectName');

        case 'proTransition':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          final list = List<Map<String, dynamic>>.from(
            ((pro['transitions'] as List?) ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()),
          );
          final tName = op['transitionType']?.toString() ?? 'dissolve';
          list.add({
            'transitionType': tName,
            'durationSec': ((op['durationSec'] as num?)?.toDouble() ?? 0.5).clamp(0.1, 3.0),
            if (op['direction'] != null) 'direction': op['direction'].toString(),
          });
          pro['transitions'] = list;
          working = working.copyWith(proEngine: pro);
          applied.add('Added Pro transition $tName');

        case 'proChromaKey':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          final preset = op['preset']?.toString() ?? 'autoDetect';
          if (preset == 'off') {
            pro.remove('chromaKey');
            applied.add('Disabled chroma key');
          } else {
            pro['chromaKey'] = {'preset': preset, 'similarity': 0.35, 'smoothness': 0.12, 'spill': 0.5};
            applied.add('Enabled chroma key ($preset)');
          }
          working = working.copyWith(proEngine: pro);

        case 'proMotionAndSpeed':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          final m = Map<String, dynamic>.from((pro['motion'] as Map?) ?? const {});
          for (final k in ['playbackSpeed', 'speedRampPreset', 'reverseVideo', 'frameBlending', 'stabilizationStrength', 'trackSubject']) {
            if (op[k] != null) m[k] = op[k];
          }
          pro['motion'] = m;
          working = working.copyWith(proEngine: pro);
          applied.add('Updated Pro motion/speed');

        case 'proAudioMaster':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          final a = Map<String, dynamic>.from((pro['audioMaster'] as Map?) ?? const {});
          for (final k in ['equalizerPreset', 'maxLoudnessLufs', 'autoDuckUnderVoice', 'musicPlaybackSpeed']) {
            if (op[k] != null) a[k] = op[k];
          }
          pro['audioMaster'] = a;
          working = working.copyWith(proEngine: pro);
          applied.add('Applied Pro audio master');

        case 'proLayerFx':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          final list = List<Map<String, dynamic>>.from(
            ((pro['layerFx'] as List?) ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()),
          );
          list.add({
            'kind': op['kind']?.toString() ?? 'audioVisualizer',
            if (op['visualizerStyle'] != null) 'visualizerStyle': op['visualizerStyle'].toString(),
            if (op['censorMode'] != null) 'censorMode': op['censorMode'].toString(),
            if (op['shape'] != null) 'shape': op['shape'].toString(),
            if (op['blendMode'] != null) 'blendMode': op['blendMode'].toString(),
            if (op['colorHex'] != null) 'colorHex': op['colorHex'].toString(),
            if (op['x'] != null) 'x': (op['x'] as num).toDouble(),
            if (op['y'] != null) 'y': (op['y'] as num).toDouble(),
            if (op['width'] != null) 'width': (op['width'] as num).toDouble(),
            if (op['height'] != null) 'height': (op['height'] as num).toDouble(),
            if (op['startSec'] != null) 'startSec': (op['startSec'] as num).toDouble(),
            if (op['endSec'] != null) 'endSec': (op['endSec'] as num).toDouble(),
            if (op['intensity'] != null) 'intensity': (op['intensity'] as num).toDouble(),
          });
          pro['layerFx'] = list;
          working = working.copyWith(proEngine: pro);
          applied.add('Added Pro layer FX (${op['kind'] ?? 'audioVisualizer'})');

        case 'proComposition':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          final base = op['clearExisting'] == true
              ? <Map<String, dynamic>>[]
              : List<Map<String, dynamic>>.from(
                  ((pro['composition'] as List?) ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()),
                );
          base.add({
            'layoutPreset': op['layoutPreset']?.toString() ?? 'pip',
            if (op['assetId'] != null) 'assetId': op['assetId'].toString(),
            if (op['x'] != null) 'x': (op['x'] as num).toDouble(),
            if (op['y'] != null) 'y': (op['y'] as num).toDouble(),
            if (op['width'] != null) 'width': (op['width'] as num).toDouble(),
            if (op['height'] != null) 'height': (op['height'] as num).toDouble(),
            if (op['fit'] != null) 'fit': op['fit'].toString(),
            if (op['opacity'] != null) 'opacity': (op['opacity'] as num).toDouble(),
            if (op['blendMode'] != null) 'blendMode': op['blendMode'].toString(),
            if (op['shape'] != null) 'shape': op['shape'].toString(),
          });
          pro['composition'] = base;
          working = working.copyWith(proEngine: pro);
          applied.add('Configured Pro composition (${op['layoutPreset'] ?? 'pip'})');

        case 'proUtility':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          pro['utilities'] = {
            'action': op['action']?.toString() ?? 'findLoopPoint',
            if (op['splitAtSec'] != null) 'splitAtSec': (op['splitAtSec'] as num).toDouble(),
            if (op['audioFormat'] != null) 'audioFormat': op['audioFormat'].toString(),
          };
          working = working.copyWith(proEngine: pro);
          applied.add('Queued Pro utility (${op['action'] ?? 'findLoopPoint'})');

        case 'proExportConfig':
          final pro = Map<String, dynamic>.from(working.proEngine ?? const {});
          final ec = Map<String, dynamic>.from((pro['exportConfig'] as Map?) ?? const {});
          for (final k in ['qualityPreset', 'bitrateMbps', 'maxFrameRate', 'constantFrameRate', 'toneMapHdrToSdr']) {
            if (op[k] != null) ec[k] = op[k];
          }
          pro['exportConfig'] = ec;
          working = working.copyWith(proEngine: pro);
          applied.add('Configured Pro export preset');

        case 'removeSilences':
          final silences = media.silences ?? const [];
          if (silences.isEmpty) {
            rejected.add('removeSilences: no silence ranges detected');
            break;
          }
          if (working.clips.length != 1 || working.isLocked(working.clips.first.id)) {
            rejected.add('removeSilences: only supported on a single unlocked clip');
            break;
          }
          final base = working.clips.first;
          var cursor = base.sourceStartMs;
          var tlCursor = 0;
          final kept = <EditIrClip>[];
          for (final s in silences) {
            if (s.startMs > cursor + 250 && s.startMs <= base.sourceEndMs) {
              final end = math.min(s.startMs, base.sourceEndMs);
              final dur = ((end - cursor) / base.speed).round();
              kept.add(_copyClip(
                base,
                id: '${base.id}_${kept.length}',
                sourceStartMs: cursor,
                sourceEndMs: end,
                timelineStartMs: tlCursor,
                timelineEndMs: tlCursor + dur,
              ));
              tlCursor += dur;
            }
            cursor = math.max(cursor, s.endMs);
          }
          if (cursor < base.sourceEndMs - 250) {
            final dur = ((base.sourceEndMs - cursor) / base.speed).round();
            kept.add(_copyClip(
              base,
              id: '${base.id}_${kept.length}',
              sourceStartMs: cursor,
              sourceEndMs: base.sourceEndMs,
              timelineStartMs: tlCursor,
              timelineEndMs: tlCursor + dur,
            ));
            tlCursor += dur;
          }
          if (kept.isNotEmpty) {
            working = working.copyWith(
              clips: kept,
              durationMs: math.max(300, tlCursor),
            );
            applied.add('Removed ${silences.length} silent pause(s)');
          } else {
            rejected.add('removeSilences: clip has no speech outside silences');
          }

        default:
          rejected.add('$type: unsupported in local planner');
      }
    }

    return (ir: working, applied: applied, rejected: rejected);
  }

  static List<EditIrCaption> _captionsFromWords(
    List<TranscriptWord> words,
    String preset,
  ) {
    final segments = <EditIrCaption>[];
    for (var i = 0; i < words.length; i += 4) {
      final chunk = words.skip(i).take(4).toList();
      final text = chunk.map((w) => w.text.trim()).join(' ').trim();
      if (text.isEmpty) continue;
      segments.add(EditIrCaption(
        id: 'cap_local_${segments.length}',
        startMs: chunk.first.startMs,
        endMs: math.max(chunk.first.startMs + 200, chunk.last.endMs),
        text: text,
        words: [
          for (final w in chunk)
            EditIrWord(text: w.text, startMs: w.startMs, endMs: w.endMs),
        ],
        style: {'preset': preset},
      ));
    }
    return segments;
  }

  static String _buildChunkedHistory(List<DirectorTurn> history, String query) {
    if (history.isEmpty) return '';
    final recentStart = math.max(0, history.length - 4);
    final recent = history.skip(recentStart).map((t) => '${t.role}: ${t.content}').toList();
    if (recentStart == 0) return recent.join('\n');

    final queryTokens = query
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 3)
        .toSet();
    final older = history.take(recentStart).toList();
    final scored = <({int score, String line})>[];
    for (var i = 0; i < older.length; i++) {
      final line = '${older[i].role}: ${older[i].content.replaceAll(RegExp(r'\s+'), ' ').trim()}';
      final clipped = line.length > 220 ? '${line.substring(0, 220)}...' : line;
      final lineWords = clipped.toLowerCase().split(RegExp(r'\s+')).toSet();
      final overlap = queryTokens.where(lineWords.contains).length;
      scored.add((score: overlap * 2 + (i == 0 ? 1 : 0), line: clipped));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    final olderChosen = <String>[];
    var budget = 900;
    for (final s in scored) {
      if (s.line.length + 1 > budget) continue;
      olderChosen.add(s.line);
      budget -= s.line.length + 1;
    }
    return [
      if (olderChosen.isNotEmpty) 'Earlier preferences/context:\n${olderChosen.join('\n')}',
      ...recent,
    ].join('\n');
  }

  static EditIrFilter _filterPreset(String preset) {
    switch (preset) {
      case 'CINEMATIC':
        return EditIrFilter(preset: 'CINEMATIC', contrast: 1.12, saturation: 0.92, vignette: 0.25);
      case 'WARM':
        return EditIrFilter(preset: 'WARM', temperature: 0.25, saturation: 1.08);
      case 'COOL':
        return EditIrFilter(preset: 'COOL', temperature: -0.25, contrast: 1.05);
      case 'BW':
        return EditIrFilter(preset: 'BW', saturation: 0, contrast: 1.18);
      case 'VIVID':
        return EditIrFilter(preset: 'VIVID', saturation: 1.22, contrast: 1.08);
      default:
        return EditIrFilter(preset: 'NORMAL');
    }
  }

  static EditIrClip _copyClip(
    EditIrClip c, {
    String? id,
    int? sourceStartMs,
    int? sourceEndMs,
    int? timelineStartMs,
    int? timelineEndMs,
    double? speed,
    double? volumeDb,
    double? opacity,
    bool? flipH,
    int? rotationDeg,
    int? audioFadeInMs,
    int? audioFadeOutMs,
    EditIrFilter? filter,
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
        crop: c.crop,
        filter: filter ?? c.filter,
        transitionIn: c.transitionIn,
        rotationDeg: rotationDeg ?? c.rotationDeg,
        flipH: flipH ?? c.flipH,
        audioFadeInMs: audioFadeInMs ?? c.audioFadeInMs,
        audioFadeOutMs: audioFadeOutMs ?? c.audioFadeOutMs,
        voiceCleanup: c.voiceCleanup,
        process: c.process,
        cropKeyframes: c.cropKeyframes,
        audioLeadMs: c.audioLeadMs,
        audioLagMs: c.audioLagMs,
        opacity: opacity ?? c.opacity,
        audioFx: c.audioFx,
      );
}
