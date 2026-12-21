import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_inference_router.dart';
import '../../core/ai/ai_provider_registry.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/platform.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../projects/project_provider.dart';
import '../studio/teleprompter_setup_sheet.dart';
import 'cc_widgets.dart';
import 'video_detail_sheet.dart';

final channelOverviewSheetProvider = FutureProvider.autoDispose
    .family<Json, ({String platform, String projectId})>(
  (ref, k) => ref.watch(socialApiProvider).platformOverview(k.platform, k.projectId),
);

final channelVideosSheetProvider = FutureProvider.autoDispose
    .family<Json, ({String platform, String projectId})>(
  (ref, k) => ref.watch(socialApiProvider).platformVideos(k.platform, k.projectId),
);

/// Opens the unified scrollable per-channel Analytics bottom sheet.
Future<void> showChannelAnalyticsSheet(
  BuildContext context, {
  required String platform,
  required String projectId,
  required String projectName,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ChannelAnalyticsSheet(
      platform: platform,
      projectId: projectId,
      projectName: projectName,
    ),
  );
}

/// Opens the scrollable 10-handle Competitor Analyzer bottom sheet for a channel.
Future<void> showCompetitorAnalyzerSheet(
  BuildContext context, {
  required String platform,
  required String projectId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CompetitorAnalyzerSheet(
      platform: platform,
      projectId: projectId,
    ),
  );
}

class _ChannelAnalyticsSheet extends ConsumerStatefulWidget {
  const _ChannelAnalyticsSheet({
    required this.platform,
    required this.projectId,
    required this.projectName,
  });

  final String platform;
  final String projectId;
  final String projectName;

  @override
  ConsumerState<_ChannelAnalyticsSheet> createState() => _ChannelAnalyticsSheetState();
}

class _ChannelAnalyticsSheetState extends ConsumerState<_ChannelAnalyticsSheet> {
  final _searchCtl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final key = (platform: widget.platform, projectId: widget.projectId);
    final videosAsync = ref.watch(channelVideosSheetProvider(key));
    final label = platformLabel(widget.platform);
    final socialPlat = SocialPlatform.parse(widget.platform);

    return DraggableScrollableSheet(
      initialChildSize: 0.84,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      expand: false,
      builder: (ctx, scrollCtl) => Container(
        decoration: AppDecorations.sheet(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.sm, AppSpacing.xs),
              child: Column(
                children: [
                  const AppSheetGrabHandle(),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      PlatformBrandIcon(platform: socialPlat, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      AppInfoButton(topicId: 'platform_rewards_${widget.platform}'),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: AppTheme.textMuted),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(color: AppTheme.border, height: 1),
            Expanded(
              child: videosAsync.when(
                loading: () => ListView(
                  controller: scrollCtl,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  children: const [UniversalSkeleton(type: SkeletonType.metrics, itemCount: 4)],
                ),
                error: (e, _) => ListView(
                  controller: scrollCtl,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  children: [
                    ErrorView(
                      error: e,
                      compact: true,
                      onRetry: () => ref.invalidate(channelVideosSheetProvider(key)),
                    ),
                  ],
                ),
                data: (o) => _buildBody(context, ref, scrollCtl, o, key),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    ScrollController scrollCtl,
    Json o,
    ({String platform, String projectId}) key,
  ) {
    final label = platformLabel(widget.platform);
    final socialPlat = SocialPlatform.parse(widget.platform);
    final accounts = jList(o['accounts'], (m) => m);
    final connected = jBool(o['connected']) || accounts.isNotEmpty;
    final items = jList(o['items'], (m) => m);

    if (!connected && items.isEmpty) {
      return ListView(
        controller: scrollCtl,
        padding: AppSpacing.sheetPadding,
        children: [
          const SizedBox(height: 16),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: PlatformBrandIcon(platform: socialPlat, size: 36)),
                const SizedBox(height: 12),
                Text(
                  'No $label account connected',
                  textAlign: TextAlign.center,
                  style: AppTextStyles.sectionTitle(AppTheme.textPrimary),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  onPressed: () {
                    Navigator.of(context).pop();
                    context.push('/projects/${widget.projectId}/accounts');
                  },
                  child: Text('Connect $label'),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final totalPosts = jInt(o['totalPosts']) ?? items.length;
    final publishedCount = jInt(o['publishedCount']) ?? 0;
    final scheduledCount = jInt(o['scheduledCount']) ?? 0;
    final pendingTasksCount = jInt(o['pendingTasksCount']) ?? 0;
    final totalViews = jInt(o['totalViews']) ?? items.fold<int>(0, (s, it) => s + (jInt(it['views']) ?? 0));
    final totalLikes = jInt(o['totalLikes']) ?? items.fold<int>(0, (s, it) => s + (jInt(it['likes']) ?? 0));
    final totalComments = jInt(o['totalComments']) ?? items.fold<int>(0, (s, it) => s + (jInt(it['commentsCount']) ?? 0));
    final followersCount = jInt(o['followersCount']) ?? 0;
    final engRate = (o['engagementRate'] as num?)?.toDouble() ??
        (totalViews > 0 ? ((totalLikes + totalComments) / totalViews * 100) : 0.0);
    final growthPct = (o['growthRatePct'] as num?)?.toDouble();
    final growthLabel = growthPct == null
        ? '—'
        : '${growthPct >= 0 ? '+' : ''}${growthPct.toStringAsFixed(1)}%';
    final growthColor = growthPct == null
        ? AppTheme.textMuted
        : (growthPct >= 0 ? AppTheme.success : AppTheme.error);

    String fmtNum(num n) {
      if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
      if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
      return '${n.round()}';
    }

    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? items
        : items
            .where((it) =>
                jStrOr(it['title'], '').toLowerCase().contains(q) ||
                jStrOr(it['caption'], '').toLowerCase().contains(q) ||
                jStrOr(it['mediaType'], '').toLowerCase().contains(q))
            .toList();

    return ListView(
      controller: scrollCtl,
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xxl),
      children: [
        // Real Creator Performance KPIs (3x2 grid)
        Row(
          children: [
            Expanded(child: StatTile(label: 'Views', value: fmtNum(totalViews), color: AppTheme.primary)),
            const SizedBox(width: 8),
            Expanded(child: StatTile(label: 'Likes', value: fmtNum(totalLikes), color: AppTheme.accent)),
            const SizedBox(width: 8),
            Expanded(child: StatTile(label: 'Comments', value: fmtNum(totalComments), color: AppTheme.accentBlue)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: StatTile(label: 'Followers', value: followersCount > 0 ? fmtNum(followersCount) : '—')),
            const SizedBox(width: 8),
            Expanded(child: StatTile(label: 'Eng. Rate', value: totalViews > 0 ? '${engRate.toStringAsFixed(1)}%' : '—', color: AppTheme.success)),
            const SizedBox(width: 8),
            Expanded(child: StatTile(label: '30d Growth', value: growthLabel, color: growthColor)),
          ],
        ),
        const SizedBox(height: 8),
        // Compact Pipeline Status Strip (zero-overflow on narrow screens)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: AppDecorations.card(
            color: AppTheme.surfaceElevated,
            borderColor: AppTheme.borderSubtle,
            radius: 10,
          ),
          child: Row(
            children: [
              for (final stat in [
                ('Total $totalPosts', AppTheme.textSecondary, FontWeight.w600),
                ('Published $publishedCount', AppTheme.success, FontWeight.w700),
                ('Scheduled $scheduledCount', AppTheme.primary, FontWeight.w700),
                ('Tasks $pendingTasksCount', AppTheme.warning, FontWeight.w700),
              ])
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Text(
                        stat.$1,
                        maxLines: 1,
                        style: TextStyle(fontSize: 11, fontWeight: stat.$3, color: stat.$2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: AppTheme.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(44),
            shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
          ),
          icon: const Icon(Icons.query_stats_rounded, size: 18),
          label: const Text('Analyze Competitors', style: TextStyle(fontWeight: FontWeight.w700)),
          onPressed: () => showCompetitorAnalyzerSheet(
            context,
            platform: widget.platform,
            projectId: widget.projectId,
          ),
        ),
        const SizedBox(height: 14),

        // Direct Video / Post Search Bar
        TextField(
          controller: _searchCtl,
          onChanged: (v) => setState(() => _searchQuery = v),
          decoration: InputDecoration(
            hintText: 'Search reels, videos & posts...',
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    onPressed: () {
                      _searchCtl.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
          ),
        ),
        const SizedBox(height: 14),

        SectionHeader('All Videos, Reels & Posts (${filtered.length})'),
        if (filtered.isEmpty)
          SectionCard(
            child: Text(
              q.isEmpty
                  ? 'No posts found on $label yet.'
                  : 'No videos or posts matched "$_searchQuery".',
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
          )
        else
          for (final item in filtered)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SectionCard(
                padding: const EdgeInsets.all(10),
                onTap: () => showVideoDetailSheet(
                  context,
                  platform: widget.platform,
                  projectId: widget.projectId,
                  video: item,
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 66,
                        height: 66,
                        color: AppTheme.surfaceElevated,
                        child: jStr(item['thumbnailUrl']) != null
                            ? Image.network(
                                jStr(item['thumbnailUrl'])!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Icon(Icons.play_circle_outline_rounded, color: AppTheme.textMuted),
                              )
                            : Icon(
                                jStrOr(item['mediaType'], '').contains('IMAGE')
                                    ? Icons.image_rounded
                                    : Icons.play_circle_outline_rounded,
                                color: AppTheme.textMuted,
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              StatusChip(
                                label: jStrOr(item['mediaType'], 'POST'),
                                color: AppTheme.primary,
                              ),
                              const Spacer(),
                              if (jDate(item['publishedAt']) case final dt?)
                                Text(timeAgo(dt), style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            jStrOr(item['title'], 'Untitled'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${jInt(item['views']) ?? 0} views · ${jInt(item['likes']) ?? 0} likes · ${jInt(item['commentsCount']) ?? 0} comments',
                            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted, size: 20),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

class _CompetitorAnalyzerSheet extends ConsumerStatefulWidget {
  const _CompetitorAnalyzerSheet({required this.platform, required this.projectId});
  final String platform;
  final String projectId;

  @override
  ConsumerState<_CompetitorAnalyzerSheet> createState() => _CompetitorAnalyzerSheetState();
}

class _CompetitorAnalyzerSheetState extends ConsumerState<_CompetitorAnalyzerSheet> {
  final _handleCtl = TextEditingController();
  bool _loading = true;
  bool _analyzing = false;
  Object? _error;
  List<String> _handles = [];
  Json? _analysis;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  @override
  void dispose() {
    _handleCtl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await ref.read(socialApiProvider).radar(widget.platform, widget.projectId);
      final handles = jStrList(r['handles']);
      if (mounted) {
        setState(() {
          _handles = handles;
          _loading = false;
        });
      }
      if (handles.isNotEmpty) {
        await _runAnalysis();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e;
        });
      }
    }
  }

  Future<void> _updateHandles(List<String> next) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref.read(socialApiProvider).setRadarHandles(widget.platform, widget.projectId, next);
      _handleCtl.clear();
      final savedHandles = jStrList(res['handles']);
      if (mounted) {
        setState(() {
          _handles = savedHandles;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e;
        });
      }
    }
  }

  Future<void> _addHandle() async {
    final clean = _handleCtl.text.trim().replaceAll('@', '');
    if (clean.isEmpty) return;
    if (_handles.length >= 10) {
      showError(context, 'Maximum 10 competitor handles per channel.');
      return;
    }
    if (_handles.contains(clean.toLowerCase())) {
      _handleCtl.clear();
      return;
    }
    await _updateHandles([..._handles, clean]);
  }

  Future<void> _runAnalysis() async {
    if (_handles.isEmpty) {
      showError(context, 'Add at least 1 competitor handle first.');
      return;
    }
    setState(() {
      _analyzing = true;
      _error = null;
    });
    try {
      await ref.read(aiSettingsRepositoryProvider).ensureLoaded();
      await ref.read(localModelManagerProvider).ensureReady();
      final router = ref.read(aiInferenceRouterProvider);
      if (router.shouldUseDirectLocalOrByok) {
        final localData = await _analyzeWithAiRouter();
        if (mounted) setState(() => _analysis = localData);
        return;
      }

      try {
        final res = await ref.read(socialApiProvider).analyzeRadarIdeas(widget.platform, widget.projectId);
        if (mounted) setState(() => _analysis = res);
      } catch (e) {
        final aiSettings = ref.read(aiSettingsRepositoryProvider).state;
        if (aiSettings.routingMode != AiRoutingMode.cloudOnly &&
            (aiSettings.isByokConnected || ref.read(localModelManagerProvider).state.hasUsableLocalModel)) {
          final fallbackData = await _analyzeWithAiRouter();
          if (mounted) setState(() => _analysis = fallbackData);
        } else {
          rethrow;
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _analyzing = false);
    }
  }

  Future<Json> _analyzeWithAiRouter() async {
    Json? scan;
    try {
      final radarData = await ref.read(socialApiProvider).radar(widget.platform, widget.projectId);
      scan = radarData['scan'] is Map ? jMap(radarData['scan']) : null;
    } catch (_) {}

    final topPosts = jList(scan?['top'], (m) => m).take(6).toList();
    final views = [for (final p in topPosts) ?jInt(p['views'])];
    final likes = [for (final p in topPosts) ?jInt(p['likes'])];
    final comments = [for (final p in topPosts) ?jInt(p['comments'])];
    int? avg(List<int> list) => list.isEmpty ? null : (list.reduce((a, b) => a + b) / list.length).round();

    final benchmarks = <String, dynamic>{
      'handlesCount': _handles.length,
      'scannedPostsCount': topPosts.length,
      'avgViews': avg(views),
      'avgLikes': avg(likes),
      'avgComments': avg(comments),
      'dataSource': topPosts.isNotEmpty ? 'scanned_competitors' : 'handles_configured',
    };

    final project = ref.read(activeProjectProvider).valueOrNull;
    final evidence = topPosts.isNotEmpty
        ? topPosts
            .map((p) => '- @${p['account']} (${p['outlierMultiple']}x): ${p['hook']}')
            .join('\n')
        : 'Watched competitor accounts: ${_handles.map((h) => '@$h').join(', ')}';

    final prompt = '''
Generate 3 top viral content ideas and complete ready-to-shoot scripts for ${platformLabel(widget.platform)}.
Brand: ${project?.name ?? 'Creator Studio'}
Competitors:
$evidence

Return ONLY JSON:
{"ideas":[{"title":"...","hook":"...","script":"full spoken teleprompter script","cta":"...","expectedViews":${benchmarks['avgViews'] ?? 'null'},"expectedEngagementRate":"","whyItBeatsCompetitors":"..."}]}
''';

    final res = await ref.read(aiInferenceRouterProvider).complete(
          systemPrompt: 'You are a viral content strategist returning concise JSON.',
          userPrompt: prompt,
          expectJson: true,
          maxOutputTokens: 1200,
        );
    final decoded = AiInferenceRouter.decodeJsonObject(res.text);
    final rawIdeas = decoded['ideas'] is List ? decoded['ideas'] as List : const [];
    return {
      'platform': widget.platform,
      'handles': _handles,
      'benchmarks': benchmarks,
      'ideas': rawIdeas.take(3).toList(),
      'engineLabel': res.engineLabel,
    };
  }

  @override
  Widget build(BuildContext context) {
    final label = platformLabel(widget.platform);
    final benchmarks = jMap(_analysis?['benchmarks']);
    final ideas = jList(_analysis?['ideas'], (m) => m);
    final avgViews = jInt(benchmarks['avgViews']);
    final avgLikes = jInt(benchmarks['avgLikes']);
    final avgComments = jInt(benchmarks['avgComments']);
    final scannedCount = jInt(benchmarks['scannedPostsCount']) ?? 0;

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      expand: false,
      builder: (ctx, scrollCtl) => Container(
        decoration: AppDecorations.sheet(),
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.sm,
                AppSpacing.xs,
              ),
              child: Column(
                children: [
                  const AppSheetGrabHandle(),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(Icons.query_stats_rounded, color: AppTheme.primary, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Competitor Analyzer · $label',
                          style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const AppInfoButton(topicId: 'competitor_analyzer'),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: AppTheme.textMuted),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(color: AppTheme.border, height: 1),
            Expanded(
              child: ListView(
                controller: scrollCtl,
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                  MediaQuery.of(ctx).viewInsets.bottom + AppSpacing.xxl,
                ),
                children: [
                  // Handle entry (max 10)
                  SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Competitor Handles (${_handles.length}/10)',
                                style: AppTextStyles.sectionTitle(AppTheme.textPrimary),
                              ),
                            ),
                          ],
                        ),
                        if (_handles.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final h in _handles)
                                InputChip(
                                  label: Text('@$h'),
                                  onDeleted: (_loading || _analyzing)
                                      ? null
                                      : () => _updateHandles(_handles.where((x) => x != h).toList()),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _handleCtl,
                                enabled: !_loading && !_analyzing && _handles.length < 10,
                                decoration: fieldDecoration('Add handle', hint: '@competitor'),
                                onSubmitted: (_) => _addHandle(),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.filledTonal(
                              onPressed: (_loading || _analyzing || _handles.length >= 10) ? null : _addHandle,
                              icon: const Icon(Icons.add_rounded),
                            ),
                          ],
                        ),
                        if (_handles.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _analyzing ? null : _runAnalysis,
                            icon: _analyzing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                  )
                                : const Icon(Icons.auto_awesome_rounded, size: 18),
                            label: Text(_analyzing ? 'Analyzing competitors...' : 'Generate 3 Top Ideas & Scripts'),
                          ),
                        ],
                      ],
                    ),
                  ),

                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    ErrorView(error: _error!, compact: true, onRetry: _runAnalysis),
                  ],

                  if (_loading) ...[
                    const SizedBox(height: 16),
                    const UniversalSkeleton(type: SkeletonType.activity, itemCount: 2),
                  ],

                  if (_analysis != null) ...[
                    const SizedBox(height: 12),
                    if (scannedCount > 0 || avgViews != null || avgLikes != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (scannedCount > 0)
                              AppStatPill(label: '$scannedCount posts scanned', icon: Icons.analytics_outlined),
                            if (avgViews != null)
                              AppStatPill(label: '$avgViews avg views', icon: Icons.visibility_outlined, color: AppTheme.primary),
                            if (avgLikes != null)
                              AppStatPill(label: '$avgLikes avg likes', icon: Icons.favorite_border_rounded, color: AppTheme.success),
                            if (avgComments != null)
                              AppStatPill(label: '$avgComments avg comments', icon: Icons.chat_bubble_outline_rounded, color: AppTheme.accent),
                          ],
                        ),
                      ),

                    const SectionHeader('Top 3 Scripts to Beat Competitors'),
                    for (var i = 0; i < ideas.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _CompetitorIdeaCard(
                          index: i + 1,
                          idea: ideas[i],
                          projectId: widget.projectId,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompetitorIdeaCard extends ConsumerWidget {
  const _CompetitorIdeaCard({
    required this.index,
    required this.idea,
    required this.projectId,
  });

  final int index;
  final Json idea;
  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = jStrOr(idea['title'], 'Viral Idea $index');
    final hook = jStrOr(idea['hook'], '');
    final script = jStrOr(idea['script'], '');
    final cta = jStrOr(idea['cta'], '');
    final expectedViews = jInt(idea['expectedViews']);
    final expectedEngagement = jStrOr(idea['expectedEngagementRate'], '');
    final edge = jStrOr(idea['whyItBeatsCompetitors'], '');
    final fullScript = [if (hook.isNotEmpty) hook, if (script.isNotEmpty) script, if (cta.isNotEmpty) cta].join('\n\n');

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppStatPill(label: '#$index', color: AppTheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title, style: AppTextStyles.sectionTitle(AppTheme.textPrimary)),
              ),
            ],
          ),
          if (expectedViews != null || expectedEngagement.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (expectedViews != null)
                  AppStatPill(label: '~$expectedViews views', icon: Icons.visibility_outlined, color: AppTheme.success),
                if (expectedEngagement.isNotEmpty)
                  AppStatPill(label: '$expectedEngagement eng.', icon: Icons.trending_up_rounded, color: AppTheme.accentBlue),
              ],
            ),
          ],
          if (edge.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(edge, style: AppTextStyles.caption(AppTheme.accent)),
          ],
          if (hook.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Hook: $hook', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ],
          if (script.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: AppDecorations.card(color: AppTheme.background, radius: AppRadius.sm),
              child: Text(script, style: AppTextStyles.body(AppTheme.textSecondary)),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                  label: const Text('Save Script'),
                  onPressed: () async {
                    await ref.read(vaultItemsProvider.notifier).addItem(
                          name: title,
                          type: VaultItemType.note,
                          noteCategory: VaultNoteCategory.script,
                          noteContent: fullScript,
                          tags: const ['competitor-script'],
                        );
                    if (context.mounted) showSuccess(context, 'Saved to Library');
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.videocam_rounded, size: 16),
                  label: const Text('Teleprompter'),
                  onPressed: () {
                    showTeleprompterSetupSheet(
                      context,
                      projectId: projectId,
                      prefillHook: hook.isNotEmpty ? hook : title,
                      prefillScript: fullScript,
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
