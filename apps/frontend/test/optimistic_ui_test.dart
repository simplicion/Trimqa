import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/state/optimistic_ui.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/providers/video_agent_providers.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_job_status_card.dart';

VideoRenderJob _sampleJob({
  String id = 'job_1',
  String status = 'FAILED',
  int progressPercent = 42,
  String? errorMessage = 'Network interruption',
  bool hasSourceBundle = true,
}) =>
    VideoRenderJob(
      id: id,
      provider: VideoAgentProvider.antigravity,
      prompt: 'Animate kinetic breakdown',
      status: status,
      progressPercent: progressPercent,
      errorMessage: errorMessage,
      hasSourceBundle: hasSourceBundle,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Optimistic UI & InFlight Action Lock Engine', () {
    test('InFlightActionsNotifier deduplicates concurrent rapid taps on same key', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(inFlightActionsProvider.notifier);
      final gate = Completer<String>();
      int calls = 0;

      final f1 = notifier.runExclusive<String>('video_job:resume:job_1', () {
        calls++;
        return gate.future;
      }, haptic: false);

      expect(container.read(isActionInFlightProvider('video_job:resume:job_1')), isTrue);

      // Simulate rapid second and third taps while first request is still running
      final f2 = notifier.runExclusive<String>('video_job:resume:job_1', () async {
        calls++;
        return 'duplicate';
      }, haptic: false);
      final f3 = notifier.runExclusive<String>('video_job:resume:job_1', () async {
        calls++;
        return 'duplicate';
      }, haptic: false);

      expect(await f2, isNull);
      expect(await f3, isNull);
      expect(calls, 1);

      gate.complete('ok');
      expect(await f1, 'ok');
      expect(container.read(isActionInFlightProvider('video_job:resume:job_1')), isFalse);
    });

    test('InFlightActionsNotifier releases key cleanly after error', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(inFlightActionsProvider.notifier);
      await expectLater(
        () => notifier.runExclusive<void>('key_err', () async {
          throw StateError('boom');
        }, haptic: false),
        throwsStateError,
      );

      expect(container.read(isActionInFlightProvider('key_err')), isFalse);
    });

    test('OptimisticOverlayNotifier merges patches, blocks stale polls, and rolls back on failure', () {
      final overlay = OptimisticOverlayNotifier<VideoRenderJob>(idOf: (j) => j.id);
      final failed = _sampleJob(id: 'j1', status: 'FAILED', progressPercent: 55);
      final other = _sampleJob(id: 'j2', status: 'COMPLETED', errorMessage: null);
      final serverList = [failed, other];

      // 1. Optimistic resume patch flips status immediately
      final epoch = overlay.applyPatch(
        'j1',
        failed.copyWith(
          status: 'QUEUED',
          progressPercent: 55,
          progressMessage: 'Resuming from checkpoint...',
          clearError: true,
        ),
      );

      final merged1 = overlay.merge(serverList);
      expect(merged1.firstWhere((j) => j.id == 'j1').status, 'QUEUED');
      expect(merged1.firstWhere((j) => j.id == 'j1').errorMessage, isNull);

      // 2. Rollback reverts seamlessly to server FAILED state
      overlay.rollback('j1', epoch);
      final mergedAfterRollback = overlay.merge(serverList);
      expect(mergedAfterRollback.firstWhere((j) => j.id == 'j1').status, 'FAILED');
    });

    test('OptimisticOverlayNotifier preserves deletion tombstones & monotonic epochs', () {
      final overlay = OptimisticOverlayNotifier<VideoRenderJob>(idOf: (j) => j.id);
      final j1 = _sampleJob(id: 'j1', status: 'FAILED');
      final j2 = _sampleJob(id: 'j2', status: 'COMPLETED', errorMessage: null);

      final e1 = overlay.applyPatch('j1', j1.copyWith(status: 'QUEUED'));
      final e2 = overlay.markDeleted('j1');

      // An older epoch rollback MUST NOT undo newer e2 deletion!
      overlay.rollback('j1', e1);
      final merged = overlay.merge([j1, j2]);
      expect(merged.map((j) => j.id).toList(), ['j2']);

      // Rolling back matching e2 restores j1
      overlay.rollback('j1', e2);
      expect(overlay.merge([j1, j2]).length, 2);
    });

    testWidgets('RenderJobStatusCard reflects optimistic QUEUED state immediately & shows busy state when resuming', (tester) async {
      final failedJob = _sampleJob(id: 'job_ui', status: 'FAILED', progressPercent: 60);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoRenderJobsProvider.overrideWith((ref) async => [failedJob]),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 140,
                  child: Consumer(
                    builder: (_, ref, _) {
                      final jobs = ref.watch(optimisticVideoRenderJobsProvider).valueOrNull ?? const [];
                      if (jobs.isEmpty) return const SizedBox.shrink();
                      return RenderJobStatusCard(job: jobs.first, compactGrid: true);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('Continue Video'), findsNothing);

      // Tapping the failed card exposes Continue Video in StudioVideoActionsSheet
      await tester.tap(find.byKey(const Key('studio.renderCard.job_ui')));
      await tester.pumpAndSettle();
      expect(find.text('Continue Video'), findsOneWidget);
      Navigator.of(tester.element(find.text('Continue Video'))).pop();
      await tester.pumpAndSettle();

      // Apply optimistic patch as Continue Video does at T=0ms
      final element = tester.element(find.byType(RenderJobStatusCard));
      final container = ProviderScope.containerOf(element);
      container.read(optimisticVideoJobsOverlayProvider.notifier).applyPatch(
            'job_ui',
            failedJob.copyWith(
              status: 'QUEUED',
              progressPercent: 60,
              progressMessage: 'Resuming from checkpoint...',
              clearError: true,
            ),
          );
      await tester.pump();

      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Resuming from checkpoint...'), findsOneWidget);
      expect(find.text('Failed'), findsNothing);
    });

    test('per-project optimistic overlays remain isolated across projects', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final jobA = _sampleJob(id: 'job_a', status: 'COMPLETED', errorMessage: null)
          .copyWith(projectId: 'proj_a');
      container
          .read(optimisticVideoJobsOverlayForProjectProvider('proj_a').notifier)
          .applyUpsert(jobA);

      final mergedA = container
          .read(optimisticVideoJobsOverlayForProjectProvider('proj_a').notifier)
          .merge(const []);
      final mergedB = container
          .read(optimisticVideoJobsOverlayForProjectProvider('proj_b').notifier)
          .merge(const []);

      expect(mergedA.map((j) => j.id).toList(), ['job_a']);
      expect(mergedB, isEmpty);
    });

    test('applyServerInsert shows created job immediately then yields to live server RENDERING and COMPLETED polls', () {
      final overlay = OptimisticOverlayNotifier<VideoRenderJob>(
        idOf: (j) => j.id,
        shouldYieldToServer: shouldRenderJobYieldToServer,
      );

      final t0 = DateTime.utc(2026, 12, 27, 10, 1, 44);
      final createdQueued = _sampleJob(
        id: 'srv_job_created',
        status: 'QUEUED',
        progressPercent: 0,
        errorMessage: null,
      ).copyWith(
        progressMessage: 'Pending (#1) — waiting for current video in this project...',
        queuedAt: t0,
        updatedAt: t0,
      );

      // Simulate post-createJob commit
      overlay.applyServerInsert(createdQueued);

      // 1. Before next GET /jobs includes srv_job_created, UI shows it immediately
      final beforePoll = overlay.merge(const []);
      expect(beforePoll.length, 1);
      expect(beforePoll.first.status, 'QUEUED');

      // 2. Poll returns active RENDERING progress from server
      final serverRendering = createdQueued.copyWith(
        status: 'RENDERING',
        progressPercent: 68,
        progressMessage: 'Rendering video frames: 1020/1500 (68%)',
        attemptCount: 1,
        updatedAt: t0.add(const Duration(minutes: 13)),
      );
      final duringRender = overlay.merge([serverRendering]);
      expect(duringRender.first.status, 'RENDERING');
      expect(duringRender.first.progressPercent, 68);

      // 3. Poll returns COMPLETED from server
      final serverDone = createdQueued.copyWith(
        status: 'COMPLETED',
        progressPercent: 100,
        progressMessage: 'Your 2D video is ready!',
        outputVideoUrl: 'https://cdn.test/final.mp4',
        attemptCount: 1,
        completedAt: t0.add(const Duration(minutes: 20)),
        updatedAt: t0.add(const Duration(minutes: 20)),
      );
      final afterComplete = overlay.merge([serverDone]);
      expect(afterComplete.first.status, 'COMPLETED');
      expect(afterComplete.first.progressPercent, 100);
      expect(afterComplete.first.outputVideoUrl, 'https://cdn.test/final.mp4');

      // 4. Prune removes stale inserted copy once serverItems has absorbed it
      overlay.pruneReconciled([serverDone]);
      expect(overlay.state.inserted, isEmpty);
      expect(overlay.state.patches, isEmpty);
    });

    test('shouldRenderJobYieldToServer blocks stale in-flight resume poll yet yields to subsequent server progress', () {
      final overlay = OptimisticOverlayNotifier<VideoRenderJob>(
        idOf: (j) => j.id,
        shouldYieldToServer: shouldRenderJobYieldToServer,
      );

      final tFailed = DateTime.utc(2026, 12, 27, 9, 0, 0);
      final failedOnServer = _sampleJob(
        id: 'j_resume',
        status: 'FAILED',
        progressPercent: 25,
        errorMessage: 'Interrupted',
      ).copyWith(attemptCount: 1, updatedAt: tFailed);

      // T=0: User taps Continue Video -> in-flight optimistic patch
      final tTap = DateTime.utc(2026, 12, 27, 9, 5, 0);
      final epoch = overlay.applyPatch(
        'j_resume',
        failedOnServer.copyWith(
          status: 'QUEUED',
          progressMessage: 'Resuming from checkpoint...',
          clearError: true,
          updatedAt: tTap,
        ),
      );

      // Stale in-flight poll returns old FAILED state -> MUST be blocked
      expect(overlay.merge([failedOnServer]).first.status, 'QUEUED');

      // Backend resumeJob resolves -> commitSuccess(settled = true)
      final resumed = failedOnServer.copyWith(
        status: 'QUEUED',
        progressMessage: 'Queued to start...',
        clearError: true,
        updatedAt: tTap.add(const Duration(seconds: 1)),
      );
      overlay.commitSuccess('j_resume', epoch, serverItem: resumed);

      // Late stale FAILED poll (with older timestamp) is STILL blocked
      expect(overlay.merge([failedOnServer]).first.status, 'QUEUED');

      // Worker picks up job and advances to RENDERING -> server wins immediately
      final rendering = resumed.copyWith(
        status: 'RENDERING',
        progressPercent: 72,
        attemptCount: 2,
        updatedAt: tTap.add(const Duration(seconds: 30)),
      );
      final mergedRendering = overlay.merge([rendering]);
      expect(mergedRendering.first.status, 'RENDERING');
      expect(mergedRendering.first.progressPercent, 72);

      // Server finishes -> COMPLETED wins immediately
      final completed = rendering.copyWith(
        status: 'COMPLETED',
        progressPercent: 100,
        outputVideoUrl: 'https://cdn.test/resumed.mp4',
        completedAt: tTap.add(const Duration(minutes: 4)),
        updatedAt: tTap.add(const Duration(minutes: 4)),
      );
      expect(overlay.merge([completed]).first.status, 'COMPLETED');

      overlay.pruneReconciled([completed]);
      expect(overlay.state.patches, isEmpty);
    });

    test('clearSettled drops settled patches on manual refresh while preserving in-flight mutations', () {
      final overlay = OptimisticOverlayNotifier<VideoRenderJob>(
        idOf: (j) => j.id,
        shouldYieldToServer: shouldRenderJobYieldToServer,
      );

      final settledJob = _sampleJob(id: 'j_settled', status: 'FAILED');
      final inFlightJob = _sampleJob(id: 'j_inflight', status: 'FAILED');

      final e1 = overlay.applyPatch('j_settled', settledJob.copyWith(status: 'QUEUED'));
      overlay.commitSuccess('j_settled', e1, serverItem: settledJob.copyWith(status: 'QUEUED'));
      overlay.applyPatch('j_inflight', inFlightJob.copyWith(status: 'QUEUED'));

      overlay.clearSettled();
      expect(overlay.state.patches.containsKey('j_settled'), isFalse);
      expect(overlay.state.patches.containsKey('j_inflight'), isTrue);
    });
  });
}
