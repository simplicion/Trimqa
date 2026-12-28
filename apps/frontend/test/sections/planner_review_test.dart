import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/data/models/social_post.dart';
import 'package:social_studio_mobile/features/dashboard/home_calendar_sheets.dart';
import 'package:social_studio_mobile/features/dashboard/home_upcoming_calendar.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/planner/calendar_generator_screen.dart';
import 'package:social_studio_mobile/features/planner/detailed_script_screen.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

void main() {
  group('Unified Home Content Calendar', () {
    appTest('format color rules strictly map Video=Red, Carousel=Green, Text=White', (tester) async {
      expect(
        calendarPieceFormatColor(CalendarPiece(id: 'p1', calendarId: 'c1', headline: 'V', contentType: 'Reel')),
        kCalendarVideoRed,
      );
      expect(
        calendarPieceFormatColor(CalendarPiece(id: 'p2', calendarId: 'c1', headline: 'C', contentType: 'Carousel')),
        kCalendarCarouselGreen,
      );
      expect(
        calendarPieceFormatColor(CalendarPiece(id: 'p3', calendarId: 'c1', headline: 'T', contentType: 'Text Post')),
        kCalendarTextWhite,
      );

      expect(
        scheduledPostFormatColor(SocialPost.fromJson({'id': 's1', 'mediaType': 'video'})),
        kCalendarVideoRed,
      );
      expect(
        scheduledPostFormatColor(SocialPost.fromJson({'id': 's2', 'mediaType': 'carousel'})),
        kCalendarCarouselGreen,
      );
      expect(
        scheduledPostFormatColor(SocialPost.fromJson({'id': 's3', 'mediaType': 'text'})),
        kCalendarTextWhite,
      );
    });

    appTest('Home embeds Content Calendar with 3-dot menu (no header + button) and AI Auto Post strip', (tester) async {
      final b = seededBackend()
        ..json('GET', '$sm/content-calendar', {
          'calendars': [calendarJson()],
        });
      await pumpApp(tester, b, location: '/home');
      await settle(tester);

      await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);

      expect(find.byType(HomeUpcomingCalendar), findsOneWidget);
      expect(find.text('Content Calendar'), findsOneWidget);
      expect(find.text('Upcoming & planned content'), findsOneWidget);
      expect(find.byKey(const Key('homeCalendar.menu')), findsOneWidget);
      expect(find.byTooltip('Add post / carousel / video'), findsNothing);
      expect(find.byKey(const Key('homeCalendar.selectDatesBtn')), findsNothing);
      expect(find.byKey(const Key('homeCalendar.holdHintStrip')), findsOneWidget);
    });

    appTest('date tap opens 2-tab Bottom Sheet defaulting to Upcoming and toggling to Content Calendar', (tester) async {
      final now = DateTime.now();
      final scheduledIso = DateTime(now.year, now.month, 2, 10, 0).toUtc().toIso8601String();
      final pieceOnDay2 = {
        ...pieceJson(),
        'id': 'piece_day2',
        'headline': 'Day 2 Planned Carousel',
        'contentType': 'Carousel',
        'dateScheduled': scheduledIso,
      };
      final b = seededBackend()
        ..json('GET', '$sm/posts', {
          'success': true,
          'posts': [
            postJson(
              id: 'post_day2',
              title: 'Day 2 Scheduled Video',
              status: 'scheduled',
              scheduledFor: scheduledIso,
            ),
          ],
        })
        ..json('GET', '$sm/content-calendar', {
          'calendars': [calendarJson()],
        })
        ..json('GET', '$sm/content-calendar/:id', {
          'calendar': calendarJson(),
          'pieces': [pieceOnDay2],
        });

      await pumpApp(tester, b, location: '/home');
      await settle(tester);
      await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);

      await tapVisible(tester, find.byKey(const Key('calendarDay.2')));
      await settle(tester);

      expect(find.byKey(const Key('homeCalendar.daySheet')), findsOneWidget);
      expect(find.byKey(const Key('daySheet.tab.upcoming')), findsOneWidget);
      expect(find.byKey(const Key('daySheet.tab.calendar')), findsOneWidget);
      expect(find.byKey(const Key('calendarDaySheet.addPost')), findsOneWidget);

      // Defaults to Upcoming
      expect(find.text('Day 2 Scheduled Video'), findsOneWidget);
      expect(find.text('Day 2 Planned Carousel'), findsNothing);

      // Switch to Content Calendar tab
      await tester.tap(find.byKey(const Key('daySheet.tab.calendar')));
      await settle(tester);
      expect(find.text('Day 2 Planned Carousel'), findsOneWidget);

      // + Add offers both Schedule Post and Add Calendar Piece when a calendar exists
      await tester.tap(find.byKey(const Key('calendarDaySheet.addPost')));
      await settle(tester);
      expect(find.text('Schedule Post'), findsOneWidget);
      expect(find.text('Add Calendar Piece'), findsOneWidget);
    });

    appTest('multi-date Select Dates -> Select All opens creative Bottom Sheet & supports bulk Delete', (tester) async {
      final now = DateTime.now();
      final scheduledIso =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-02';
      final b = seededBackend()
        ..json('GET', '$sm/content-calendar/:id', {
          'calendar': calendarJson(),
          'pieces': [
            {...pieceJson(), 'dateScheduled': scheduledIso},
          ],
        })
        ..json('POST', '$sm/content-calendar/cal1/pieces/bulk-delete', {
          'deletedCount': 1,
          'deletedIds': ['piece1'],
        });
      await pumpApp(tester, b, location: '/home');
      await settle(tester);
      await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);

      // Hold any date with content to enter selection mode & select it, then tap All -> creative Bottom Sheet
      await tester.ensureVisible(find.byKey(const Key('calendarDay.2')));
      await settle(tester);
      await tester.longPress(find.byKey(const Key('calendarDay.2')));
      await settle(tester);

      expect(find.byKey(const Key('homeCalendar.selectionBar')), findsOneWidget);
      expect(find.byKey(const Key('homeCalendar.manageSelectionBtn')), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('homeCalendar.selectAllBtn')));
      await settle(tester);

      // Creative Bottom Sheet opens (without expanding 30+ chips onto Home)
      expect(find.byKey(const Key('homeCalendar.selectionSheet')), findsOneWidget);
      expect(find.byKey(const Key('calendar.deleteSelectedBtn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('calendar.deleteSelectedBtn')));
      await settle(tester);

      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await settle(tester);

      expect(b.last('POST', '$sm/content-calendar/cal1/pieces/bulk-delete')?.json, {
        'pieceIds': ['piece1'],
      });
    });

    appTest('PageView horizontal swipe transitions months smoothly', (tester) async {
      await pumpApp(tester, seededBackend(), location: '/home');
      await settle(tester);
      await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);

      final pager = find.byKey(const Key('homeCalendar.monthPager'));
      expect(pager, findsOneWidget);
      await tester.drag(pager, const Offset(-320, 0));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    appTest('empty calendar state on Home offers Generate button opening CalendarGeneratorScreen', (tester) async {
      final b = seededBackend()..json('GET', '$sm/content-calendar', {'calendars': []});
      await pumpApp(tester, b, location: '/home');
      await settle(tester);
      await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);

      await tapVisible(tester, find.widgetWithText(FilledButton, 'Generate'));
      await settle(tester);
      expect(find.byType(CalendarGeneratorScreen), findsOneWidget);
    });

    appTest('generator includes Text posts per day stepper alongside Reels and Carousels', (tester) async {
      final b = seededBackend();
      await pumpApp(tester, b, location: '/planner/new');
      await settle(tester);
      expect(find.byType(CalendarGeneratorScreen), findsOneWidget);
      expect(find.text('Reels per day:'), findsOneWidget);
      expect(find.text('Carousels per day:'), findsOneWidget);
      expect(find.text('Text posts per day:'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('planner.textPostsPlus')));
      await tester.tap(find.byKey(const Key('planner.textPostsPlus')));
      await settle(tester);
      expect(find.text('3 / day'), findsOneWidget);
    });

    appTest('legacy /planner redirects to Home unified calendar', (tester) async {
      final b = seededBackend();
      await pumpApp(tester, b, location: '/planner');
      await settle(tester);
      expect(find.byType(StudioDashboardScreen), findsOneWidget);
    });

    appTest('piece status change PUTs to the piece', (tester) async {
      final b = seededBackend()..json('PUT', '$sm/content-calendar/:id/pieces/:pieceId', {'piece': pieceJson()});
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);
      await tester.tap(find.text('3 myths about shipping'));
      await settle(tester);
      await tester.tap(find.text('Ready').last);
      await settle(tester);
      await tester.tap(find.text('In progress').last);
      await settle(tester);
      expect(b.last('PUT', '$sm/content-calendar/cal1/pieces/piece1')!.json, {'status': 'in_progress'});
    });

    appTest('piece "View detailed script" button opens DetailedScriptScreen via /planner/script', (tester) async {
      final b = seededBackend();
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);
      await tester.tap(find.text('3 myths about shipping'));
      await settle(tester);
      expect(find.text('View detailed script'), findsOneWidget);
      await tester.tap(find.text('View detailed script'));
      await settle(tester);
      expect(find.byType(DetailedScriptScreen), findsOneWidget);
    });

    appTest('day sheet "Full script" button opens DetailedScriptScreen via /planner/script', (tester) async {
      final b = seededBackend();
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);
      expect(find.text('Full script'), findsOneWidget);
      expect(find.text('Shoot with Teleprompter'), findsOneWidget);
      expect(find.text('Create with 2D Studio'), findsOneWidget);
      await tester.tap(find.text('Full script'));
      await settle(tester);
      expect(find.byType(DetailedScriptScreen), findsOneWidget);
    });

    appTest('day sheet "Create with 2D Studio" opens Create2dVideoSheet prefilled with calendar piece script', (tester) async {
      final b = seededBackend()
        ..json('GET', '/api/v1/video-agent/accounts', {
          'success': true,
          'defaultProvider': 'ANTIGRAVITY',
          'hasConnectedAgent': true,
          'accounts': [
            {
              'provider': 'ANTIGRAVITY',
              'connected': true,
              'status': 'CONNECTED',
              'isDefault': true,
              'accountLabel': 'creator@trimqa.app',
            },
          ],
        });
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);

      await tester.tap(find.text('Create with 2D Studio'));
      await settle(tester);

      expect(find.text('AI 2D Studio'), findsOneWidget);
      final promptField = tester.widget<TextField>(find.byKey(const Key('videoAgent.promptField')));
      expect(promptField.controller?.text, contains('Hook: you have been lied to'));
      expect(promptField.controller?.text, contains('3 myths about shipping'));
    });
  });
}

