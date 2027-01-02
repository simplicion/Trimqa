import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../data/models/platform.dart';
import '../../data/models/vault_item.dart';
import '../command_center/cc_widgets.dart';
import '../command_center/check_tab.dart';
import '../library/save_to_folder_sheet.dart';
import '../planner/assign_to_calendar_sheet.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/advanced_video_settings_sheet.dart';
import 'content_check_screens.dart';
import 'draft_post_sheet.dart';

/// Opens "Check My Content" inside a bottom sheet (never navigating away to a full page).
void showCheckContentSheet(
  BuildContext context, {
  required String projectId,
  String? initialToolId,
  String? initialText,
}) {
  if (initialToolId != null) {
    final tool = contentCheckTools.where((t) => t.id == initialToolId).firstOrNull;
    if (tool != null) {
      if (tool.id == 'hook') {
        showHookScorerSheet(context, projectId: projectId, initialHook: initialText);
      } else {
        showGenericCheckToolSheet(context, projectId: projectId, tool: tool, initialText: initialText);
      }
      return;
    }
  }
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.78,
        minChildSize: 0.5,
        maxChildSize: 0.94,
        expand: false,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            const Center(child: AppSheetGrabHandle()),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.fact_check_rounded, color: AppTheme.accentBlue),
                const SizedBox(width: 8),
                Expanded(child: Text('Check My Content', style: Theme.of(ctx).textTheme.titleLarge)),
              ],
            ),
            const SizedBox(height: 10),
            for (final t in contentCheckTools)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SectionCard(
                  padding: const EdgeInsets.all(14),
                  onTap: () {
                    final hostCtx = Navigator.of(ctx, rootNavigator: true).context;
                    Navigator.of(ctx).pop();
                    if (t.id == 'hook') {
                      showHookScorerSheet(hostCtx, projectId: projectId);
                    } else {
                      showGenericCheckToolSheet(hostCtx, projectId: projectId, tool: t);
                    }
                  },
                  child: Row(
                    children: [
                      Icon(t.icon, color: AppTheme.accentBlue),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text(t.subtitle, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

void showHookScorerSheet(BuildContext context, {required String projectId, String? initialHook}) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _HookScorerBottomSheet(projectId: projectId, initialHook: initialHook),
    ),
  );
}

class _HookScorerBottomSheet extends ConsumerStatefulWidget {
  const _HookScorerBottomSheet({required this.projectId, this.initialHook});
  final String projectId;
  final String? initialHook;

  @override
  ConsumerState<_HookScorerBottomSheet> createState() => _HookScorerBottomSheetState();
}

class _HookScorerBottomSheetState extends ConsumerState<_HookScorerBottomSheet> {
  late final _hookCtl = TextEditingController(text: widget.initialHook ?? '');
  String _platform = 'instagram';
  bool _spoken = true;
  bool _scoring = false;
  bool _improving = false;
  List<Json> _ranked = const [];
  Json? _improved;

  @override
  void initState() {
    super.initState();
    if ((widget.initialHook ?? '').trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _score();
      });
    }
  }

  @override
  void dispose() {
    _hookCtl.dispose();
    super.dispose();
  }

  Future<void> _score() async {
    final hooks = _hookCtl.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (hooks.isEmpty) {
      showError(context, 'Enter your hook first.');
      return;
    }
    setState(() {
      _scoring = true;
      _improved = null;
    });
    try {
      final res = await ref.read(socialApiProvider).platformTool(_platform, 'hooks/score', {
        'hooks': hooks,
        'spoken': _spoken,
      });
      if (!mounted) return;
      setState(() {
        _ranked = jList(res['ranked'], (m) => m);
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _scoring = false);
    }
  }

  Future<void> _improve() async {
    final firstLine = _hookCtl.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).firstOrNull ?? '';
    if (firstLine.isEmpty) {
      showError(context, 'Enter a hook to improve first.');
      return;
    }
    setState(() => _improving = true);
    try {
      final data = await ref.read(socialApiProvider).improveHook(
            _platform,
            hook: firstLine,
            spoken: _spoken,
            projectId: widget.projectId,
          );

      if (!mounted) return;
      setState(() => _improved = data);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _improving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final before = jMap(_improved?['before']);
    final after = jMap(_improved?['after']);
    final delta = jInt(_improved?['delta']) ?? 0;

    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.88,
        minChildSize: 0.55,
        maxChildSize: 0.96,
        expand: false,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            const Center(child: AppSheetGrabHandle()),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.bolt_rounded, color: AppTheme.accentBlue),
                const SizedBox(width: 8),
                Expanded(child: Text('Score & Improve Hook', style: Theme.of(ctx).textTheme.titleLarge)),
              ],
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final p in SocialPlatform.connectable)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: Icon(p.icon, size: 15, color: p.color),
                        label: Text(p.label),
                        selected: _platform == p.id,
                        onSelected: (_) => setState(() => _platform = p.id),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _hookCtl,
              minLines: 2,
              maxLines: 5,
              decoration: fieldDecoration('Your Hook', hint: 'Type your opening line (one per line to compare)'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Spoken on camera', style: TextStyle(fontSize: 13.5)),
              subtitle: Text(_spoken ? 'Scored for under-3s delivery' : 'Scored as opening text line', style: const TextStyle(fontSize: 11.5)),
              value: _spoken,
              onChanged: (v) => setState(() => _spoken = v),
            ),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _scoring ? null : _score,
                    icon: _scoring
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.analytics_rounded, size: 18),
                    label: Text(_scoring ? 'Scoring…' : 'Score Hook'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _improving ? null : _improve,
                    icon: _improving
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_fix_high_rounded, size: 18),
                    label: Text(_improving ? 'Improving…' : 'Improve'),
                  ),
                ),
              ],
            ),
            if (_ranked.isNotEmpty) ...[
              const SizedBox(height: 16),
              for (final h in _ranked)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ScoreBadge(score: jInt(h['totalScore']) ?? 0, label: jStrOr(h['grade'], '').toLowerCase()),
                          const SizedBox(width: 10),
                          Expanded(child: Text(jStrOr(h['hook'], ''), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5))),
                        ],
                      ),
                      for (final r in jStrList(h['recommendations']))
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('• $r', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                        ),
                    ],
                  ),
                ),
            ],
            if (_improved != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.success.withValues(alpha: 0.45)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text('Before & After', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.success)),
                        const Spacer(),
                        if (delta != 0)
                          StatusChip(
                            label: '${delta > 0 ? '+' : ''}$delta pts',
                            color: delta > 0 ? AppTheme.success : AppTheme.warning,
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text('BEFORE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        ScoreBadge(score: jInt(before['totalScore']) ?? 0),
                        const SizedBox(width: 8),
                        Expanded(child: Text(jStrOr(before['hook'], ''), style: TextStyle(fontSize: 13, color: AppTheme.textSecondary))),
                      ],
                    ),
                    const Divider(height: 18),
                    Text('AFTER', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.success)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        ScoreBadge(score: jInt(after['totalScore']) ?? 0),
                        const SizedBox(width: 8),
                        Expanded(child: SelectableText(jStrOr(after['hook'], ''), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
                      ],
                    ),
                    for (final c in jStrList(_improved?['whatChanged']))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.check_rounded, size: 14, color: AppTheme.success),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(c, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed: () {
                        final improvedHook = jStrOr(after['hook'], '');
                        if (improvedHook.isEmpty) return;
                        _hookCtl.text = improvedHook;
                        _score();
                      },
                      icon: const Icon(Icons.replay_rounded, size: 17),
                      label: const Text('Apply & Re-Score'),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => copyText(context, jStrOr(after['hook'], ''), 'Improved Hook'),
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: const Text('Copy'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => SaveToFolderSheet.show(
                              context,
                              defaultTitle: 'Improved Hook',
                              content: jStrOr(after['hook'], ''),
                              category: VaultNoteCategory.hook,
                              tags: ['trend-lab', 'hook', _platform],
                            ),
                            icon: const Icon(Icons.create_new_folder_rounded, size: 16),
                            label: const Text('Save'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => open2dAnimationFlow(
                              context,
                              ref,
                              projectId: widget.projectId,
                              initialInputMode: Create2dInputMode.script,
                              initialPrompt: jStrOr(after['hook'], ''),
                            ),
                            icon: const Icon(Icons.movie_creation_rounded, size: 16),
                            label: const Text('AI Video'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('hookSheet.addToCalendarBtn'),
                      onPressed: () {
                        final improved = jStrOr(after['hook'], '');
                        final piece = buildCalendarAssignPiecePayload(
                          title: improved,
                          format: 'reel',
                          platform: _platform,
                          hook: improved,
                          scriptText: improved,
                        );
                        AssignToCalendarSheet.showSingle(
                          context,
                          projectId: widget.projectId,
                          piece: piece,
                        );
                      },
                      icon: const Icon(Icons.calendar_month_rounded, size: 16),
                      label: const Text('Add to Calendar'),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final (fmt, vForm, lbl, icon) in const [
                          ('video', 'short', 'Short Video', Icons.videocam_rounded),
                          ('video', 'long', 'Long Video', Icons.ondemand_video_rounded),
                          ('carousel', 'short', 'Carousel', Icons.view_carousel_rounded),
                          ('text', 'short', 'Text Post', Icons.notes_rounded),
                        ])
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                            icon: Icon(icon, size: 14),
                            label: Text(lbl, style: const TextStyle(fontSize: 11.5)),
                            onPressed: () {
                              final hostCtx = Navigator.of(context, rootNavigator: true).context;
                              Navigator.of(context).pop();
                              showDraftPostSheet(
                                hostCtx,
                                projectId: widget.projectId,
                                initialIdea: jStrOr(after['hook'], ''),
                                initialFormat: fmt,
                                initialVideoForm: vForm,
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

void showGenericCheckToolSheet(
  BuildContext context, {
  required String projectId,
  required CheckToolInfo tool,
  String? initialText,
}) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => _GenericCheckBottomSheet(projectId: projectId, tool: tool, initialText: initialText),
  );
}

class _GenericCheckBottomSheet extends StatefulWidget {
  const _GenericCheckBottomSheet({required this.projectId, required this.tool, this.initialText});
  final String projectId;
  final CheckToolInfo tool;
  final String? initialText;

  @override
  State<_GenericCheckBottomSheet> createState() => _GenericCheckBottomSheetState();
}

class _GenericCheckBottomSheetState extends State<_GenericCheckBottomSheet> {
  String _platform = 'instagram';

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.92,
        child: Column(
          children: [
            const SizedBox(height: 10),
            const AppSheetGrabHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 12, 4),
              child: Row(
                children: [
                  Icon(widget.tool.icon, color: AppTheme.accentBlue),
                  const SizedBox(width: 8),
                  Expanded(child: Text(widget.tool.title, style: Theme.of(context).textTheme.titleLarge)),
                ],
              ),
            ),
            SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final p in SocialPlatform.connectable)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: Icon(p.icon, size: 15, color: p.color),
                        label: Text(p.label),
                        selected: _platform == p.id,
                        onSelected: (_) => setState(() => _platform = p.id),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: CheckTab(
                key: ValueKey('sheet-${widget.tool.id}-$_platform'),
                platform: _platform,
                tools: {widget.tool.id},
                projectId: widget.projectId,
                initialText: widget.initialText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
