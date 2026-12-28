import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../data/models/social_post.dart';
import '../shared_content/carousel_jobs_provider.dart';
import '../shared_content/carousel_v2_models.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../posts/post_providers.dart';

enum ContentFilter {
  all('All'),
  inProgress('In Progress'),
  draft('Draft'),
  scheduled('Scheduled'),
  published('Published'),
  failed('Failed');

  const ContentFilter(this.label);
  final String label;
}

enum UnifiedContentKind {
  post,
  carouselSession,
  videoJob,
  sharedTask,
}

class UnifiedContentItem {
  const UnifiedContentItem._({
    required this.id,
    required this.kind,
    required this.sortDate,
    this.post,
    this.carouselSession,
    this.videoJob,
    this.sharedTask,
  });

  factory UnifiedContentItem.fromPost(SocialPost p) => UnifiedContentItem._(
        id: 'post:${p.id}',
        kind: UnifiedContentKind.post,
        sortDate: p.updatedAt ?? p.scheduledFor ?? p.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
        post: p,
      );

  factory UnifiedContentItem.fromCarousel(CarouselRenderSessionV2 s) => UnifiedContentItem._(
        id: 'carousel:${s.id}',
        kind: UnifiedContentKind.carouselSession,
        sortDate: s.updatedAt ?? s.createdAt ?? DateTime.now(),
        carouselSession: s,
      );

  factory UnifiedContentItem.fromVideo(VideoRenderJob j) => UnifiedContentItem._(
        id: 'video:${j.id}',
        kind: UnifiedContentKind.videoJob,
        sortDate: j.updatedAt ?? j.completedAt ?? j.startedAt ?? j.queuedAt ?? DateTime.now(),
        videoJob: j,
      );

  factory UnifiedContentItem.fromSharedTask(ActiveTaskItem t) => UnifiedContentItem._(
        id: 'task:${t.id}',
        kind: UnifiedContentKind.sharedTask,
        sortDate: t.updatedAt,
        sharedTask: t,
      );

  final String id;
  final UnifiedContentKind kind;
  final DateTime sortDate;
  final SocialPost? post;
  final CarouselRenderSessionV2? carouselSession;
  final VideoRenderJob? videoJob;
  final ActiveTaskItem? sharedTask;

  bool get isInProgress {
    switch (kind) {
      case UnifiedContentKind.post:
        final s = post!.status;
        return s == PostStatus.inEditing ||
            s == PostStatus.inReview ||
            s == PostStatus.pendingReview ||
            s == PostStatus.publishing;
      case UnifiedContentKind.carouselSession:
        return !carouselSession!.isFinished;
      case UnifiedContentKind.videoJob:
        return videoJob!.isActive;
      case UnifiedContentKind.sharedTask:
        return sharedTask!.status == ActiveTaskStatus.running;
    }
  }

  bool get isDraft {
    switch (kind) {
      case UnifiedContentKind.post:
        final s = post!.status;
        return s == PostStatus.draft || s == PostStatus.ready || s == PostStatus.approved || s == PostStatus.unknown;
      case UnifiedContentKind.carouselSession:
        return carouselSession!.isCompleted;
      case UnifiedContentKind.videoJob:
        return videoJob!.isCompleted;
      case UnifiedContentKind.sharedTask:
        return sharedTask!.status == ActiveTaskStatus.completed;
    }
  }

  bool get isScheduled => kind == UnifiedContentKind.post && post!.status == PostStatus.scheduled;

  bool get isPublished => kind == UnifiedContentKind.post && post!.status == PostStatus.published;

  bool get isFailed {
    switch (kind) {
      case UnifiedContentKind.post:
        return post!.status == PostStatus.failed || post!.status == PostStatus.partiallyPublished;
      case UnifiedContentKind.carouselSession:
        return carouselSession!.isFailed;
      case UnifiedContentKind.videoJob:
        return videoJob!.isFailed || videoJob!.isCancelled;
      case UnifiedContentKind.sharedTask:
        return sharedTask!.status == ActiveTaskStatus.failed;
    }
  }

  bool matchesFilter(ContentFilter filter) {
    return switch (filter) {
      ContentFilter.all => true,
      ContentFilter.inProgress => isInProgress,
      ContentFilter.draft => isDraft,
      ContentFilter.scheduled => isScheduled,
      ContentFilter.published => isPublished,
      ContentFilter.failed => isFailed,
    };
  }

  String get searchableText {
    switch (kind) {
      case UnifiedContentKind.post:
        return '${post!.title ?? ''} ${post!.content} ${post!.hook ?? ''}'.toLowerCase();
      case UnifiedContentKind.carouselSession:
        return '${carouselSession!.topicOrPrompt} ${carouselSession!.progressMessage} carousel'.toLowerCase();
      case UnifiedContentKind.videoJob:
        return '${videoJob!.socialTitle ?? ''} ${videoJob!.socialCaption ?? ''} ${videoJob!.prompt} video 2d'.toLowerCase();
      case UnifiedContentKind.sharedTask:
        return '${sharedTask!.title} ${sharedTask!.stage}'.toLowerCase();
    }
  }
}

final projectCarouselSessionsProvider =
    FutureProvider.autoDispose.family<List<CarouselRenderSessionV2>, String>((ref, projectId) async {
  try {
    final res = await ref.watch(apiClientProvider).get(
      '/api/v1/social-media/projects/$projectId/creative/sessions',
    );
    final raw = res['sessions'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => CarouselRenderSessionV2.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  } catch (_) {
    return const [];
  }
});

/// Combines server & optimistic [SocialPost], [CarouselRenderSessionV2], [VideoRenderJob], and active
/// shared-content tasks into a single project-scoped list for [ContentTab].
final unifiedContentFeedProvider =
    Provider.autoDispose.family<AsyncValue<List<UnifiedContentItem>>, String>((ref, projectId) {
  final postsAsync = ref.watch(projectPostsProvider(PostQuery(projectId: projectId)));
  final serverCarouselsAsync = ref.watch(projectCarouselSessionsProvider(projectId));
  final liveCarouselMap = ref.watch(carouselJobsProvider);
  final videoJobsAsync = ref.watch(optimisticVideoRenderJobsProvider);
  final activeTasks = ref.watch(activeTasksProvider);

  if (postsAsync is AsyncLoading && !postsAsync.hasValue) {
    return const AsyncLoading();
  }
  if (postsAsync is AsyncError && !postsAsync.hasValue) {
    return AsyncError(postsAsync.error!, postsAsync.stackTrace!);
  }

  final posts = postsAsync.valueOrNull ?? const <SocialPost>[];
  final linkedCarouselSessionIds = <String>{};
  final linkedPostIds = <String>{};
  final linkedVideoUrls = <String>{};

  for (final p in posts) {
    linkedPostIds.add(p.id);
    final csId = p.metadata['carouselSessionId']?.toString();
    if (csId != null && csId.isNotEmpty) linkedCarouselSessionIds.add(csId);
    final fv = p.finalVideoUrl;
    if (fv != null && fv.isNotEmpty) linkedVideoUrls.add(fv);
  }

  // Merge server carousel sessions with live tracked sessions (skip build_template sessions).
  final mergedCarousels = <String, CarouselRenderSessionV2>{};
  for (final s in serverCarouselsAsync.valueOrNull ?? const <CarouselRenderSessionV2>[]) {
    if (s.kind != 'build_template') {
      mergedCarousels[s.id] = s;
    }
  }
  for (final tracked in liveCarouselMap.values) {
    if (tracked.projectId == projectId && tracked.session.kind != 'build_template') {
      mergedCarousels[tracked.session.id] = tracked.session;
    }
  }

  final items = <UnifiedContentItem>[
    for (final p in posts) UnifiedContentItem.fromPost(p),
    for (final s in mergedCarousels.values)
      if (!linkedCarouselSessionIds.contains(s.id) &&
          (s.postId == null || !linkedPostIds.contains(s.postId)))
        UnifiedContentItem.fromCarousel(s),
    for (final j in videoJobsAsync.valueOrNull ?? const <VideoRenderJob>[])
      if ((j.projectId == null || j.projectId == projectId) &&
          (j.outputVideoUrl == null || !linkedVideoUrls.contains(j.outputVideoUrl)))
        UnifiedContentItem.fromVideo(j),
    for (final t in activeTasks)
      if (t.kind == 'shared_content' &&
          (t.projectId == null || t.projectId == projectId) &&
          t.status != ActiveTaskStatus.completed)
        UnifiedContentItem.fromSharedTask(t),
  ];

  // Pin In-Progress items cleanly to top, then sort newest first.
  items.sort((a, b) {
    if (a.isInProgress != b.isInProgress) {
      return a.isInProgress ? -1 : 1;
    }
    return b.sortDate.compareTo(a.sortDate);
  });

  return AsyncValue.data(items);
});
