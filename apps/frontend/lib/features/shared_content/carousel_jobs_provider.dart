import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/widgets/common.dart';
import '../library/vault_provider.dart';
import '../workspace/content_feed_provider.dart';
import 'carousel_v2_models.dart';

const _kPendingCarouselJobsKey = 'trimqa_pending_carousel_jobs_v1';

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
  CarouselJobsNotifier(this._ref) : super(const {}) {
    Future.microtask(_restorePending);
  }

  final Ref _ref;
  final Map<String, Timer> _timers = {};
  final Map<String, int> _consecutiveErrors = {};

  Future<void> _restorePending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kPendingCarouselJobsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final entry in decoded.whereType<Map>()) {
        final projectId = (entry['projectId'] ?? '').toString();
        final title = (entry['title'] ?? 'Carousel').toString();
        final sessRaw = entry['session'];
        if (projectId.isEmpty || sessRaw is! Map) continue;
        final session = CarouselRenderSessionV2.fromJson(Map<String, dynamic>.from(sessRaw));
        if (!session.isFinished) {
          trackSession(
            projectId: projectId,
            title: title,
            session: session,
            pieceId: entry['pieceId']?.toString(),
            postId: entry['postId']?.toString(),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _persistPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final active = state.values
          .where((j) => !j.session.isFinished)
          .map(
            (j) => {
              'projectId': j.projectId,
              'title': j.title,
              'pieceId': j.pieceId,
              'postId': j.postId,
              'session': {
                'id': j.session.id,
                'kind': j.session.kind,
                'status': j.session.status,
                'progressPercent': j.session.progressPercent,
                'progressMessage': j.session.progressMessage,
                'provider': j.session.provider,
                'format': j.session.format,
                'slideCount': j.session.slideCount,
                'topicOrPrompt': j.session.topicOrPrompt,
                'templateId': j.session.templateId,
                'pieceId': j.session.pieceId,
                'postId': j.session.postId,
              },
            },
          )
          .toList();
      if (active.isEmpty) {
        await prefs.remove(_kPendingCarouselJobsKey);
      } else {
        await prefs.setString(_kPendingCarouselJobsKey, jsonEncode(active));
      }
    } catch (_) {}
  }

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
    unawaited(_persistPending());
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
      _consecutiveErrors.remove(sessionId);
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
        _consecutiveErrors.remove(sessionId);
        unawaited(_persistPending());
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
    } catch (e) {
      final count = (_consecutiveErrors[sessionId] ?? 0) + 1;
      _consecutiveErrors[sessionId] = count;
      final permanentHttp = e is ApiException &&
          (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 404);
      if (permanentHttp || count >= 5) {
        _timers.remove(sessionId)?.cancel();
        _consecutiveErrors.remove(sessionId);
      }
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
