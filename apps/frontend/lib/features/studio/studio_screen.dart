import 'dart:io';


import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_provider.dart';
import '../../core/widgets/common.dart';
import '../../data/models/social_post.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../posts/post_providers.dart';
import '../projects/project_provider.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/render_jobs_section.dart';
import 'studio_drafts_service.dart';
import 'studio_feature_flags.dart';
import 'teleprompter_setup_sheet.dart';
import 'video_thumbnails.dart';

/// The on-device video engine exists for Android only; iOS shows this instead of failing later.
bool get studioSupported => defaultTargetPlatform != TargetPlatform.iOS;

/// Studio tab: visual video gallery, drafts, pending posts, and expandable floating `+` tools.
class StudioScreen extends ConsumerStatefulWidget {
  const StudioScreen({super.key});

  @override
  ConsumerState<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends ConsumerState<StudioScreen> {
  bool _fabOpen = false;

  String _aiStudioSubtitle(WidgetRef ref) {
    final snap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    if (snap == null) return 'Auto AI · 9 CLI engines';
    final connectedNames = snap.accounts
        .where((a) => a.connected)
        .map((a) => a.provider.shortLabel)
        .toList();
    if (connectedNames.isEmpty) return 'Tap to connect AI';
    if (connectedNames.length <= 2) return connectedNames.join(' · ');
    return '${connectedNames.take(2).join(' · ')} +${connectedNames.length - 2}';
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(themeModeProvider);
    final projectId = ref.watch(activeProjectProvider).valueOrNull?.id;
    final aiStudioHint = _aiStudioSubtitle(ref);
    final posts = projectId == null ? null : ref.watch(projectPostsProvider(PostQuery(projectId: projectId)));
    final allDrafts = ref.watch(studioDraftsProvider);
    final drafts = projectId == null
        ? <StudioDraft>[]
        : allDrafts.where((d) => d.projectId == projectId).toList();

    return Scaffold(
      appBar: workspaceAppBar(context, ref),
      floatingActionButton: !studioSupported
          ? null
          : Padding(
              padding: const EdgeInsets.only(bottom: 72),
              child: _StudioSpeedDialFab(
                open: _fabOpen,
                onToggle: () => setState(() => _fabOpen = !_fabOpen),
                aiStudioHint: aiStudioHint,
                onShoot: () {
                  setState(() => _fabOpen = false);
                  showTeleprompterSetupSheet(context, projectId: projectId);
                },
                onAi2dStudio: () {
                  setState(() => _fabOpen = false);
                  open2dAnimationFlow(context, ref, projectId: projectId);
                },
                onVideoEditor: () {
                  setState(() => _fabOpen = false);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Video Editor is coming soon. Use AI 2D Studio instead.'),
                    ),
                  );
                },
                onAutoClipper: () {
                  setState(() => _fabOpen = false);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Auto Clipper is coming soon.'),
                    ),
                  );
                },
              ),
            ),
      body: !studioSupported
          ? EmptyView(
              icon: Icons.phone_iphone_rounded,
              title: 'Video editing is Android-only for now',
              message: 'The on-device editor is coming to iPhone. You can still plan, write, review and publish from here.',
            )
          : Stack(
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
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 148),
                    children: [
                      const RenderJobsSection(),

              // Saved Video Drafts
              if (drafts.isNotEmpty) ...[
                SizedBox(height: 10),
                SectionHeader(
                  'Drafts (${drafts.length})',
                  trailing: Text(
                    'Tap to resume editing',
                    style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  ),
                ),
                SizedBox(
                  height: 154,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: drafts.length,
                    separatorBuilder: (_, index) => SizedBox(width: 12),
                    itemBuilder: (context, idx) {
                      final draft = drafts[idx];
                      return _DraftCard(
                        draft: draft,
                        onResume: () {
                          if (StudioFeatureFlags.timelineEditor) {
                            context.push('/studio/session', extra: {'draft': draft});
                            return;
                          }
                          final path = draft.sourcePath.trim();
                          if (path.isNotEmpty) {
                            open2dAnimationFlow(
                              context,
                              ref,
                              projectId: projectId,
                              initialPrompt: draft.title.trim().isNotEmpty
                                  ? 'Enhance "${draft.title}" with AI 2D motion graphics and crisp captions.'
                                  : null,
                              initialAttachmentPaths: [path],
                              initialVoiceMode: 'original_audio',
                            );
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Timeline Editor (On-Device) is coming soon.'),
                              ),
                            );
                          }
                        },
                        onDelete: () async {
                          final ok = await confirm(
                            context,
                            title: 'Delete draft?',
                            message: 'This video draft will be removed from your device.',
                            action: 'Delete',
                            destructive: true,
                          );
                          if (ok) ref.read(studioDraftsProvider.notifier).delete(draft.id);
                        },
                      );
                    },
                  ),
                ),
              ],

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

class _DraftCard extends StatelessWidget {
  const _DraftCard({
    required this.draft,
    required this.onResume,
    required this.onDelete,
  });

  final StudioDraft draft;
  final VoidCallback onResume;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final clipCount = draft.ir.clips.length;
    final durText = timecode(draft.ir.durationMs);

    return Container(
      width: 170,
      decoration: AppDecorations.elevatedCard(radius: AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onResume,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: _DraftThumbnail(draft: draft),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.40),
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.70),
                          ],
                          stops: const [0.0, 0.45, 1.0],
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: Container(
                      padding: EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
                    ),
                  ),
                  Positioned(
                    bottom: 6,
                    left: 6,
                    child: Container(
                      padding: EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        durText,
                        style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: IconButton(
                      icon: Icon(Icons.close_rounded, color: Colors.white70, size: 16),
                      tooltip: 'Delete draft',
                      visualDensity: VisualDensity.compact,
                      onPressed: onDelete,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    draft.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        '$clipCount clip${clipCount == 1 ? '' : 's'}',
                        style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
                      ),
                      Text(' · ', style: TextStyle(fontSize: 10, color: AppTheme.textMuted)),
                      Expanded(
                        child: Text(
                          timeAgo(draft.updatedAt),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10, color: AppTheme.primary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

}

class _DraftThumbnail extends StatelessWidget {
  const _DraftThumbnail({required this.draft});

  final StudioDraft draft;

  String? _resolveMedia() {
    if (draft.thumbnailUrl != null && draft.thumbnailUrl!.trim().isNotEmpty) {
      return draft.thumbnailUrl!.trim();
    }
    final firstClip = draft.ir.clips.firstOrNull;
    if (firstClip != null) {
      final p = draft.sourcePaths[firstClip.assetId];
      if (p != null && p.trim().isNotEmpty) return p.trim();
    }
    if (draft.sourcePath.trim().isNotEmpty) {
      return draft.sourcePath.trim();
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final media = _resolveMedia();
    if (media == null) return _fallback();

    // 1. Remote HTTP/HTTPS image
    if (media.startsWith('http://') || media.startsWith('https://')) {
      return Image.network(
        media,
        fit: BoxFit.cover,
        cacheWidth: 360,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }

    // 2. Video file (local) -> extract frame or use cached frame via VideoThumbnails
    if (VideoThumbnails.isLocalVideo(media)) {
      final atMs = draft.playheadMs > 0 ? draft.playheadMs : 1000;
      return FutureBuilder<String?>(
        future: VideoThumbnails.frameFor(media, atMs: atMs),
        builder: (_, snap) {
          final frame = snap.data;
          if (frame != null && !kIsWeb) {
            return Image.file(
              File(frame),
              fit: BoxFit.cover,
              cacheWidth: 360,
              errorBuilder: (_, _, _) => _fallback(),
            );
          }
          return _fallback();
        },
      );
    }

    // 3. Image file (e.g. extracted frame or still asset)
    if (!kIsWeb) {
      try {
        final f = File(media);
        if (f.existsSync()) {
          return Image.file(
            f,
            fit: BoxFit.cover,
            cacheWidth: 360,
            errorBuilder: (_, _, _) => _fallback(),
          );
        }
      } catch (_) {}
    }

    return _fallback();
  }

  Widget _fallback() => Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              AppTheme.primary.withValues(alpha: 0.25),
              Colors.black87,
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: const Center(
          child: Icon(Icons.movie_creation_outlined, color: Colors.white38, size: 28),
        ),
      );
}

class TimelineEditorComingSoonScreen extends StatelessWidget {
  const TimelineEditorComingSoonScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Timeline Editor')),
      body: EmptyView(
        icon: Icons.movie_edit,
        title: 'Timeline Editor is Coming Soon',
        message: 'On-device multi-track editing is under development. Use AI 2D Motion Studio in Studio to edit and enhance your videos.',
        actionLabel: 'Back',
        onAction: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}

class _StudioSpeedDialFab extends StatelessWidget {
  const _StudioSpeedDialFab({
    required this.open,
    required this.onToggle,
    required this.aiStudioHint,
    required this.onShoot,
    required this.onAi2dStudio,
    required this.onVideoEditor,
    required this.onAutoClipper,
  });

  final bool open;
  final VoidCallback onToggle;
  final String aiStudioHint;
  final VoidCallback onShoot;
  final VoidCallback onAi2dStudio;
  final VoidCallback onVideoEditor;
  final VoidCallback onAutoClipper;

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final surface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);
    final stampColor = isLight ? const Color(0xFFD97706) : const Color(0xFFF59E0B);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.9, end: 1.0).animate(anim),
              alignment: Alignment.bottomRight,
              child: child,
            ),
          ),
          child: open
              ? Padding(
                  key: const Key('studio.fabMenu'),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _SpeedDialOptionPill(
                        key: const Key('studio.fab.autoClipper'),
                        icon: Icons.movie_filter_rounded,
                        iconBg: textSecondary.withValues(alpha: 0.14),
                        iconColor: textSecondary,
                        label: 'Auto Clipper',
                        badgeText: 'COMING SOON',
                        badgeColor: stampColor,
                        surface: surface,
                        border: border,
                        textPrimary: textPrimary,
                        onTap: onAutoClipper,
                      ),
                      const SizedBox(height: 8),
                      _SpeedDialOptionPill(
                        key: const Key('studio.fab.videoEditor'),
                        icon: Icons.movie_edit,
                        iconBg: textSecondary.withValues(alpha: 0.14),
                        iconColor: textSecondary,
                        label: 'Video Editor',
                        badgeText: 'COMING SOON',
                        badgeColor: stampColor,
                        surface: surface,
                        border: border,
                        textPrimary: textPrimary,
                        onTap: onVideoEditor,
                      ),
                      const SizedBox(height: 8),
                      _SpeedDialOptionPill(
                        key: const Key('studio.fab.shoot'),
                        icon: Icons.videocam_rounded,
                        iconBg: AppTheme.primary.withValues(alpha: 0.14),
                        iconColor: AppTheme.primary,
                        label: 'Shoot',
                        subtitle: 'Teleprompter camera',
                        surface: surface,
                        border: border,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: onShoot,
                      ),
                      const SizedBox(height: 8),
                      _SpeedDialOptionPill(
                        key: const Key('studio.fab.ai2d'),
                        icon: Icons.auto_awesome_motion_rounded,
                        iconBg: AppTheme.primary,
                        iconColor: Colors.white,
                        label: 'AI 2D Studio',
                        subtitle: aiStudioHint,
                        highlight: true,
                        surface: surface,
                        border: AppTheme.primary.withValues(alpha: 0.45),
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: onAi2dStudio,
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
        FloatingActionButton(
          key: const Key('studio.fabPlus'),
          heroTag: 'studio.speedDial.fab',
          elevation: 2,
          highlightElevation: 4,
          backgroundColor: AppTheme.primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
          ),
          onPressed: onToggle,
          child: AnimatedRotation(
            turns: open ? 0.125 : 0.0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: const Icon(Icons.add_rounded, size: 26),
          ),
        ),
      ],
    );
  }
}

class _SpeedDialOptionPill extends StatelessWidget {
  const _SpeedDialOptionPill({
    super.key,
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.label,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.onTap,
    this.subtitle,
    this.textSecondary,
    this.badgeText,
    this.badgeColor,
    this.highlight = false,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String label;
  final String? subtitle;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color? textSecondary;
  final String? badgeText;
  final Color? badgeColor;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: surface,
      elevation: highlight ? 4 : 2,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (badgeText != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            border: Border.all(color: badgeColor ?? Colors.amber, width: 1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            badgeText!,
                            style: TextStyle(
                              color: badgeColor ?? Colors.amber,
                              fontSize: 7.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.7,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textSecondary, fontSize: 10),
                    ),
                ],
              ),
              const SizedBox(width: 9),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: iconColor, size: 17),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
