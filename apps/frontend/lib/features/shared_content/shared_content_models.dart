import 'package:flutter/material.dart';

class RenderedCarouselSlide {
  const RenderedCarouselSlide({
    required this.index,
    required this.key,
    required this.url,
  });

  final int index;
  final String key;
  final String url;

  factory RenderedCarouselSlide.fromJson(Map<String, dynamic> j) => RenderedCarouselSlide(
        index: (j['index'] as num?)?.toInt() ?? 1,
        key: j['key']?.toString() ?? '',
        url: j['url']?.toString() ?? '',
      );
}

class SharedContentOutput {
  const SharedContentOutput({
    required this.id,
    required this.outputType,
    required this.status,
    required this.payload,
    this.title,
    this.linkedPostId,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String outputType; // reel_script | tutorial_script | carousel | text_post | blueprint_2d | video_2d
  final String status;
  final String? title;
  final Map<String, dynamic> payload;
  final String? linkedPostId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  List<RenderedCarouselSlide> get renderedSlides {
    final raw = payload['renderedSlides'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => RenderedCarouselSlide.fromJson(Map<String, dynamic>.from(e)))
        .where((s) => s.url.isNotEmpty)
        .toList()
      ..sort((a, b) => a.index.compareTo(b.index));
  }

  factory SharedContentOutput.fromJson(Map<String, dynamic> j) => SharedContentOutput(
        id: j['id']?.toString() ?? '',
        outputType: j['outputType']?.toString() ?? 'reel_script',
        status: j['status']?.toString() ?? 'ready',
        title: j['title']?.toString(),
        payload: j['payloadJson'] is Map ? Map<String, dynamic>.from(j['payloadJson'] as Map) : const {},
        linkedPostId: j['linkedPostId']?.toString(),
        createdAt: j['createdAt'] != null ? DateTime.tryParse(j['createdAt'].toString()) : null,
        updatedAt: j['updatedAt'] != null ? DateTime.tryParse(j['updatedAt'].toString()) : null,
      );
}

class SharedContentItem {
  const SharedContentItem({
    required this.id,
    required this.projectId,
    required this.sourcePlatform,
    required this.sourceFormat,
    required this.status,
    required this.stage,
    required this.progress,
    this.sourceUrl,
    this.canonicalUrl,
    this.rawSharedText,
    this.authorHandle,
    this.title,
    this.thumbnailUrl,
    this.durationSec,
    this.transcript,
    this.slideTexts = const [],
    this.extractedFrameCount = 0,
    this.analysis,
    this.visionModeUsed,
    this.errorMessage,
    this.outputs = const [],
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String projectId;
  final String sourcePlatform; // youtube | instagram | facebook | linkedin | unknown
  final String sourceFormat; // reel | video | carousel | text_post | image | unknown
  final String status; // queued | extracting | analyzing | awaiting_vision_bridge | ready | failed
  final String stage;
  final int progress;
  final String? sourceUrl;
  final String? canonicalUrl;
  final String? rawSharedText;
  final String? authorHandle;
  final String? title;
  final String? thumbnailUrl;
  final double? durationSec;
  final String? transcript;
  final List<String> slideTexts;
  final int extractedFrameCount;
  final Map<String, dynamic>? analysis;
  final String? visionModeUsed;
  final String? errorMessage;
  final List<SharedContentOutput> outputs;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isProcessing =>
      status == 'queued' || status == 'extracting' || status == 'analyzing';

  SharedContentItem copyWith({
    String? status,
    String? stage,
    int? progress,
    String? errorMessage,
    bool clearError = false,
  }) =>
      SharedContentItem(
        id: id,
        projectId: projectId,
        sourcePlatform: sourcePlatform,
        sourceFormat: sourceFormat,
        status: status ?? this.status,
        stage: stage ?? this.stage,
        progress: progress ?? this.progress,
        sourceUrl: sourceUrl,
        canonicalUrl: canonicalUrl,
        rawSharedText: rawSharedText,
        authorHandle: authorHandle,
        title: title,
        thumbnailUrl: thumbnailUrl,
        durationSec: durationSec,
        transcript: transcript,
        slideTexts: slideTexts,
        extractedFrameCount: extractedFrameCount,
        analysis: analysis,
        visionModeUsed: visionModeUsed,
        errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
        outputs: outputs,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

  SharedContentOutput? latestOutput(String type) {
    for (final o in outputs) {
      if (o.outputType == type && o.status == 'ready') return o;
    }
    return null;
  }

  SharedContentOutput? get latestScript =>
      latestOutput('reel_script') ?? latestOutput('tutorial_script');

  SharedContentOutput? get latestCarousel => latestOutput('carousel');
  SharedContentOutput? get latestTextPost => latestOutput('text_post');
  SharedContentOutput? get latestBlueprint2d => latestOutput('blueprint_2d');
  SharedContentOutput? get latestVideo2d => latestOutput('video_2d');

  factory SharedContentItem.fromJson(Map<String, dynamic> j) {
    final outs = <SharedContentOutput>[];
    if (j['outputs'] is List) {
      for (final o in j['outputs'] as List) {
        if (o is Map) outs.add(SharedContentOutput.fromJson(Map<String, dynamic>.from(o)));
      }
    }
    final slides = <String>[];
    if (j['slideTextsJson'] is List) {
      for (final s in j['slideTextsJson'] as List) {
        if (s != null && s.toString().trim().isNotEmpty) slides.add(s.toString());
      }
    }
    return SharedContentItem(
      id: j['id']?.toString() ?? '',
      projectId: j['projectId']?.toString() ?? '',
      sourcePlatform: j['sourcePlatform']?.toString() ?? 'unknown',
      sourceFormat: j['sourceFormat']?.toString() ?? 'unknown',
      status: j['status']?.toString() ?? 'queued',
      stage: j['stage']?.toString() ?? 'queued',
      progress: (j['progress'] as num?)?.toInt() ?? 0,
      sourceUrl: j['sourceUrl']?.toString(),
      canonicalUrl: j['canonicalUrl']?.toString(),
      rawSharedText: j['rawSharedText']?.toString(),
      authorHandle: j['authorHandle']?.toString(),
      title: j['title']?.toString(),
      thumbnailUrl: j['thumbnailUrl']?.toString(),
      durationSec: (j['durationSec'] as num?)?.toDouble(),
      transcript: j['transcript']?.toString(),
      slideTexts: slides,
      extractedFrameCount: (j['extractedFrameCount'] as num?)?.toInt() ?? 0,
      analysis: j['analysisJson'] is Map ? Map<String, dynamic>.from(j['analysisJson'] as Map) : null,
      visionModeUsed: j['visionModeUsed']?.toString(),
      errorMessage: j['errorMessage']?.toString(),
      outputs: outs,
      createdAt: j['createdAt'] != null ? DateTime.tryParse(j['createdAt'].toString()) : null,
      updatedAt: j['updatedAt'] != null ? DateTime.tryParse(j['updatedAt'].toString()) : null,
    );
  }

  String get formatLabel => switch (sourceFormat) {
        'reel' => 'Reel',
        'video' => 'Video',
        'carousel' => 'Carousel',
        'text_post' => 'Text Post',
        'image' => 'Image',
        _ => 'Post',
      };

  String get platformLabel => switch (sourcePlatform) {
        'youtube' => 'YouTube',
        'instagram' => 'Instagram',
        'facebook' => 'Facebook',
        'linkedin' => 'LinkedIn',
        _ => 'Shared',
      };

  IconData get platformIcon => switch (sourcePlatform) {
        'youtube' => Icons.play_circle_fill_rounded,
        'instagram' => Icons.camera_alt_rounded,
        'facebook' => Icons.facebook_rounded,
        'linkedin' => Icons.work_rounded,
        _ => Icons.link_rounded,
      };
}
