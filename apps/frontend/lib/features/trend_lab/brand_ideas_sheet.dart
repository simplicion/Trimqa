import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/ai_command_edit_bar.dart';
import '../../core/widgets/common.dart';
import '../../data/models/platform.dart';
import '../command_center/cc_widgets.dart';
import '../planner/assign_to_calendar_sheet.dart';
import '../projects/project_provider.dart';
import 'content_action_dock.dart';
import 'draft_post_sheet.dart' show showPlatformPickerSheet;

/// Opens guided "Generate from Identity": pick Video Script / Carousel / Text Post / 7-30d Calendar Plan,
/// customize options (Autonomous Latest Niche News vs Custom Topic), then generate & act end-to-end.
Future<void> showBrandIdeasSheet(BuildContext context, {required String projectId}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: BrandIdeasSheet(projectId: projectId),
    ),
  );
}

class BrandIdeasSheet extends ConsumerStatefulWidget {
  const BrandIdeasSheet({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<BrandIdeasSheet> createState() => _BrandIdeasSheetState();
}

class _BrandIdeasSheetState extends ConsumerState<BrandIdeasSheet> {
  // Steps: 0 = pick goal/format, 1 = customize inputs, 2 = output + end-to-end actions
  int _step = 0;
  String _outputType = 'short_video'; // short_video | long_video | carousel | text | calendar_plan
  bool _autonomous = true;
  final _topicCtl = TextEditingController();
  late final Set<String> _platforms = _defaultPlatforms();

  // Format options
  String _videoForm = 'short'; // short | long
  int _durationMin = 1; // 1..10
  int _slideCount = 7; // 3..15
  int _planDays = 30; // 7 | 14 | 30
  int _textChars = 1200;

  bool _busy = false;
  Object? _error;
  Json? _result;
  Json? _prevSingleDraft;
  final Set<int> _excludedPlanIndices = {};

  Set<String> _defaultPlatforms() {
    final active = ref.read(activeProjectProvider).valueOrNull;
    final connected = (active?.id == widget.projectId ? active?.socialAccounts : null)
        ?.where((a) => a.isActive)
        .map((a) => a.platform.id)
        .where((id) => SocialPlatform.connectable.any((p) => p.id == id))
        .toSet();
    return (connected != null && connected.isNotEmpty) ? connected : {'instagram', 'linkedin'};
  }

  @override
  void dispose() {
    _topicCtl.dispose();
    super.dispose();
  }

  void _pickGoal(String type) {
    setState(() {
      _outputType = type;
      if (type == 'long_video') {
        _videoForm = 'long';
        if (_durationMin < 2) _durationMin = 3;
      } else if (type == 'short_video') {
        _videoForm = 'short';
        _durationMin = 1;
      }
      _error = null;
      _step = 1;
    });
  }

  Future<void> _selectPlatforms() async {
    final picked = await showPlatformPickerSheet(context, initialSelected: _platforms);
    if (picked != null && picked.isNotEmpty) {
      setState(() => _platforms
        ..clear()
        ..addAll(picked));
    }
  }

  Future<void> _generate() async {
    final effectiveType = (_outputType == 'short_video' || _outputType == 'long_video')
        ? (_videoForm == 'long' ? 'long_video' : 'short_video')
        : _outputType;

    if (!_autonomous && _topicCtl.text.trim().length < 4 && effectiveType != 'calendar_plan') {
      showError(context, 'Enter a topic or switch to Autonomous (Latest Niche News).');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _excludedPlanIndices.clear();
      _prevSingleDraft = null;
    });

    try {
      final res = await ref.read(socialApiProvider).generateFromIdentity(widget.projectId, {
        'outputType': effectiveType,
        'autonomous': _autonomous,
        if (_topicCtl.text.trim().isNotEmpty) 'topic': _topicCtl.text.trim(),
        'platforms': _platforms.toList(),
        if (effectiveType == 'short_video' || effectiveType == 'long_video')
          'durationSec': effectiveType == 'short_video' && _durationMin <= 1 ? 45 : _durationMin * 60,
        if (effectiveType == 'carousel') 'slideCount': _slideCount,
        if (effectiveType == 'text') 'maxTextChars': _textChars,
        if (effectiveType == 'calendar_plan') 'days': _planDays,
      });
      if (!mounted) return;
      setState(() {
        _outputType = effectiveType;
        _result = res;
        _step = 2;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _assignCalendarPlan(List<Json> rawPieces) {
    final chosen = <Json>[];
    for (var i = 0; i < rawPieces.length; i++) {
      if (_excludedPlanIndices.contains(i)) continue;
      final p = rawPieces[i];
      chosen.add(
        buildCalendarAssignPiecePayload(
          title: jStrOr(p['headline'], 'Day ${i + 1}'),
          format: jStrOr(p['format'], 'reel'),
          platform: jStrOr(p['platform'], 'instagram'),
          pillar: jStrOr(p['pillar'], 'Identity Plan'),
          hook: jStrOr(p['hook'], ''),
          scriptBeats: jStrList(p['scriptBeats']),
          loopLine: jStrOr(p['loopLine'], ''),
          slides: jList(p['slides'], (m) => m),
          caption: jStrOr(p['caption'], ''),
          cta: jStrOr(p['cta'], ''),
          hashtags: jStrList(p['hashtags']),
          notes: jStrOr(p['newsSourceTitle'], '').isNotEmpty ? 'News: ${jStrOr(p['newsSourceTitle'], '')}' : 'Generated from Identity',
        ),
      );
    }
    if (chosen.isEmpty) {
      showError(context, 'Keep at least one item selected to assign.');
      return;
    }
    AssignToCalendarSheet.showBatch(context, projectId: widget.projectId, pieces: chosen);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: AppSheetGrabHandle()),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (_step > 0)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: _busy ? null : () => setState(() => _step = _step == 2 ? 1 : 0),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.arrow_back_rounded, size: 20),
                        ),
                      ),
                    ),
                  Icon(Icons.auto_awesome_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Generate from Identity',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: switch (_step) {
                    0 => _buildStepGoalPicker(),
                    1 => _buildStepCustomize(),
                    _ => _buildStepResult(),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepGoalPicker() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'What do you want to generate from your Brand Identity & latest niche news?',
          style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 14),
        _GoalCard(
          icon: Icons.videocam_rounded,
          color: AppTheme.primary,
          title: 'Video Script (Short or Long)',
          subtitle: 'Reels / Shorts (15–90s) or Deep Video (2–10m), ready to Shoot or 2D Video',
          onTap: () => _pickGoal('short_video'),
        ),
        const SizedBox(height: 10),
        _GoalCard(
          icon: Icons.view_carousel_rounded,
          color: AppTheme.accent,
          title: 'Carousel Slides',
          subtitle: 'Visual swipe deck (3–15 slides) + caption ready for Carousel Designer',
          onTap: () => _pickGoal('carousel'),
        ),
        const SizedBox(height: 10),
        _GoalCard(
          icon: Icons.notes_rounded,
          color: AppTheme.accentBlue,
          title: 'Text Post',
          subtitle: 'High-depth LinkedIn or Facebook feed post ready to publish or humanize',
          onTap: () => _pickGoal('text'),
        ),
        const SizedBox(height: 10),
        _GoalCard(
          icon: Icons.calendar_month_rounded,
          color: AppTheme.success,
          title: 'Calendar Content Plan (7 / 14 / 30 Days)',
          subtitle: 'Generate a full batch for empty dates or next month & assign to calendar',
          onTap: () => _pickGoal('calendar_plan'),
        ),
      ],
    );
  }

  Widget _buildStepCustomize() {
    final isVideo = _outputType == 'short_video' || _outputType == 'long_video';
    final isCarousel = _outputType == 'carousel';
    final isText = _outputType == 'text';
    final isPlan = _outputType == 'calendar_plan';

    final platformSummary = _platforms.length == SocialPlatform.connectable.length
        ? 'All Platforms (${_platforms.length})'
        : _platforms.map((p) => SocialPlatform.parse(p).label).join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isVideo) ...[
          Text('Video Format', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'short', label: Text('Short Video (<=90s)')),
              ButtonSegment(value: 'long', label: Text('Long Video (2–10m)')),
            ],
            selected: {_videoForm},
            onSelectionChanged: (s) => setState(() {
              _videoForm = s.first;
              if (_videoForm == 'long' && _durationMin < 2) _durationMin = 3;
              if (_videoForm == 'short' && _durationMin > 1) _durationMin = 1;
            }),
          ),
          if (_videoForm == 'long') ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Target Length', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                Text('$_durationMin min', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppTheme.primary)),
              ],
            ),
            Slider(
              value: _durationMin.toDouble().clamp(2, 10),
              min: 2,
              max: 10,
              divisions: 8,
              onChanged: (v) => setState(() => _durationMin = v.round()),
            ),
          ],
          const SizedBox(height: 12),
        ] else if (isCarousel) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Carousel Slide Count', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              Text('$_slideCount slides', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppTheme.primary)),
            ],
          ),
          Slider(
            value: _slideCount.toDouble(),
            min: 3,
            max: 15,
            divisions: 12,
            onChanged: (v) => setState(() => _slideCount = v.round()),
          ),
          const SizedBox(height: 8),
        ] else if (isText) ...[
          Text('Post Depth', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final (chars, lbl) in const [(350, 'Short'), (1200, 'Standard'), (2400, 'Long Deep')])
                ChoiceChip(
                  label: Text(lbl),
                  selected: _textChars == chars,
                  onSelected: (_) => setState(() => _textChars = chars),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ] else if (isPlan) ...[
          Text('Plan Duration', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final d in const [7, 14, 30])
                ChoiceChip(
                  label: Text('$d Days'),
                  selected: _planDays == d,
                  onSelected: (_) => setState(() => _planDays = d),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],

        // Research & Topic Mode
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Autonomous (Latest Niche News)', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          subtitle: Text(
            'Researches today\'s live news & updates in your Brand Identity industry automatically.',
            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
          ),
          value: _autonomous,
          onChanged: (v) => setState(() => _autonomous = v),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _topicCtl,
          minLines: 2,
          maxLines: 4,
          decoration: fieldDecoration(
            _autonomous ? 'Optional angle or constraint' : 'Topic / Prompt',
            hint: _autonomous
                ? 'Leave blank to auto-pick from live news, or steer a theme...'
                : 'What specific topic should this cover?',
          ),
        ),
        const SizedBox(height: 12),

        Text('Target Platform(s)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
        const SizedBox(height: 6),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _selectPlatforms,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              children: [
                Icon(Icons.hub_rounded, size: 17, color: AppTheme.accent),
                const SizedBox(width: 8),
                Expanded(child: Text(platformSummary, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                Text('Change', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.primary)),
              ],
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          ErrorView(error: _error!, compact: true, onRetry: _generate),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            icon: const Icon(Icons.badge_outlined, size: 16),
            label: const Text('Review Brand Identity'),
            onPressed: () {
              Navigator.of(context).pop();
              context.push('/projects/${widget.projectId}/brand');
            },
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _generate,
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.auto_awesome_rounded),
          label: Text(
            _busy
                ? 'Researching news & generating…'
                : isPlan
                    ? 'Generate $_planDays-Day Plan'
                    : 'Generate from Identity',
          ),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      ],
    );
  }

  Widget _buildStepResult() {
    final res = _result;
    if (res == null) return const SizedBox.shrink();
    final news = jList(res['newsSources'], (m) => m);

    if (_outputType == 'calendar_plan') {
      final pieces = jList(res['pieces'], (m) => m);
      final selectedCount = pieces.length - _excludedPlanIndices.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (news.isNotEmpty) ...[
            Text('Grounded in ${news.length} Live Industry News Updates', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.success)),
            const SizedBox(height: 4),
            for (final n in news.take(2))
              Text('• ${jStrOr(n['title'], '')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
            const SizedBox(height: 10),
          ],
          FilledButton.icon(
            onPressed: selectedCount == 0 ? null : () => _assignCalendarPlan(pieces),
            icon: const Icon(Icons.calendar_month_rounded),
            label: Text('Assign $selectedCount Days to Empty Calendar Slots'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < pieces.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SectionCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Checkbox(
                          value: !_excludedPlanIndices.contains(i),
                          onChanged: (v) => setState(() => v == true ? _excludedPlanIndices.remove(i) : _excludedPlanIndices.add(i)),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Day ${i + 1} · ${jStrOr(pieces[i]['contentType'], 'Post')} (${jStrOr(pieces[i]['platform'], '')})',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.primary),
                              ),
                              Text(jStrOr(pieces[i]['headline'], ''), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                            ],
                          ),
                        ),
                        if (jInt(pieces[i]['hookScore']) != null) ScoreBadge(score: jInt(pieces[i]['hookScore']) ?? 0),
                      ],
                    ),
                    if (jStrOr(pieces[i]['hook'], '').isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Hook: ${jStrOr(pieces[i]['hook'], '')}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ],
                    if (jStrOr(pieces[i]['caption'], '').isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(jStrOr(pieces[i]['caption'], ''), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                    ],
                  ],
                ),
              ),
            ),
        ],
      );
    }

    // Single deliverable result
    final draft = jMap(res['draft']);
    final plat = jStrOr(res['platform'], _platforms.firstOrNull ?? 'instagram');
    final hooks = jList(draft['hooks'], (m) => m);
    final script = jMap(draft['script']);
    final teleprompter = jStrOr(script['teleprompterText'], '');
    final slides = jList(draft['slides'], (m) => m);
    final caption = jStrOr(draft['caption'], '');
    final hashtags = jStrList(draft['hashtags']);
    final formatNorm = jStrOr(draft['format'], 'video');
    final title = jStrOr(draft['title'], jStrOr(hooks.firstOrNull?['hook'], _topicCtl.text.trim().isNotEmpty ? _topicCtl.text.trim() : 'Identity Content'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (news.isNotEmpty) ...[
          Text('Live Industry Context (${news.length})', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.success)),
          const SizedBox(height: 4),
          for (final n in news.take(2))
            Text('• ${jStrOr(n['title'], '')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
          const SizedBox(height: 10),
        ],
        if (hooks.isNotEmpty)
          SectionCard(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ScoreBadge(score: jInt(hooks.first['totalScore']) ?? 75, label: 'hook'),
                const SizedBox(width: 10),
                Expanded(child: SelectableText(jStrOr(hooks.first['hook'], ''), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
              ],
            ),
          ),
        if (teleprompter.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('SCRIPT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
          const SizedBox(height: 4),
          SelectableText(teleprompter, style: const TextStyle(fontSize: 13.5, height: 1.4)),
        ],
        if (slides.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('SLIDES (${slides.length})', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
          const SizedBox(height: 4),
          for (var i = 0; i < slides.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('${i + 1}. ${jStrOr(slides[i]['headline'], '')}${jStrOr(slides[i]['body'], '').isNotEmpty ? ' — ${jStrOr(slides[i]['body'], '')}' : ''}'),
            ),
        ],
        if (caption.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('CAPTION / POST', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
          const SizedBox(height: 4),
          SelectableText(caption, style: const TextStyle(fontSize: 13.5, height: 1.4)),
          if (hashtags.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(hashtags.join(' '), style: TextStyle(fontSize: 12, color: AppTheme.accent)),
          ],
        ],
        const SizedBox(height: 12),
        AiCommandEditBar(
          projectId: widget.projectId,
          contentType: formatNorm == 'video' ? 'video_script' : formatNorm == 'carousel' ? 'carousel' : 'text_post',
          hintText: 'Refine tone, convert to Hinglish/Hindi, or tighten...',
          getCurrentContent: () => {
            'title': title,
            'script': teleprompter,
            'slides': slides,
            'caption': caption,
            'content': caption,
            'hashtags': hashtags,
          },
          canUndo: _prevSingleDraft != null,
          onUndo: () {
            if (_prevSingleDraft != null) {
              setState(() {
                _result = {...res, 'draft': _prevSingleDraft};
                _prevSingleDraft = null;
              });
            }
          },
          onTransformed: (updated, _) {
            final next = Map<String, dynamic>.from(draft);
            if (updated['script'] != null) {
              final ns = Map<String, dynamic>.from(jMap(next['script']));
              ns['teleprompterText'] = updated['script'].toString();
              next['script'] = ns;
            }
            if (updated['slides'] is List) next['slides'] = updated['slides'];
            if (updated['caption'] != null) next['caption'] = updated['caption'].toString();
            if (updated['content'] != null) next['caption'] = updated['content'].toString();
            if (updated['hashtags'] is List) next['hashtags'] = updated['hashtags'];
            setState(() {
              _prevSingleDraft = draft;
              _result = {...res, 'draft': next};
            });
          },
        ),
        const SizedBox(height: 12),
        ContentActionDock(
          projectId: widget.projectId,
          format: formatNorm,
          title: title,
          platform: plat,
          hook: jStrOr(hooks.firstOrNull?['hook'], ''),
          scriptText: teleprompter,
          slides: slides,
          caption: caption,
          cta: jStrOr(draft['cta'], ''),
          hashtags: hashtags,
          durationSec: jInt(script['totalSeconds']),
          pillar: 'Identity Studio',
        ),
      ],
    );
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({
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
      color: color.withValues(alpha: 0.09),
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
                width: 40,
                height: 40,
                decoration: AppDecorations.iconBadge(color, radius: 10),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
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
