import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import '../command_center/cc_widgets.dart';
import '../library/save_to_folder_sheet.dart';
import '../planner/assign_to_calendar_sheet.dart';
import '../planner/carousel_sheet.dart';
import '../shared_content/carousel_slide_renderer.dart' show saveCarouselSlidesToGallery;
import '../capture/teleprompter_setup_sheet.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/advanced_video_settings_sheet.dart';
import 'check_content_sheet.dart';

/// Unified, non-scattered action dock shared across Draft from Idea, Repurpose Long Content,
/// Generate from Identity, Trend Lab outputs, and Check My Content improvements.
class ContentActionDock extends ConsumerStatefulWidget {
  const ContentActionDock({
    super.key,
    required this.projectId,
    required this.format, // video | carousel | text
    required this.title,
    this.platform = 'instagram',
    this.hook = '',
    this.scriptText = '',
    this.scriptBeats = const [],
    this.loopLine = '',
    this.slides = const [],
    this.caption = '',
    this.cta = '',
    this.hashtags = const [],
    this.durationSec,
    this.pieceId,
    this.pillar = 'Content Studio',
  });

  final String projectId;
  final String format;
  final String title;
  final String platform;
  final String hook;
  final String scriptText;
  final List<String> scriptBeats;
  final String loopLine;
  final List<Json> slides;
  final String caption;
  final String cta;
  final List<String> hashtags;
  final int? durationSec;
  final String? pieceId;
  final String pillar;

  @override
  ConsumerState<ContentActionDock> createState() => _ContentActionDockState();
}

class _ContentActionDockState extends ConsumerState<ContentActionDock> {
  bool _openingCarouselStudio = false;

  String get _copyableBody {
    final parts = <String>[];
    if (widget.scriptText.trim().isNotEmpty) {
      parts.add(widget.scriptText.trim());
    } else if (widget.hook.trim().isNotEmpty && widget.format != 'video') {
      parts.add(widget.hook.trim());
    }
    if (widget.slides.isNotEmpty) {
      parts.add([
        for (var i = 0; i < widget.slides.length; i++)
          'Slide ${i + 1}: ${jStrOr(widget.slides[i]['headline'], '')}\n${jStrOr(widget.slides[i]['body'], '')}'.trim(),
      ].join('\n\n'));
    }
    if (widget.caption.trim().isNotEmpty && widget.caption.trim() != widget.scriptText.trim()) {
      parts.add(widget.caption.trim());
    }
    if (widget.hashtags.isNotEmpty) {
      parts.add(widget.hashtags.join(' '));
    }
    return parts.join('\n\n');
  }

  Json get _calendarPiecePayload => buildCalendarAssignPiecePayload(
        title: widget.title,
        format: widget.format,
        platform: widget.platform,
        pillar: widget.pillar,
        hook: widget.hook,
        scriptText: widget.scriptText,
        scriptBeats: widget.scriptBeats,
        loopLine: widget.loopLine,
        slides: widget.slides,
        caption: widget.caption,
        cta: widget.cta,
        hashtags: widget.hashtags,
        durationSec: widget.durationSec,
      );

  Future<void> _openCarouselDesigner() async {
    var targetPieceId = widget.pieceId;
    if (targetPieceId == null || targetPieceId.isEmpty) {
      setState(() => _openingCarouselStudio = true);
      try {
        final assigned = await ref.read(socialApiProvider).assignToCalendar(
              widget.projectId,
              pieces: [
                {
                  ..._calendarPiecePayload,
                  'dateScheduled': DateTime.now().toIso8601String().slice(0, 10),
                },
              ],
              skipOccupiedDates: false,
            );
        final createdList = jList(assigned['pieces'], (m) => m);
        targetPieceId = jStr(createdList.firstOrNull?['id']) ?? jStr(createdList.firstOrNull?['_id']);
      } catch (e) {
        if (mounted) showError(context, e);
      } finally {
        if (mounted) setState(() => _openingCarouselStudio = false);
      }
    }
    if (!mounted) return;
    if (targetPieceId != null && targetPieceId.isNotEmpty) {
      final rawSlides = (_calendarPiecePayload['carouselSlides'] is List)
          ? (_calendarPiecePayload['carouselSlides'] as List)
          : const [];
      final slideLines = <String>[
        for (int i = 0; i < rawSlides.length; i++)
          if (rawSlides[i] is Map)
            'Slide ${i + 1}: ${(rawSlides[i]['headline'] ?? rawSlides[i]['title'] ?? '').toString()} ${(rawSlides[i]['body'] ?? '').toString()}'.trim(),
      ].where((l) => l.length > 8).join('\n');
      await showCarouselSheet(
        context,
        projectId: widget.projectId,
        pieceId: targetPieceId,
        title: widget.title,
        initialPrompt: slideLines.isNotEmpty ? slideLines : widget.caption,
        initialMode: slideLines.isNotEmpty ? 'script' : 'topic',
      );
    }
  }

  void _openCreatePost() {
    final content = widget.caption.trim().isNotEmpty ? widget.caption.trim() : _copyableBody;
    final tagSuffix = widget.hashtags.isNotEmpty ? '\n\n${widget.hashtags.join(' ')}' : '';
    final fullContent = content.contains('#') || tagSuffix.isEmpty ? content : '$content$tagSuffix';
    context.push('/posts/new?projectId=${widget.projectId}', extra: {
      'title': widget.title,
      'hook': widget.hook,
      'content': fullContent,
      'platforms': [widget.platform],
      'mediaType': widget.format == 'video' ? 'video' : widget.format == 'carousel' ? 'carousel' : 'text',
    });
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.format == 'video';
    final isCarousel = widget.format == 'carousel';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isVideo) ...[
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => showTeleprompterSetupSheet(
                      context,
                      projectId: widget.projectId,
                      prefillScript: widget.scriptText.isNotEmpty ? widget.scriptText : _copyableBody,
                      prefillHook: widget.hook.isNotEmpty ? widget.hook : widget.title,
                      pieceId: widget.pieceId,
                    ),
                    icon: const Icon(Icons.videocam_rounded, size: 17),
                    label: const Text('Shoot', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => open2dAnimationFlow(
                      context,
                      ref,
                      projectId: widget.projectId,
                      calendarPieceId: widget.pieceId,
                      initialInputMode: Create2dInputMode.script,
                      initialPrompt: widget.scriptText.isNotEmpty ? widget.scriptText : _copyableBody,
                      initialDurationSec: widget.durationSec,
                    ),
                    icon: const Icon(Icons.movie_creation_rounded, size: 17),
                    label: const Text('AI Video', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
            ),
          ] else if (isCarousel) ...[
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _openingCarouselStudio ? null : _openCarouselDesigner,
                    icon: _openingCarouselStudio
                        ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.view_carousel_rounded, size: 17),
                    label: Text(_openingCarouselStudio ? 'Preparing…' : 'Design Slides', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                if (widget.slides.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () async {
                        try {
                          final count = await saveCarouselSlidesToGallery(widget.slides);
                          if (context.mounted) showSuccess(context, 'Saved $count PNGs to Pictures/Trimqa.');
                        } catch (e) {
                          if (context.mounted) showError(context, e);
                        }
                      },
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: Text('Save PNGs (${widget.slides.length})', maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
              ],
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _openCreatePost,
                    icon: const Icon(Icons.post_add_rounded, size: 17),
                    label: const Text('Create Post', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => showCheckContentSheet(
                      context,
                      projectId: widget.projectId,
                      initialToolId: 'voice',
                      initialText: widget.caption.isNotEmpty ? widget.caption : _copyableBody,
                    ),
                    icon: const Icon(Icons.record_voice_over_rounded, size: 17),
                    label: const Text('Humanize', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => AssignToCalendarSheet.showSingle(
                  context,
                  projectId: widget.projectId,
                  piece: _calendarPiecePayload,
                ),
                icon: const Icon(Icons.event_available_rounded, size: 15),
                label: const Text('Add to Calendar'),
              ),
              if (isVideo || isCarousel)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: _openCreatePost,
                  icon: const Icon(Icons.post_add_rounded, size: 15),
                  label: const Text('Create Post'),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => showCheckContentSheet(
                  context,
                  projectId: widget.projectId,
                  initialToolId: isVideo
                      ? (widget.scriptText.trim().isNotEmpty ? 'script' : 'hook')
                      : 'caption',
                  initialText: isVideo
                      ? (widget.scriptText.trim().isNotEmpty ? widget.scriptText : widget.hook)
                      : _copyableBody,
                ),
                icon: const Icon(Icons.fact_check_rounded, size: 15),
                label: Text(isVideo ? 'Check Script' : 'Check Copy'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => SaveToFolderSheet.show(
                  context,
                  defaultTitle: widget.title,
                  content: _copyableBody,
                  category: isVideo ? VaultNoteCategory.script : VaultNoteCategory.general,
                  tags: ['studio', widget.format, widget.platform],
                  pieceId: widget.pieceId,
                ),
                icon: const Icon(Icons.bookmark_add_rounded, size: 15),
                label: const Text('Save to Library'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => copyText(context, _copyableBody, 'Content'),
                icon: const Icon(Icons.copy_rounded, size: 15),
                label: const Text('Copy'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

extension on String {
  String slice(int start, int end) => length <= end ? substring(start) : substring(start, end);
}
