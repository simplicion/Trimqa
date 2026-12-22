import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/native_engine/edit_ir.dart';
import '../../core/theme/app_theme.dart';
import 'caption_catalog.dart';
import 'caption_template_apply.dart';
import 'studio_controller.dart';
import 'studio_session_screen.dart' show captionPreviewLayer;
import 'video_thumbnails.dart';

/// Length of the looping preview: the first 3 s of the user's clip.
const captionPreviewLoopMs = 3000;

/// The user's own captions for the first 3 s of the timeline: the speech captions that start there, else captions
/// built from the transcript's words, else one sample line. Times stay on the timeline (0..3000 ms).
List<EditIrCaption> captionPreviewSource(StudioController c) {
  final ir = c.ir;
  if (ir == null) return const [];
  final own = [
    for (final x in ir.captions)
      if (x.kind == 'caption' && x.startMs < captionPreviewLoopMs) x,
  ];
  if (own.isNotEmpty) return own;
  // If speech starts after 3 s (intro music / fade-in), rebase the first real caption to 0..2500 ms.
  final firstSpeech = ir.captions.where((x) => x.kind == 'caption' && x.text.trim().isNotEmpty).firstOrNull;
  if (firstSpeech != null) {
    final shift = firstSpeech.startMs;
    final dur = (firstSpeech.endMs - shift).clamp(800, captionPreviewLoopMs);
    return [
      EditIrCaption(
        id: 'preview_${firstSpeech.id}',
        startMs: 0,
        endMs: dur,
        text: firstSpeech.text,
        language: firstSpeech.language,
        words: [
          for (final w in firstSpeech.words)
            EditIrWord(
              text: w.text,
              startMs: (w.startMs - shift).clamp(0, dur - 1),
              endMs: (w.endMs - shift).clamp(1, dur),
              highlight: w.highlight,
              color: w.color,
              scale: w.scale,
            ),
        ],
      ),
    ];
  }
  final words = [
    for (final w in c.words)
      if (w.startMs < captionPreviewLoopMs) EditIrWord(text: w.text, startMs: w.startMs, endMs: w.endMs),
  ];
  if (words.isNotEmpty) {
    final out = <EditIrCaption>[];
    for (var i = 0; i < words.length; i += 3) {
      final g = words.sublist(i, (i + 3).clamp(0, words.length));
      out.add(
        EditIrCaption(
          id: 'preview_$i',
          startMs: g.first.startMs,
          endMs: g.last.endMs,
          text: EditIrCaption.joinWordsForScript([for (final w in g) w.text]),
          words: g,
        ),
      );
    }
    return out;
  }
  const sample = ['Your', 'captions', 'here'];
  return [
    EditIrCaption(
      id: 'preview_sample',
      startMs: 0,
      endMs: captionPreviewLoopMs,
      text: sample.join(' '),
      words: [
        for (final (i, w) in sample.indexed) EditIrWord(text: w, startMs: i * 800, endMs: i * 800 + 700),
      ],
    ),
  ];
}

/// Template gallery: every caption template as a 9:16 card that plays its look over the first 3 s of the user's
/// clip (frames of the clip behind the user's own captions, drawn by the preview's caption painter). One tap picks
/// a template ([onSelect]).
class CaptionGallery extends StatefulWidget {
  const CaptionGallery({
    super.key,
    required this.controller,
    required this.selectedId,
    required this.onSelect,
    this.animate = true,
    this.templates,
    this.showFilters = true,
    this.searchTrailing,
  });

  final StudioController controller;
  final String? selectedId;
  final ValueChanged<CaptionTemplate> onSelect;

  /// Off in tests that settle the widget tree (a looping animation never settles).
  final bool animate;

  /// Defaults to CaptionCatalog.templates.
  final List<CaptionTemplate>? templates;

  /// Show category filter chips (`All`, `Clean`, `Viral`, `Cinematic`, `Podcast`, `Desi`, `Luxury`).
  final bool showFilters;

  /// Optional action rendered beside the search box (e.g. `Save preset`).
  final Widget? searchTrailing;

  @override
  State<CaptionGallery> createState() => _CaptionGalleryState();
}

class _CaptionGalleryState extends State<CaptionGallery> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: captionPreviewLoopMs),
  );

  static const _categories = ['All', 'Clean', 'Viral', 'Cinematic', 'Podcast', 'Desi', 'Luxury'];
  String _category = 'All';
  String _query = '';
  final _searchCtl = TextEditingController();

  /// Frames of the clip at 0 / 1 / 2 s (null until extracted, or when the clip has none).
  List<String?> _frames = const [null, null, null];

  bool _matchesCategory(CaptionTemplate t) {
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      final hay = '${t.name} ${t.id} ${t.description} ${t.bestFor.join(' ')}'.toLowerCase();
      if (!hay.contains(q)) return false;
    }
    if (_category == 'All') return true;
    final tags = t.bestFor.map((b) => b.toLowerCase()).join(' ');
    final id = t.id.toLowerCase();
    return switch (_category) {
      'Clean' => t.energy <= 2 || tags.contains('minimal') || tags.contains('clean') || id.contains('clean') || id.contains('glass') || id.contains('ivory') || id.contains('mint'),
      'Viral' => t.energy >= 4 || tags.contains('hype') || tags.contains('viral') || tags.contains('hooks') || id.contains('impact') || id.contains('spotlight') || id.contains('dual_stack'),
      'Cinematic' => tags.contains('cinematic') || tags.contains('story') || tags.contains('film') || tags.contains('documentary') || id.contains('cinema') || id.contains('docu') || id.contains('typewriter'),
      'Podcast' => tags.contains('podcast') || tags.contains('interview') || tags.contains('talking') || id.contains('podcast') || id.contains('kinetic'),
      'Desi' => tags.contains('hindi') || tags.contains('hinglish') || tags.contains('indian') || id.contains('desi'),
      'Luxury' => tags.contains('luxury') || tags.contains('fashion') || tags.contains('editorial') || id.contains('gold') || id.contains('luxe'),
      _ => true,
    };
  }

  @override
  void initState() {
    super.initState();
    if (widget.animate) _clock.repeat();
    _loadFrames();
  }

  @override
  void didUpdateWidget(CaptionGallery old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_clock.isAnimating) _clock.repeat();
    if (!widget.animate && _clock.isAnimating) _clock.stop();
  }

  Future<bool> _isBrightEnough(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      if (bytes.length < 1000) return false;
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 32, targetHeight: 32);
      final frame = await codec.getNextFrame();
      final bd = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      codec.dispose();
      if (bd == null || bd.lengthInBytes < 4) return true;
      var sum = 0.0;
      final pxCount = bd.lengthInBytes ~/ 4;
      for (var i = 0; i < bd.lengthInBytes; i += 4) {
        sum += 0.299 * bd.getUint8(i) + 0.587 * bd.getUint8(i + 1) + 0.114 * bd.getUint8(i + 2);
      }
      return (sum / pxCount) >= 18.0;
    } catch (_) {
      return true;
    }
  }

  Future<void> _loadFrames() async {
    final c = widget.controller;
    final clip = c.ir?.clips.firstOrNull;
    final path = clip != null ? (c.sourcePaths[clip.assetId] ?? c.sourcePath) : c.sourcePath;
    if (path == null || !VideoThumbnails.isLocalVideo(path)) return;
    final dur = c.ir?.durationMs ?? 0;
    final speechMids = [
      for (final cap in c.ir?.captions ?? const <EditIrCaption>[])
        if (cap.kind == 'caption') (cap.startMs + cap.endMs) ~/ 2,
    ];
    final sampleTimes = speechMids.length >= 3
        ? speechMids.take(3).toList()
        : dur > 4000
            ? [(dur * 0.15).round(), (dur * 0.40).round(), (dur * 0.65).round()]
            : const [500, 1200, 2000];
    final out = <String?>[];
    for (final at in sampleTimes) {
      var frame = await VideoThumbnails.frameFor(path, atMs: at);
      if (frame != null && !await _isBrightEnough(frame) && dur > 2000) {
        // Retry slightly later in case frame landed on a black fade-in.
        frame = await VideoThumbnails.frameFor(path, atMs: (at + dur ~/ 4).clamp(0, dur - 200)) ?? frame;
      }
      out.add(frame);
    }
    if (mounted) setState(() => _frames = out);
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.templates ?? CaptionCatalog.templates;
    final templates = widget.showFilters ? all.where(_matchesCategory).toList() : all;
    final source = captionPreviewSource(widget.controller);
    final ir = widget.controller.ir;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showFilters) ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('caption-gallery-search'),
                  controller: _searchCtl,
                  onChanged: (v) => setState(() => _query = v.trim()),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Search ${all.length} templates (e.g. gold, minimal, podcast)…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _searchCtl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
              ),
              if (widget.searchTrailing != null) ...[
                const SizedBox(width: 8),
                widget.searchTrailing!,
              ],
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final cat in _categories)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: ValueKey('caption-filter-$cat'),
                      label: Text(cat),
                      visualDensity: VisualDensity.compact,
                      selected: _category == cat,
                      onSelected: (_) => setState(() => _category = cat),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        SizedBox(
          height: 190,
          child: templates.isEmpty
              ? Center(
                  child: Text(
                    'No templates in this category.',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: templates.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) {
                    final t = templates[i];
                    final styled = [
                      for (final cap in source)
                        EditIrCaption(
                          id: cap.id,
                          startMs: cap.startMs,
                          endMs: cap.endMs,
                          text: cap.text,
                          words: cap.words,
                          style: CaptionTemplateApply.styleFor(
                            t,
                            text: cap.text,
                            canvasW: ir?.canvas.width ?? 1080,
                            canvasH: ir?.canvas.height ?? 1920,
                          ).style,
                        ),
                    ];
                    return _TemplateCard(
                      key: ValueKey('caption-template-${t.id}'),
                      template: t,
                      captions: styled,
                      frames: _frames,
                      clock: _clock,
                      controller: widget.controller,
                      canvasWidth: ir?.canvas.width ?? 1080,
                      selected: widget.selectedId != null && CaptionCatalog.canonicalId(widget.selectedId!) == t.id,
                      onTap: () => widget.onSelect(t),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    super.key,
    required this.template,
    required this.captions,
    required this.frames,
    required this.clock,
    required this.controller,
    required this.canvasWidth,
    required this.selected,
    required this.onTap,
  });

  final CaptionTemplate template;
  final List<EditIrCaption> captions;
  final List<String?> frames;
  final Animation<double> clock;
  final StudioController controller;
  final int canvasWidth;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: 'Caption template ${template.name}',
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          children: [
            Container(
              width: 90,
              height: 160,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: selected ? AppTheme.primary : AppTheme.border, width: selected ? 3 : 1),
              ),
              child: AnimatedBuilder(
                animation: clock,
                builder: (context, _) {
                  final t = (clock.value * captionPreviewLoopMs).round();
                  final frame = frames[(t ~/ 1000).clamp(0, frames.length - 1)];
                  final active = captions.where((c) => t >= c.startMs && t < c.endMs).firstOrNull;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      if (frame != null)
                        Image.file(File(frame), fit: BoxFit.cover, gaplessPlayback: true)
                      else
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0xFF2A2F3A), Color(0xFF0E1015)],
                            ),
                          ),
                        ),
                      if (active != null)
                        IgnorePointer(
                          // The preview painter is draggable; a gallery card only shows it.
                          // ignore: invalid_use_of_visible_for_testing_member
                          child: captionPreviewLayer(
                            key: ValueKey('${template.id}-${active.id}'),
                            caption: active,
                            t: t,
                            canvasWidth: canvasWidth,
                            controller: controller,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: 90,
              child: Text(
                template.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                  color: selected ? AppTheme.primary : AppTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
