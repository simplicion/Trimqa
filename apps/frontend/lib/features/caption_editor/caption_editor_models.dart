import '../../core/native_engine/edit_ir.dart';
import '../captions/caption_template_apply.dart';
import '../captions/safe_zone_guide.dart';

class CaptionEditorClip {
  const CaptionEditorClip({
    required this.id,
    required this.filename,
    required this.mimeType,
    this.localPath,
    this.r2Key,
    this.r2Url,
    this.sizeBytes = 0,
    this.durationMs = 15000,
    this.trimStartMs = 0,
    this.trimEndMs,
    this.slipMs = 0,
    this.speed = 1.0,
    this.flipH = false,
    this.cropMode = 'fit',
    this.volumeDb = 0.0,
    this.transition = 'none',
  });

  final String id;
  final String filename;
  final String mimeType;
  final String? localPath;
  final String? r2Key;
  final String? r2Url;
  final int sizeBytes;
  final int durationMs;
  final int trimStartMs;
  final int? trimEndMs;
  final int slipMs;
  final double speed;
  final bool flipH;
  final String cropMode; // fit | fill | focus
  final double volumeDb;
  final String transition;

  int get effectiveEndMs => trimEndMs != null && trimEndMs! > trimStartMs ? trimEndMs! : durationMs;

  int get effectiveDurationMs =>
      (((effectiveEndMs - trimStartMs).clamp(300, 600000)) / speed.clamp(0.25, 4.0)).round();

  CaptionEditorClip copyWith({
    String? id,
    String? filename,
    String? mimeType,
    String? localPath,
    String? r2Key,
    String? r2Url,
    int? sizeBytes,
    int? durationMs,
    int? trimStartMs,
    int? trimEndMs,
    int? slipMs,
    double? speed,
    bool? flipH,
    String? cropMode,
    double? volumeDb,
    String? transition,
  }) {
    return CaptionEditorClip(
      id: id ?? this.id,
      filename: filename ?? this.filename,
      mimeType: mimeType ?? this.mimeType,
      localPath: localPath ?? this.localPath,
      r2Key: r2Key ?? this.r2Key,
      r2Url: r2Url ?? this.r2Url,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      durationMs: durationMs ?? this.durationMs,
      trimStartMs: trimStartMs ?? this.trimStartMs,
      trimEndMs: trimEndMs ?? this.trimEndMs,
      slipMs: slipMs ?? this.slipMs,
      speed: speed ?? this.speed,
      flipH: flipH ?? this.flipH,
      cropMode: cropMode ?? this.cropMode,
      volumeDb: volumeDb ?? this.volumeDb,
      transition: transition ?? this.transition,
    );
  }

  Map<String, dynamic> toJson() => {
        'key': r2Key ?? r2Url ?? '',
        if (r2Url != null) 'url': r2Url,
        'filename': filename,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
        'trimStartMs': trimStartMs,
        if (trimEndMs != null) 'trimEndMs': trimEndMs,
        'slipMs': slipMs,
        'speed': speed,
        'flipH': flipH,
        'cropMode': cropMode,
        'volumeDb': volumeDb,
        'transition': transition,
      };
}

class CaptionEditorAutoSettings {
  const CaptionEditorAutoSettings({
    this.autoCaptions = true,
    this.autoCutSilences = true,
    this.autoCutFillers = false,
    this.cleanVoiceNoise = true,
    this.levelVolume = true,
    this.enhanceVideoQuality = false,
    this.stabilizeVideo = false,
    this.autoReframe = false,
    this.autoEmoji = false,
    this.keywordEmphasis = true,
    this.faceAvoid = true,
    this.language = 'auto',
    this.scriptMode = 'native',
    this.punctuation = true,
    this.titleCase = false,
    this.showCurseWords = true,
  });

  final bool autoCaptions;
  final bool autoCutSilences;
  final bool autoCutFillers;
  final bool cleanVoiceNoise;
  final bool levelVolume;
  final bool enhanceVideoQuality;
  final bool stabilizeVideo;
  final bool autoReframe;
  final bool autoEmoji;
  final bool keywordEmphasis;
  final bool faceAvoid;
  final String language;
  final String scriptMode;
  final bool punctuation;
  final bool titleCase;
  final bool showCurseWords;

  CaptionEditorAutoSettings copyWith({
    bool? autoCaptions,
    bool? autoCutSilences,
    bool? autoCutFillers,
    bool? cleanVoiceNoise,
    bool? levelVolume,
    bool? enhanceVideoQuality,
    bool? stabilizeVideo,
    bool? autoReframe,
    bool? autoEmoji,
    bool? keywordEmphasis,
    bool? faceAvoid,
    String? language,
    String? scriptMode,
    bool? punctuation,
    bool? titleCase,
    bool? showCurseWords,
  }) {
    return CaptionEditorAutoSettings(
      autoCaptions: autoCaptions ?? this.autoCaptions,
      autoCutSilences: autoCutSilences ?? this.autoCutSilences,
      autoCutFillers: autoCutFillers ?? this.autoCutFillers,
      cleanVoiceNoise: cleanVoiceNoise ?? this.cleanVoiceNoise,
      levelVolume: levelVolume ?? this.levelVolume,
      enhanceVideoQuality: enhanceVideoQuality ?? this.enhanceVideoQuality,
      stabilizeVideo: stabilizeVideo ?? this.stabilizeVideo,
      autoReframe: autoReframe ?? this.autoReframe,
      autoEmoji: autoEmoji ?? this.autoEmoji,
      keywordEmphasis: keywordEmphasis ?? this.keywordEmphasis,
      faceAvoid: faceAvoid ?? this.faceAvoid,
      language: language ?? this.language,
      scriptMode: scriptMode ?? this.scriptMode,
      punctuation: punctuation ?? this.punctuation,
      titleCase: titleCase ?? this.titleCase,
      showCurseWords: showCurseWords ?? this.showCurseWords,
    );
  }

  Map<String, dynamic> toJson() => {
        'autoCaptions': autoCaptions,
        'autoCutSilences': autoCutSilences,
        'autoCutFillers': autoCutFillers,
        'cleanVoiceNoise': cleanVoiceNoise,
        'levelVolume': levelVolume,
        'enhanceVideoQuality': enhanceVideoQuality,
        'stabilizeVideo': stabilizeVideo,
        'autoReframe': autoReframe,
        'autoEmoji': autoEmoji,
        'keywordEmphasis': keywordEmphasis,
        'faceAvoid': faceAvoid,
      };
}

class CaptionEditorWord {
  const CaptionEditorWord({
    required this.word,
    required this.startMs,
    required this.endMs,
    this.speaker,
  });

  final String word;
  final int startMs;
  final int endMs;
  final String? speaker;

  factory CaptionEditorWord.fromJson(Map<String, dynamic> json) => CaptionEditorWord(
        word: (json['word'] ?? json['text'] ?? '').toString(),
        startMs: (json['startMs'] as num?)?.round() ?? 0,
        endMs: (json['endMs'] as num?)?.round() ?? 300,
        speaker: json['speaker']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'word': word,
        'startMs': startMs,
        'endMs': endMs,
        if (speaker != null) 'speaker': speaker,
      };
}

class CaptionEditorSegment {
  const CaptionEditorSegment({
    required this.id,
    required this.startMs,
    required this.endMs,
    required this.text,
    this.words = const [],
  });

  final String id;
  final int startMs;
  final int endMs;
  final String text;
  final List<CaptionEditorWord> words;

  CaptionEditorSegment copyWith({
    String? id,
    int? startMs,
    int? endMs,
    String? text,
    List<CaptionEditorWord>? words,
  }) {
    return CaptionEditorSegment(
      id: id ?? this.id,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      text: text ?? this.text,
      words: words ?? this.words,
    );
  }

  factory CaptionEditorSegment.fromJson(Map<String, dynamic> json) => CaptionEditorSegment(
        id: (json['id'] ?? '').toString(),
        startMs: (json['startMs'] as num?)?.round() ?? 0,
        endMs: (json['endMs'] as num?)?.round() ?? 1000,
        text: (json['text'] ?? '').toString(),
        words: (json['words'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CaptionEditorWord.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'startMs': startMs,
        'endMs': endMs,
        'text': text,
        'words': [for (final w in words) w.toJson()],
      };
}

class CaptionEditorSilenceRange {
  const CaptionEditorSilenceRange({
    required this.startMs,
    required this.endMs,
    required this.durationMs,
  });

  final int startMs;
  final int endMs;
  final int durationMs;

  factory CaptionEditorSilenceRange.fromJson(Map<String, dynamic> json) => CaptionEditorSilenceRange(
        startMs: (json['startMs'] as num?)?.round() ?? 0,
        endMs: (json['endMs'] as num?)?.round() ?? 0,
        durationMs: (json['durationMs'] as num?)?.round() ?? 0,
      );
}

class CaptionEditorTextOverlay {
  const CaptionEditorTextOverlay({
    required this.id,
    required this.text,
    this.templateId = 'bold_title',
    this.fontFamily = 'Montserrat',
    this.fontSize = 48.0,
    this.color = '#FFFFFF',
    this.bgColor,
    this.x = 0.5,
    this.y = 0.22,
    this.startMs = 0,
    this.endMs = 5000,
    this.expandToFullVideo = false,
  });

  final String id;
  final String text;
  final String templateId;
  final String fontFamily;
  final double fontSize;
  final String color;
  final String? bgColor;
  final double x;
  final double y;
  final int startMs;
  final int endMs;
  final bool expandToFullVideo;

  CaptionEditorTextOverlay copyWith({
    String? id,
    String? text,
    String? templateId,
    String? fontFamily,
    double? fontSize,
    String? color,
    String? bgColor,
    bool clearBgColor = false,
    double? x,
    double? y,
    int? startMs,
    int? endMs,
    bool? expandToFullVideo,
  }) {
    return CaptionEditorTextOverlay(
      id: id ?? this.id,
      text: text ?? this.text,
      templateId: templateId ?? this.templateId,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      color: color ?? this.color,
      bgColor: clearBgColor ? null : (bgColor ?? this.bgColor),
      x: x ?? this.x,
      y: y ?? this.y,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      expandToFullVideo: expandToFullVideo ?? this.expandToFullVideo,
    );
  }

  Map<String, dynamic> toJson(int totalDurationMs) => {
        'id': id,
        'text': text,
        'templateId': templateId,
        'fontFamily': fontFamily,
        'fontSize': fontSize,
        'color': color,
        if (bgColor != null) 'bgColor': bgColor,
        'x': x,
        'y': y,
        'startMs': expandToFullVideo ? 0 : startMs,
        'endMs': expandToFullVideo ? totalDurationMs : endMs,
        'expandToFullVideo': expandToFullVideo,
      };
}

class CaptionEditorMediaOverlay {
  const CaptionEditorMediaOverlay({
    required this.id,
    required this.filename,
    required this.mimeType,
    required this.r2Key,
    this.r2Url,
    this.sizeBytes = 0,
    this.layout = 'pip',
    this.startMs = 0,
    this.endMs = 4000,
    this.x = 0.72,
    this.y = 0.25,
    this.scale = 0.34,
    this.chromaKey = false,
    this.chromaColor = '#00FF00',
  });

  final String id;
  final String filename;
  final String mimeType;
  final String r2Key;
  final String? r2Url;
  final int sizeBytes;
  final String layout; // pip | cutaway | split_top_bottom | split_left_right
  final int startMs;
  final int endMs;
  final double x;
  final double y;
  final double scale;
  final bool chromaKey;
  final String chromaColor;

  CaptionEditorMediaOverlay copyWith({
    String? layout,
    int? startMs,
    int? endMs,
    double? x,
    double? y,
    double? scale,
    bool? chromaKey,
    String? chromaColor,
  }) {
    return CaptionEditorMediaOverlay(
      id: id,
      filename: filename,
      mimeType: mimeType,
      r2Key: r2Key,
      r2Url: r2Url,
      sizeBytes: sizeBytes,
      layout: layout ?? this.layout,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      x: x ?? this.x,
      y: y ?? this.y,
      scale: scale ?? this.scale,
      chromaKey: chromaKey ?? this.chromaKey,
      chromaColor: chromaColor ?? this.chromaColor,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'key': r2Key,
        if (r2Url != null) 'url': r2Url,
        'filename': filename,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
        'layout': layout,
        'startMs': startMs,
        'endMs': endMs,
        'x': x,
        'y': y,
        'scale': scale,
        'chromaKey': chromaKey,
        'chromaColor': chromaColor,
      };
}

class CaptionEditorSfxItem {
  const CaptionEditorSfxItem({
    required this.id,
    required this.title,
    required this.url,
    required this.atMs,
    this.volumeDb = -6.0,
  });

  final String id;
  final String title;
  final String url;
  final int atMs;
  final double volumeDb;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        'atMs': atMs,
        'volumeDb': volumeDb,
      };
}

/// Exact 17 color controls kept for the Caption Editor (16 sliders + 1 preset; NO 8-band HSL).
class CaptionEditorColorGrade {
  const CaptionEditorColorGrade({
    this.preset = 'none',
    this.brightness = 0.0,
    this.contrast = 0.0,
    this.exposure = 0.0,
    this.highlights = 0.0,
    this.shadows = 0.0,
    this.whites = 0.0,
    this.blacks = 0.0,
    this.saturation = 0.0,
    this.vibrance = 0.0,
    this.temperature = 0.0,
    this.tint = 0.0,
    this.clarity = 0.0,
    this.sharpness = 0.0,
    this.vignette = 0.0,
    this.fade = 0.0,
    this.noiseReduction = 0.0,
  });

  final String preset;
  final double brightness;
  final double contrast;
  final double exposure;
  final double highlights;
  final double shadows;
  final double whites;
  final double blacks;
  final double saturation;
  final double vibrance;
  final double temperature;
  final double tint;
  final double clarity;
  final double sharpness;
  final double vignette;
  final double fade;
  final double noiseReduction;

  CaptionEditorColorGrade copyWith({
    String? preset,
    double? brightness,
    double? contrast,
    double? exposure,
    double? highlights,
    double? shadows,
    double? whites,
    double? blacks,
    double? saturation,
    double? vibrance,
    double? temperature,
    double? tint,
    double? clarity,
    double? sharpness,
    double? vignette,
    double? fade,
    double? noiseReduction,
  }) {
    return CaptionEditorColorGrade(
      preset: preset ?? this.preset,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      exposure: exposure ?? this.exposure,
      highlights: highlights ?? this.highlights,
      shadows: shadows ?? this.shadows,
      whites: whites ?? this.whites,
      blacks: blacks ?? this.blacks,
      saturation: saturation ?? this.saturation,
      vibrance: vibrance ?? this.vibrance,
      temperature: temperature ?? this.temperature,
      tint: tint ?? this.tint,
      clarity: clarity ?? this.clarity,
      sharpness: sharpness ?? this.sharpness,
      vignette: vignette ?? this.vignette,
      fade: fade ?? this.fade,
      noiseReduction: noiseReduction ?? this.noiseReduction,
    );
  }

  EditIrFilter toEditIrFilter() {
    final mappedPreset = switch (preset) {
      'moody_noir' => 'NOIR_BW',
      'punchy_pop' => 'VIVID',
      'crisp_tech' => 'CINEMATIC_TEAL_ORANGE',
      'warm_film' => 'VINTAGE_WARM',
      'clean_creator' => 'GLOW',
      _ => 'NORMAL',
    };
    return EditIrFilter(
      preset: mappedPreset,
      brightness: 1.0 + brightness,
      contrast: 1.0 + contrast,
      saturation: 1.0 + saturation,
      exposure: exposure,
      temperature: temperature,
      tint: tint,
      vignette: vignette.clamp(0.0, 1.0),
      fade: fade.clamp(0.0, 1.0),
      highlights: highlights,
      shadows: shadows,
      whites: whites,
      blacks: blacks,
      clarity: clarity,
      vibrance: vibrance,
      sharpen: sharpness,
      noiseReduction: noiseReduction,
    );
  }

  static CaptionEditorColorGrade fromEditIrFilter(EditIrFilter f) {
    final mappedPreset = switch (f.preset.toUpperCase()) {
      'NOIR_BW' => 'moody_noir',
      'VIVID' => 'punchy_pop',
      'CINEMATIC_TEAL_ORANGE' => 'crisp_tech',
      'VINTAGE_WARM' => 'warm_film',
      'GLOW' => 'clean_creator',
      _ => 'none',
    };
    return CaptionEditorColorGrade(
      preset: mappedPreset,
      brightness: f.brightness - 1.0,
      contrast: f.contrast - 1.0,
      saturation: f.saturation - 1.0,
      exposure: f.exposure,
      highlights: f.highlights,
      shadows: f.shadows,
      whites: f.whites,
      blacks: f.blacks,
      vibrance: f.vibrance,
      temperature: f.temperature,
      tint: f.tint,
      clarity: f.clarity,
      sharpness: f.sharpen,
      vignette: f.vignette.clamp(0.0, 1.0),
      fade: f.fade.clamp(0.0, 1.0),
      noiseReduction: f.noiseReduction.clamp(0.0, 1.0),
    );
  }

  Map<String, dynamic> toJson() => {
        'preset': preset,
        'brightness': brightness,
        'contrast': contrast,
        'exposure': exposure,
        'highlights': highlights,
        'shadows': shadows,
        'whites': whites,
        'blacks': blacks,
        'saturation': saturation,
        'vibrance': vibrance,
        'temperature': temperature,
        'tint': tint,
        'clarity': clarity,
        'sharpness': sharpness,
        'vignette': vignette,
        'fade': fade,
        'noiseReduction': noiseReduction,
      };
}

class CaptionEditorAudioSettings {
  const CaptionEditorAudioSettings({
    this.muted = false,
    this.masterVolumeDb = 0.0,
    this.eqPreset = 'voice_clarity',
    this.bgmKey,
    this.bgmUrl,
    this.bgmLocalPath,
    this.bgmTitle,
    this.bgmVolumeDb = -16.0,
    this.autoDuck = true,
    this.sfx = const [],
  });

  final bool muted;
  final double masterVolumeDb;
  final String eqPreset;
  final String? bgmKey;
  final String? bgmUrl;
  final String? bgmLocalPath;
  final String? bgmTitle;
  final double bgmVolumeDb;
  final bool autoDuck;
  final List<CaptionEditorSfxItem> sfx;

  CaptionEditorAudioSettings copyWith({
    bool? muted,
    double? masterVolumeDb,
    String? eqPreset,
    String? bgmKey,
    String? bgmUrl,
    String? bgmLocalPath,
    String? bgmTitle,
    double? bgmVolumeDb,
    bool? autoDuck,
    List<CaptionEditorSfxItem>? sfx,
    bool clearBgm = false,
  }) {
    return CaptionEditorAudioSettings(
      muted: muted ?? this.muted,
      masterVolumeDb: masterVolumeDb ?? this.masterVolumeDb,
      eqPreset: eqPreset ?? this.eqPreset,
      bgmKey: clearBgm ? null : (bgmKey ?? this.bgmKey),
      bgmUrl: clearBgm ? null : (bgmUrl ?? this.bgmUrl),
      bgmLocalPath: clearBgm ? null : (bgmLocalPath ?? this.bgmLocalPath),
      bgmTitle: clearBgm ? null : (bgmTitle ?? this.bgmTitle),
      bgmVolumeDb: bgmVolumeDb ?? this.bgmVolumeDb,
      autoDuck: autoDuck ?? this.autoDuck,
      sfx: sfx ?? this.sfx,
    );
  }
}

class CaptionEditorRenderSpec {
  const CaptionEditorRenderSpec({
    required this.clips,
    this.autoSettings = const CaptionEditorAutoSettings(),
    this.captionTemplateId = 'FOUNDER_PUNCH',
    this.captionOverrides = const CaptionOverrides(),
    this.safeZone = SafeZonePlatform.shorts,
    this.words = const [],
    this.segments = const [],
    this.secondarySegments = const [],
    this.textOverlays = const [],
    this.mediaOverlays = const [],
    this.colorGrade = const CaptionEditorColorGrade(),
    this.audio = const CaptionEditorAudioSettings(),
    this.exportMode = 'video',
    this.upscaleQuality = 'hd_1080',
    this.extractAudioFormat,
  });

  final List<CaptionEditorClip> clips;
  final CaptionEditorAutoSettings autoSettings;
  final String captionTemplateId;
  final CaptionOverrides captionOverrides;
  final SafeZonePlatform safeZone;
  final List<CaptionEditorWord> words;
  final List<CaptionEditorSegment> segments;
  final List<CaptionEditorSegment> secondarySegments;
  final List<CaptionEditorTextOverlay> textOverlays;
  final List<CaptionEditorMediaOverlay> mediaOverlays;
  final CaptionEditorColorGrade colorGrade;
  final CaptionEditorAudioSettings audio;
  final String exportMode; // video | green_screen | blue_screen
  final String upscaleQuality; // hd_1080 | uhd_2k
  final String? extractAudioFormat;

  int get totalDurationMs => clips.fold<int>(0, (acc, c) => acc + c.effectiveDurationMs);

  Map<String, dynamic> toRequestPayload({String? projectId}) {
    final totalMs = totalDurationMs.clamp(1000, 600000);
    final hasBgm = (audio.bgmKey?.isNotEmpty ?? false) ||
        (audio.bgmUrl?.isNotEmpty ?? false) ||
        (audio.bgmLocalPath?.isNotEmpty ?? false);
    return {
      if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
      'clips': [for (final c in clips) c.toJson()],
      'auto': autoSettings.toJson(),
      'language': autoSettings.language,
      'scriptMode': autoSettings.scriptMode,
      'captionTemplateId': captionTemplateId,
      'captionOverrides': captionOverridesJson(),
      'captionWords': [for (final w in words) w.toJson()],
      'captionSegments': [for (final s in segments) s.toJson()],
      'secondaryCaptionSegments': [for (final s in secondarySegments) s.toJson()],
      'textOverlays': [for (final t in textOverlays) t.toJson(totalMs)],
      'mediaOverlays': [for (final m in mediaOverlays) m.toJson()],
      // Keep all 17 canonical 0.0-centered colorGrade controls + optional 1.0-centered EditIR filter.
      'colorGrade': colorGrade.toJson(),
      'colorGradeIr': colorGrade.toEditIrFilter().toJson(),
      'audioEqPreset': audio.eqPreset,
      'muted': audio.muted,
      'masterVolumeDb': audio.muted ? -60.0 : audio.masterVolumeDb,
      if (hasBgm)
        'bgm': {
          if (audio.bgmKey != null && audio.bgmKey!.isNotEmpty) 'key': audio.bgmKey,
          if (audio.bgmUrl != null && audio.bgmUrl!.isNotEmpty) 'url': audio.bgmUrl,
          if (audio.bgmLocalPath != null && audio.bgmLocalPath!.isNotEmpty) 'localPath': audio.bgmLocalPath,
          'filename': audio.bgmTitle ?? 'bgm.mp3',
          'mimeType': 'audio/mpeg',
          'volumeDb': audio.bgmVolumeDb,
        },
      'autoDuck': audio.autoDuck,
      if (audio.sfx.isNotEmpty) 'sfx': [for (final s in audio.sfx) s.toJson()],
      'exportMode': exportMode,
      'upscaleQuality': upscaleQuality,
      if (extractAudioFormat != null) 'extractAudioFormat': extractAudioFormat,
      'durationSec': (totalMs / 1000.0).ceil().clamp(5, 600),
    };
  }

  Map<String, dynamic> captionOverridesJson() => {
        if (captionOverrides.colors.isNotEmpty) 'colors': captionOverrides.colors,
        if (captionOverrides.sizePx != null) 'sizePx': captionOverrides.sizePx,
        if (captionOverrides.position != null || captionOverrides.x != null || captionOverrides.y != null)
          'position': {
            'preset': captionOverrides.position ?? 'custom',
            if (captionOverrides.x != null) 'x': captionOverrides.x,
            if (captionOverrides.y != null) 'y': captionOverrides.y,
          },
        if (captionOverrides.textCase != null) 'case': captionOverrides.textCase,
        if (captionOverrides.maxWords != null) 'maxWords': captionOverrides.maxWords,
        if (captionOverrides.motionIntensity != null) 'motionIntensity': captionOverrides.motionIntensity,
        if (captionOverrides.fontFamily != null) 'fontFamily': captionOverrides.fontFamily,
        if (captionOverrides.fontWeight != null) 'fontWeight': captionOverrides.fontWeight,
        if (captionOverrides.letterSpacingEm != null) 'letterSpacingEm': captionOverrides.letterSpacingEm,
        if (captionOverrides.lineHeight != null) 'lineHeight': captionOverrides.lineHeight,
        if (captionOverrides.strokeWidthPx != null) 'strokeWidthPx': captionOverrides.strokeWidthPx,
        if (captionOverrides.bgOpacity != null) 'backgroundOpacity': captionOverrides.bgOpacity,
        if (captionOverrides.align != null) 'alignment': captionOverrides.align,
        if (captionOverrides.underline != null) 'underline': captionOverrides.underline,
        'safeZone': safeZone.name,
        'autoEmoji': autoSettings.autoEmoji,
        'keywordEmphasis': autoSettings.keywordEmphasis,
        'faceAvoid': autoSettings.faceAvoid,
      };
}

/// 1-Tap Look Recipes migrated from legacy ProEditRecipes into Caption Editor.
class CaptionLookRecipe {
  const CaptionLookRecipe({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.captionTemplateId,
    required this.colorGrade,
    required this.audioEqPreset,
    this.textTemplateId,
    this.enhanceVideoQuality = false,
    this.autoCutSilences = true,
  });

  final String id;
  final String name;
  final String subtitle;
  final String captionTemplateId;
  final CaptionEditorColorGrade colorGrade;
  final String audioEqPreset;
  final String? textTemplateId;
  final bool enhanceVideoQuality;
  final bool autoCutSilences;
}

const captionLookRecipes = <CaptionLookRecipe>[
  CaptionLookRecipe(
    id: 'clean_founder',
    name: 'Clean Founder',
    subtitle: 'Studio daylight & sharp voice EQ',
    captionTemplateId: 'FOUNDER_PUNCH',
    audioEqPreset: 'voice_clarity',
    textTemplateId: 'clean_editorial',
    enhanceVideoQuality: true,
    colorGrade: CaptionEditorColorGrade(
      preset: 'clean_creator',
      contrast: 0.06,
      saturation: 0.04,
      highlights: -0.08,
      shadows: 0.14,
      clarity: 0.18,
      sharpness: 0.22,
      vibrance: 0.12,
    ),
  ),
  CaptionLookRecipe(
    id: 'fast_viral',
    name: 'High-Retention Reel',
    subtitle: 'Punchy contrast & spotlight words',
    captionTemplateId: 'SPOTLIGHT_WORD',
    audioEqPreset: 'bright_crisp',
    textTemplateId: 'bold_title',
    colorGrade: CaptionEditorColorGrade(
      preset: 'punchy_pop',
      contrast: 0.12,
      saturation: 0.08,
      clarity: 0.24,
      vibrance: 0.20,
      sharpness: 0.28,
      vignette: 0.18,
    ),
  ),
  CaptionLookRecipe(
    id: 'podcast_gold',
    name: 'Podcast Authority',
    subtitle: 'Warm studio tone & duo captions',
    captionTemplateId: 'PODCAST_DUO',
    audioEqPreset: 'warm_podcast',
    textTemplateId: 'lower_third',
    colorGrade: CaptionEditorColorGrade(
      preset: 'warm_film',
      temperature: 0.10,
      contrast: 0.05,
      shadows: 0.12,
      highlights: -0.10,
      noiseReduction: 0.20,
      sharpness: 0.18,
    ),
  ),
  CaptionLookRecipe(
    id: 'minimal_white_orange',
    name: 'Minimal Studio',
    subtitle: 'Clean high-key clarity',
    captionTemplateId: 'MUMBAI_STUDIO',
    audioEqPreset: 'voice_clarity',
    textTemplateId: 'subscribe_cta',
    colorGrade: CaptionEditorColorGrade(
      preset: 'none',
      exposure: 0.08,
      whites: 0.10,
      clarity: 0.12,
      vibrance: 0.10,
      vignette: 0.10,
    ),
  ),
  CaptionLookRecipe(
    id: 'cinematic_film',
    name: 'Cinematic Doc',
    subtitle: 'Teal-orange lift & subtle vignette',
    captionTemplateId: 'LIQUID_GLASS',
    audioEqPreset: 'warm_podcast',
    textTemplateId: 'quote',
    autoCutSilences: false,
    colorGrade: CaptionEditorColorGrade(
      preset: 'crisp_tech',
      contrast: 0.08,
      fade: 0.15,
      vignette: 0.32,
      shadows: 0.06,
      highlights: -0.06,
    ),
  ),
];
