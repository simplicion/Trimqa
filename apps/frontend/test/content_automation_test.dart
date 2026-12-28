import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/features/automation/content_automation_screen.dart';

class _FakeAutomationApi extends ApiClient {
  _FakeAutomationApi() : super(tokens: TokenStore(InMemoryKeyValueStore()), baseUrl: 'https://test.local');

  Map<String, dynamic>? lastSavedBody;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? query,
    Duration? timeout,
    bool auth = true,
    bool device = false,
    CancelToken? cancelToken,
  }) async {
    if (path.endsWith('/capabilities')) {
      return {
        'success': true,
        'capabilities': [
          {
            'platform': 'instagram',
            'label': 'Instagram',
            'supportsCarousel': true,
            'carouselLabel': 'Carousel (4:5 JPEG)',
            'carouselNote': '2–10 slides at 1080×1350 JPEG.',
            'supportsTextPost': false,
            'textPostLabel': 'Text Post',
            'textPostNote': 'Not supported by Instagram API.',
          },
          {
            'platform': 'facebook',
            'label': 'Facebook Page',
            'supportsCarousel': true,
            'carouselLabel': 'Multi-Photo Post',
            'carouselNote': '2–30 photos.',
            'supportsTextPost': true,
            'textPostLabel': 'Text Post',
            'textPostNote': 'Direct Page text update.',
          },
          {
            'platform': 'linkedin',
            'label': 'LinkedIn',
            'supportsCarousel': true,
            'carouselLabel': 'Carousel (Multi-Image)',
            'carouselNote': '2–20 slides as Multi-Image.',
            'supportsTextPost': true,
            'textPostLabel': 'Text Post',
            'textPostNote': 'Direct text post.',
          },
          {
            'platform': 'youtube',
            'label': 'YouTube',
            'supportsCarousel': false,
            'carouselLabel': 'Community Carousel',
            'carouselNote': 'API unavailable (YouTube pilot only).',
            'supportsTextPost': false,
            'textPostLabel': 'Community Text',
            'textPostNote': 'API unavailable (YouTube pilot only).',
          },
        ],
        'designPresets': [
          {'id': 'obsidian_blue', 'label': 'Obsidian Blue'},
          {'id': 'editorial_cream', 'label': 'Editorial Cream'},
        ],
        'accounts': const [],
      };
    }
    if (path.endsWith('/settings')) {
      return {
        'success': true,
        'runsToday': 1,
        'nextSlot': {'kind': 'carousel', 'dateStr': '2026-12-24', 'time': '10:00'},
        'config': {
          'enabled': false,
          'mode': 'draft_for_review',
          'sourceMode': 'calendar_only',
          'timezone': 'Asia/Kolkata',
          'daysOfWeek': [1, 2, 3, 4, 5],
          'maxAutoPostsPerDay': 2,
          'notifyOnAutoPost': true,
          'carousel': {
            'enabled': true,
            'platforms': ['instagram', 'linkedin'],
            'times': ['10:00'],
            'slideCount': 6,
            'designPresetId': 'obsidian_blue',
            'designPrompt': '',
          },
          'textPost': {
            'enabled': true,
            'platforms': ['linkedin'],
            'times': ['12:30'],
          },
        },
      };
    }
    if (path.endsWith('/history')) {
      return {
        'success': true,
        'items': [
          {
            'id': 'post-auto-1',
            'title': '5 Creator Hooks',
            'automationKind': 'carousel',
            'status': 'published',
            'autoPosted': true,
            'publishedAt': '2026-12-23T05:00:00.000Z',
          },
        ],
      };
    }
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> put(
    String path, {
    Object? body,
    Duration? timeout,
    String? idempotencyKey,
  }) async {
    lastSavedBody = Map<String, dynamic>.from(body as Map);
    return {'success': true, 'runsToday': 1, 'nextSlot': null};
  }
}

void main() {
  testWidgets('ContentAutomationScreen disables IG text-only & YouTube checkboxes and saves valid targets', (tester) async {
    final fakeApi = _FakeAutomationApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(fakeApi)],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const ContentAutomationScreen(projectId: 'p1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Unsupported checkboxes must be disabled (onChanged == null)
    Future<CheckboxListTile> findTile(String key) async {
      final finder = find.byKey(Key(key));
      await tester.scrollUntilVisible(finder, 250, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      return tester.widget<CheckboxListTile>(finder);
    }

    final ytCarousel = await findTile('automation.carousel.youtube');
    final igCarousel = await findTile('automation.carousel.instagram');
    final igText = await findTile('automation.text.instagram');
    final fbText = await findTile('automation.text.facebook');
    final liText = await findTile('automation.text.linkedin');
    final ytText = await findTile('automation.text.youtube');
    expect(ytCarousel.onChanged, isNull);
    expect(igText.onChanged, isNull);
    expect(ytText.onChanged, isNull);

    // Supported checkboxes must be enabled
    expect(igCarousel.onChanged, isNotNull);
    expect(fbText.onChanged, isNotNull);
    expect(liText.onChanged, isNotNull);

    // Scroll to save button & persist
    final saveBtn = find.byKey(const Key('automation.saveButton'));
    await tester.scrollUntilVisible(saveBtn, 250, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(saveBtn);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(fakeApi.lastSavedBody, isNotNull);
    expect((fakeApi.lastSavedBody!['carousel'] as Map)['platforms'], containsAll(['instagram', 'linkedin']));
    expect((fakeApi.lastSavedBody!['textPost'] as Map)['platforms'], contains('linkedin'));
    expect((fakeApi.lastSavedBody!['textPost'] as Map)['platforms'], isNot(contains('instagram')));
  });

  testWidgets('ActiveTasksSheet renders server Auto-Posted notifications', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverNotificationsProvider.overrideWith((ref) => [
                ServerNotificationItem(
                  id: 'n1',
                  type: 'auto_post_published',
                  title: 'Auto-Posted Carousel: 5 Hooks',
                  message: 'Published live to Instagram, LinkedIn.',
                  isRead: false,
                  createdAt: DateTime(2026, 12, 23, 10),
                  link: '/posts/post-auto-1',
                ),
              ]),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(body: ActiveTasksSheet()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Live Tasks & Progress'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Auto-Posted Carousel: 5 Hooks'), findsOneWidget);
    expect(find.text('Published live to Instagram, LinkedIn.'), findsOneWidget);
    expect(find.text('Mark read'), findsOneWidget);
  });

  testWidgets('ActiveTasksSheet renders Live Tasks section strictly above Notifications', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeTasksProvider.overrideWith((ref) {
            final notifier = ActiveTasksNotifier();
            notifier.upsert(
              ActiveTaskItem(
                id: 'job_live_1',
                kind: 'video_export',
                title: 'Rendering Promo Reel',
                stage: 'Encoding frames',
                progress: 42,
                status: ActiveTaskStatus.running,
                updatedAt: DateTime(2026, 12, 23, 10),
              ),
            );
            return notifier;
          }),
          serverNotificationsProvider.overrideWith((ref) => [
                ServerNotificationItem(
                  id: 'n_below',
                  type: 'auto_post_published',
                  title: 'Published Earlier Post',
                  message: 'Done on Instagram.',
                  isRead: false,
                  createdAt: DateTime(2026, 12, 23, 10),
                ),
              ]),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(body: ActiveTasksSheet()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final liveHeader = find.text('Live Tasks');
    final notifHeader = find.text('Notifications');
    expect(liveHeader, findsOneWidget);
    expect(notifHeader, findsOneWidget);
    expect(tester.getTopLeft(liveHeader).dy, lessThan(tester.getTopLeft(notifHeader).dy));
  });
}
