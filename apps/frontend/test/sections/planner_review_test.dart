import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/data/models/social_post.dart';
import 'package:social_studio_mobile/features/dashboard/home_calendar_sheets.dart';
import 'package:social_studio_mobile/features/dashboard/home_upcoming_calendar.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/planner/calendar_detail_screen.dart';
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
      expect(find.text('Upcoming & planned content'), findsNothing);
      final countsFinder = find.byKey(const Key('homeCalendar.countsSummary'));
      expect(countsFinder, findsOneWidget);
      expect(tester.widget<Text>(countsFinder).data, contains('Plan '));
      expect(tester.widget<Text>(countsFinder).data, contains('Scheduled '));
      expect(find.byKey(const Key('homeCalendar.menu')), findsOneWidget);
      expect(find.byTooltip('Add post / carousel / video'), findsNothing);
      expect(find.byKey(const Key('homeCalendar.selectDatesBtn')), findsNothing);
      expect(find.byKey(const Key('homeCalendar.holdHintStrip')), findsOneWidget);

      // Tapping 3-dot opens calendar bottom sheet with breakdown & actions
      await tester.tap(find.byKey(const Key('homeCalendar.menu')));
      await settle(tester);
      expect(find.byKey(const Key('homeCalendar.optionsSheet')), findsOneWidget);
      expect(find.textContaining('Reels:'), findsOneWidget);
      expect(find.textContaining('Carousels:'), findsOneWidget);
      expect(find.textContaining('Text Posts:'), findsOneWidget);
      expect(find.byKey(const Key('homeCalendar.action.regenerate')), findsOneWidget);
      expect(find.text('Regenerate calendar'), findsOneWidget);
      expect(find.byKey(const Key('homeCalendar.action.extend')), findsOneWidget);
      expect(find.byKey(const Key('homeCalendar.action.delete')), findsOneWidget);

      // Tapping Regenerate calendar opens CalendarGeneratorScreen in replace mode for the same calendar
      await tester.tap(find.byKey(const Key('homeCalendar.action.regenerate')));
      await settle(tester);
      expect(find.text('Regenerate calendar'), findsOneWidget);
      expect(find.text('Regenerate 30-Day Calendar'), findsOneWidget);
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
      expect(
        find.descendant(
          of: find.byKey(const Key('homeCalendar.daySheet')),
          matching: find.text('Day 2 Scheduled Video'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('homeCalendar.daySheet')),
          matching: find.text('Day 2 Planned Carousel'),
        ),
        findsNothing,
      );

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

    appTest('day sheet shows compact Automation + Remove button when automation is applied & removes cleanly', (tester) async {
      final futureDay = DateTime.now().add(const Duration(days: 3));
      final futureIso = futureDay.toUtc().toIso8601String();
      final pieceA = {
        ...pieceJson(),
        'id': 'piece_auto_1',
        'headline': 'Automated Reel',
        'contentType': 'Reel',
        'dateScheduled': futureIso,
      };
      final pieceB = {
        ...pieceJson(),
        'id': 'piece_new_2',
        'headline': 'Newly Added Text',
        'contentType': 'Text Post',
        'dateScheduled': futureIso,
      };
      final b = seededBackend()
        ..json('GET', '$sm/content-calendar', {'calendars': [calendarJson()]})
        ..json('GET', '$sm/content-calendar/:id', {
          'calendar': calendarJson(),
          'pieces': [pieceA, pieceB],
        })
        ..json('GET', '/api/v1/video-agent/calendar-automation/:calendarId', {
          'calendarId': 'cal1',
          'projectId': 'p1',
          'defaultTimezone': 'UTC',
          'automations': [
            {
              'id': 'auto_1',
              'calendarId': 'cal1',
              'calendarPieceId': 'piece_auto_1',
              'projectId': 'p1',
              'enabled': true,
              'contentType': 'video',
              'status': 'SCHEDULED',
              'targetPlatforms': ['instagram'],
            },
          ],
          'connectedAccounts': [],
        })
        ..json('DELETE', '/api/v1/video-agent/calendar-automation/:calendarId/pieces', {
          'removedCount': 1,
        });

      await pumpApp(tester, b, location: '/home');
      await settle(tester);
      await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);

      if (futureDay.month != DateTime.now().month) {
        await tester.tap(find.byTooltip('Next month'));
        await settle(tester);
      }

      await tapVisible(tester, find.byKey(Key('calendarDay.${futureDay.day}')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('daySheet.tab.calendar')));
      await settle(tester);

      expect(find.byKey(const Key('daySheet.automationBanner')), findsOneWidget);
      expect(find.text('Automation'), findsOneWidget);
      expect(find.byKey(const Key('daySheet.removeAutomation')), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
      expect(find.text('Apply Automation'), findsNothing);

      await tester.tap(find.byKey(const Key('daySheet.removeAutomation')));
      await settle(tester);
      expect(
        b.last('DELETE', '/api/v1/video-agent/calendar-automation/cal1/pieces')?.json,
        {'calendarPieceIds': ['piece_auto_1']},
      );
      expect(find.byKey(const Key('daySheet.automationBanner')), findsNothing);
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

    appTest('deselecting last date auto-exits selection mode; selection sheet shows piece details, opens PieceSheet on tap & toggles on hold', (tester) async {
      final now = DateTime.now();
      final scheduledIso =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-02';
      final detailedReel = {
        ...pieceJson(),
        'id': 'piece_det_1',
        'contentType': 'Reel',
        'platform': 'instagram',
        'headline': 'Stop Making Slow Renders',
        'postingTimeTz': '6:30 PM',
        'videoScriptOrHooks': jsonEncode({
          'schema': 'autopilot.v1',
          'format': 'reel',
          'spokenHook': 'Your renders take 10 minutes because of one flag.',
          'script': {
            'estimatedDurationSec': 45,
            'hook': 'Your renders take 10 minutes because of one flag.',
            'body': [
              {'beat': 'Cache your composition bundle cleanly.'},
            ],
            'cta': 'Follow for more tips.',
          },
        }),
      };
      final detailedCarousel = {
        ...pieceJson(),
        'id': 'piece_det_2',
        'contentType': 'Carousel',
        'platform': 'instagram',
        'headline': '5 Hooks That Double Watch Time',
        'postingTimeTz': '8:00 PM',
        'videoScriptOrHooks': jsonEncode({
          'schema': 'autopilot.v1',
          'format': 'carousel',
          'carouselBrief': {
            'slides': [
              {'headline': 'Slide 1', 'body': 'Hook'},
              {'headline': 'Slide 2', 'body': 'Proof'},
              {'headline': 'Slide 3', 'body': 'CTA'},
            ],
          },
        }),
      };
      final b = seededBackend()
        ..json('GET', '$sm/content-calendar/:id', {
          'calendar': calendarJson(),
          'pieces': [
            {...detailedReel, 'dateScheduled': scheduledIso},
            {...detailedCarousel, 'dateScheduled': scheduledIso},
          ],
        });
      await pumpApp(tester, b, location: '/home');
      await settle(tester);
      await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);

      // Hold day 2 to select, then tap day 2 to deselect -> selection mode exits automatically!
      await tester.ensureVisible(find.byKey(const Key('calendarDay.2')));
      await settle(tester);
      await tester.longPress(find.byKey(const Key('calendarDay.2')));
      await settle(tester);
      expect(find.byKey(const Key('homeCalendar.selectionBar')), findsOneWidget);
      expect(find.byKey(const Key('homeCalendar.manageSelectionBtn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('calendarDay.2')));
      await settle(tester);
      expect(find.byKey(const Key('homeCalendar.selectionBar')), findsNothing);
      expect(find.byKey(const Key('homeCalendar.holdHintStrip')), findsOneWidget);

      // Hold day 2 again -> open Actions sheet -> verify detailed metadata, tap->PieceSheet, hold->toggle select
      await tester.longPress(find.byKey(const Key('calendarDay.2')));
      await settle(tester);
      await tapVisible(tester, find.byKey(const Key('homeCalendar.manageSelectionBtn')));
      await settle(tester);

      expect(find.byKey(const Key('homeCalendar.selectionSheet')), findsOneWidget);
      expect(find.textContaining('Video · instagram · 45s · 6:30 PM'), findsOneWidget);
      expect(find.textContaining('Carousel · instagram · 3 slides · 8:00 PM'), findsOneWidget);

      // Long-press piece 1 deselects just piece 1 (from 2 selected -> 1 selected)
      expect(find.text('2 items selected'), findsOneWidget);
      await tester.longPress(find.byKey(const Key('selectionSheet.piece.piece_det_1')));
      await settle(tester);
      expect(find.text('1 item selected'), findsOneWidget);

      // Tap piece 1 opens full PieceSheet with content & regenerate/edit controls
      await tester.tap(find.byKey(const Key('selectionSheet.piece.piece_det_1')));
      await settle(tester);
      expect(find.byType(PieceSheet), findsOneWidget);
      expect(find.textContaining('Cache your composition bundle cleanly.'), findsOneWidget);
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

    appTest('piece sheet omits Status dropdown & Master SOP card and keeps Why this is timely collapsed until tapped', (tester) async {
      final trendPiece = {
        ...pieceJson(),
        'trend': {
          'id': 'tr1',
          'title': 'AI Workflow Spike',
          'whyNow': 'Rising 3x this week in developer searches.',
          'audienceQuestions': ['How do I start?'],
          'sourceUrls': ['https://example.com/trend'],
        },
      };
      final b = seededBackend()
        ..json('GET', '$sm/content-calendar/:id', {'calendar': calendarJson(), 'pieces': [trendPiece]});
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);
      await tester.tap(find.text('3 myths about shipping'));
      await settle(tester);

      expect(find.text('MASTER SOP CREATIVE STRATEGY'), findsNothing);
      expect(find.text('Status'), findsNothing);
      expect(find.text('WHY THIS IS TIMELY'), findsOneWidget);
      expect(find.text('Rising 3x this week in developer searches.'), findsNothing);

      await tester.tap(find.byKey(const Key('pieceSheet.whyTimelyToggle')));
      await settle(tester);
      expect(find.text('Rising 3x this week in developer searches.'), findsOneWidget);
    });

    appTest('piece "View detailed script" opens DetailedScriptScreen with concise Record button', (tester) async {
      final scriptedPiece = {
        ...pieceJson(),
        'videoScriptOrHooks': jsonEncode({
          'schema': 'autopilot.v1',
          'format': 'reel',
          'spokenHook': 'Stop guessing your shipping pipeline',
          'script': {
            'hook': 'Stop guessing your shipping pipeline',
            'body': [
              {'beat': 'Myth one slows every release down.'},
              {'beat': 'Myth two breaks CI caching.'},
            ],
            'cta': 'Follow for daily systems.',
          },
        }),
      };
      final b = seededBackend()
        ..json('GET', '$sm/content-calendar/:id', {'calendar': calendarJson(), 'pieces': [scriptedPiece]});
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);
      await tester.tap(find.text('3 myths about shipping'));
      await settle(tester);
      expect(find.text('View detailed script'), findsOneWidget);
      await tester.tap(find.text('View detailed script'));
      await settle(tester);
      expect(find.byType(DetailedScriptScreen), findsOneWidget);
      expect(find.text('Record'), findsOneWidget);
      expect(find.text('Record with teleprompter'), findsNothing);
    });

    appTest('reel day card keeps only 3 buttons: Brief, Shoot, and Create with 2D Studio', (tester) async {
      final b = seededBackend();
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);
      expect(find.text('Brief'), findsOneWidget);
      expect(find.text('Shoot'), findsOneWidget);
      expect(find.text('Create with 2D Studio'), findsOneWidget);
      expect(find.text('Full script'), findsNothing);
      expect(find.text('Shoot with Teleprompter'), findsNothing);
    });

    appTest('text post brief shows only Title, Content & Create Post opening composer prefilled as text post', (tester) async {
      final textPiece = {
        ...pieceJson(),
        'id': 'piece_txt_1',
        'contentType': 'Text Post',
        'platform': 'linkedin',
        'headline': '3 Lessons from 100 Shipped Features',
        'adCopyFull': 'Shipping fast matters.\n\nKeep feedback loops short 🚀',
        'videoScriptOrHooks': '',
      };
      final b = seededBackend()
        ..json('GET', '$sm/content-calendar/:id', {'calendar': calendarJson(), 'pieces': [textPiece]});
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);
      expect(find.text('Brief'), findsOneWidget);
      expect(find.text('Shoot'), findsNothing);
      expect(find.text('Create with 2D Studio'), findsNothing);
      expect(find.text('Full script'), findsNothing);

      await tester.tap(find.text('3 Lessons from 100 Shipped Features'));
      await settle(tester);
      expect(find.text('TITLE'), findsOneWidget);
      expect(find.text('CONTENT'), findsOneWidget);
      expect(find.byKey(const Key('pieceSheet.createTextPostBtn')), findsOneWidget);
      expect(find.text('View detailed script'), findsNothing);

      await tester.tap(find.byKey(const Key('pieceSheet.createTextPostBtn')));
      await settle(tester);
      expect(find.text('New post'), findsOneWidget);
    });

    appTest('piece sheet Delete icon confirms and sends DELETE for calendar piece', (tester) async {
      final textPiece = {
        ...pieceJson(),
        'id': 'piece_del_1',
        'contentType': 'Text Post',
        'platform': 'linkedin',
        'headline': 'Draft to Remove',
        'adCopyFull': 'Short note',
        'videoScriptOrHooks': '',
      };
      final b = seededBackend()
        ..json('GET', '$sm/content-calendar/:id', {'calendar': calendarJson(), 'pieces': [textPiece]})
        ..json('DELETE', '$sm/content-calendar/:id/pieces/:pieceId', {'success': true});
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('2').first);
      await settle(tester);
      await tester.tap(find.text('Draft to Remove'));
      await settle(tester);

      expect(find.byKey(const Key('pieceSheet.deleteBtn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('pieceSheet.deleteBtn')));
      await settle(tester);
      expect(find.text('Delete from calendar?'), findsOneWidget);
      await tester.tap(find.text('Delete').last);
      await settle(tester);

      expect(b.calls('DELETE', '$sm/content-calendar/cal1/pieces/piece_del_1'), hasLength(1));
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

