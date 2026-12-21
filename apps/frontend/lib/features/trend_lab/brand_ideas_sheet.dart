import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_inference_router.dart';
import '../../core/ai/ai_provider_registry.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/library.dart';
import '../library/save_to_folder_sheet.dart';
import '../projects/project_provider.dart';

/// Opens a sheet inside Trend Lab that generates content ideas grounded in the saved Brand Identity.
Future<void> showBrandIdeasSheet(BuildContext context, {required String projectId}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => BrandIdeasSheet(projectId: projectId),
  );
}

class BrandIdeasSheet extends ConsumerStatefulWidget {
  const BrandIdeasSheet({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<BrandIdeasSheet> createState() => _BrandIdeasSheetState();
}

class _BrandIdeasSheetState extends ConsumerState<BrandIdeasSheet> {
  bool _loading = true;
  List<ContentIdea> _ideas = const [];
  Object? _error;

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
      await ref.read(aiSettingsRepositoryProvider).ensureLoaded();
      await ref.read(localModelManagerProvider).ensureReady();
      final router = ref.read(aiInferenceRouterProvider);
      List<ContentIdea> ideas;
      if (router.shouldUseDirectLocalOrByok) {
        ideas = await _generateLocalIdeas(router);
      } else {
        try {
          ideas = await ref.read(socialApiProvider).generateIdeas(widget.projectId, count: 5);
        } catch (e) {
          final aiSettings = ref.read(aiSettingsRepositoryProvider).state;
          if (aiSettings.routingMode != AiRoutingMode.cloudOnly &&
              ref.read(localModelManagerProvider).state.hasUsableLocalModel) {
            ideas = await _generateLocalIdeas(router);
          } else {
            rethrow;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _ideas = ideas;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<List<ContentIdea>> _generateLocalIdeas(AiInferenceRouter router) async {
    final project = ref.read(activeProjectProvider).valueOrNull;
    final bv = project?.brandVoice;
    final brandCtx = project != null
        ? 'Brand: ${project.name}. Audience: ${(bv?.targetAudience.isNotEmpty ?? false) ? bv!.targetAudience : "creators"}. Pillars: ${(bv?.contentPillars.isNotEmpty ?? false) ? bv!.contentPillars.join(", ") : "growth, systems"}. Tone: ${(bv?.tone.isNotEmpty ?? false) ? bv!.tone : "helpful"}.'
        : 'Creator brand workspace.';
    final routed = await router.complete(
      systemPrompt:
          'Generate 5 high-retention social media content ideas aligned to this brand identity. '
          'Return JSON ONLY: {"ideas":[{"title":"...","hook":"...","caption":"...","platform":"instagram","pillar":"..."}]}',
      userPrompt: brandCtx,
      expectJson: true,
      temperature: 0.7,
      maxOutputTokens: 1200,
    );
    final decoded = AiInferenceRouter.decodeJsonObject(routed.text);
    final raw = (decoded['ideas'] as List?) ?? const [];
    return [
      for (final item in raw.whereType<Map>())
        ContentIdea(
          title: (item['title']?.toString() ?? 'Content Idea').trim(),
          hook: item['hook']?.toString().trim(),
          caption: item['caption']?.toString().trim(),
          platform: item['platform']?.toString().trim().toLowerCase(),
          pillar: item['pillar']?.toString().trim(),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AppSheetGrabHandle(),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Ideas from Brand Identity',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Regenerate ideas',
                    onPressed: _loading ? null : _load,
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: LoadingView(label: 'Generating on-brand ideas...'),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ErrorView(error: _error!, compact: true, onRetry: _load),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.badge_outlined, size: 18),
                        label: const Text('Review Brand Identity'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          context.push('/projects/${widget.projectId}/brand');
                        },
                      ),
                    ],
                  ),
                )
              else if (_ideas.isEmpty)
                const SectionCard(
                  child: Text('No content ideas were returned. Try regenerating.'),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _ideas.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (ctx, idx) {
                      final idea = _ideas[idx];
                      final bodyText = [
                        if (idea.hook != null && idea.hook!.trim().isNotEmpty) 'Hook: ${idea.hook!.trim()}',
                        if (idea.caption != null && idea.caption!.trim().isNotEmpty) idea.caption!.trim(),
                      ].join('\n\n');

                      return SectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    idea.title,
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                                  ),
                                ),
                                if (idea.platform != null && idea.platform!.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primary.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      idea.platform!.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (idea.pillar != null && idea.pillar!.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Pillar: ${idea.pillar}',
                                style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                              ),
                            ],
                            if (idea.hook != null && idea.hook!.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                'Hook: ${idea.hook}',
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ],
                            if (idea.caption != null && idea.caption!.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                idea.caption!,
                                maxLines: 5,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.35),
                              ),
                            ],
                            const SizedBox(height: 10),
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                                  icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                                  label: const Text('Save to Folder'),
                                  onPressed: () {
                                    SaveToFolderSheet.show(
                                      context,
                                      defaultTitle: idea.title,
                                      content: bodyText.isEmpty ? idea.title : bodyText,
                                      tags: [
                                        'brand-idea',
                                        if (idea.platform != null && idea.platform!.isNotEmpty) idea.platform!,
                                      ],
                                    );
                                  },
                                ),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                                  icon: const Icon(Icons.post_add_rounded, size: 16),
                                  label: const Text('Create Post'),
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                    context.push('/posts/new?projectId=${widget.projectId}', extra: {
                                      'title': idea.title,
                                      'hook': idea.hook,
                                      'content': idea.caption ?? idea.title,
                                      'platforms': [
                                        if (idea.platform != null && idea.platform!.isNotEmpty) idea.platform!,
                                      ],
                                    });
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
