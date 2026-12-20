import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

Map<String, dynamic> _ok(Object data) => {'success': true, 'data': data};

const _radarEmpty = {'platform': 'instagram', 'supported': true, 'handles': [], 'scan': null, 'maxHandles': 10};

void main() {
  group('Platform Hub Sheet & Competitor Analyzer', () {
    appTest('Analyze Competitors button inside Platform Hub opens 10-handle analyzer and shows ideas + benchmarks', (tester) async {
      final b = seededBackend()
        ..json('GET', '$sm/platform-team/:platform/videos', _ok({
          'platform': 'instagram',
          'connected': true,
          'accounts': [accountJson()],
          'totalPosts': 6,
          'publishedCount': 4,
          'scheduledCount': 2,
          'pendingTasksCount': 0,
          'totalViews': 18500,
          'totalVideosUploaded': 4,
          'items': [],
        }))
        ..json('GET', '$sm/platform-team/:platform/radar', _ok(_radarEmpty))
        ..json('PUT', '$sm/platform-team/:platform/radar', _ok({..._radarEmpty, 'handles': ['rival']}))
        ..json('POST', '$sm/platform-team/:platform/radar/analyze-ideas', _ok({
          'platform': 'instagram',
          'handles': ['rival'],
          'benchmarks': {'handlesCount': 1, 'scannedPostsCount': 5, 'avgViews': 18500, 'avgLikes': 940, 'dataSource': 'scanned_competitors'},
          'ideas': [
            {
              'id': 'comp_idea_1',
              'title': 'Counter-myth Breakdown',
              'hook': 'Stop doing morning routines without this check',
              'script': 'Here is why 90% of routines stall in week one...',
              'cta': 'Comment CHECK',
              'expectedViews': 22000,
              'expectedEngagementRate': '6.4%',
              'whyItBeatsCompetitors': 'Higher specificity in first 2 seconds.',
            }
          ],
        }));
      await pumpApp(tester, b, location: '/home');
      await tapVisible(tester, find.text('Instagram'));

      await tester.tap(find.text('Analyze Competitors'));
      await settle(tester);

      expect(find.text('Competitor Analyzer · Instagram'), findsOneWidget);
      expect(find.text('Competitor Handles (0/10)'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Add handle'), '@rival');
      await tester.tap(find.byIcon(Icons.add_rounded).last);
      await settle(tester);

      expect(find.text('@rival'), findsOneWidget);
      await tester.tap(find.text('Generate 3 Top Ideas & Scripts'));
      await settle(tester);

      expect(find.text('18500 avg views'), findsOneWidget);
    });
  });
}
