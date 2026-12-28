import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

/// Every main screen at 320×640 dp (small Android phones) must lay out without overflow.
void main() {
  const routes = [
    '/home',
    '/planner',
    '/planner/cal1',
    '/inbox',
    '/inbox/conv1',
    '/library',
    '/studio',
    '/projects',
    '/posts/post1',
    '/posts/new?projectId=p1',
    '/projects/p1/content',
    '/projects/p1/publishing',
    '/projects/p1/engagement',
    '/projects/p1/leads',
    '/projects/p1/brand',
    '/projects/p1/accounts',
    '/more-info',
  ];

  appTest('no layout overflow at 320dp on any main screen', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects', {'success': true, 'projects': [projectJson(name: 'Acme International Holiday Launch Campaign 2026')]})
      ..json('GET', '$sm/posts', {'success': true, 'posts': [
        postJson(title: 'A very long post title that will certainly not fit on one line of a small phone', status: 'partially_published'),
      ]});
    final h = await pumpApp(tester, b, size: const Size(320, 640));
    for (final r in routes) {
      h.router.go(r);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'layout error on $r');
      expect(find.byType(Scaffold), findsWidgets, reason: r);
    }
  });

  appTest('busy split calendar day with 5 scheduled posts, 5 pieces, and AI badge fits 320dp without overflow', (tester) async {
    final now = DateTime.now();
    final busyDay = DateTime(now.year, now.month, 15, 10, 0).toUtc().toIso8601String();
    final busyPosts = [
      for (var i = 0; i < 5; i++)
        {
          ...postJson(id: 'bp$i', title: 'Busy Post $i', status: 'scheduled', scheduledFor: busyDay),
          'mediaType': i == 0 ? 'video' : (i == 1 ? 'carousel' : 'text'),
        },
    ];
    final busyPieces = [
      for (var i = 0; i < 5; i++)
        {
          ...pieceJson(),
          'id': 'pc$i',
          'contentType': i == 0 ? 'Reel' : (i == 1 ? 'Carousel' : 'Text Post'),
          'dateScheduled': busyDay,
        },
    ];
    final b = seededBackend()
      ..json('GET', '$sm/posts', {'success': true, 'posts': busyPosts})
      ..json('GET', '$sm/content-calendar', {'calendars': [calendarJson()]})
      ..json('GET', '$sm/content-calendar/:id', {'calendar': calendarJson(), 'pieces': busyPieces})
      ..json('GET', '/api/v1/video-agent/calendars/:id/automations', {
        'automations': [
          {'id': 'auto_1', 'calendarPieceId': 'pc0', 'enabled': true, 'status': 'SCHEDULED', 'targetPlatforms': ['instagram']},
        ],
      });

    await pumpApp(tester, b, location: '/home', size: const Size(320, 640));
    await settle(tester);
    expect(find.byKey(const Key('calendarDay.15')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('calendarDay.15')));
    await settle(tester);
    await tester.longPress(find.byKey(const Key('calendarDay.15')));
    await settle(tester);
    expect(find.byKey(const Key('homeCalendar.selectionBar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
