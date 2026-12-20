import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/ai_inference_router.dart';
import '../../core/ai/ai_provider_registry.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../data/models/platform.dart';
import '../../data/models/vault_item.dart';
import '../command_center/cc_widgets.dart';
import '../command_center/check_tab.dart';
import '../library/save_to_folder_sheet.dart';
import 'content_check_screens.dart';

/// Opens "Check My Content" inside a bottom sheet (never navigating away to a full page).
void showCheckContentSheet(BuildContext context, {required String projectId}) {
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
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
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

void showHookScorerSheet(BuildContext context, {required String projectId}) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _HookScorerBottomSheet(projectId: projectId),
    ),
  );
}

class _HookScorerBottomSheet extends ConsumerStatefulWidget {
  const _HookScorerBottomSheet({required this.projectId});
  final String projectId;

  @override
  ConsumerState<_HookScorerBottomSheet> createState() => _HookScorerBottomSheetState();
}

class _HookScorerBottomSheetState extends ConsumerState<_HookScorerBottomSheet> {
  final _hookCtl = TextEditingController();
  String _platform = 'instagram';
  bool _spoken = true;
  bool _scoring = false;
  bool _improving = false;
  List<Json> _ranked = const [];
  Json? _improved;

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
      final aiSettings = ref.read(aiSettingsRepositoryProvider).state;
      final useDirectAi = ref.read(aiInferenceRouterProvider).shouldUseDirectLocalOrByok;

      Json res;
      if (useDirectAi) {
        res = await _scoreLocally(hooks);
      } else {
        try {
          res = await ref.read(socialApiProvider).platformTool(_platform, 'hooks/score', {
            'hooks': hooks,
            'spoken': _spoken,
          });
        } catch (_) {
          if (aiSettings.routingMode == AiRoutingMode.smartHybrid &&
              ref.read(localModelManagerProvider).state.hasUsableLocalModel) {
            res = await _scoreLocally(hooks);
          } else {
            rethrow;
          }
        }
      }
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

  Future<Json> _scoreLocally(List<String> hooks) async {
    final routed = await ref.read(aiInferenceRouterProvider).complete(
          systemPrompt:
              'Score these social media hooks for $_platform (0-100). Return JSON ONLY: '
              '{"ranked":[{"hook":"...","totalScore":80,"verdict":"strong"}]}',
          userPrompt: 'Hooks (${_spoken ? 'spoken' : 'text'}):\n${hooks.join('\n')}',
          expectJson: true,
        );
    return AiInferenceRouter.decodeJsonObject(routed.text);
  }

  Future<void> _improve() async {
    final firstLine = _hookCtl.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).firstOrNull ?? '';
    if (firstLine.isEmpty) {
      showError(context, 'Enter a hook to improve first.');
      return;
    }
    setState(() => _improving = true);
    try {
      final aiSettings = ref.read(aiSettingsRepositoryProvider).state;
      final useDirectAi = ref.read(aiInferenceRouterProvider).shouldUseDirectLocalOrByok;

      Json data;
      if (useDirectAi) {
        data = await _improveLocally(firstLine);
      } else {
        try {
          data = await ref.read(socialApiProvider).improveHook(
                _platform,
                hook: firstLine,
                spoken: _spoken,
                projectId: widget.projectId,
              );
        } catch (e) {
          if (aiSettings.routingMode == AiRoutingMode.smartHybrid &&
              ref.read(localModelManagerProvider).state.hasUsableLocalModel) {
            data = await _improveLocally(firstLine);
          } else {
            rethrow;
          }
        }
      }

      if (!mounted) return;
      setState(() => _improved = data);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _improving = false);
    }
  }

  Future<Json> _improveLocally(String hook) async {
    final beforeScore = _ranked.isNotEmpty ? (jInt(_ranked.first['totalScore']) ?? 55) : 55;
    final routed = await ref.read(aiInferenceRouterProvider).complete(
          systemPrompt:
              'You rewrite social media hooks for $_platform. Return JSON ONLY: '
              '{"afterHook":"...","afterScore":88,"whatChanged":["..."]}',
          userPrompt: 'Improve this ${_spoken ? 'spoken' : 'text'} hook for $_platform: "$hook"',
          expectJson: true,
        );
    final j = AiInferenceRouter.decodeJsonObject(routed.text);
    final afterHook = jStrOr(j['afterHook'], hook);
    final afterScore = jInt(j['afterScore']) ?? 82;
    return {
      'before': {'hook': hook, 'totalScore': beforeScore},
      'after': {'hook': afterHook, 'totalScore': afterScore},
      'whatChanged': jStrList(j['whatChanged']),
      'delta': afterScore - beforeScore,
    };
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
                IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(ctx).pop()),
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
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => copyText(context, jStrOr(after['hook'], ''), 'Improved Hook'),
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: const Text('Copy'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.tonalIcon(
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

void showGenericCheckToolSheet(BuildContext context, {required String projectId, required CheckToolInfo tool}) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => _GenericCheckBottomSheet(projectId: projectId, tool: tool),
  );
}

class _GenericCheckBottomSheet extends StatefulWidget {
  const _GenericCheckBottomSheet({required this.projectId, required this.tool});
  final String projectId;
  final CheckToolInfo tool;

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
                  IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(context).pop()),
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
              ),
            ),
          ],
        ),
      ),
    );
  }
}
