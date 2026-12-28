import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/ai_command_edit_bar.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import '../command_center/cc_widgets.dart';
import '../library/save_to_folder_sheet.dart';
import '../planner/carousel_sheet.dart';
import '../shared_content/carousel_slide_renderer.dart' show saveCarouselSlidesToGallery;
import '../studio/teleprompter_setup_sheet.dart';
import '../video_agent/providers/video_agent_providers.dart';

void showRepurposeIdeasSheet(BuildContext context, {required String projectId}) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: RepurposeIdeasSheet(projectId: projectId),
    ),
  );
}

class RepurposeIdeasSheet extends ConsumerStatefulWidget {
  const RepurposeIdeasSheet({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<RepurposeIdeasSheet> createState() => _RepurposeIdeasSheetState();
}

class _RepurposeIdeasSheetState extends ConsumerState<RepurposeIdeasSheet> {
  final _sourceCtl = TextEditingController();
  bool _busy = false;
  List<Json> _ideas = const [];
  List<Json> _webSources = const [];

  @override
  void dispose() {
    _sourceCtl.dispose();
    super.dispose();
  }

  Future<void> _discover() async {
    final text = _sourceCtl.text.trim();
    if (text.length < 8) {
      showError(context, 'Paste a topic, article, news, or launch notes first.');
      return;
    }
    setState(() => _busy = true);
    try {
      final data = await ref.read(socialApiProvider).discoverIdeas(
            'instagram',
            input: text,
            projectId: widget.projectId,
          );

      if (!mounted) return;
      setState(() {
        _ideas = jList(data['ideas'], (m) => m);
        _webSources = jList(data['webSources'], (m) => m);
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openIdeaFormat(Json idea, String formatChoice) {
    final title = jStrOr(idea['title'], 'Content Idea');
    final angle = jStrOr(idea['angle'], '');
    final hook = jStrOr(idea['hook'], '');
    final summary = jStrOr(idea['summary'], '');
    final promptIdea = '$title\nHook: $hook\nAngle: $angle\nKey Points: $summary';

    final isVideo = formatChoice == 'short_video' || formatChoice == 'long_video';
    final format = isVideo ? 'video' : (formatChoice == 'carousel' ? 'carousel' : 'text');
    final videoForm = formatChoice == 'long_video' ? 'long' : 'short';

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _IdeaGeneratedOutputSheet(
        projectId: widget.projectId,
        ideaTitle: title,
        promptIdea: promptIdea,
        format: format,
        videoForm: videoForm,
        onCloseParent: () {
          if (mounted) Navigator.of(context).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: _ideas.isNotEmpty ? 0.92 : 0.82,
        minChildSize: 0.55,
        maxChildSize: 0.96,
        expand: false,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            const Center(child: AppSheetGrabHandle()),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.travel_explore_rounded, color: AppTheme.accent),
                const SizedBox(width: 8),
                Expanded(child: Text('Find Content Ideas', style: Theme.of(ctx).textTheme.titleLarge)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Paste a topic, news, product launch, research, or article. We search the web and propose ready-to-build video, carousel, and post ideas.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _sourceCtl,
              minLines: 4,
              maxLines: 9,
              maxLength: 30000,
              decoration: fieldDecoration(
                'Topic or Source Text',
                hint: 'Paste article, research findings, launch notes, or enter any topic...',
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _busy ? null : _discover,
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.search_rounded),
              label: Text(_busy ? 'Searching & finding ideas…' : 'Find Ideas'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            ),
            if (_webSources.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('Web Context Used (${_webSources.length})', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
              const SizedBox(height: 4),
              for (final s in _webSources.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '• ${jStrOr(s['title'], '')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                ),
            ],
            if (_ideas.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text('Proposed Content Ideas', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              for (final idea in _ideas) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(jStrOr(idea['title'], ''), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                      const SizedBox(height: 4),
                      Text('Hook: "${jStrOr(idea['hook'], '')}"', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.primary)),
                      const SizedBox(height: 4),
                      Text(jStrOr(idea['summary'], jStrOr(idea['angle'], '')), style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.35)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final fmt in ['text', 'carousel', 'short_video', 'long_video'])
                            OutlinedButton.icon(
                              onPressed: () => _openIdeaFormat(idea, fmt),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                side: BorderSide(color: AppTheme.primary.withValues(alpha: 0.4)),
                              ),
                              icon: Icon(
                                fmt == 'text'
                                    ? Icons.notes_rounded
                                    : fmt == 'carousel'
                                        ? Icons.view_carousel_rounded
                                        : Icons.videocam_rounded,
                                size: 15,
                              ),
                              label: Text(
                                switch (fmt) {
                                  'text' => 'Post',
                                  'carousel' => 'Carousel',
                                  'short_video' => 'Short Video',
                                  _ => 'Long Video',
                                },
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// Full-height bottom sheet that generates and displays the full output for a chosen discovered idea
/// (Post, Carousel, Short Video, or Long Video) with Save to Folder.
class _IdeaGeneratedOutputSheet extends ConsumerStatefulWidget {
  const _IdeaGeneratedOutputSheet({
    required this.projectId,
    required this.ideaTitle,
    required this.promptIdea,
    required this.format,
    required this.videoForm,
    this.onCloseParent,
  });

  final String projectId;
  final String ideaTitle;
  final String promptIdea;
  final String format;
  final String videoForm;
  final VoidCallback? onCloseParent;

  @override
  ConsumerState<_IdeaGeneratedOutputSheet> createState() => _IdeaGeneratedOutputSheetState();
}

class _IdeaGeneratedOutputSheetState extends ConsumerState<_IdeaGeneratedOutputSheet> {
  bool _loading = true;
  Object? _error;
  Json? _draft;
  Json? _prevDraft;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final platform = widget.format == 'text' ? 'linkedin' : 'instagram';
      final res = await ref.read(socialApiProvider).platformAi(platform, 'draft', {
        'idea': widget.promptIdea,
        'format': widget.format,
        'projectId': widget.projectId,
        if (widget.format == 'video') 'videoForm': widget.videoForm,
        if (widget.format == 'video') 'durationMinutes': widget.videoForm == 'long' ? 3 : 1,
      });
      final d = jMap(res['draft']);
      if (mounted) {
        setState(() {
          _draft = d;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  String _fullSaveBody(Json d) {
    final script = jStrOr(jMap(d['script'])['teleprompterText'], '');
    final slides = jList(d['slides'], (m) => m);
    final caption = jStrOr(d['caption'], '');
    final tags = jStrList(d['hashtags']);
    final parts = <String>[];
    if (script.isNotEmpty) parts.add('VIDEO SCRIPT:\n$script');
    if (slides.isNotEmpty) {
      parts.add(
        'CAROUSEL:\n${[for (var i = 0; i < slides.length; i++) '${i + 1}. ${jStrOr(slides[i]['headline'], '')}\n${jStrOr(slides[i]['body'], '')}'.trim()].join('\n\n')}',
      );
    }
    if (caption.isNotEmpty) parts.add('POST / CAPTION:\n$caption${tags.isNotEmpty ? '\n\n${tags.join(' ')}' : ''}');
    return parts.join('\n\n---\n\n');
  }

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.94,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: AppSheetGrabHandle()),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.ideaTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const Divider(),
              Expanded(
                child: _loading
                    ? const LoadingView(label: 'Drafting content from idea…')
                    : _error != null
                        ? ErrorView(error: _error!, onRetry: _load)
                        : SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (jStrOr(jMap(d?['script'])['teleprompterText'], '').isNotEmpty) ...[
                                  Text('VIDEO SCRIPT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
                                  const SizedBox(height: 6),
                                  SelectableText(
                                    jStrOr(jMap(d?['script'])['teleprompterText'], ''),
                                    style: const TextStyle(fontSize: 14, height: 1.45),
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                if (jList(d?['slides'], (m) => m).isNotEmpty) ...[
                                  Text('CAROUSEL SLIDES', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
                                  const SizedBox(height: 6),
                                  for (final s in jList(d?['slides'], (m) => m))
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 10),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(jStrOr(s['headline'], ''), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                                          if (jStrOr(s['body'], '').isNotEmpty)
                                            Text(jStrOr(s['body'], ''), style: TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
                                        ],
                                      ),
                                    ),
                                  const SizedBox(height: 12),
                                ],
                                if (jStrOr(d?['caption'], '').isNotEmpty) ...[
                                  Text('POST / CAPTION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
                                  const SizedBox(height: 6),
                                  SelectableText(
                                    jStrOr(d?['caption'], ''),
                                    style: const TextStyle(fontSize: 14, height: 1.45),
                                  ),
                                  if (jStrList(d?['hashtags']).isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(jStrList(d?['hashtags']).join(' '), style: TextStyle(color: AppTheme.accent, fontSize: 13)),
                                  ],
                                ],
                                if (d != null) ...[
                                  const SizedBox(height: 14),
                                  AiCommandEditBar(
                                    projectId: widget.projectId,
                                    contentType: widget.format == 'video'
                                        ? 'video_script'
                                        : widget.format == 'carousel'
                                            ? 'carousel'
                                            : 'text_post',
                                    hintText: 'Ask AI: "Convert to Tenglish", "Hindi", "Shorten"...',
                                    getCurrentContent: () => {
                                      'title': widget.ideaTitle,
                                      'script': jStrOr(jMap(d['script'])['teleprompterText'], ''),
                                      'slides': jList(d['slides'], (m) => m),
                                      'caption': jStrOr(d['caption'], ''),
                                      'content': jStrOr(d['caption'], ''),
                                      'hashtags': jStrList(d['hashtags']),
                                    },
                                    canUndo: _prevDraft != null,
                                    onUndo: () {
                                      if (_prevDraft != null) {
                                        setState(() {
                                          _draft = _prevDraft;
                                          _prevDraft = null;
                                        });
                                      }
                                    },
                                    onTransformed: (updated, _) {
                                      final next = Map<String, dynamic>.from(d);
                                      if (updated['script'] != null) {
                                        final nextScript = Map<String, dynamic>.from(jMap(next['script']));
                                        nextScript['teleprompterText'] = updated['script'].toString();
                                        next['script'] = nextScript;
                                      }
                                      if (updated['slides'] is List) next['slides'] = updated['slides'];
                                      if (updated['caption'] != null) next['caption'] = updated['caption'].toString();
                                      if (updated['content'] != null) next['caption'] = updated['content'].toString();
                                      if (updated['hashtags'] is List) next['hashtags'] = updated['hashtags'];
                                      setState(() {
                                        _prevDraft = d;
                                        _draft = next;
                                      });
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
              ),
              if (d != null) ...[
                if (jList(d['slides'], (m) => m).isNotEmpty) ...[
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      try {
                        final slides = jList(d['slides'], (m) => m);
                        final count = await saveCarouselSlidesToGallery(slides);
                        if (context.mounted) {
                          showSuccess(context, 'Saved $count carousel slide${count == 1 ? '' : 's'} to Pictures/Trimqa.');
                        }
                      } catch (e) {
                        if (context.mounted) showError(context, 'Could not save slides: $e');
                      }
                    },
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: Text('Save Carousel PNGs to Phone (${jList(d['slides'], (m) => m).length})'),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.format == 'video' ||
                        jStrOr(jMap(d['script'])['teleprompterText'], '').isNotEmpty) ...[
                      FilledButton.icon(
                        key: const Key('repurposeIdea.make2dBtn'),
                        onPressed: () {
                          final hostCtx = Navigator.of(context, rootNavigator: true).context;
                          final scriptText = jStrOr(jMap(d['script'])['teleprompterText'], '');
                          Navigator.of(context).pop();
                          widget.onCloseParent?.call();
                          if (hostCtx.mounted) {
                            open2dAnimationFlow(
                              hostCtx,
                              ref,
                              projectId: widget.projectId,
                              initialPrompt:
                                  '${widget.ideaTitle}\n\n${scriptText.isNotEmpty ? scriptText : widget.promptIdea}',
                              initialDurationSec: widget.videoForm == 'long' ? 180 : 45,
                            );
                          }
                        },
                        icon: const Icon(Icons.auto_awesome_motion_rounded, size: 17),
                        label: const Text('Make 2D Video'),
                      ),
                      FilledButton.tonalIcon(
                        key: const Key('repurposeIdea.shootBtn'),
                        onPressed: () {
                          final hostCtx = Navigator.of(context, rootNavigator: true).context;
                          final scriptText = jStrOr(jMap(d['script'])['teleprompterText'], '');
                          Navigator.of(context).pop();
                          widget.onCloseParent?.call();
                          if (hostCtx.mounted) {
                            showTeleprompterSetupSheet(
                              hostCtx,
                              projectId: widget.projectId,
                              prefillHook: widget.ideaTitle,
                              prefillScript: scriptText.isNotEmpty ? scriptText : widget.promptIdea,
                            );
                          }
                        },
                        icon: const Icon(Icons.videocam_rounded, size: 17),
                        label: const Text('Shoot'),
                      ),
                    ],
                    if (widget.format == 'carousel' || jList(d['slides'], (m) => m).isNotEmpty)
                      FilledButton.icon(
                        key: const Key('repurposeIdea.carouselBtn'),
                        onPressed: () {
                          final hostCtx = Navigator.of(context, rootNavigator: true).context;
                          Navigator.of(context).pop();
                          widget.onCloseParent?.call();
                          if (hostCtx.mounted) {
                            showCarouselSheet(
                              hostCtx,
                              projectId: widget.projectId,
                              title: widget.ideaTitle,
                            );
                          }
                        },
                        icon: const Icon(Icons.view_carousel_rounded, size: 17),
                        label: const Text('Design Real Carousel'),
                      ),
                    OutlinedButton.icon(
                      key: const Key('repurposeIdea.createPostBtn'),
                      onPressed: () {
                        final router = GoRouter.maybeOf(context);
                        final caption = jStrOr(d['caption'], '');
                        final tags = jStrList(d['hashtags']);
                        final content = tags.isEmpty ? caption : '$caption\n\n${tags.join(' ')}';
                        Navigator.of(context).pop();
                        widget.onCloseParent?.call();
                        router?.push(
                          '/posts/new?projectId=${widget.projectId}',
                          extra: {
                            'title': widget.ideaTitle,
                            'content': content.trim().isNotEmpty ? content : widget.promptIdea,
                            'mediaType': widget.format == 'carousel' ? 'carousel' : 'video',
                          },
                        );
                      },
                      icon: const Icon(Icons.send_rounded, size: 16),
                      label: const Text('Create Post'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => copyText(context, _fullSaveBody(d), 'Content'),
                        icon: const Icon(Icons.copy_rounded, size: 17),
                        label: const Text('Copy'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        onPressed: () => SaveToFolderSheet.show(
                          context,
                          defaultTitle: widget.ideaTitle,
                          content: _fullSaveBody(d),
                          category: VaultNoteCategory.script,
                          tags: ['trend-lab', 'repurpose', widget.format],
                        ),
                        icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                        label: const Text('Save to Folder'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
