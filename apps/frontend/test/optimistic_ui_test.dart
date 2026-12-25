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
              body: Consumer(
                builder: (_, ref, _) {
                  final jobs = ref.watch(optimisticVideoRenderJobsProvider).valueOrNull ?? const [];
                  if (jobs.isEmpty) return const SizedBox.shrink();
                  return RenderJobStatusCard(job: jobs.first);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Continue Video'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);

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
      expect(find.text('Continue Video'), findsNothing);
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
  });
}
