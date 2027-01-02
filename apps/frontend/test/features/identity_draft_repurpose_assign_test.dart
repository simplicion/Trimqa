import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/network/social_api_client.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/core/util/json.dart';
import 'package:social_studio_mobile/features/trend_lab/brand_ideas_sheet.dart';
import 'package:social_studio_mobile/features/trend_lab/draft_post_sheet.dart';
import 'package:social_studio_mobile/features/trend_lab/repurpose_ideas_sheet.dart';
import 'package:social_studio_mobile/features/trend_lab/trend_lab_sheet.dart';

class _MemKv implements KeyValueStore {
  final Map<String, String> _m = {};
  @override
  Future<void> delete(String key) async => _m.remove(key);
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
}

class _FakeStudioApi extends SocialApi {
  _FakeStudioApi() : super(ApiClient(tokens: TokenStore(_MemKv())));

  Json? lastIdentityRequest;
  Json? lastDraftRequest;
  Json? lastDiscoverRequest;
  Json? lastAssignRequest;

  @override
  Future<Json> generateFromIdentity(String projectId, Json body) async {
    lastIdentityRequest = body;
    final outType = jStrOr(body['outputType'], 'short_video');
    if (outType == 'calendar_plan') {
      final days = jInt(body['days']) ?? 30;
      return {
        'outputType': 'calendar_plan',
        'days': days,
        'newsSources': [
          {'title': '2026 Cardiology Screening Update', 'url': 'https://news.example.com/1'},
        ],
        'pieces': List.generate(
          days,
          (i) => {
            'dayOffset': i,
            'platform': i.isEven ? 'instagram' : 'linkedin',
            'format': i.isEven ? 'reel' : 'text',
            'contentType': i.isEven ? 'Reel' : 'Text Post',
            'pillar': 'Preventive Health',
            'headline': 'Day ${i + 1}: Heart Myth Check',
            'hook': 'Ask your doctor about ApoB #${i + 1}',
            'hookScore': 86,
            'scriptBeats': ['Open with cholesterol myth', 'Explain ApoB in 1 sentence'],
            'loopLine': 'Keep that heart panel clear.',
            'caption': 'Preventive clarity for busy pros.',
            'cta': 'Comment CHECKLIST',
            'hashtags': ['#hearthealth'],
            'newsSourceTitle': '2026 Cardiology Screening Update',
          },
        ),
      };
    }

    return {
      'outputType': outType,
      'platform': 'instagram',
      'newsSources': [
        {'title': '2026 Medical AI & Patient Trust Update', 'url': 'https://news.example.com/2'},
      ],
      'draft': {
        'format': outType == 'carousel' ? 'carousel' : outType == 'text' ? 'text' : 'video',
        'title': 'Generated Identity Video Script',
        'hooks': [
          {'hook': 'Stop skipping this 1 yearly blood marker', 'totalScore': 88},
        ],
        'script': {
          'totalSeconds': 45,
          'teleprompterText': 'Stop skipping this 1 yearly blood marker.\n\nMost panels never measure ApoB.',
        },
        'slides': outType == 'carousel'
            ? [
                {'headline': 'Slide 1 Hook', 'body': 'Check ApoB.'},
                {'headline': 'Slide 2 Action', 'body': 'Ask at checkup.'},
              ]
            : const [],
        'caption': 'Save this before your annual physical.\n\nComment LABS.',
        'cta': 'Comment LABS',
        'hashtags': ['#hearthealth'],
      },
    };
  }

  @override
  Future<Json> platformAi(String platform, String tool, Json body) async {
    lastDraftRequest = body;
    return {
      'draft': {
        'format': body['format'] ?? 'video',
        'title': 'Drafted Idea Title',
        'hooks': [
          {'hook': 'Why 70% of beginners edit too slowly', 'totalScore': 84},
        ],
        'script': {
          'totalSeconds': 45,
          'teleprompterText': 'Why 70% of beginners edit too slowly.\n\nTrim silence before color grading.',
        },
        'slides': const [],
        'caption': 'Cut twice as fast with templates.\n\nComment EDIT.',
        'cta': 'Comment EDIT',
        'hashtags': ['#editing'],
      },
    };
  }

  @override
  Future<Json> discoverIdeas(String platform, {required String input, String? projectId}) async {
    lastDiscoverRequest = {'platform': platform, 'input': input, 'projectId': projectId};
    return {
      'webSources': [
        {'title': '2026 Social Creators Report', 'url': 'https://news.example.com/report'},
      ],
      'ideas': [
        {
          'title': 'Why Short Hooks Beat Intros',
          'hook': 'Delete the first 2 seconds of your Reel',
          'summary': 'Cut greetings immediately to lift non-follower reach.',
          'angle': 'Retention math',
        },
      ],
    };
  }

  @override
  Future<Json> getCalendarSlotAvailability(String projectId) async => {
        'calendarId': 'cal_dec',
        'calendarName': 'December Master Calendar',
        'occupiedDates': {'2026-12-29': 1, '2026-12-31': 1},
        'suggestedNextEmptyStart': '2027-01-01',
      };

  @override
  Future<Json> assignToCalendar(
    String projectId, {
    required List<Json> pieces,
    String? startDate,
    bool skipOccupiedDates = true,
  }) async {
    lastAssignRequest = {
      'projectId': projectId,
      'count': pieces.length,
      'startDate': startDate,
      'skipOccupiedDates': skipOccupiedDates,
    };
    return {
      'calendarId': 'cal_dec',
      'assignedCount': pieces.length,
      'assignedDates': ['2027-01-01'],
      'pieces': [
        {'id': 'new_p1'},
      ],
    };
  }
}

Widget _wrap(Widget child, _FakeStudioApi api) {
  return ProviderScope(
    overrides: [socialApiProvider.overrideWithValue(api)],
    child: MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('TrendLabSheet displays Generate from Identity card label', (tester) async {
    final api = _FakeStudioApi();
    await tester.pumpWidget(_wrap(const TrendLabSheet(projectId: 'p1'), api));
    await tester.pumpAndSettle();

    expect(find.text('Generate from Identity'), findsOneWidget);
    expect(find.text('Generate from Brand Identity'), findsNothing);
  });

  testWidgets('BrandIdeasSheet guided 3-step flow generates Single Video Script + 30-day Plan and opens AssignToCalendarSheet', (tester) async {
    tester.view.physicalSize = const Size(900, 1700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final api = _FakeStudioApi();
    await tester.pumpWidget(_wrap(const BrandIdeasSheet(projectId: 'p1'), api));
    await tester.pumpAndSettle();

    // Step 1 -> Goal Picker
    expect(find.text('Video Script (Short or Long)'), findsOneWidget);
    expect(find.text('Calendar Content Plan (7 / 14 / 30 Days)'), findsOneWidget);

    // Pick Video Script -> Step 2 Customize
    await tester.tap(find.text('Video Script (Short or Long)'));
    await tester.pumpAndSettle();
    expect(find.text('Autonomous (Latest Niche News)'), findsOneWidget);

    // Generate Single Video Script -> Step 3 renders full ContentActionDock
    await tester.tap(find.widgetWithText(FilledButton, 'Generate from Identity'));
    await tester.pumpAndSettle();
    expect(api.lastIdentityRequest?['outputType'], 'short_video');
    expect(find.text('Live Industry Context (1)'), findsOneWidget);
    expect(find.text('Shoot'), findsOneWidget);
    expect(find.text('AI Video'), findsOneWidget);
    expect(find.text('Add to Calendar'), findsOneWidget);
    expect(find.text('Save to Library'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);

    // Navigate back to Step 1 and run 30-day Calendar Plan -> Assign to Calendar Sheet
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Calendar Content Plan (7 / 14 / 30 Days)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate 30-Day Plan'));
    await tester.pumpAndSettle();

    expect(api.lastIdentityRequest?['outputType'], 'calendar_plan');
    expect(api.lastIdentityRequest?['days'], 30);
    expect(find.text('Assign 30 Days to Empty Calendar Slots'), findsOneWidget);

    await tester.tap(find.text('Assign 30 Days to Empty Calendar Slots'));
    await tester.pumpAndSettle();

    expect(find.text('Assign Plan to Calendar'), findsOneWidget);
    expect(find.text('Skip dates that already have content'), findsOneWidget);
    await tester.tap(find.text('Assign 30 Days to Calendar'));
    await tester.pumpAndSettle();
    expect(api.lastAssignRequest?['count'], 30);
    expect(api.lastAssignRequest?['skipOccupiedDates'], true);
    expect(api.lastAssignRequest?['startDate'], '2027-01-01');
  });

  testWidgets('DraftPostSheet & RepurposeIdeasSheet expose live niche news + full ContentActionDock without overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final api = _FakeStudioApi();

    // 1. DraftPostSheet
    await tester.pumpWidget(_wrap(const DraftPostSheet(projectId: 'p1', initialIdea: 'Explain 3 editing speed tricks'), api));
    await tester.pumpAndSettle();
    expect(find.text('Ground with latest niche news'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, -350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Write It'));
    await tester.pumpAndSettle();

    expect(api.lastDraftRequest?['useLatestNews'], true);
    await tester.drag(find.byType(ListView).first, const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(find.text('Shoot'), findsOneWidget);
    expect(find.text('AI Video'), findsOneWidget);
    expect(find.text('Add to Calendar'), findsOneWidget);
    expect(find.text('Save to Library'), findsOneWidget);

    // 2. RepurposeIdeasSheet -> Latest Niche News -> Video Output Sheet Dock
    await tester.pumpWidget(_wrap(const RepurposeIdeasSheet(projectId: 'p1'), api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Latest Niche News'));
    await tester.pumpAndSettle();
    expect(api.lastDiscoverRequest?['input'], '__AUTONOMOUS_IDENTITY_NEWS__');
    expect(find.text('Why Short Hooks Beat Intros'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Short Video'));
    await tester.pumpAndSettle();

    expect(find.text('Shoot'), findsOneWidget);
    expect(find.text('AI Video'), findsOneWidget);
    expect(find.text('Add to Calendar'), findsOneWidget);
    expect(find.text('Save to Library'), findsOneWidget);
  });
}
