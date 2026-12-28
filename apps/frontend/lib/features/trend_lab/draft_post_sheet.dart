import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/ai_command_edit_bar.dart';
import '../../core/widgets/common.dart';
import '../../data/models/platform.dart';
import '../../data/models/vault_item.dart';
import '../command_center/cc_widgets.dart';
import '../library/save_to_folder_sheet.dart';
import '../planner/carousel_sheet.dart';
import '../shared_content/carousel_slide_renderer.dart' show saveCarouselSlidesToGallery;
import '../studio/teleprompter_setup_sheet.dart';
import '../video_agent/providers/video_agent_providers.dart';
import 'repurpose_ideas_sheet.dart';

/// Choice bottom sheet shown when tapping "Draft from Idea" in Trend Lab.
void showDraftOrRepurposeChoiceSheet(BuildContext context, {required String projectId}) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: AppSpacing.sheetPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: AppSheetGrabHandle()),
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.edit_note_rounded, color: AppTheme.success),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Draft from Idea',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Pick how you want to start.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 16),
            _ChoiceTile(
              icon: Icons.auto_fix_high_rounded,
              color: AppTheme.primary,
              title: 'Draft a Post',
              subtitle: 'Video, carousel, or text post',
              onTap: () {
                final hostCtx = Navigator.of(ctx, rootNavigator: true).context;
                Navigator.of(ctx).pop();
                showDraftPostSheet(hostCtx, projectId: projectId);
              },
            ),
            const SizedBox(height: 10),
            _ChoiceTile(
              icon: Icons.travel_explore_rounded,
              color: AppTheme.accent,
              title: 'Repurpose Long Content',
              subtitle: 'Turn articles or notes into posts',
              onTap: () {
                final hostCtx = Navigator.of(ctx, rootNavigator: true).context;
                Navigator.of(ctx).pop();
                showRepurposeIdeasSheet(hostCtx, projectId: projectId);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.1),
      borderRadius: AppRadius.mdAll,
      child: InkWell(
        borderRadius: AppRadius.mdAll,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: AppDecorations.card(
            color: Colors.transparent,
            borderColor: color.withValues(alpha: 0.35),
            radius: AppRadius.md,
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: AppDecorations.iconBadge(color, radius: 10),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Multi-select platform checkbox bottom sheet (with "All Platforms" master checkbox).
Future<Set<String>?> showPlatformPickerSheet(
  BuildContext context, {
  required Set<String> initialSelected,
}) {
  final selected = Set<String>.from(initialSelected);
  final allIds = SocialPlatform.connectable.map((p) => p.id).toSet();

  return showModalBottomSheet<Set<String>>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final allSelected = selected.length == allIds.length;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: AppSheetGrabHandle()),
                const SizedBox(height: 12),
                Text('Select Platforms', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  'Pick all platforms or specific channels to generate tailored posts.',
                  style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  value: allSelected,
                  activeColor: AppTheme.primary,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('All Platforms', style: TextStyle(fontWeight: FontWeight.w700)),
                  onChanged: (v) {
                    setSheetState(() {
                      if (v == true) {
                        selected.addAll(allIds);
                      } else {
                        selected.clear();
                      }
                    });
                  },
                ),
                const Divider(height: 8),
                for (final p in SocialPlatform.connectable)
                  CheckboxListTile(
                    value: selected.contains(p.id),
                    activeColor: AppTheme.primary,
                    contentPadding: EdgeInsets.zero,
                    secondary: Icon(p.icon, color: p.color, size: 22),
                    title: Text(p.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    onChanged: (v) {
                      setSheetState(() {
                        if (v == true) {
                          selected.add(p.id);
                        } else {
                          selected.remove(p.id);
                        }
                      });
                    },
                  ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: selected.isEmpty ? null : () => Navigator.of(ctx).pop(selected),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  child: Text('Apply (${selected.length})'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

void showDraftPostSheet(
  BuildContext context, {
  required String projectId,
  String? initialIdea,
  String? initialFormat,
  String? initialVideoForm,
}) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: DraftPostSheet(
        projectId: projectId,
        initialIdea: initialIdea,
        initialFormat: initialFormat,
        initialVideoForm: initialVideoForm,
      ),
    ),
  );
}

class DraftPostSheet extends ConsumerStatefulWidget {
  const DraftPostSheet({
    super.key,
    required this.projectId,
    this.initialIdea,
    this.initialFormat,
    this.initialVideoForm,
  });

  final String projectId;
  final String? initialIdea;
  final String? initialFormat;
  final String? initialVideoForm;

  @override
  ConsumerState<DraftPostSheet> createState() => _DraftPostSheetState();
}

class _DraftPostSheetState extends ConsumerState<DraftPostSheet> {
  late final _ideaCtl = TextEditingController(text: widget.initialIdea ?? '');
  final _keywordsCtl = TextEditingController();
  late String _format = widget.initialFormat ?? 'video'; // video | carousel | text
  late String _videoForm = widget.initialVideoForm ?? 'short'; // short | long
  int _durationMin = 1; // 1 to 10 minutes
  int _slideCount = 6; // 3 to 15 slides
  int _maxChars = 1200;
  int _maxParagraphs = 4;
  int _maxLines = 12;
  Set<String> _platforms = {'instagram'};
  bool _busy = false;
  Map<String, Json> _results = const {};
  Map<String, Json> _prevResults = const {};
  String? _activeResultPlatform;

  @override
  void dispose() {
    _ideaCtl.dispose();
    _keywordsCtl.dispose();
    super.dispose();
  }

  Future<void> _pickPlatforms() async {
    final res = await showPlatformPickerSheet(context, initialSelected: _platforms);
    if (res != null && res.isNotEmpty) {
      setState(() => _platforms = res);
    }
  }

  Future<void> _generate() async {
    final idea = _ideaCtl.text.trim();
    if (idea.length < 8) {
      showError(context, 'Describe your idea in at least a sentence first.');
      return;
    }

    final targetPlatforms = _platforms.where((p) => !(_format == 'carousel' && p == 'youtube')).toList();
    if (targetPlatforms.isEmpty) {
      showError(context, 'YouTube does not support carousels. Pick Instagram, LinkedIn, or Facebook, or switch format.');
      return;
    }

    final keywords = _keywordsCtl.text.split(',').map((k) => k.trim()).where((k) => k.isNotEmpty).toList();
    setState(() => _busy = true);

    try {
      final out = <String, Json>{};

      for (final plat in targetPlatforms) {
        final res = await ref.read(socialApiProvider).platformAi(plat, 'draft', {
          'idea': idea,
          'format': _format,
          'projectId': widget.projectId,
          if (_format == 'video') 'videoForm': _videoForm,
          if (_format == 'video') 'durationMinutes': _durationMin,
          if (_format == 'video') 'targetSeconds': _videoForm == 'short' && _durationMin == 1 ? 45 : _durationMin * 60,
          if (_format == 'carousel') 'slideCount': _slideCount,
          if (_format == 'text') 'maxTextChars': _maxChars,
          if (_format == 'text') 'maxParagraphs': _maxParagraphs,
          if (_format == 'text') 'maxLines': _maxLines,
          if (keywords.isNotEmpty) 'keywords': keywords,
        });
        out[plat] = jMap(res['draft']);
      }

      if (!mounted) return;
      setState(() {
        _results = out;
        _activeResultPlatform = out.keys.first;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _formatSaveContent(Json draft) {
    final hooks = jList(draft['hooks'], (m) => m);
    final script = jMap(draft['script']);
    final slides = jList(draft['slides'], (m) => m);
    final caption = jStrOr(draft['caption'], '');
    final hashtags = jStrList(draft['hashtags']);
    final parts = <String>[];
    if (hooks.isNotEmpty) {
      parts.add('HOOK:\n${jStrOr(hooks.first['hook'], '')}');
    }
    if (jStrOr(script['teleprompterText'], '').isNotEmpty) {
      parts.add('SCRIPT:\n${jStrOr(script['teleprompterText'], '')}');
    } else if (jList(script['beats'], (m) => m).isNotEmpty) {
      final beats = jList(script['beats'], (m) => m)
          .map((b) => '${jStrOr(b['timecode'], '')} ${jStrOr(b['spokenWords'], '')}'.trim())
          .join('\n');
      parts.add('SCRIPT:\n$beats');
    }
    if (slides.isNotEmpty) {
      final sText = [
        for (var i = 0; i < slides.length; i++)
          'Slide ${i + 1}: ${jStrOr(slides[i]['headline'], '')}\n${jStrOr(slides[i]['body'], '')}'.trim(),
      ].join('\n\n');
      parts.add('CAROUSEL SLIDES:\n$sText');
    }
    if (caption.isNotEmpty) {
      parts.add('CAPTION:\n$caption${hashtags.isNotEmpty ? '\n\n${hashtags.join(' ')}' : ''}');
    }
    return parts.join('\n\n---\n\n');
  }

  @override
  Widget build(BuildContext context) {
    final platformSummary = _platforms.length == SocialPlatform.connectable.length
        ? 'All Platforms (${_platforms.length})'
        : _platforms.map((id) => SocialPlatform.parse(id).label).join(', ');

    final activeKey = _activeResultPlatform ?? _results.keys.firstOrNull;
    final activeDraft = activeKey != null ? _results[activeKey] : null;

    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: _results.isNotEmpty ? 0.92 : 0.85,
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
                Icon(Icons.auto_fix_high_rounded, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text('Draft a Post', style: Theme.of(ctx).textTheme.titleLarge)),
              ],
            ),
            const SizedBox(height: 12),

            // Content Type Selector
            Text('Content Type', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              segments: const [
                ButtonSegment(value: 'video', label: Text('Video')),
                ButtonSegment(value: 'carousel', label: Text('Carousel')),
                ButtonSegment(value: 'text', label: Text('Text Post')),
              ],
              selected: {_format},
              onSelectionChanged: (s) => setState(() => _format = s.first),
            ),
            const SizedBox(height: 14),

            // Platform Picker Trigger
            Text('Platforms', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
            const SizedBox(height: 6),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: _pickPlatforms,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.hub_rounded, size: 18, color: AppTheme.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        platformSummary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                    ),
                    Text('Change', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.primary)),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Idea & Keywords
            TextField(
              controller: _ideaCtl,
              minLines: 3,
              maxLines: 6,
              maxLength: 4000,
              decoration: fieldDecoration('Your Idea', hint: 'Share your topic, message, and target audience...'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _keywordsCtl,
              decoration: fieldDecoration('Search Keywords (optional)', hint: 'comma separated, e.g. ai editing, reels hooks'),
            ),
            const SizedBox(height: 14),

            // Format-specific parameters
            if (_format == 'video') ...[
              Text('Video Form & Duration', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Short Form'),
                    selected: _videoForm == 'short',
                    onSelected: (_) => setState(() {
                      _videoForm = 'short';
                      if (_durationMin > 2) _durationMin = 1;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Long Form'),
                    selected: _videoForm == 'long',
                    onSelected: (_) => setState(() {
                      _videoForm = 'long';
                      if (_durationMin < 2) _durationMin = 3;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Target Duration', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                        Text('$_durationMin min', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppTheme.primary)),
                      ],
                    ),
                    Slider(
                      value: _durationMin.toDouble(),
                      min: 1,
                      max: 10,
                      divisions: 9,
                      label: '$_durationMin min',
                      onChanged: (v) => setState(() {
                        _durationMin = v.round();
                        _videoForm = _durationMin <= 1 ? 'short' : 'long';
                      }),
                    ),
                  ],
                ),
              ),
            ] else if (_format == 'carousel') ...[
              Text('Number of Slides', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Carousel Slides', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                        Text('$_slideCount slides', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppTheme.primary)),
                      ],
                    ),
                    Slider(
                      value: _slideCount.toDouble(),
                      min: 3,
                      max: 15,
                      divisions: 12,
                      label: '$_slideCount slides',
                      onChanged: (v) => setState(() => _slideCount = v.round()),
                    ),
                  ],
                ),
              ),
            ] else ...[
              Text('Text Post Limits', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in [(300, 2, 5, 'Short (300ch / 2p)'), (1200, 4, 12, 'Medium (1200ch / 4p)'), (2500, 8, 25, 'Long (2500ch / 8p)')])
                    ChoiceChip(
                      label: Text(preset.$4, style: const TextStyle(fontSize: 12)),
                      selected: _maxChars == preset.$1 && _maxParagraphs == preset.$2 && _maxLines == preset.$3,
                      onSelected: (_) => setState(() {
                        _maxChars = preset.$1;
                        _maxParagraphs = preset.$2;
                        _maxLines = preset.$3;
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Max Characters', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        Text('$_maxChars chars', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.primary)),
                      ],
                    ),
                    Slider(
                      value: _maxChars.toDouble().clamp(150, 3000),
                      min: 150,
                      max: 3000,
                      divisions: 19,
                      label: '$_maxChars',
                      onChanged: (v) => setState(() => _maxChars = (v / 150).round() * 150),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Max Paragraphs', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        Text('$_maxParagraphs paras', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.primary)),
                      ],
                    ),
                    Slider(
                      value: _maxParagraphs.toDouble().clamp(1, 12),
                      min: 1,
                      max: 12,
                      divisions: 11,
                      label: '$_maxParagraphs',
                      onChanged: (v) => setState(() => _maxParagraphs = v.round()),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Max Lines', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        Text('$_maxLines lines', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.primary)),
                      ],
                    ),
                    Slider(
                      value: _maxLines.toDouble().clamp(2, 35),
                      min: 2,
                      max: 35,
                      divisions: 33,
                      label: '$_maxLines',
                      onChanged: (v) => setState(() => _maxLines = v.round()),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _generate,
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.bolt_rounded),
              label: Text(_busy ? 'Writing your $_format…' : 'Write It'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            ),

            // Results Section
            if (activeDraft != null && activeKey != null) ...[
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 10),
              if (_results.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final pKey in _results.keys)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(SocialPlatform.parse(pKey).label),
                              selected: activeKey == pKey,
                              onSelected: (_) => setState(() => _activeResultPlatform = pKey),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              _GeneratedDraftView(
                projectId: widget.projectId,
                platform: activeKey,
                format: _format,
                ideaTitle: jStrOr(activeDraft['title'], _ideaCtl.text.trim()),
                draft: activeDraft,
                onSave: () {
                  final rawIdea = _ideaCtl.text.trim();
                  final defaultTitle = rawIdea.length > 36 ? '${rawIdea.substring(0, 36)}...' : rawIdea;
                  SaveToFolderSheet.show(
                    context,
                    defaultTitle: defaultTitle.isEmpty ? 'Drafted $_format' : defaultTitle,
                    content: _formatSaveContent(activeDraft),
                    category: VaultNoteCategory.script,
                    tags: ['trend-lab', 'draft', _format, activeKey],
                  );
                },
              ),
              const SizedBox(height: 10),
              AiCommandEditBar(
                projectId: widget.projectId,
                contentType: _format == 'video' ? 'video_script' : _format == 'carousel' ? 'carousel' : 'text_post',
                hintText: 'Ask AI: "Turn into Hinglish", "Tenglish", "Sharper hook"...',
                getCurrentContent: () {
                  final script = jMap(activeDraft['script']);
                  return {
                    'title': jStrOr(activeDraft['title'], _ideaCtl.text.trim()),
                    'content': jStrOr(activeDraft['caption'], ''),
                    'caption': jStrOr(activeDraft['caption'], ''),
                    'script': jStrOr(script['teleprompterText'], ''),
                    'slides': jList(activeDraft['slides'], (m) => m),
                    'hashtags': jStrList(activeDraft['hashtags']),
                  };
                },
                canUndo: _prevResults.containsKey(activeKey),
                onUndo: () {
                  final prev = _prevResults[activeKey];
                  if (prev != null) {
                    setState(() {
                      _results = {..._results, activeKey: prev};
                      _prevResults = {..._prevResults}..remove(activeKey);
                    });
                  }
                },
                onTransformed: (updated, _) {
                  final next = Map<String, dynamic>.from(activeDraft);
                  if (updated['script'] != null) {
                    final nextScript = Map<String, dynamic>.from(jMap(next['script']));
                    nextScript['teleprompterText'] = updated['script'].toString();
                    next['script'] = nextScript;
                  }
                  if (updated['content'] != null) next['caption'] = updated['content'].toString();
                  if (updated['caption'] != null) next['caption'] = updated['caption'].toString();
                  if (updated['slides'] is List) next['slides'] = updated['slides'];
                  if (updated['hashtags'] is List) next['hashtags'] = updated['hashtags'];
                  setState(() {
                    _prevResults = {..._prevResults, activeKey: activeDraft};
                    _results = {..._results, activeKey: next};
                  });
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GeneratedDraftView extends ConsumerWidget {
  const _GeneratedDraftView({
    required this.projectId,
    required this.platform,
    required this.format,
    required this.ideaTitle,
    required this.draft,
    required this.onSave,
  });

  final String projectId;
  final String platform;
  final String format;
  final String ideaTitle;
  final Json draft;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hooks = jList(draft['hooks'], (m) => m);
    final script = jMap(draft['script']);
    final beats = jList(script['beats'], (m) => m);
    final slides = jList(draft['slides'], (m) => m);
    final caption = jStrOr(draft['caption'], '');
    final hashtags = jStrList(draft['hashtags']);
    final teleprompter = jStrOr(script['teleprompterText'], '');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '${SocialPlatform.parse(platform).label} Draft',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: onSave,
                icon: const Icon(Icons.create_new_folder_rounded, size: 16),
                label: const Text('Save to Folder'),
              ),
            ],
          ),
          if (hooks.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('HOOKS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
            const SizedBox(height: 6),
            for (final h in hooks)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ScoreBadge(score: jInt(h['totalScore']) ?? 75),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SelectableText(jStrOr(h['hook'], ''), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
          ],
          if (beats.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('SCRIPT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
            const SizedBox(height: 6),
            for (final b in beats)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 48,
                      child: Text(
                        jStrOr(b['timecode'], ''),
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.accent),
                      ),
                    ),
                    Expanded(
                      child: SelectableText(jStrOr(b['spokenWords'], ''), style: const TextStyle(fontSize: 13.5, height: 1.35)),
                    ),
                  ],
                ),
              ),
          ] else if (teleprompter.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('SCRIPT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
            const SizedBox(height: 6),
            SelectableText(teleprompter, style: const TextStyle(fontSize: 13.5, height: 1.4)),
          ],
          if (slides.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('CAROUSEL SLIDES (${slides.length})', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
            const SizedBox(height: 6),
            for (var i = 0; i < slides.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${i + 1}. ${jStrOr(slides[i]['headline'], '')}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    if (jStrOr(slides[i]['body'], '').isNotEmpty)
                      Text(jStrOr(slides[i]['body'], ''), style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
                  ],
                ),
              ),
          ],
          if (caption.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('CAPTION / POST', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
            const SizedBox(height: 6),
            SelectableText(caption, style: const TextStyle(fontSize: 13.5, height: 1.4)),
            if (hashtags.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(hashtags.join(' '), style: TextStyle(fontSize: 12.5, color: AppTheme.accent)),
            ],
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (format == 'video' || teleprompter.isNotEmpty || beats.isNotEmpty) ...[
                FilledButton.icon(
                  key: const Key('draftPost.make2dBtn'),
                  onPressed: () {
                    final hostCtx = Navigator.of(context, rootNavigator: true).context;
                    final hookText = hooks.isNotEmpty ? jStrOr(hooks.first['hook'], '') : '';
                    final body = teleprompter.isNotEmpty
                        ? teleprompter
                        : beats.map((b) => jStrOr(b['spokenWords'], '')).where((s) => s.isNotEmpty).join('\n');
                    Navigator.of(context).pop();
                    if (hostCtx.mounted) {
                      open2dAnimationFlow(
                        hostCtx,
                        ref,
                        projectId: projectId,
                        initialPrompt: [
                          if (ideaTitle.isNotEmpty) ideaTitle,
                          if (hookText.isNotEmpty) 'Hook: $hookText',
                          if (body.isNotEmpty) body,
                        ].join('\n\n'),
                      );
                    }
                  },
                  icon: const Icon(Icons.auto_awesome_motion_rounded, size: 16),
                  label: const Text('Make 2D Video'),
                ),
                FilledButton.tonalIcon(
                  key: const Key('draftPost.shootBtn'),
                  onPressed: () {
                    final hostCtx = Navigator.of(context, rootNavigator: true).context;
                    final hookText = hooks.isNotEmpty ? jStrOr(hooks.first['hook'], '') : ideaTitle;
                    final body = teleprompter.isNotEmpty
                        ? teleprompter
                        : beats.map((b) => jStrOr(b['spokenWords'], '')).where((s) => s.isNotEmpty).join('\n');
                    Navigator.of(context).pop();
                    if (hostCtx.mounted) {
                      showTeleprompterSetupSheet(
                        hostCtx,
                        projectId: projectId,
                        prefillHook: hookText,
                        prefillScript: body,
                      );
                    }
                  },
                  icon: const Icon(Icons.videocam_rounded, size: 16),
                  label: const Text('Shoot'),
                ),
              ],
              if (format == 'carousel' || slides.isNotEmpty)
                FilledButton.icon(
                  key: const Key('draftPost.carouselBtn'),
                  onPressed: () {
                    final hostCtx = Navigator.of(context, rootNavigator: true).context;
                    Navigator.of(context).pop();
                    if (hostCtx.mounted) {
                      showCarouselSheet(
                        hostCtx,
                        projectId: projectId,
                        title: ideaTitle.isNotEmpty ? ideaTitle : 'Carousel Post',
                      );
                    }
                  },
                  icon: const Icon(Icons.view_carousel_rounded, size: 16),
                  label: const Text('Design Real Carousel'),
                ),
              FilledButton.tonalIcon(
                key: const Key('draftPost.createPostBtn'),
                onPressed: () {
                  final router = GoRouter.maybeOf(context);
                  final hookText = hooks.isNotEmpty ? jStrOr(hooks.first['hook'], '') : '';
                  final fullCaption = hashtags.isEmpty ? caption : '$caption\n\n${hashtags.join(' ')}';
                  Navigator.of(context).pop();
                  router?.push(
                    '/posts/new?projectId=$projectId',
                    extra: {
                      'title': ideaTitle.isNotEmpty ? ideaTitle : 'Draft Post',
                      if (hookText.isNotEmpty) 'hook': hookText,
                      'content': fullCaption,
                      'platforms': [platform],
                    },
                  );
                },
                icon: const Icon(Icons.send_rounded, size: 16),
                label: const Text('Create Post'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (slides.isNotEmpty) ...[
            FilledButton.tonalIcon(
              onPressed: () async {
                try {
                  final count = await saveCarouselSlidesToGallery(slides);
                  if (context.mounted) {
                    showSuccess(context, 'Saved $count carousel slide${count == 1 ? '' : 's'} to Pictures/Trimqa.');
                  }
                } catch (e) {
                  if (context.mounted) showError(context, 'Could not save slides: $e');
                }
              },
              icon: const Icon(Icons.download_rounded, size: 16),
              label: Text('Save Carousel PNGs to Phone (${slides.length})'),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            onPressed: () {
              final copyBody = teleprompter.isNotEmpty ? '$teleprompter\n\n$caption' : caption;
              copyText(context, hashtags.isEmpty ? copyBody : '$copyBody\n\n${hashtags.join(' ')}', 'Content');
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy All'),
          ),
        ],
      ),
    );
  }
}
