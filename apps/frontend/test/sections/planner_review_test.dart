import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/widgets/universal_skeleton.dart';
import 'package:social_studio_mobile/features/planner/calendar_detail_screen.dart';
import 'package:social_studio_mobile/features/planner/calendar_generator_screen.dart';
import 'package:social_studio_mobile/features/planner/detailed_script_screen.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

void main() {
  group('Calendar', () {
    appTest('loads single active calendar inline with Content Calendar header, add & menu, without switcher dropdown', (tester) async {
      final b = seededBackend();
      final gate = b.hold('GET', '$sm/content-calendar', {
        'calendars': [
          calendarJson(),
        ],
      });
      final h = await pumpApp(tester, b);
      h.router.go('/planner');
      await settle(tester);
      expect(find.byType(UniversalSkeleton), findsWidgets);
      gate.complete();
      await settle(tester);

      // Loads first active calendar inline on Calendar tab with clean single-calendar header
      expect(find.byType(CalendarDetailScreen), findsOneWidget);
      expect(find.byTooltip('Switch to Week List'), findsNothing);
      expect(find.byKey(const Key('calendar.selectorDropdown')), findsNothing);
      expect(find.text('Content Calendar'), findsWidgets);
      expect(find.byTooltip('Add post / carousel / video'), findsOneWidget);
    });

    appTest('multi-date Select Dates supports Select All and bulk Delete across selected pieces', (tester) async {
      final b = seededBackend()
        ..json('POST', '$sm/content-calendar/cal1/pieces/bulk-delete', {
          'deletedCount': 1,
          'deletedIds': ['piece1'],
        });
      await pumpApp(tester, b, location: '/planner/cal1');
      await tester.tap(find.text('Select Dates'));
      await settle(tester);

      await tester.tap(find.text('Select All (1)'));
      await settle(tester);

      expect(find.byKey(const Key('calendar.deleteSelectedBtn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('calendar.deleteSelectedBtn')));
      await settle(tester);

      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await settle(tester);

      expect(b.last('POST', '$sm/content-calendar/cal1/pieces/bulk-delete')?.json, {
        'pieceIds': ['piece1'],
      });
    });

    appTest('generator includes Text posts per day stepper alongside Reels and Carousels', (tester) async {
      final b = seededBackend()..json('GET', '$sm/content-calendar', {'calendars': []});
      await pumpApp(tester, b, location: '/planner');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Generate calendar'));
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

    appTest('empty planner offers "Generate calendar"', (tester) async {
      final b = seededBackend()..json('GET', '$sm/content-calendar', {'calendars': []});
      await pumpApp(tester, b, location: '/planner');
      expect(find.text('No content calendars yet'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Generate calendar'));
      await settle(tester);
      expect(find.byType(CalendarGeneratorScreen), findsOneWidget);
    });

    appTest('planner error offers retry', (tester) async {
      final b = seededBackend()..on('GET', '$sm/content-calendar', (_) => FakeResponse.json({'error': 'LLM quota exceeded'}, status: 500));
      await pumpApp(tester, b, location: '/planner');
      expect(find.text('LLM quota exceeded'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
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

