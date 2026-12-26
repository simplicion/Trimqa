import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

Map<String, dynamic> _videosPayload(Map<String, dynamic> data) => {'success': true, 'data': data};

const _emptyVideos = {
  'platform': 'instagram',
  'connected': false,
  'accounts': [],
  'totalPosts': 0,
  'publishedCount': 0,
  'scheduledCount': 0,
  'pendingTasksCount': 0,
  'totalViews': 0,
  'totalVideosUploaded': 0,
  'latestVideo': null,
  'items': [],
};

void main() {
  group('Home Platform Hub & Video Detail Bottom Sheets', () {
    appTest('Home renders adaptive connected-only platform cards with followers, views, and timeframe filter', (tester) async {
      final b = seededBackend()
        ..json('GET', '$sm/projects', {
          'success': true,
          'projects': [
            projectJson(accounts: [
              accountJson(id: 'a_ig', platform: 'instagram', name: 'Acme IG'),
              accountJson(id: 'a_li', platform: 'linkedin', name: 'Acme LI'),
            ]),
          ],
        })
        ..json('GET', '$sm/projects/:id/platform-summaries', {
          'success': true,
          'summaries': [
            {'platform': 'facebook', 'connected': false, 'totalViews': 0, 'followersCount': 0, 'totalVideosUploaded': 0, 'latestVideo': null},
            {'platform': 'instagram', 'connected': true, 'totalViews': 5900, 'followersCount': 24000, 'totalVideosUploaded': 3, 'latestVideo': {'id': 'm1', 'title': 'Hook Formula Reel'}},
            {'platform': 'linkedin', 'connected': true, 'totalViews': 1200, 'followersCount': 4500, 'totalVideosUploaded': 1, 'latestVideo': null},
            {'platform': 'youtube', 'connected': false, 'totalViews': 0, 'followersCount': 0, 'totalVideosUploaded': 0, 'latestVideo': null},
          ],
        });
      await pumpApp(tester, b, location: '/home');

      expect(find.text('Analytics'), findsNothing);
      expect(find.byKey(const Key('home.analyticsRangeFilter')), findsOneWidget);
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('LinkedIn'), findsOneWidget);
      expect(find.text('YouTube'), findsNothing, reason: 'disconnected YouTube is hidden when IG/LI are connected');
      expect(find.text('Facebook'), findsNothing, reason: 'disconnected Facebook is hidden when IG/LI are connected');
      expect(find.text('5.9K'), findsOneWidget);
      expect(find.text('24K followers'), findsOneWidget);
      expect(find.text('4.5K followers'), findsOneWidget);
      expect(find.text('views'), findsNWidgets(2));
      expect(find.text('3 posts'), findsOneWidget);
      expect(find.textContaining('Unread Inquiries'), findsNothing);
    });

    appTest('tapping Instagram opens Channel Analytics sheet with empty metrics state & timeframe filter', (tester) async {
      final b = seededBackend()
        ..json('GET', '$sm/platform-team/:platform/videos', _videosPayload(_emptyVideos));
      await pumpApp(tester, b, location: '/home');

      await tapVisible(tester, find.text('Instagram'));

      expect(find.text('This Month'), findsWidgets);
      expect(find.text('2 Months'), findsOneWidget);
      expect(find.text('No Instagram account connected'), findsOneWidget);
      expect(find.text('Connect Instagram'), findsOneWidget);
    });

    appTest('connected Platform Hub shows Total Posts, Published, Scheduled, Pending Tasks & searchable Video List', (tester) async {
      final b = seededBackend()
        ..json('GET', '$sm/projects', {
          'success': true,
          'projects': [
            projectJson(accounts: [
              accountJson(id: 'a1', platform: 'linkedin', name: 'Northwind Dental'),
            ]),
          ],
        })
        ..json('GET', '$sm/platform-team/linkedin/videos', _videosPayload({
          ..._emptyVideos,
          'platform': 'linkedin',
          'connected': true,
          'accounts': [
            {'id': 'a1', 'platform': 'linkedin', 'accountName': 'Northwind Dental', 'username': 'northwind'}
          ],
          'totalPosts': 9,
          'publishedCount': 4,
          'scheduledCount': 3,
          'pendingTasksCount': 2,
          'totalViews': 1420,
          'totalVideosUploaded': 1,
          'items': [
            {
              'id': 'vid_1',
              'platform': 'linkedin',
              'socialAccountId': 'a1',
              'title': 'Dental Hygiene Breakdown',
              'caption': 'Daily checklist for healthy gums.',
              'mediaType': 'VIDEO',
              'views': 1420,
              'likes': 88,
              'commentsCount': 12,
              'inquiries': 3,
              'conversions': 1,
              'unread': 1,
            }
          ],
        }))
        ..json('GET', '$sm/platform-team/linkedin/videos/:mediaId/comments', {
          'success': true,
          'data': {
            'mediaId': 'vid_1',
            'platform': 'linkedin',
            'inquiriesCount': 3,
            'conversionsCount': 1,
            'unreadCount': 1,
            'bucketCounts': {'LEAD': 1, 'QUESTION': 0, 'KEYWORD': 0, 'SUPPORT': 0, 'GENERAL': 0},
            'comments': [
              {
                'id': 'c1',
                'authorName': 'ana_buyer',
                'profileUrl': 'https://www.linkedin.com/in/ana_buyer',
                'text': 'What is the price for a consultation?',
                'bucket': 'LEAD',
                'autoReplied': false,
                'dmSent': false,
                'replies': [],
              }
            ],
          },
        });
      await pumpApp(tester, b, location: '/home');
      await tapVisible(tester, find.text('LinkedIn'));

      expect(find.text('Views'), findsOneWidget);
      expect(find.text('Likes'), findsOneWidget);
      expect(find.text('Comments'), findsOneWidget);
      expect(find.text('Followers'), findsOneWidget);
      expect(find.text('Eng. Rate'), findsOneWidget);
      expect(find.text('30d Growth'), findsOneWidget);
      expect(find.text('Total 9'), findsOneWidget);
      expect(find.text('Published 4'), findsOneWidget);
      expect(find.text('Scheduled 3'), findsOneWidget);
      expect(find.text('Tasks 2'), findsOneWidget);
      expect(find.text('Dental Hygiene Breakdown'), findsOneWidget);

      await tester.tap(find.text('Dental Hygiene Breakdown'));
      await settle(tester);

      expect(find.text('Inquiries'), findsOneWidget);
      expect(find.text('Conversions'), findsOneWidget);
      expect(find.text('@ana_buyer'), findsOneWidget);
    });

    appTest('Trend Lab hook tool scores a hook with the server rules for the selected platform', (tester) async {
      final b = seededBackend()
        ..json('POST', '$sm/platform-team/:platform/hooks/score', {
          'success': true,
          'data': {
            'spoken': true,
            'ranked': [
              {'hook': 'Stop flossing less when your gums bleed', 'totalScore': 74, 'grade': 'STRONG', 'formulaName': 'Negative Command', 'recommendations': ['Add an exact number, dollar cost, or named entity.']},
            ],
          },
        });
      await pumpApp(tester, b, location: '/trend-lab/check/hook?projectId=p1');
      await tester.enterText(find.widgetWithText(TextField, 'Hook or opening line'), 'Stop flossing less when your gums bleed');
      await tester.tap(find.text('Score'));
      await settle(tester);
      expect(find.text('74/100 · strong'), findsOneWidget);
      expect(find.text('Shape: Negative Command'), findsOneWidget);
    });
  });
}
