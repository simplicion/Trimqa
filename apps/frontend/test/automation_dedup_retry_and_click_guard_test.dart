import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/features/planner/calendar_detail_screen.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';

class _SpyAdapter implements HttpClientAdapter {
  int requestCount = 0;
  final List<String?> seenIdemKeys = [];
  final Completer<void> fetchStarted = Completer<void>();
  final Completer<void> gate = Completer<void>();

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    seenIdemKeys.add(options.headers['Idempotency-Key']?.toString());
    if (!fetchStarted.isCompleted) {
      fetchStarted.complete();
    }
    if (!gate.isCompleted) {
      await gate.future;
    }
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'job': {'id': 'job_1'}}),
      201,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ApiClient coalesces concurrent double/triple taps into one HTTP mutation with one Idempotency-Key', () async {
    final store = InMemoryKeyValueStore();
    await store.write('auth.accessToken', 'test-token');
    final spy = _SpyAdapter();
    final client = ApiClient(
      tokens: TokenStore(store),
      baseUrl: 'https://api.trimqa.test',
      adapter: spy,
    );

    // Fire 3 identical POST mutations concurrently (including reordered JSON keys) while request #1 is in flight
    final p1 = client.post('/api/v1/video-agent/jobs', body: {'prompt': 'Same clip edit', 'a': 1, 'b': 2});
    final p2 = client.post('/api/v1/video-agent/jobs', body: {'b': 2, 'prompt': 'Same clip edit', 'a': 1});
    final p3 = client.post('/api/v1/video-agent/jobs', body: {'prompt': 'Same clip edit', 'a': 1, 'b': 2});

    await spy.fetchStarted.future;
    expect(spy.requestCount, 1);

    spy.gate.complete();
    final results = await Future.wait<Map<String, dynamic>>([p1, p2, p3]);
    expect(spy.requestCount, 1);
    expect(spy.seenIdemKeys.length, 1);
    expect(spy.seenIdemKeys.first, isNotNull);
    expect(results[0]['job']['id'], 'job_1');
    expect(results[1]['job']['id'], 'job_1');
    expect(results[2]['job']['id'], 'job_1');
  });

  test('VideoCalendarAutomation parses SKIPPED status and exposes isFailed = true', () {
    final item = VideoCalendarAutomation.fromJson({
      'id': 'auto_skip_1',
      'calendarId': 'cal_1',
      'calendarPieceId': 'piece_1',
      'status': 'SKIPPED',
      'generationRetryCount': 3,
      'lastError': 'AI credits exhausted after 3 tries',
    });
    expect(item.isSkipped, isTrue);
    expect(item.isFailed, isTrue);
    expect(item.shortStatusLabel, 'Skipped (3 tries)');
    expect(item.lastError, contains('3 tries'));
  });

  testWidgets('ActiveTasksSheet supports search, status filters, and displays Retry Now on skipped notifications',
      (tester) async {
    final notifications = [
      ServerNotificationItem(
        id: 'n_skip',
        type: 'automation_item_skipped',
        title: 'Skipped after 3 attempts: Day 2 Video',
        message: 'Credit limit reached — Remaining calendar days continue cleanly.',
        isRead: false,
        createdAt: DateTime.now(),
        link: '/planner/cal_1?pieceId=p2&retryAutomationId=auto_day2',
      ),
      ServerNotificationItem(
        id: 'n_pub',
        type: 'auto_post_published',
        title: 'Auto-posted live!',
        message: 'Day 3 carousel went live on Instagram.',
        isRead: true,
        createdAt: DateTime.now(),
        link: '/posts/post_3',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverNotificationsProvider.overrideWith((ref) => notifications),
        ],
        child: const MaterialApp(
          home: Scaffold(body: ActiveTasksSheet()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Skipped after 3 attempts: Day 2 Video'), findsOneWidget);
    expect(find.text('Auto-posted live!'), findsOneWidget);
    expect(find.byKey(const Key('notif.retry.n_skip')), findsOneWidget);

    // Filter to Failed only
    await tester.tap(find.byKey(const Key('notifications.filter.failed')));
    await tester.pumpAndSettle();
    expect(find.text('Skipped after 3 attempts: Day 2 Video'), findsOneWidget);
    expect(find.text('Auto-posted live!'), findsNothing);

    // Reset filter to All & use Search bar
    await tester.tap(find.byKey(const Key('notifications.filter.all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('notifications.searchField')), 'Day 3 carousel');
    await tester.pumpAndSettle();
    expect(find.text('Auto-posted live!'), findsOneWidget);
    expect(find.text('Skipped after 3 attempts: Day 2 Video'), findsNothing);

    // Clear Search -> long-press selects a notification & Clear removes selected; Clear All clears remaining
    await tester.enterText(find.byKey(const Key('notifications.searchField')), '');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notifications.clearAllButton')), findsOneWidget);

    await tester.longPress(find.byKey(const Key('notif.card.n_skip')));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notifications.clearSelectedButton')));
    await tester.pumpAndSettle();
    expect(find.text('Skipped after 3 attempts: Day 2 Video'), findsNothing);
    expect(find.text('Auto-posted live!'), findsOneWidget);

    await tester.tap(find.byKey(const Key('notifications.clearAllButton')));
    await tester.pumpAndSettle();
    expect(find.text('Auto-posted live!'), findsNothing);
  });

  testWidgets('DayPieceCard shows SKIPPED error banner and single-click Retry button', (tester) async {
    final cal = ContentCalendar(
      id: 'cal_1',
      name: 'Launch',
    );
    final piece = CalendarPiece(
      id: 'p_day2',
      calendarId: 'cal_1',
      weekNumber: 1,
      contentType: 'Video',
      headline: 'Day 2 Launch Reel',
      adCopyFull: 'Demo copy',
    );
    final auto = VideoCalendarAutomation(
      id: 'auto_d2',
      calendarId: 'cal_1',
      calendarPieceId: 'p_day2',
      status: 'SKIPPED',
      generationRetryCount: 3,
      lastError: 'Credit limit exceeded on provider',
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DayPieceCard(calendar: cal, piece: piece, automation: auto),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Skipped (3 tries)'), findsOneWidget);
    expect(find.text('Credit limit exceeded on provider'), findsOneWidget);
    expect(find.byKey(const Key('dayPiece.retry.auto_d2')), findsOneWidget);

    // When a video is already built (finalVideoUrl set), card switches button to Watch / Edit Video
    final builtPiece = CalendarPiece(
      id: 'p_built',
      calendarId: 'cal_1',
      weekNumber: 1,
      contentType: 'Video',
      headline: 'Built Reel',
      adCopyFull: 'Demo copy',
      finalVideoUrl: 'https://cdn.trimqa.test/built.mp4',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DayPieceCard(calendar: cal, piece: builtPiece),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Watch / Edit Video'), findsOneWidget);
    expect(find.text('Create with AI Studio'), findsNothing);
    expect(find.text('Create with 2D Studio'), findsNothing);
  });
}
