import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/routing/app_navigation.dart';
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/data/models/trend_report.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/planner/carousel_sheet.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_jobs_provider.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_v2_models.dart';
import 'package:social_studio_mobile/features/trend_lab/trend_script_screen.dart';
import 'package:social_studio_mobile/features/video_agent/data/video_agent_api.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/providers/video_agent_providers.dart';

class _NavFakeVideoAgentApi implements VideoAgentApi {
  @override
  Future<VideoRenderJob> createJob({
    required String prompt,
    VideoAgentProvider? provider = VideoAgentProvider.claudeCode,
    String? projectId,
    String? calendarPieceId,
    String? styleId,
    List<String>? skillIds = const [],
    List<UploadedVideoAsset>? sourceAssets = const [],
    Map<String, dynamic>? instructions = const {},
  }) async {
    return VideoRenderJob(
      id: 'srv_job_nav_1',
      projectId: projectId,
      provider: provider ?? VideoAgentProvider.antigravity,
      prompt: prompt,
      status: 'QUEUED',
      progressPercent: 10,
      progressMessage: 'Queued on server',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

GoRouter _buildTestRouter({
  required List<String> log,
  String initialLocation = '/home',
  Widget Function(BuildContext, GoRouterState)? homeBuilder,
  Widget Function(BuildContext, GoRouterState)? postsNewBuilder,
  Widget Function(BuildContext, GoRouterState)? scriptBuilder,
}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => Scaffold(body: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/home',
              builder: homeBuilder ?? (_, _) => const Text('HOME'),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/planner',
              builder: (_, _) => const Text('PLANNER'),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/engagement',
              builder: (_, _) => const Text('ENGAGEMENT'),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/library',
              builder: (_, _) => const Text('LIBRARY'),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/studio',
              builder: (_, _) => const Text('STUDIO'),
            ),
          ]),
        ],
      ),
      GoRoute(
        path: '/posts/new',
        builder: postsNewBuilder ??
            (_, state) {
              log.add('push:${state.uri}');
              return Text('NEW_POST:${state.uri}');
            },
      ),
      GoRoute(
        path: '/posts/:id',
        builder: (_, state) {
          log.add('push:${state.uri}');
          return Text('POST:${state.pathParameters['id']}');
        },
      ),
      GoRoute(
        path: '/trend-lab/scripts/:id',
        builder: scriptBuilder ??
            (_, state) => Text('SCRIPT:${state.pathParameters['id']}'),
      ),
    ],
  );
}

void main() {
  test('isShellTabRoute distinguishes shell tabs from detail routes', () {
    expect(isShellTabRoute('/home'), isTrue);
    expect(isShellTabRoute('/planner'), isTrue);
    expect(isShellTabRoute('/engagement'), isTrue);
    expect(isShellTabRoute('/library'), isTrue);
    expect(isShellTabRoute('/studio'), isTrue);
    expect(isShellTabRoute('/studio?tab=jobs'), isTrue);
    expect(isShellTabRoute('/posts/new?projectId=p1'), isFalse);
    expect(isShellTabRoute('/planner/cal_1'), isFalse);
    expect(isShellTabRoute('/projects/p1/shared_content'), isFalse);
  });

  testWidgets('navigateToAppRoute switches StatefulShellRoute branches without throwing and pushes detail routes', (tester) async {
    final log = <String>[];
    final router = _buildTestRouter(
      log: log,
      homeBuilder: (ctx, _) => Scaffold(
        body: Column(
          children: [
            ElevatedButton(
              onPressed: () => navigateToAppRoute(ctx, '/studio'),
              child: const Text('Go Studio'),
            ),
            ElevatedButton(
              onPressed: () => navigateToAppRoute(ctx, '/library'),
              child: const Text('Go Library'),
            ),
            ElevatedButton(
              onPressed: () => navigateToAppRoute(ctx, '/posts/abc123'),
              child: const Text('Open Post'),
            ),
          ],
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Go Studio'));
    await tester.pumpAndSettle();
    expect(find.text('STUDIO'), findsOneWidget);

    router.go('/home');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go Library'));
    await tester.pumpAndSettle();
    expect(find.text('LIBRARY'), findsOneWidget);

    router.go('/home');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Post'));
    await tester.pumpAndSettle();
    expect(find.text('POST:abc123'), findsOneWidget);
    expect(log, contains('push:/posts/abc123'));
  });

  testWidgets('CarouselSheet running state offers Continue in Background -> Library and finished state navigates to folder & Posts', (tester) async {
    final log = <String>[];
    final container = ProviderContainer();
    addTearDown(container.dispose);

    const sessionRunning = CarouselRenderSessionV2(
      id: 'sess_run',
      kind: 'generate_carousel',
      status: 'rendering',
      progressPercent: 45,
      progressMessage: 'Rendering PNGs in Chromium...',
      provider: 'ANTIGRAVITY',
      format: '4:5',
      slideCount: 6,
      slideUrls: [],
      libraryFolderId: 'folder_carousel_42',
    );
    const sessionDone = CarouselRenderSessionV2(
      id: 'sess_done',
      kind: 'generate_carousel',
      status: 'completed',
      progressPercent: 100,
      progressMessage: 'Done',
      provider: 'ANTIGRAVITY',
      format: '4:5',
      slideCount: 2,
      slideUrls: [
        'https://cdn.example.com/slide_1.png',
        'https://cdn.example.com/slide_2.png',
      ],
      libraryFolderId: 'folder_carousel_99',
    );

    container.read(carouselJobsProvider.notifier).trackSession(
          projectId: 'proj_1',
          title: 'Growth Carousel',
          session: sessionDone,
          pieceId: 'piece_done',
        );

    final router = _buildTestRouter(
      log: log,
      homeBuilder: (ctx, _) => Column(
        children: [
          ElevatedButton(
            onPressed: () {
              container.read(carouselJobsProvider.notifier).trackSession(
                    projectId: 'proj_1',
                    title: 'Live Deck',
                    session: sessionRunning,
                    pieceId: 'piece_run',
                  );
              showCarouselSheet(ctx, projectId: 'proj_1', pieceId: 'piece_run', title: 'Live Deck');
            },
            child: const Text('Open Running Carousel'),
          ),
          ElevatedButton(
            onPressed: () {
              showCarouselSheet(ctx, projectId: 'proj_1', pieceId: 'piece_done', title: 'Done Deck');
            },
            child: const Text('Open Done Carousel'),
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Running carousel -> Continue in Background · Open Library
    await tester.tap(find.text('Open Running Carousel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('carouselSheet.trackInLibraryBtn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('carouselSheet.trackInLibraryBtn')));
    await tester.pumpAndSettle();
    expect(find.text('LIBRARY'), findsOneWidget);
    expect(container.read(pendingLibraryTargetProvider)?.folderId, 'folder_carousel_42');

    // Return to /home and test completed carousel -> Open Library & Create Post
    router.go('/home');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Done Carousel'));
    await tester.pumpAndSettle();

    final openLibBtn = find.byKey(const Key('carouselSheet.openLibraryBtn'));
    await tester.scrollUntilVisible(
      openLibBtn,
      200,
      scrollable: find.descendant(of: find.byType(CarouselSheet), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();

    expect(openLibBtn, findsOneWidget);
    expect(find.byKey(const Key('carouselSheet.createPostBtn')), findsOneWidget);

    await tester.tap(openLibBtn);
    await tester.pumpAndSettle();
    expect(find.text('LIBRARY'), findsOneWidget);
    expect(container.read(pendingLibraryTargetProvider)?.folderId, 'folder_carousel_99');

    router.go('/home');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Done Carousel'));
    await tester.pumpAndSettle();
    final createPostBtn = find.byKey(const Key('carouselSheet.createPostBtn'));
    await tester.scrollUntilVisible(
      createPostBtn,
      200,
      scrollable: find.descendant(of: find.byType(CarouselSheet), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(createPostBtn);
    await tester.pumpAndSettle();
    expect(find.text('NEW_POST:/posts/new?projectId=proj_1'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('TrendScriptScreen exposes Make 2D Video, Shoot, and Create Post navigation actions', (tester) async {
    final log = <String>[];
    final piece = CalendarPiece(
      id: 'piece_1',
      calendarId: 'cal_1',
      weekNumber: 1,
      headline: 'How AI cuts edit time',
      contentType: 'Reel',
      adCopyFull: 'Caption text here',
      videoScriptOrHooks:
          '{"spokenHook":"Stop editing manually","teleprompterText":"Line one. Line two.","durationSec":30,"body":[{"beat":"Point 1"}]}',
    );
    final container = ProviderContainer();
    container.read(localTrendScriptsProvider.notifier).state = {
      'piece_1': TrendScriptJob(
        pieceId: 'piece_1',
        calendarId: 'cal_1',
        status: 'done',
        piece: piece,
      ),
    };
    addTearDown(container.dispose);

    final router = _buildTestRouter(
      log: log,
      initialLocation: '/trend-lab/scripts/piece_1',
      scriptBuilder: (_, _) => const TrendScriptScreen(
        projectId: 'proj_1',
        pieceId: 'piece_1',
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('trendScript.make2dBtn')), findsOneWidget);
    expect(find.byKey(const Key('trendScript.shootBtn')), findsOneWidget);
    expect(find.byKey(const Key('trendScript.createPostBtn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('trendScript.createPostBtn')));
    await tester.pumpAndSettle();
    expect(find.text('NEW_POST:/posts/new?projectId=proj_1'), findsOneWidget);
  });

  testWidgets('open2dAnimationFlow navigates cleanly from originating tab to /studio on submit', (tester) async {
    final log = <String>[];
    const snap = VideoAgentAccountsSnapshot(
      hasConnectedAgent: true,
      defaultProvider: VideoAgentProvider.antigravity,
      accounts: [
        VideoAgentAccount(
          provider: VideoAgentProvider.antigravity,
          connected: true,
          status: 'CONNECTED',
          isDefault: true,
        ),
      ],
    );
    final router = _buildTestRouter(
      log: log,
      initialLocation: '/home',
      homeBuilder: (ctx, _) => Consumer(
        builder: (_, ref, _) => ElevatedButton(
          onPressed: () {
            unawaited(open2dAnimationFlow(ctx, ref, projectId: 'proj_1', initialPrompt: 'Test video'));
          },
          child: const Text('Start 2D'),
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoAgentApiProvider.overrideWithValue(_NavFakeVideoAgentApi()),
          videoAgentAccountsProvider.overrideWith((_) async => snap),
          activeVideoAgentProjectIdProvider.overrideWithValue('proj_1'),
          videoRenderJobsProvider.overrideWith((_) async => const []),
          videoAgentStylesProvider.overrideWith((_) async => const []),
          videoAgentSkillsProvider.overrideWith((_) async => const VideoSkillsCatalog(categories: [], skills: [])),
          videoAgentCharactersProvider.overrideWith((_) async => const []),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start 2D'));
    await tester.pumpAndSettle();

    expect(find.text('Create Video'), findsOneWidget);

    await tester.tap(find.text('Create Video'));
    await tester.pumpAndSettle();

    expect(find.text('STUDIO'), findsOneWidget);
  });
}
