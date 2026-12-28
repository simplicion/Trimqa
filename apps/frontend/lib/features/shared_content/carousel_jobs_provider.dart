import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/widgets/common.dart';
import '../library/vault_provider.dart';
import '../workspace/content_feed_provider.dart';
import 'carousel_v2_models.dart';

class TrackedCarouselJob {
  const TrackedCarouselJob({
    required this.projectId,
    required this.title,
    required this.session,
    this.pieceId,
    this.postId,
  });

  final String projectId;
  final String title;
  final CarouselRenderSessionV2 session;
  final String? pieceId;
  final String? postId;
}

final carouselJobsProvider =
    StateNotifierProvider<CarouselJobsNotifier, Map<String, TrackedCarouselJob>>(
  (ref) => CarouselJobsNotifier(ref),
);

/// Manages background carousel & custom-template sessions so users can close the sheet or
/// switch screens immediately while the cloud worker finishes, then automatically syncs Library
/// folders, templates, and notifications.
class CarouselJobsNotifier extends StateNotifier<Map<String, TrackedCarouselJob>> {
  CarouselJobsNotifier(this._ref) : super(const {});

  final Ref _ref;
  final Map<String, Timer> _timers = {};

  @override
  void dispose() {
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    super.dispose();
  }

  TrackedCarouselJob? latestForPieceOrPost({String? pieceId, String? postId}) {
    for (final job in state.values.toList().reversed) {
      if (pieceId != null && job.pieceId == pieceId) return job;
      if (postId != null && job.postId == postId) return job;
    }
    return null;
  }

  void trackSession({
    required String projectId,
    required String title,
    required CarouselRenderSessionV2 session,
    String? pieceId,
    String? postId,
  }) {
    state = {
      ...state,
      session.id: TrackedCarouselJob(
        projectId: projectId,
        title: title,
        session: session,
        pieceId: pieceId,
        postId: postId,
      ),
    };
    _syncActiveTask(projectId: projectId, title: title, session: session);
    if (!session.isFinished && !_timers.containsKey(session.id)) {
      _timers[session.id] = Timer.periodic(
        const Duration(seconds: 3),
        (_) => unawaited(_pollOne(projectId, session.id, title)),
      );
    }
  }

  Future<void> _pollOne(String projectId, String sessionId, String title) async {
    try {
      final res = await _ref.read(apiClientProvider).get(
        '/api/v1/social-media/projects/$projectId/creative/sessions/$sessionId',
      );
      final raw = res['session'];
      if (raw is! Map) return;
      final updated = CarouselRenderSessionV2.fromJson(Map<String, dynamic>.from(raw));
      final existing = state[sessionId];
      state = {
        ...state,
        sessionId: TrackedCarouselJob(
          projectId: projectId,
          title: existing?.title ?? title,
          session: updated,
          pieceId: existing?.pieceId,
          postId: existing?.postId,
        ),
      };
      _syncActiveTask(projectId: projectId, title: existing?.title ?? title, session: updated);

      if (updated.isFinished) {
        _timers.remove(sessionId)?.cancel();
        Future.microtask(() => _ref.invalidate(projectCarouselSessionsProvider(projectId)));
        if (updated.isCompleted) {
          if (updated.kind == 'build_template') {
            _ref.invalidate(carouselTemplatesV2Provider);
          } else {
            unawaited(_ref.read(vaultItemsProvider.notifier).refreshFromServer());
          }
          unawaited(_ref.read(vaultFoldersProvider.notifier).refreshFromServer());
        }
      }
    } catch (_) {
      // Non-fatal network blip; keep timer alive
    }
  }

  void _syncActiveTask({
    required String projectId,
    required String title,
    required CarouselRenderSessionV2 session,
  }) {
    final notifier = _ref.read(activeTasksProvider.notifier);
    final taskId = 'carousel:${session.id}';
    final isTemplate = session.kind == 'build_template';
    if (session.isCompleted) {
      notifier.complete(
        taskId,
        stage: isTemplate ? 'Custom template ready' : 'Saved to Library folder',
        route: '/library',
      );
    } else if (session.isFailed) {
      notifier.fail(
        taskId,
        errorText(session.errorMessage ?? 'Carousel build failed'),
      );
    } else {
      notifier.upsert(
        ActiveTaskItem(
          id: taskId,
          kind: 'carousel_render',
          projectId: projectId,
          title: isTemplate ? 'Custom Template: $title' : 'Carousel: $title',
          stage: session.progressMessage.isNotEmpty ? session.progressMessage : 'Generating slides…',
          progress: session.progressPercent.clamp(4, 98),
          status: ActiveTaskStatus.running,
          updatedAt: DateTime.now(),
          route: '/library',
        ),
      );
    }
  }
}
