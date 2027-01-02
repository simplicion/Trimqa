import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/autopilot.dart';
import '../../data/models/content_calendar.dart';
import '../../data/models/trend_report.dart';
import '../../data/models/vault_item.dart';
import '../command_center/cc_widgets.dart';
import '../library/save_to_folder_sheet.dart';
import '../planner/assign_to_calendar_sheet.dart';
import '../planner/calendar_detail_screen.dart' show TrendEvidenceCard;
import '../planner/carousel_sheet.dart';
import '../capture/teleprompter_setup_sheet.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/advanced_video_settings_sheet.dart';
import 'check_content_sheet.dart';
import 'content_check_screens.dart';
import 'draft_post_sheet.dart';
import 'trend_lab_providers.dart';

/// Trend Lab generated piece viewer (Video Script, Carousel, or Text Post).
/// Renders inside a clean bottom sheet when [inBottomSheet] is true, or as a route page otherwise.
class TrendScriptScreen extends ConsumerStatefulWidget {
  const TrendScriptScreen({
    super.key,
    required this.projectId,
    required this.pieceId,
    this.pollInterval,
    this.inBottomSheet = false,
  });
  final String projectId;
  final String pieceId;
  final Duration? pollInterval;
  final bool inBottomSheet;

  @override
  ConsumerState<TrendScriptScreen> createState() => _TrendScriptScreenState();
}

class _TrendScriptScreenState extends ConsumerState<TrendScriptScreen> with JobPoller<TrendScriptScreen, TrendScriptJob> {
  final bool _saving = false;

  @override
  Duration? get interval => widget.pollInterval;

  @override
  Future<TrendScriptJob> fetchJob() async {
    final local = ref.read(localTrendScriptsProvider)[widget.pieceId];
    if (local != null) return local;
    return ref.read(socialApiProvider).getTrendScript(widget.projectId, widget.pieceId);
  }

  @override
  bool isFinished(TrendScriptJob job) => job.status != 'generating';

  @override
  void initState() {
    super.initState();
    startPolling();
  }

  @override
  void didUpdateWidget(covariant TrendScriptScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pieceId != widget.pieceId || oldWidget.projectId != widget.projectId) {
      job = null;
      pollError = null;
      startPolling();
    }
  }

  String _scriptText(CalendarPiece p, PieceBrief? b) => b?.hasScript == true
      ? b!.teleprompterText
      : (b?.carouselSlides.isNotEmpty == true
          ? b!.carouselSlides.map((s) => [s.headline, if (s.body != null) s.body!].join('\n')).join('\n\n')
          : p.adCopyFull);

  /// Saves the script / carousel / text into any selected (or newly created) Library folder.
  Future<void> _save(CalendarPiece p, PieceBrief? b) async {
    final isText = !(b?.hasScript == true) && !(b?.carouselSlides.isNotEmpty == true);
    await SaveToFolderSheet.show(
      context,
      defaultTitle: b?.spokenHook ?? p.headline,
      content: _scriptText(p, b),
      category: isText ? VaultNoteCategory.general : VaultNoteCategory.script,
      tags: const ['trend-lab'],
      pieceId: p.id,
    );
  }

  String _headerTitle(CalendarPiece? p) {
    final ct = (p?.contentType ?? '').toLowerCase();
    if (ct.contains('carousel')) return 'Your Carousel';
    if (ct.contains('text')) return 'Your Text Post';
    return 'Your Video Script';
  }

  @override
  Widget build(BuildContext context) {
    final j = job;
    final body = j == null
        ? (pollError != null ? ErrorView(error: pollError!, onRetry: startPolling) : const LoadingView())
        : j.status == 'failed'
            ? ErrorView(error: j.errorMessage ?? 'This piece could not be generated.', onRetry: () => Navigator.of(context).maybePop())
            : j.status == 'generating' || j.piece == null
                ? ListView(padding: const EdgeInsets.all(24), children: [
                    const LinearProgressIndicator(),
                    const SizedBox(height: 16),
                    Text('Crafting from trend', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 6),
                    Text(
                      'Writer, Hook Lab, copywriter, platform craft, and critic agents are building this.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  ])
                : _Ready(
                    piece: j.piece!,
                    saving: _saving,
                    onSave: _save,
                    projectId: widget.projectId,
                    extractText: _scriptText,
                    inBottomSheet: widget.inBottomSheet,
                  );

    if (widget.inBottomSheet) {
      return SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 10),
            const AppSheetGrabHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _headerTitle(j?.piece),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(_headerTitle(j?.piece))),
      body: body,
    );
  }
}

class _Ready extends ConsumerWidget {
  const _Ready({
    required this.piece,
    required this.saving,
    required this.onSave,
    required this.projectId,
    required this.extractText,
    this.inBottomSheet = false,
  });
  final CalendarPiece piece;
  final bool saving;
  final Future<void> Function(CalendarPiece, PieceBrief?) onSave;
  final String projectId;
  final String Function(CalendarPiece, PieceBrief?) extractText;
  final bool inBottomSheet;

  void _copy(BuildContext context, String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    showInfo(context, '$label copied');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = PieceBrief.parse(piece.videoScriptOrHooks);
    final ct = piece.contentType.toLowerCase();
    final isCarousel = b?.carouselSlides.isNotEmpty == true || ct.contains('carousel');
    final isVideo = !isCarousel && !ct.contains('text') && (ct.contains('reel') || ct.contains('video') || b?.body.isNotEmpty == true || b?.hasScript == true);
    final fullText = extractText(piece, b);
    final fullCopyWithCaption = [fullText, if (piece.adCopyFull.trim().isNotEmpty && piece.adCopyFull.trim() != fullText.trim()) piece.adCopyFull.trim()].join('\n\n');
    final videoBriefPrompt = [
      if ((b?.teleprompterText ?? '').trim().isNotEmpty) b!.teleprompterText.trim(),
      if (piece.headline.trim().isNotEmpty) 'Title/Topic: ${piece.headline.trim()}',
      if ((b?.visualBrief ?? '').trim().isNotEmpty) 'Visual Direction: ${b!.visualBrief}',
      if ((b?.cta ?? '').trim().isNotEmpty) 'CTA: ${b!.cta}',
    ].join('\n\n');

    return ListView(padding: const EdgeInsets.fromLTRB(16, 10, 16, 28), children: [
      Text(piece.headline, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: [
        StatusChip(label: piece.contentType, color: AppTheme.accent),
        if (piece.mood != null) StatusChip(label: piece.mood!.replaceAll('_', ' '), color: AppTheme.accentBlue, icon: Icons.mood_rounded),
        if (b?.durationSec != null) StatusChip(label: '${b!.durationSec}s', color: AppTheme.textSecondary, icon: Icons.timer_rounded),
        if (piece.trend?.signal != null)
          StatusChip(
            label: piece.trend!.signal!,
            color: piece.trend!.signal!.startsWith('Local') ? AppTheme.primary : AppTheme.success,
            icon: piece.trend!.signal!.startsWith('Local') ? Icons.memory_rounded : Icons.hub_rounded,
          ),
        if (piece.criticSkipped) StatusChip(label: 'Not reviewed', color: AppTheme.warning, icon: Icons.rule_rounded),
      ]),
      const SizedBox(height: 12),
      if (b?.spokenHook != null)
        SectionCard(
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('HOOK', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.textMuted)),
                const SizedBox(height: 4),
                Text(b!.spokenHook!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                if (b.onScreenHook != null) Text('On screen: ${b.onScreenHook}', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
              ]),
            ),
            if (b.hookScore != null) ScoreBadge(score: b.hookScore!, label: 'hook'),
          ]),
        ),
      if (isVideo) ...[
        SectionHeader('Script'),
        for (var i = 0; i < b!.body.length; i++)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('${i + 1}. ${b.body[i].beat}')),
        if (b.retentionLoop != null) Text('Loop: ${b.retentionLoop}', style: TextStyle(color: AppTheme.textSecondary)),
        if (b.cta != null) Text('CTA: ${b.cta}', style: const TextStyle(fontWeight: FontWeight.w600)),
      ] else if (b?.carouselSlides.isNotEmpty == true) ...[
        SectionHeader('Slides (${b!.carouselSlides.length})'),
        for (var i = 0; i < b.carouselSlides.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SectionCard(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Slide ${i + 1} · ${b.carouselSlides[i].headline}', style: const TextStyle(fontWeight: FontWeight.w700)),
                if (b.carouselSlides[i].body != null && b.carouselSlides[i].body!.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(b.carouselSlides[i].body!, style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
                ],
              ]),
            ),
          ),
      ],
      if (piece.adCopyFull.isNotEmpty) ...[
        SectionHeader(isCarousel || isVideo ? 'Caption' : 'Post Copy'),
        SectionCard(
          padding: const EdgeInsets.all(12),
          child: SelectableText(piece.adCopyFull, style: const TextStyle(height: 1.4)),
        ),
      ],
      if (piece.trend != null) ...[const SizedBox(height: 12), TrendEvidenceCard(trend: piece.trend!)],
      const SizedBox(height: 16),

      // Primary format actions
      if (isVideo) ...[
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              key: const Key('trendScript.shootBtn'),
              icon: const Icon(Icons.videocam_rounded, size: 18),
              label: const Text('Shoot'),
              onPressed: () {
                final hostCtx = Navigator.of(context, rootNavigator: true).context;
                if (inBottomSheet) Navigator.of(context).pop();
                final targetCtx = (inBottomSheet && hostCtx.mounted) ? hostCtx : context;
                showTeleprompterSetupSheet(
                  targetCtx,
                  projectId: projectId,
                  prefillScript: b?.teleprompterText ?? '',
                  prefillHook: b?.spokenHook,
                  pieceId: piece.id,
                );
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.tonalIcon(
              key: const Key('trendScript.make2dBtn'),
              icon: const Icon(Icons.movie_creation_rounded, size: 18),
              label: const Text('AI Video'),
              onPressed: () {
                final hostCtx = Navigator.of(context, rootNavigator: true).context;
                if (inBottomSheet) Navigator.of(context).pop();
                final targetCtx = (inBottomSheet && hostCtx.mounted) ? hostCtx : context;
                open2dAnimationFlow(
                  targetCtx,
                  ref,
                  projectId: projectId,
                  calendarPieceId: piece.id,
                  initialInputMode: Create2dInputMode.script,
                  initialPrompt: videoBriefPrompt,
                  initialDurationSec: b?.durationSec,
                );
              },
            ),
          ),
        ]),
        const SizedBox(height: 8),
      ] else if (isCarousel) ...[
        FilledButton.icon(
          key: const Key('trendScript.carouselBtn'),
          icon: const Icon(Icons.view_carousel_rounded),
          label: const Text('Design Carousel Slides'),
          onPressed: () {
            final hostCtx = Navigator.of(context, rootNavigator: true).context;
            if (inBottomSheet) Navigator.of(context).pop();
            final targetCtx = (inBottomSheet && hostCtx.mounted) ? hostCtx : context;
            showCarouselSheet(
              targetCtx,
              projectId: projectId,
              pieceId: piece.id,
              title: piece.headline,
            );
          },
        ),
        const SizedBox(height: 8),
      ] else ...[
        FilledButton.icon(
          icon: const Icon(Icons.edit_note_rounded),
          label: const Text('Create Post from Copy'),
          onPressed: () => showDraftPostSheet(
            context,
            projectId: projectId,
            initialFormat: 'text',
            initialIdea: fullCopyWithCaption,
          ),
        ),
        const SizedBox(height: 8),
      ],

      FilledButton.tonalIcon(
        key: const Key('trendScript.createPostBtn'),
        icon: const Icon(Icons.send_rounded, size: 18),
        label: const Text('Create Post'),
        onPressed: () {
          final router = GoRouter.maybeOf(context);
          if (inBottomSheet) Navigator.of(context).pop();
          router?.push(
            '/posts/new?projectId=$projectId',
            extra: {
              'title': piece.headline,
              'content': piece.adCopyFull,
              if (b?.spokenHook != null) 'hook': b!.spokenHook,
              'mediaType': isCarousel ? 'carousel' : (isVideo ? 'video' : 'text'),
            },
          );
        },
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (!isVideo && !isCarousel)
            OutlinedButton.icon(
              icon: const Icon(Icons.record_voice_over_rounded, size: 16),
              label: const Text('Humanize & Check'),
              onPressed: () => showGenericCheckToolSheet(
                context,
                projectId: projectId,
                tool: contentCheckTools.firstWhere((t) => t.id == 'voice'),
                initialText: fullCopyWithCaption,
              ),
            ),
          if (isVideo) ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.bolt_rounded, size: 16),
              label: const Text('Improve Hook'),
              onPressed: () => showHookScorerSheet(
                context,
                projectId: projectId,
                initialHook: b?.spokenHook ?? piece.headline,
              ),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.timer_rounded, size: 16),
              label: const Text('Check Script'),
              onPressed: () => showGenericCheckToolSheet(
                context,
                projectId: projectId,
                tool: contentCheckTools.firstWhere((t) => t.id == 'script'),
                initialText: b?.teleprompterText ?? fullText,
              ),
            ),
          ],
          if (isCarousel) ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.notes_rounded, size: 16),
              label: const Text('Check Copy'),
              onPressed: () => showGenericCheckToolSheet(
                context,
                projectId: projectId,
                tool: contentCheckTools.firstWhere((t) => t.id == 'caption'),
                initialText: piece.adCopyFull.isNotEmpty ? piece.adCopyFull : fullText,
              ),
            ),
          ],
          OutlinedButton.icon(
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy'),
            onPressed: () => _copy(context, fullCopyWithCaption, isCarousel ? 'Carousel copy' : isVideo ? 'Script' : 'Post'),
          ),
          OutlinedButton.icon(
            icon: saving ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.bookmark_add_rounded, size: 16),
            label: const Text('Save to Library'),
            onPressed: saving ? null : () => onSave(piece, b),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_available_rounded, size: 16),
            label: const Text('Add to Calendar'),
            onPressed: () => AssignToCalendarSheet.showSingle(
              context,
              projectId: projectId,
              piece: buildCalendarAssignPiecePayload(
                title: piece.headline,
                format: isCarousel ? 'carousel' : isVideo ? 'video' : 'text',
                platform: piece.platform.isNotEmpty ? piece.platform : 'instagram',
                pillar: 'Trend Lab',
                hook: b?.spokenHook,
                scriptText: b?.teleprompterText,
                loopLine: b?.retentionLoop,
                slides: [
                  for (final s in (b?.carouselSlides ?? const []))
                    {'headline': s.headline, if (s.body != null) 'body': s.body!},
                ],
                caption: piece.adCopyFull,
                cta: b?.cta,
                hashtags: piece.hashtags,
                durationSec: b?.durationSec,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        icon: const Icon(Icons.menu_book_rounded),
        label: Text(isVideo ? 'Full script & shooting plan' : 'Open in planner'),
        onPressed: () {
          final router = GoRouter.maybeOf(context);
          if (inBottomSheet) Navigator.of(context).pop();
          if (isVideo) {
            router?.push('/planner/script?calendarId=${piece.calendarId}&pieceId=${piece.id}', extra: {'piece': piece});
          } else {
            router?.push('/planner/${piece.calendarId}');
          }
        },
      ),
    ]);
  }
}
