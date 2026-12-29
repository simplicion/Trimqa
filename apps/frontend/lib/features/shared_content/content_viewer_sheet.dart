import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../core/config/app_config.dart';
import '../../core/routing/app_navigation.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../data/models/social_post.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/video_render_player_screen.dart';
import 'carousel_jobs_provider.dart';
import 'carousel_v2_models.dart';

/// Discriminated viewer target for [ContentViewerSheet] — unifies Carousels (scrollable slides),
/// Videos (timeline player), Images (zoomable), Text/Notes, and In-Progress cloud jobs in one sheet.
sealed class ContentViewerTarget {
  const ContentViewerTarget();

  factory ContentViewerTarget.carouselSession({
    required String projectId,
    required String sessionId,
    String? title,
    CarouselRenderSessionV2? initialSession,
  }) = _CarouselSessionTarget;

  factory ContentViewerTarget.libraryCarouselFolder({
    required String projectId,
    required VaultFolder folder,
    required List<VaultItem> items,
    int initialIndex,
    VoidCallback? onViewRawFiles,
  }) = _LibraryCarouselFolderTarget;

  factory ContentViewerTarget.videoJob({
    required String projectId,
    required String jobId,
    VideoRenderJob? initialJob,
  }) = _VideoJobTarget;

  factory ContentViewerTarget.vaultItem({
    required String projectId,
    required VaultItem item,
    VoidCallback? onEditInStudio,
    VoidCallback? onShare,
    VoidCallback? onRename,
    VoidCallback? onDelete,
    VoidCallback? onEditNote,
  }) = _VaultItemTarget;

  factory ContentViewerTarget.post({
    required String projectId,
    required SocialPost post,
    VoidCallback? onDelete,
  }) = _PostTarget;

  factory ContentViewerTarget.sharedTask({
    required String projectId,
    required ActiveTaskItem task,
  }) = _SharedTaskTarget;
}

class _CarouselSessionTarget extends ContentViewerTarget {
  const _CarouselSessionTarget({
    required this.projectId,
    required this.sessionId,
    this.title,
    this.initialSession,
  });

  final String projectId;
  final String sessionId;
  final String? title;
  final CarouselRenderSessionV2? initialSession;
}

class _LibraryCarouselFolderTarget extends ContentViewerTarget {
  const _LibraryCarouselFolderTarget({
    required this.projectId,
    required this.folder,
    required this.items,
    this.initialIndex = 0,
    this.onViewRawFiles,
  });

  final String projectId;
  final VaultFolder folder;
  final List<VaultItem> items;
  final int initialIndex;
  final VoidCallback? onViewRawFiles;
}

class _VideoJobTarget extends ContentViewerTarget {
  const _VideoJobTarget({
    required this.projectId,
    required this.jobId,
    this.initialJob,
  });

  final String projectId;
  final String jobId;
  final VideoRenderJob? initialJob;
}

class _VaultItemTarget extends ContentViewerTarget {
  const _VaultItemTarget({
    required this.projectId,
    required this.item,
    this.onEditInStudio,
    this.onShare,
    this.onRename,
    this.onDelete,
    this.onEditNote,
  });

  final String projectId;
  final VaultItem item;
  final VoidCallback? onEditInStudio;
  final VoidCallback? onShare;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final VoidCallback? onEditNote;
}

class _PostTarget extends ContentViewerTarget {
  const _PostTarget({
    required this.projectId,
    required this.post,
    this.onDelete,
  });

  final String projectId;
  final SocialPost post;
  final VoidCallback? onDelete;
}

class _SharedTaskTarget extends ContentViewerTarget {
  const _SharedTaskTarget({
    required this.projectId,
    required this.task,
  });

  final String projectId;
  final ActiveTaskItem task;
}

/// Opens the unified [ContentViewerSheet] modal bottom sheet for any content type or in-progress job.
Future<void> showContentViewerSheet(
  BuildContext context, {
  required ContentViewerTarget target,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.90,
      child: ContentViewerSheet(target: target),
    ),
  );
}

/// Unified bottom sheet viewer for Carousels (swipeable PageView), Videos (timeline scrubber),
/// Images (pinch-zoom), Text/Notes, and In-Progress cloud jobs.
class ContentViewerSheet extends ConsumerStatefulWidget {
  const ContentViewerSheet({
    super.key,
    required this.target,
    @visibleForTesting this.videoControllerOverride,
    @visibleForTesting this.videoSurfaceBuilder,
  });

  final ContentViewerTarget target;
  @visibleForTesting
  final VideoPlayerController? videoControllerOverride;
  @visibleForTesting
  final Widget Function(BuildContext context, VideoPlayerController controller)? videoSurfaceBuilder;

  @override
  ConsumerState<ContentViewerSheet> createState() => _ContentViewerSheetState();
}

class _ContentViewerSheetState extends ConsumerState<ContentViewerSheet> {
  late final PageController _pageCtl;
  int _slideIndex = 0;
  CarouselRenderSessionV2? _fetchedSession;
  bool _loadingSession = false;
  int? _regeneratingSlide;
  bool _retryingCarousel = false;

  VideoPlayerController? _videoCtl;
  String? _activeVideoKey;
  bool _videoLoading = false;
  bool _muted = false;
  String? _videoError;

  Timer? _jobPollTimer;

  @override
  void initState() {
    super.initState();
    final initIdx = switch (widget.target) {
      _LibraryCarouselFolderTarget t => t.initialIndex.clamp(0, (t.items.length - 1).clamp(0, 999)),
      _ => 0,
    };
    _slideIndex = initIdx;
    _pageCtl = PageController(initialPage: initIdx);
    _bootstrapTarget();
  }

  @override
  void dispose() {
    _jobPollTimer?.cancel();
    _pageCtl.dispose();
    if (widget.videoControllerOverride == null) {
      _videoCtl?.dispose();
    }
    super.dispose();
  }

  void _bootstrapTarget() {
    switch (widget.target) {
      case _CarouselSessionTarget t:
        _fetchedSession = t.initialSession;
        Future.microtask(() => _syncOrFetchCarouselSession(t));
      case _VideoJobTarget t:
        _jobPollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
          if (mounted) ref.invalidate(videoRenderJobsProvider);
        });
        if (t.initialJob != null) {
          _maybeInitVideoForJob(t.initialJob!);
        }
      case _VaultItemTarget t:
        if (t.item.type == VaultItemType.video || t.item.type == VaultItemType.audio) {
          final src = t.item.preferredPlaybackUrl ?? t.item.localPath ?? '';
          _initVideo(networkOrFile: src, localPath: t.item.localPath);
        }
      case _PostTarget t:
        if (_isPostVideo(t.post)) {
          final url = t.post.finalVideoUrl ?? t.post.mediaUrls.firstOrNull ?? '';
          _initVideo(networkOrFile: url);
        }
      case _LibraryCarouselFolderTarget _:
      case _SharedTaskTarget _:
        break;
    }
  }

  Future<void> _syncOrFetchCarouselSession(_CarouselSessionTarget t) async {
    final existing = ref.read(carouselJobsProvider)[t.sessionId]?.session;
    if (existing != null) {
      if (mounted) setState(() => _fetchedSession = existing);
      if (!existing.isFinished) {
        ref.read(carouselJobsProvider.notifier).trackSession(
              projectId: t.projectId,
              title: t.title ?? (existing.topicOrPrompt.isNotEmpty ? existing.topicOrPrompt : 'Carousel'),
              session: existing,
            );
      }
      return;
    }
    if (t.initialSession != null && !t.initialSession!.isFinished) {
      ref.read(carouselJobsProvider.notifier).trackSession(
            projectId: t.projectId,
            title: t.title ?? (t.initialSession!.topicOrPrompt.isNotEmpty ? t.initialSession!.topicOrPrompt : 'Carousel'),
            session: t.initialSession!,
          );
    }
    if (t.initialSession == null) {
      if (mounted) setState(() => _loadingSession = true);
      try {
        final s = await CarouselV2Api.getRenderSession(
          ref,
          projectId: t.projectId,
          sessionId: t.sessionId,
        );
        if (!mounted) return;
        ref.read(carouselJobsProvider.notifier).trackSession(
              projectId: t.projectId,
              title: t.title ?? (s.topicOrPrompt.isNotEmpty ? s.topicOrPrompt : 'Carousel'),
              session: s,
            );
        setState(() {
          _fetchedSession = s;
          _loadingSession = false;
        });
      } catch (_) {
        if (mounted) setState(() => _loadingSession = false);
      }
    }
  }

  bool _isPostVideo(SocialPost post) {
    final mt = (post.mediaType ?? '').toLowerCase();
    if (mt == 'video' || mt == 'reel') return true;
    if (post.finalVideoUrl != null && post.finalVideoUrl!.isNotEmpty) return true;
    final first = post.mediaUrls.firstOrNull?.toLowerCase() ?? '';
    return first.endsWith('.mp4') || first.endsWith('.mov') || first.endsWith('.m3u8');
  }

  void _maybeInitVideoForJob(VideoRenderJob job) {
    if (!job.isCompleted) return;
    final url = (job.outputVideoUrl != null && job.outputVideoUrl!.isNotEmpty)
        ? job.outputVideoUrl!
        : '${AppConfig.apiBaseUrl}/api/v1/video-agent/jobs/${job.id}/media';
    final key = '|$url';
    if (_activeVideoKey == key) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _initVideo(networkOrFile: url);
    });
  }

  Future<void> _initVideo({required String networkOrFile, String? localPath}) async {
    if (widget.videoControllerOverride != null) {
      _videoCtl = widget.videoControllerOverride;
      return;
    }
    final key = '${localPath ?? ''}|$networkOrFile';
    if (_activeVideoKey == key && _videoCtl != null) return;
    _activeVideoKey = key;
    setState(() {
      _videoLoading = true;
      _videoError = null;
    });
    final prev = _videoCtl;
    _videoCtl = null;
    unawaited(prev?.dispose());
    try {
      VideoPlayerController ctl;
      if (!kIsWeb && localPath != null && localPath.isNotEmpty && File(localPath).existsSync()) {
        ctl = VideoPlayerController.file(File(localPath));
      } else if (networkOrFile.isNotEmpty) {
        ctl = VideoPlayerController.networkUrl(Uri.parse(networkOrFile));
      } else {
        setState(() {
          _videoError = 'Media stream URL not ready yet.';
          _videoLoading = false;
        });
        return;
      }
      _videoCtl = ctl;
      await ctl.initialize();
      await ctl.setLooping(true);
      await ctl.play();
      if (mounted) setState(() => _videoLoading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _videoError = 'Preview unavailable: $e';
          _videoLoading = false;
        });
      }
    }
  }

  String _formatDuration(Duration d) {
    final totalSecs = d.inSeconds.clamp(0, 86400);
    final m = (totalSecs ~/ 60).toString().padLeft(2, '0');
    final s = (totalSecs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _seekBy(int deltaSeconds) {
    final ctl = _videoCtl;
    if (ctl == null || !ctl.value.isInitialized) return;
    final durMs = ctl.value.duration.inMilliseconds;
    final targetMs = (ctl.value.position.inMilliseconds + deltaSeconds * 1000).clamp(0, durMs > 0 ? durMs : 0);
    ctl.seekTo(Duration(milliseconds: targetMs));
  }

  void _toggleMute() {
    final ctl = _videoCtl;
    if (ctl == null) return;
    setState(() => _muted = !_muted);
    ctl.setVolume(_muted ? 0.0 : 1.0);
  }

  Future<void> _regenerateCarouselSlide(CarouselRenderSessionV2 session, String projectId, int idx) async {
    final ctl = TextEditingController();
    final instruction = await showDialog<String>(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        title: Text('Redo Slide ${idx + 1}'),
        content: TextField(
          controller: ctl,
          maxLines: 3,
          autofocus: true,
          decoration: fieldDecoration(
            'What should change?',
            hint: 'e.g. Shorter punchy headline, high contrast background photo',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dCtx).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(dCtx).pop(ctl.text.trim()), child: const Text('Redesign')),
        ],
      ),
    );
    if (instruction == null || instruction.isEmpty || !mounted) return;
    setState(() => _regeneratingSlide = idx);
    try {
      final next = await CarouselV2Api.regenerateSlide(
        ref,
        projectId: projectId,
        sessionId: session.id,
        index: idx,
        instruction: instruction,
      );
      if (!mounted) return;
      ref.read(carouselJobsProvider.notifier).trackSession(
            projectId: projectId,
            title: next.topicOrPrompt.isNotEmpty ? next.topicOrPrompt : 'Carousel',
            session: next,
            pieceId: next.pieceId,
            postId: next.postId,
          );
      setState(() {
        _fetchedSession = next;
        _regeneratingSlide = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _regeneratingSlide = null);
        showError(context, e);
      }
    }
  }

  Future<void> _retryCarouselSession(CarouselRenderSessionV2 s, String projectId) async {
    if (_retryingCarousel) return;
    setState(() => _retryingCarousel = true);
    try {
      final next = await CarouselV2Api.startRenderSession(
        ref,
        projectId: projectId,
        topicOrPrompt: s.topicOrPrompt.isNotEmpty ? s.topicOrPrompt : 'High-retention creator carousel',
        templateId: s.templateId,
        format: s.format,
        slideCount: s.slideCount,
        pieceId: s.pieceId,
        postId: s.postId,
      );
      if (!mounted) return;
      ref.read(carouselJobsProvider.notifier).trackSession(
            projectId: projectId,
            title: next.topicOrPrompt.isNotEmpty ? next.topicOrPrompt : 'Carousel',
            session: next,
            pieceId: next.pieceId,
            postId: next.postId,
          );
      setState(() {
        _fetchedSession = next;
        _retryingCarousel = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _retryingCarousel = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final header = _resolveHeader();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        const Center(child: AppSheetGrabHandle()),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(header.icon, size: 16, color: AppTheme.primary),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      header.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                    ),
                    if (header.subtitle.isNotEmpty)
                      Text(
                        header.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: AppTheme.border),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  ({IconData icon, String title, String subtitle}) _resolveHeader() {
    switch (widget.target) {
      case _CarouselSessionTarget t:
        final s = ref.watch(carouselJobsProvider)[t.sessionId]?.session ?? _fetchedSession ?? t.initialSession;
        final label = t.title?.trim().isNotEmpty == true
            ? t.title!.trim()
            : (s?.topicOrPrompt.trim().isNotEmpty == true ? s!.topicOrPrompt.trim() : 'Carousel');
        final sub = s == null
            ? 'Loading session…'
            : s.isCompleted
                ? 'Carousel · ${s.slideUrls.length} slides'
                : s.isFailed
                    ? 'Carousel failed'
                    : 'Generating Carousel · ${s.progressPercent}%';
        return (icon: Icons.view_carousel_rounded, title: label, subtitle: sub);
      case _LibraryCarouselFolderTarget t:
        final imageCount = t.items.where((i) => i.type == VaultItemType.image).length;
        return (
          icon: Icons.view_carousel_rounded,
          title: t.folder.name,
          subtitle: 'Carousel Deck · $imageCount slides',
        );
      case _VideoJobTarget t:
        final jobs = ref.watch(optimisticVideoRenderJobsProvider).valueOrNull ?? const <VideoRenderJob>[];
        final j = jobs.where((e) => e.id == t.jobId).firstOrNull ?? t.initialJob;
        final label = (j?.socialTitle?.trim().isNotEmpty == true ? j!.socialTitle! : j?.prompt) ?? '2D Studio Video';
        final sub = j == null
            ? 'Loading render…'
            : j.isCompleted
                ? '2D Video · Ready'
                : j.isFailed
                    ? 'Render failed'
                    : 'Rendering Video · ${j.progressPercent}%';
        return (icon: Icons.movie_creation_rounded, title: label, subtitle: sub);
      case _VaultItemTarget t:
        return (
          icon: switch (t.item.type) {
            VaultItemType.video => Icons.videocam_rounded,
            VaultItemType.audio => Icons.audiotrack_rounded,
            VaultItemType.image => Icons.image_rounded,
            VaultItemType.document => Icons.description_rounded,
            VaultItemType.note => Icons.notes_rounded,
          },
          title: t.item.name,
          subtitle: 'Library · ${t.item.formatBadgeLabel}',
        );
      case _PostTarget t:
        return (
          icon: (t.post.mediaType == 'carousel' || t.post.mediaUrls.length > 1)
              ? Icons.view_carousel_rounded
              : _isPostVideo(t.post)
                  ? Icons.videocam_rounded
                  : Icons.article_rounded,
          title: t.post.displayTitle,
          subtitle: t.post.status.label,
        );
      case _SharedTaskTarget t:
        return (
          icon: t.task.icon,
          title: t.task.title,
          subtitle: t.task.stage,
        );
    }
  }

  Widget _buildBody(BuildContext context) {
    switch (widget.target) {
      case _CarouselSessionTarget t:
        final tracked = ref.watch(carouselJobsProvider)[t.sessionId]?.session;
        final s = tracked ?? _fetchedSession ?? t.initialSession;
        if (_loadingSession && s == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (s == null) {
          return EmptyView(
            icon: Icons.view_carousel_rounded,
            title: 'Carousel not found',
            actionLabel: 'Reload',
            onAction: () => _syncOrFetchCarouselSession(t),
          );
        }
        if (!s.isFinished) {
          return _buildInProgressView(
            context,
            title: t.title ?? (s.topicOrPrompt.isNotEmpty ? s.topicOrPrompt : 'Designing Carousel'),
            stage: s.progressMessage.isNotEmpty ? s.progressMessage : 'Coding slides & visuals…',
            progress: s.progressPercent,
            badge: '${s.slideCount} slides · ${s.format == 'square' ? '1:1' : '4:5'} · ${s.provider}',
          );
        }
        if (s.isFailed) {
          return _buildFailureView(
            context,
            title: 'Carousel generation stopped',
            error: s.errorMessage ?? 'Please try again.',
            retryLabel: _retryingCarousel ? 'Starting…' : 'Retry Carousel',
            onRetry: _retryingCarousel ? null : () => _retryCarouselSession(s, t.projectId),
          );
        }
        return _buildCarouselDeckView(
          context,
          projectId: t.projectId,
          title: t.title ?? (s.topicOrPrompt.isNotEmpty ? s.topicOrPrompt : 'Carousel Post'),
          slideUrls: s.slideUrls,
          pdfUrl: s.pdfUrl,
          libraryFolderId: s.libraryFolderId,
          onRegenerateSlide: (idx) => _regenerateCarouselSlide(s, t.projectId, idx),
        );

      case _LibraryCarouselFolderTarget t:
        final slideItems = t.items.where((i) => i.type == VaultItemType.image).toList()
          ..sort((a, b) => a.name.compareTo(b.name));
        final pdfItem = t.items.where((i) => i.type == VaultItemType.document).firstOrNull;
        final slides = [
          for (final it in slideItems)
            (url: it.r2Url ?? it.thumbnailUrl ?? '', localPath: it.localPath, label: it.name),
        ];
        final cloudUrls = slides.map((s) => s.url).where((u) => u.isNotEmpty).toList();
        return _buildCarouselDeckView(
          context,
          projectId: t.projectId,
          title: t.folder.name,
          slideUrls: cloudUrls,
          localSlides: slides,
          pdfUrl: pdfItem?.r2Url,
          libraryFolderId: t.folder.id,
          onViewRawFiles: t.onViewRawFiles,
        );

      case _VideoJobTarget t:
        final jobs = ref.watch(optimisticVideoRenderJobsProvider).valueOrNull ?? const <VideoRenderJob>[];
        final j = jobs.where((e) => e.id == t.jobId).firstOrNull ?? t.initialJob;
        if (j == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (j.isActive) {
          return _buildInProgressView(
            context,
            title: j.socialTitle?.trim().isNotEmpty == true ? j.socialTitle! : j.prompt,
            stage: j.progressMessage?.isNotEmpty == true ? j.progressMessage! : 'Rendering 2D animation frames…',
            progress: j.progressPercent,
            badge: 'AI 2D Studio · ${j.provider.name}',
          );
        }
        if (j.isFailed) {
          return _buildFailureView(
            context,
            title: '2D Video render failed',
            error: j.errorMessage ?? 'Open Studio Player for full details and retry.',
            retryLabel: 'Open Studio Player',
            onRetry: () {
              Navigator.of(context).pop();
              Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute<void>(builder: (_) => VideoRenderPlayerScreen(job: j)),
              );
            },
          );
        }
        _maybeInitVideoForJob(j);
        return _buildVideoViewerBody(
          context,
          projectId: t.projectId,
          title: j.socialTitle?.trim().isNotEmpty == true ? j.socialTitle! : j.prompt,
          caption: j.socialCaption ?? '',
          postMediaUrls: j.outputVideoUrl != null ? [j.outputVideoUrl!] : const [],
          onOpenStudioPlayer: () {
            Navigator.of(context).pop();
            Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(builder: (_) => VideoRenderPlayerScreen(job: j)),
            );
          },
        );

      case _VaultItemTarget t:
        final it = t.item;
        if (it.type == VaultItemType.video || it.type == VaultItemType.audio) {
          return _buildVideoViewerBody(
            context,
            projectId: t.projectId,
            title: it.name,
            caption: '',
            isAudio: it.type == VaultItemType.audio,
            postMediaUrls: (it.r2Url != null && it.r2Url!.isNotEmpty) ? [it.r2Url!] : const [],
            onEditInStudio: t.onEditInStudio,
            onShare: t.onShare,
            onRename: t.onRename,
            onDelete: t.onDelete,
          );
        }
        if (it.type == VaultItemType.image) {
          final imgUrl = it.thumbnailUrl ?? it.r2Url;
          final local = it.localPath ?? '';
          final hasLocal = !kIsWeb && local.isNotEmpty && File(local).existsSync();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: 180,
                    maxHeight: MediaQuery.of(context).size.height * 0.50,
                  ),
                  child: InteractiveViewer(
                    key: const Key('contentViewer.imageViewer'),
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: hasLocal
                        ? Image.file(File(local), fit: BoxFit.contain)
                        : imgUrl != null && imgUrl.isNotEmpty
                            ? Image.network(imgUrl, fit: BoxFit.contain)
                            : const SizedBox(height: 180, child: Center(child: Icon(Icons.image_outlined, size: 42))),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text('Pinch to zoom & pan', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
              const SizedBox(height: 12),
              _buildVaultActionRow(t),
            ],
          );
        }
        final textBody = it.noteContent ?? it.mediaMetadata?['description']?.toString() ?? '';
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          children: [
            if (textBody.trim().isNotEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: SelectableText(textBody, style: const TextStyle(fontSize: 13.5, height: 1.45)),
              )
            else if (it.r2Url != null && it.r2Url!.isNotEmpty)
              FilledButton.tonalIcon(
                onPressed: () => launchUrl(Uri.parse(it.r2Url!), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new_rounded, size: 17),
                label: const Text('Open Document'),
              )
            else
              const Text('No text content preview available.'),
            const SizedBox(height: 12),
            _buildVaultActionRow(t, copyText: textBody),
          ],
        );

      case _PostTarget t:
        return _buildPostViewerBody(context, t.post, t.projectId, onDelete: t.onDelete);

      case _SharedTaskTarget t:
        final live = ref.watch(activeTasksProvider).where((e) => e.id == t.task.id).firstOrNull ?? t.task;
        if (live.status == ActiveTaskStatus.running) {
          return _buildInProgressView(
            context,
            title: live.title,
            stage: live.stage,
            progress: live.progress,
            badge: 'Background Task',
          );
        }
        if (live.status == ActiveTaskStatus.failed) {
          return _buildFailureView(
            context,
            title: live.title,
            error: live.errorMessage ?? live.stage,
            retryLabel: 'Close',
            onRetry: () => Navigator.of(context).pop(),
          );
        }
        return _buildInProgressView(
          context,
          title: live.title,
          stage: live.stage,
          progress: 100,
          badge: 'Completed',
        );
    }
  }

  Widget _buildVaultActionRow(_VaultItemTarget t, {String copyText = ''}) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (copyText.trim().isNotEmpty)
          OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: copyText));
              showInfo(context, 'Copied to clipboard');
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy'),
          ),
        if (t.onEditInStudio != null)
          FilledButton.tonalIcon(
            onPressed: () {
              Navigator.of(context).pop();
              t.onEditInStudio?.call();
            },
            icon: const Icon(Icons.movie_creation_rounded, size: 16),
            label: const Text('Edit in Studio'),
          ),
        if (t.onEditNote != null)
          FilledButton.tonalIcon(
            onPressed: () {
              Navigator.of(context).pop();
              t.onEditNote?.call();
            },
            icon: const Icon(Icons.edit_rounded, size: 16),
            label: const Text('Edit'),
          ),
        if (t.onShare != null)
          FilledButton.tonalIcon(
            onPressed: () {
              Navigator.of(context).pop();
              t.onShare?.call();
            },
            icon: const Icon(Icons.ios_share_rounded, size: 16),
            label: const Text('Share'),
          ),
        if (t.onRename != null)
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              t.onRename?.call();
            },
            icon: const Icon(Icons.drive_file_rename_outline_rounded, size: 16),
            label: const Text('Rename'),
          ),
        if (t.onDelete != null)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: AppTheme.error),
            onPressed: () {
              Navigator.of(context).pop();
              t.onDelete?.call();
            },
            icon: const Icon(Icons.delete_outline_rounded, size: 16),
            label: const Text('Delete'),
          ),
      ],
    );
  }

  Widget _buildInProgressView(
    BuildContext context, {
    required String title,
    required String stage,
    required int progress,
    required String badge,
  }) {
    final pct = progress.clamp(4, 100);
    return ListView(
      key: const Key('contentViewer.inProgressView'),
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.primary),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '$pct%',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(stage, style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: pct / 100.0,
                  minHeight: 6,
                  backgroundColor: AppTheme.border,
                  color: AppTheme.primary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Running on Trimqa cloud worker — your result will load right here automatically and save to Content & Library.',
                style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFailureView(
    BuildContext context, {
    required String title,
    required String error,
    required String retryLabel,
    required VoidCallback? onRetry,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.error.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.error.withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.error)),
              const SizedBox(height: 6),
              Text(errorText(error), style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(retryLabel),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCarouselDeckView(
    BuildContext context, {
    required String projectId,
    required String title,
    required List<String> slideUrls,
    List<({String url, String? localPath, String label})>? localSlides,
    String? pdfUrl,
    String? libraryFolderId,
    Future<void> Function(int index)? onRegenerateSlide,
    VoidCallback? onViewRawFiles,
  }) {
    final total = (localSlides != null && localSlides.isNotEmpty) ? localSlides.length : slideUrls.length;
    if (total == 0) {
      return const EmptyView(icon: Icons.view_carousel_rounded, title: 'No slides available yet.');
    }
    final activeIdx = _slideIndex.clamp(0, total - 1);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
      children: [
        SizedBox(
          height: (MediaQuery.of(context).size.height * 0.48).clamp(280.0, 460.0),
          child: Stack(
            children: [
              PageView.builder(
                key: const Key('contentViewer.carouselPageView'),
                controller: _pageCtl,
                itemCount: total,
                onPageChanged: (i) => setState(() => _slideIndex = i),
                itemBuilder: (_, i) {
                  final localPath = localSlides != null ? localSlides[i].localPath : null;
                  final url = localSlides != null ? localSlides[i].url : slideUrls[i];
                  final hasLocal = !kIsWeb && localPath != null && localPath.isNotEmpty && File(localPath).existsSync();
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: _ZoomableSlideView(
                        url: url,
                        localPath: hasLocal ? localPath : null,
                      ),
                    ),
                  );
                },
              ),
              Positioned(
                top: 10,
                right: 12,
                child: Container(
                  key: const Key('contentViewer.slideCounter'),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${activeIdx + 1} / $total',
                    style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: activeIdx > 0
                  ? () => _pageCtl.previousPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOut)
                  : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            for (var i = 0; i < total; i++)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == activeIdx ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == activeIdx ? AppTheme.primary : AppTheme.border,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: activeIdx < total - 1
                  ? () => _pageCtl.nextPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOut)
                  : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (slideUrls.isNotEmpty)
              FilledButton.icon(
                key: const Key('contentViewer.createPostBtn'),
                onPressed: () {
                  final router = GoRouter.maybeOf(context);
                  Navigator.of(context).pop();
                  router?.push(
                    '/posts/new?projectId=$projectId',
                    extra: {
                      'title': title,
                      'mediaType': 'carousel',
                      'mediaUrls': slideUrls,
                    },
                  );
                },
                icon: const Icon(Icons.send_rounded, size: 17),
                label: const Text('Create Post'),
              ),
            if (onRegenerateSlide != null)
              FilledButton.tonalIcon(
                key: const Key('contentViewer.redoSlideBtn'),
                onPressed: _regeneratingSlide != null ? null : () => onRegenerateSlide(activeIdx),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(_regeneratingSlide == activeIdx ? 'Redoing…' : 'Redo Slide ${activeIdx + 1}'),
              ),
            if (pdfUrl != null && pdfUrl.isNotEmpty)
              OutlinedButton.icon(
                key: const Key('contentViewer.openPdfBtn'),
                onPressed: () => launchUrl(Uri.parse(pdfUrl), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                label: const Text('PDF Deck'),
              ),
            if (onViewRawFiles != null)
              OutlinedButton.icon(
                key: const Key('contentViewer.rawFilesBtn'),
                onPressed: () {
                  Navigator.of(context).pop();
                  onViewRawFiles();
                },
                icon: const Icon(Icons.folder_open_rounded, size: 17),
                label: const Text('Folder Files'),
              )
            else if (libraryFolderId != null && libraryFolderId.isNotEmpty)
              OutlinedButton.icon(
                key: const Key('contentViewer.openLibraryBtn'),
                onPressed: () {
                  final router = GoRouter.maybeOf(context);
                  ref.invalidate(vaultFoldersProvider);
                  ref.invalidate(vaultItemsProvider);
                  Navigator.of(context).pop();
                  navigateToLibraryFolder(context, ref, folderId: libraryFolderId, router: router);
                },
                icon: const Icon(Icons.folder_open_rounded, size: 17),
                label: const Text('Open Folder'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildVideoViewerBody(
    BuildContext context, {
    required String projectId,
    required String title,
    required String caption,
    bool isAudio = false,
    List<String> postMediaUrls = const [],
    VoidCallback? onOpenStudioPlayer,
    VoidCallback? onEditInStudio,
    VoidCallback? onShare,
    VoidCallback? onRename,
    VoidCallback? onDelete,
    VoidCallback? onOpenPostDetail,
  }) {
    final ctl = _videoCtl;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
      children: [
        if (_videoError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Text(_videoError!, textAlign: TextAlign.center, style: TextStyle(color: AppTheme.error)),
          )
        else if (_videoLoading || ctl == null || !ctl.value.isInitialized)
          const SizedBox(
            height: 200,
            child: Center(child: CircularProgressIndicator()),
          )
        else ...[
          if (!isAudio)
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: (MediaQuery.of(context).size.height * 0.48).clamp(220.0, 420.0)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(
                    aspectRatio: ctl.value.aspectRatio > 0
                        ? ctl.value.aspectRatio
                        : (ctl.value.size.width > 0 && ctl.value.size.height > 0
                            ? ctl.value.size.width / ctl.value.size.height
                            : 9 / 16),
                    child: GestureDetector(
                      onTap: () {
                        if (ctl.value.isPlaying) {
                          ctl.pause();
                        } else {
                          ctl.play();
                        }
                      },
                      child: widget.videoSurfaceBuilder != null
                          ? widget.videoSurfaceBuilder!(context, ctl)
                          : VideoPlayer(ctl),
                    ),
                  ),
                ),
              ),
            )
          else
            Container(
              height: 110,
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border),
              ),
              child: Center(
                child: Icon(Icons.graphic_eq_rounded, size: 44, color: AppTheme.primary),
              ),
            ),
          const SizedBox(height: 8),
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: ctl,
            builder: (context, value, _) {
              final totalMs = value.duration.inMilliseconds;
              final maxMs = totalMs > 0 ? totalMs.toDouble() : 1.0;
              final posMs = value.position.inMilliseconds.toDouble().clamp(0.0, maxMs);
              return Container(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text(
                          _formatDuration(value.position),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                            ),
                            child: Slider(
                              key: const Key('contentViewer.timelineSlider'),
                              min: 0.0,
                              max: maxMs,
                              value: posMs,
                              activeColor: AppTheme.primary,
                              inactiveColor: AppTheme.border,
                              onChanged: totalMs <= 0
                                  ? null
                                  : (v) => ctl.seekTo(Duration(milliseconds: v.round())),
                            ),
                          ),
                        ),
                        Text(
                          _formatDuration(value.duration),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                          key: const Key('contentViewer.rewind'),
                          tooltip: 'Back 5s',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _seekBy(-5),
                          icon: const Icon(Icons.replay_5_rounded, size: 22),
                        ),
                        IconButton.filledTonal(
                          key: const Key('contentViewer.playPause'),
                          tooltip: value.isPlaying ? 'Pause' : 'Play',
                          onPressed: () {
                            if (value.isPlaying) {
                              ctl.pause();
                            } else {
                              ctl.play();
                            }
                          },
                          icon: Icon(
                            value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            size: 24,
                          ),
                        ),
                        IconButton(
                          key: const Key('contentViewer.forward'),
                          tooltip: 'Forward 5s',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _seekBy(5),
                          icon: const Icon(Icons.forward_5_rounded, size: 22),
                        ),
                        IconButton(
                          key: const Key('contentViewer.mute'),
                          tooltip: _muted ? 'Unmute' : 'Mute',
                          visualDensity: VisualDensity.compact,
                          onPressed: _toggleMute,
                          icon: Icon(
                            _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                            size: 20,
                            color: _muted ? AppTheme.textMuted : AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ],
        if (caption.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.border),
            ),
            child: SelectableText(caption, style: const TextStyle(fontSize: 12.5, height: 1.4)),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (onOpenPostDetail != null)
              FilledButton.icon(
                onPressed: onOpenPostDetail,
                icon: const Icon(Icons.open_in_new_rounded, size: 17),
                label: const Text('Open Post & Publish'),
              )
            else if (postMediaUrls.isNotEmpty && !isAudio)
              FilledButton.icon(
                onPressed: () {
                  final router = GoRouter.maybeOf(context);
                  Navigator.of(context).pop();
                  router?.push(
                    '/posts/new?projectId=$projectId',
                    extra: {
                      'title': title,
                      'content': caption,
                      'mediaType': 'video',
                      'mediaUrls': postMediaUrls,
                    },
                  );
                },
                icon: const Icon(Icons.send_rounded, size: 17),
                label: const Text('Create Post'),
              ),
            if (onOpenStudioPlayer != null)
              FilledButton.tonalIcon(
                onPressed: onOpenStudioPlayer,
                icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                label: const Text('Revise in Studio'),
              ),
            if (onEditInStudio != null)
              FilledButton.tonalIcon(
                onPressed: () {
                  Navigator.of(context).pop();
                  onEditInStudio();
                },
                icon: const Icon(Icons.movie_creation_rounded, size: 17),
                label: const Text('Edit in Studio'),
              ),
            if (onShare != null)
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  onShare();
                },
                icon: const Icon(Icons.ios_share_rounded, size: 17),
                label: const Text('Share'),
              ),
            if (onRename != null)
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  onRename();
                },
                icon: const Icon(Icons.drive_file_rename_outline_rounded, size: 17),
                label: const Text('Rename'),
              ),
            if (onDelete != null)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: AppTheme.error),
                onPressed: () {
                  Navigator.of(context).pop();
                  onDelete();
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 17),
                label: const Text('Delete'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPostViewerBody(
    BuildContext context,
    SocialPost post,
    String projectId, {
    VoidCallback? onDelete,
  }) {
    void openFull() {
      final router = GoRouter.maybeOf(context);
      Navigator.of(context).pop();
      router?.push('/posts/${post.id}');
    }

    if (post.mediaType == 'carousel' || post.mediaUrls.length > 1) {
      return _buildCarouselDeckView(
        context,
        projectId: projectId,
        title: post.displayTitle,
        slideUrls: post.mediaUrls,
      );
    }
    if (_isPostVideo(post)) {
      return _buildVideoViewerBody(
        context,
        projectId: projectId,
        title: post.displayTitle,
        caption: SocialPost.sanitizeCaptionDisplay(post.content),
        onOpenPostDetail: openFull,
        onDelete: onDelete,
      );
    }

    final cleanCaption = SocialPost.sanitizeCaptionDisplay(post.content);
    final singleImg = post.mediaUrls.firstOrNull ?? post.thumbnailUrl;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      children: [
        if (post.platforms.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            children: [
              for (final p in post.platforms)
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: PlatformBrandIcon(platform: p, size: 14),
                  label: Text(p.label, style: const TextStyle(fontSize: 11.5)),
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (singleImg != null && singleImg.isNotEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: InteractiveViewer(
                minScale: 1.0,
                maxScale: 3.5,
                child: Image.network(singleImg, fit: BoxFit.contain),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (post.hook != null && post.hook!.trim().isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.border),
            ),
            child: Text(post.hook!, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 8),
        ],
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.border),
          ),
          child: SelectableText(
            cleanCaption.isNotEmpty ? cleanCaption : post.displayTitle,
            style: const TextStyle(fontSize: 13.5, height: 1.45),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('contentViewer.openPostBtn'),
              onPressed: openFull,
              icon: const Icon(Icons.open_in_new_rounded, size: 17),
              label: const Text('Open Post & Publish'),
            ),
            if (cleanCaption.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: cleanCaption));
                  showInfo(context, 'Copy copied');
                },
                icon: const Icon(Icons.copy_rounded, size: 17),
                label: const Text('Copy'),
              ),
            if (onDelete != null && post.status != PostStatus.publishing)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: AppTheme.error),
                onPressed: () {
                  Navigator.of(context).pop();
                  onDelete();
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 17),
                label: const Text('Delete'),
              ),
          ],
        ),
      ],
    );
  }
}

class _ZoomableSlideView extends StatefulWidget {
  const _ZoomableSlideView({required this.url, this.localPath});

  final String url;
  final String? localPath;

  @override
  State<_ZoomableSlideView> createState() => _ZoomableSlideViewState();
}

class _ZoomableSlideViewState extends State<_ZoomableSlideView> {
  final TransformationController _tx = TransformationController();
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _tx.addListener(_onTransformChanged);
  }

  void _onTransformChanged() {
    final zoomed = _tx.value.getMaxScaleOnAxis() > 1.04;
    if (zoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = zoomed);
    }
  }

  @override
  void dispose() {
    _tx.removeListener(_onTransformChanged);
    _tx.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = widget.localPath != null
        ? Image.file(File(widget.localPath!), fit: BoxFit.contain)
        : Image.network(
            widget.url,
            fit: BoxFit.contain,
            loadingBuilder: (_, child, p) => p == null
                ? child
                : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_rounded, size: 36)),
          );
    return InteractiveViewer(
      transformationController: _tx,
      panEnabled: _isZoomed,
      minScale: 1.0,
      maxScale: 3.5,
      child: img,
    );
  }
}
