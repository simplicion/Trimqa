import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/theme/app_theme.dart';
import '../auto_clipper/auto_clipper_sheet.dart';
import '../../core/theme/theme_provider.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/radial_arc_fab.dart';
import '../../data/models/social_post.dart';
import '../caption_editor/caption_editor_sheet.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../posts/post_providers.dart';
import '../projects/project_provider.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/render_jobs_section.dart';
import '../capture/teleprompter_setup_sheet.dart';

/// Studio tab: creation hub for Auto Clipper, Shorts Captions, Teleprompter, AI 2D Motion Studio, and pending posts.
class StudioScreen extends ConsumerStatefulWidget {
  const StudioScreen({super.key});

  @override
  ConsumerState<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends ConsumerState<StudioScreen> {
  bool _fabOpen = false;

  @override
  Widget build(BuildContext context) {
    ref.watch(themeModeProvider);
    final projectId = ref.watch(activeProjectProvider).valueOrNull?.id;
    final posts = projectId == null ? null : ref.watch(projectPostsProvider(PostQuery(projectId: projectId)));
    final isLight = AppTheme.isLightOf(context);
    final mutedBubble = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final mutedIcon = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    return Scaffold(
      appBar: workspaceAppBar(context, ref),
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 72),
        child: RadialArcFab(
                mainButtonKey: const Key('studio.fabPlus'),
                heroTag: 'studio.speedDial.fab',
                open: _fabOpen,
                onToggle: () => setState(() => _fabOpen = !_fabOpen),
                onClose: () {
                  if (_fabOpen) setState(() => _fabOpen = false);
                },
                closedTooltip: 'Create in Studio',
                openTooltip: 'Close tools',
                showLabels: true,
                items: [
                  RadialArcFabItem(
                    key: const Key('studio.fab.autoClipper'),
                    icon: hasPlanFeature(ref, 'auto_clipper')
                        ? Icons.movie_filter_rounded
                        : Icons.lock_outline_rounded,
                    color: hasPlanFeature(ref, 'auto_clipper')
                        ? AppTheme.accentBlue
                        : mutedBubble,
                    iconColor: hasPlanFeature(ref, 'auto_clipper')
                        ? Colors.white
                        : mutedIcon,
                    tooltip: 'Auto-Clipper',
                    muted: !hasPlanFeature(ref, 'auto_clipper'),
                    onTap: () async {
                      setState(() => _fabOpen = false);
                      final ok = await guardPlanFeature(
                        context,
                        ref,
                        featureKey: 'auto_clipper',
                        title: 'Auto-Clipper Locked',
                        message: 'Auto-Clipper unlocks on Creator (₹1,000/mo) and Pro (₹1,500/mo).',
                      );
                      if (!ok || !context.mounted) return;
                      showAutoClipperStudioSheet(context, projectId: projectId);
                    },
                  ),
                  RadialArcFabItem(
                    key: const Key('studio.fab.shortsCaptions'),
                    icon: Icons.closed_caption_rounded,
                    color: hasPlanFeature(ref, 'shorts_caption_editing')
                        ? const Color(0xFF0EA5E9)
                        : mutedBubble,
                    iconColor: hasPlanFeature(ref, 'shorts_caption_editing')
                        ? Colors.white
                        : mutedIcon,
                    tooltip: 'Captions',
                    muted: !hasPlanFeature(ref, 'shorts_caption_editing'),
                    onTap: () {
                      setState(() => _fabOpen = false);
                      CaptionEditorSheet.show(context, ref: ref, projectId: projectId);
                    },
                  ),
                  RadialArcFabItem(
                    key: const Key('studio.fab.shoot'),
                    icon: Icons.videocam_rounded,
                    color: AppTheme.accent,
                    tooltip: 'Shoot',
                    onTap: () {
                      setState(() => _fabOpen = false);
                      showTeleprompterSetupSheet(context, projectId: projectId);
                    },
                  ),
                  RadialArcFabItem(
                    key: const Key('studio.fab.ai2d'),
                    icon: Icons.auto_awesome_motion_rounded,
                    color: AppTheme.primary,
                    tooltip: 'AI Studio',
                    onTap: () {
                      setState(() => _fabOpen = false);
                      open2dAnimationFlow(context, ref, projectId: projectId);
                    },
                  ),
                ],
              ),
            ),
      body: Stack(
        children: [
                RefreshIndicator(
                  onRefresh: () async {
                    ref
                        .read(optimisticVideoJobsOverlayForProjectProvider(projectId ?? '').notifier)
                        .clearSettled();
                    ref.invalidate(videoAgentAccountsProvider);
                    ref.invalidate(videoRenderJobsProvider);
                    if (projectId != null) {
                      ref.invalidate(projectPostsProvider(PostQuery(projectId: projectId)));
                    }
                  },
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 136),
                    children: [
                      const RenderJobsSection(),

              SectionHeader('Needs a video'),
              if (posts == null)
                SectionCard(child: Text('Pick a project on Home to see posts waiting for footage.'))
              else
                posts.when(
                  loading: () => Padding(padding: EdgeInsets.all(24), child: LoadingView()),
                  error: (e, _) => ErrorView(error: e, compact: true, onRetry: () => ref.invalidate(projectPostsProvider(PostQuery(projectId: projectId!)))),
                  data: (list) {
                    final todo = list
                        .where((p) =>
                            (p.mediaType == null || p.mediaType == 'video') &&
                            p.finalVideoUrl == null &&
                            {PostStatus.draft, PostStatus.inEditing, PostStatus.scheduled, PostStatus.approved}.contains(p.status))
                        .toList()
                      ..sort((a, b) => (a.scheduledFor ?? DateTime(9999)).compareTo(b.scheduledFor ?? DateTime(9999)));
                    if (todo.isEmpty) return SectionCard(child: Text('Every video post has its final video. Nice.'));
                    return Column(children: [
                      for (final p in todo)
                        PostTile(
                          post: p,
                          trailing: IconButton(
                            tooltip: 'Shoot for this post',
                            icon: Icon(Icons.videocam_rounded, color: AppTheme.primary),
                            onPressed: () => showTeleprompterSetupSheet(
                              context,
                              projectId: projectId,
                              postId: p.id,
                              prefillHook: p.hook ?? p.displayTitle,
                              prefillScript: p.content,
                            ),
                          ),
                        ),
                    ]);
                  },
                ),
                    ]),
                  ),
                if (_fabOpen)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _fabOpen = false),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        color: Colors.black.withValues(alpha: 0.36),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
