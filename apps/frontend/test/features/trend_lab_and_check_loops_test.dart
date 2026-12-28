import 'dart:convert';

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
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/data/models/trend_report.dart';
import 'package:social_studio_mobile/features/command_center/check_tab.dart';
import 'package:social_studio_mobile/features/trend_lab/create_script_sheet.dart';
import 'package:social_studio_mobile/features/trend_lab/trend_script_screen.dart';

class _MemKv implements KeyValueStore {
  final Map<String, String> _m = {};
  @override
  Future<void> delete(String key) async => _m.remove(key);
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
}

class _FakeSocialApi extends SocialApi {
  _FakeSocialApi() : super(ApiClient(tokens: TokenStore(_MemKv())));

  int platformToolCalls = 0;

  @override
  Future<Json> platformTool(String platform, String tool, Json body) async {
    platformToolCalls++;
    if (tool == 'hooks/score') {
      final hooks = (body['hooks'] as List?) ?? const [];
      final h = hooks.isNotEmpty ? hooks.first.toString() : '';
      final isImproved = h.contains('68%');
      return {
        'ranked': [
          {
            'hook': h,
            'totalScore': isImproved ? 89 : 38,
            'grade': isImproved ? 'STRONG' : 'WEAK',
            'formulaName': 'Specific number + risk',
            'recommendations': isImproved ? <String>[] : ['Lead with concrete stakes under 3 seconds.'],
          },
        ],
      };
    }
    if (tool == 'check/reaction') {
      final text = (body['text'] ?? '').toString();
      final isImproved = text.contains('50%');
      return {
        'outlook': {'label': isImproved ? 'above' : 'below', 'method': 'heuristic', 'confidence': 'low', 'note': 'Early estimate'},
        'craft': {
          'score': isImproved ? 86 : 44,
          'hook': {'score': isImproved ? 88 : 40, 'recommendations': <String>[]},
          'lintFails': <String>[],
        },
        'panel': {
          'scrollStop': isImproved ? 4.5 : 2.1,
          'readThrough': isImproved ? 4.2 : 2.0,
          'disagreement': 0.5,
          'actions': {'save': isImproved ? 50 : 0, 'share': isImproved ? 30 : 0, 'comment': 20, 'follow': 0, 'skip': isImproved ? 0 : 80},
          'personas': [
            {'persona': 'Founder', 'scrollStop': isImproved ? 5 : 2, 'action': isImproved ? 'save' : 'skip', 'reason': 'Specific number', 'comment': ''},
          ],
          'confusions': isImproved ? <String>[] : ['Too vague'],
        },
      };
    }
    if (tool == 'copy/lint') {
      final cap = (body['caption'] ?? '').toString();
      final isImproved = cap.contains('45 minutes');
      return {
        'score': isImproved ? 92 : 42,
        'weightedLength': cap.length,
        'maxChars': 2200,
        'hashtags': isImproved ? ['#videoediting'] : ['#viral', '#fyp', '#explore', '#reels', '#editing', '#tips'],
        'hashtagMax': 5,
        'feedCutout': cap.length > 60 ? cap.substring(0, 60) : cap,
        'foldChars': 125,
        'foldLabel': '... more',
        'isTruncated': cap.length > 125,
        'checks': [
          {'check': 'FOLD_HOOK', 'status': isImproved ? 'PASS' : 'WARN', 'detail': isImproved ? 'Strong hook' : 'Weak greeting'},
        ],
      };
    }
    if (tool == 'beat-sheet') {
      final script = (body['script'] ?? '').toString();
      final isTight = script.contains('60%');
      return {
        'totalSeconds': isTight ? 14.2 : 28.5,
        'totalWords': isTight ? 38 : 75,
        'hookDurationSec': isTight ? 2.4 : 6.2,
        'loopDetected': isTight,
        'beats': [
          {'timecode': '0:00.0', 'text': script.split('\n').first, 'durationSec': isTight ? 2.4 : 6.2, 'flags': isTight ? <String>[] : ['Hook > 3s']},
        ],
      };
    }
    if (tool == 'humanize') {
      final text = (body['text'] ?? '').toString();
      final isClean = !text.contains('landscape');
      return {
        'cleaned': {
          'cleanedText': isClean ? text : 'AI changes workflows faster now.',
          'totalCleaned': isClean ? 0 : 2,
        },
        'before': {'overallScore': isClean ? 88 : 48},
        'after': {
          'overallScore': isClean ? 88 : 70,
          'burstiness': {'coefficientOfVariation': isClean ? 0.62 : 0.25, 'monotoneWarning': !isClean},
          'recommendations': isClean ? <String>[] : ['Vary sentence rhythm.'],
        },
      };
    }
    if (tool == 'profile/audit') {
      final bio = (body['bio'] ?? '').toString();
      final isOpt = bio.contains('3x reach');
      return {
        'totalScore': isOpt ? 91 : 35,
        'items': [
          {'name': 'Bio Clarity', 'status': isOpt ? 'FULL' : 'FAIL', 'awardedPoints': isOpt ? 25 : 5, 'maxPoints': 25, 'feedback': isOpt ? 'Clear niche + proof' : 'Add outcome + CTA'},
        ],
      };
    }
    if (tool == 'posts/audit') {
      return {
        'outlierMultiple': 0.3,
        'sharesPer1k': 7.1,
        'findings': ['Only 21% stayed past 3 seconds: rewrite the opening frame.'],
      };
    }
    return {};
  }

  @override
  Future<Json> improveHook(String platform, {required String hook, bool spoken = true, String? projectId}) async => {
        'before': {'totalScore': 38, 'hook': hook},
        'after': {'totalScore': 89, 'hook': '3 silent cuts saving 68% Reels retention'},
        'delta': 51,
        'whatChanged': ['Added 68% retention stakes'],
      };

  @override
  Future<Json> improveReaction(String platform, {required String kind, required String text, List<String>? confusions, String? projectId}) async => {
        'beforeScore': 44,
        'afterScore': 86,
        'delta': 42,
        'improvedText': 'Delete this framing habit costing you 50% retention.',
        'whatChanged': ['Fixed vague opener confusion'],
        'after': await platformTool(platform, 'check/reaction', {'kind': kind, 'text': '50%'}),
      };

  @override
  Future<Json> improveScript(String platform, {required String script, int? targetSeconds, String? projectId}) async => {
        'beforeScore': 45,
        'afterScore': 90,
        'delta': 45,
        'improvedScript': 'Your Reels lose 60% in 2s.\nFix those first 2 seconds for your Reels.',
        'whatChanged': ['Cut hook from 6.2s to 2.4s', 'Added loop word continuity'],
      };

  @override
  Future<Json> improveProfile(String platform, Json profileBody) async => {
        'before': {'totalScore': 35},
        'after': {'totalScore': 91},
        'delta': 56,
        'improvedDisplayName': 'Riya · Reels Strategist',
        'improvedBio': 'Helping founders get 3x reach without complex edits. DM AUDIT.',
        'improvedCta': 'DM AUDIT',
        'whatChanged': ['Added named audience, proof, and DM CTA'],
      };

  @override
  Future<Json> postAuditNextMoves(String platform, Json metricsBody) async => {
        'nextMoves': {
          'verdict': 'fix_hook',
          'diagnosis': 'Only 21% held past 3 seconds.',
          'followUpFormat': 'video',
          'followUpHook': {'hook': 'Stop opening videos with greetings—cut frame 1', 'totalScore': 85},
          'followUpBrief': 'Shoot a 25s side-by-side showing frame 1 fix.',
          'actionItems': ['Trim intro in 2D Studio', 'Test new hook'],
        },
      };

  @override
  Future<Json> improveCopy(String platform, {required String caption, List<String>? keywords, String? projectId}) async => {
        'before': {'score': 42},
        'after': {'score': 92},
        'delta': 50,
        'improvedCaption': 'We cut 14 hours down to 45 minutes a week using 2 presets.\n\nComment TEMPLATE for the checklist. #videoediting',
        'whatChanged': ['Moved hook above the fold', 'Trimmed filler hashtags'],
      };

  @override
  Future<Json> rewriteHumanize(String platform, {required String text, String? tone, String? projectId}) async => {
        'before': {'overallScore': 48},
        'after': {'overallScore': 88},
        'delta': 40,
        'improvedText': "Creators don't quit over ideas. They quit because editing steals four hours every Tuesday.",
        'whatChanged': ['Replaced AI clichés', 'Varied sentence cadence cleanly'],
      };
}

TrendCluster _sampleCluster() => TrendCluster(
      id: 'c1',
      title: 'Fast Reels editing',
      summary: 'Creators save 4 hours weekly with templates.',
      whyNow: 'Big spike this week',
      audienceQuestions: const ['How do you cut intros fast?'],
      brandFit: 'strong',
      brandFitReason: 'Matches video editing SaaS',
      metrics: const TrendMetrics(
        volume: {'reddit': 4},
        totalItems: 4,
        engagementIndex: 80,
        momentum: 2.1,
        momentumLabel: 'rising',
        saturationLabel: 'low',
        sentiment: TrendSentiment(positive: 60, negative: 10, mixed: 20, neutral: 10, n: 10),
        brandFit: 90,
        opportunityScore: 84,
        confidence: 80,
        verdict: 'create_now',
        verdictReasons: [],
      ),
      items: const [],
      quotes: const [],
      angles: const [
        TrendAngle(
          id: 'a1',
          title: 'Delete 2s intros',
          tension: 'Slow greetings kill retention',
          draftHook: 'Delete the first 2 seconds of every Reel',
          format: 'reel',
          hookScore: 82,
          hookGrade: 'STRONG',
        ),
      ],
    );

Widget _wrapApp(Widget child, {SocialApi? api, Map<String, TrendScriptJob>? localScripts}) {
  return ProviderScope(
    overrides: [
      if (api != null) socialApiProvider.overrideWithValue(api),
      if (localScripts != null) localTrendScriptsProvider.overrideWith((_) => localScripts),
    ],
    child: MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('CreateScriptSheet updates heading & duration presets across Short/Long Video, Carousel, and Text Post', (tester) async {
    await tester.pumpWidget(_wrapApp(
      CreateScriptSheet(
        projectId: 'p1',
        reportId: 'r1',
        cluster: _sampleCluster(),
        openScriptInBottomSheet: true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Create Video Script'), findsOneWidget);
    expect(find.text('Generate script'), findsOneWidget);

    // Switch to Long Video -> exposes 10m (600s) preset
    await tester.tap(find.text('Long Video'));
    await tester.pumpAndSettle();
    expect(find.text('Create Long Video Script'), findsOneWidget);
    expect(find.text('10m'), findsOneWidget);

    // Switch to Carousel -> dynamic heading & CTA
    await tester.tap(find.text('Carousel'));
    await tester.pumpAndSettle();
    expect(find.text('Create Carousel'), findsOneWidget);
    expect(find.text('Generate carousel'), findsOneWidget);

    // Switch to Text Post -> dynamic heading & CTA
    await tester.tap(find.text('Text Post'));
    await tester.pumpAndSettle();
    expect(find.text('Create Text Post'), findsOneWidget);
    expect(find.text('Generate text post'), findsOneWidget);
  });

  testWidgets('TrendScriptScreen renders format-specific bottom-sheet actions (2D Video, Carousel Designer, Text Post)', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final videoBrief = jsonEncode({
      'spokenHook': 'Delete the first 2 seconds of every Reel',
      'onScreenHook': 'CUT FRAME 1',
      'hookScore': 84,
      'script': {
        'hook': 'Delete the first 2 seconds of every Reel',
        'estimatedDurationSec': 30,
        'body': [
          {'beat': 'Delete the first 2 seconds of every Reel.'},
          {'beat': 'Viewers bounce on greetings.'},
        ],
        'retentionLoop': 'That is why cutting frame one lifts your Reel.',
        'cta': 'Comment CHECKLIST',
      },
    });
    final carouselBrief = jsonEncode({
      'spokenHook': '5 Editing Cuts That Double Saves',
      'carouselBrief': {
        'title': '5 Editing Cuts',
        'slides': [
          {'headline': 'Slide 1 Hook', 'body': 'Stop welcoming viewers'},
          {'headline': 'Slide 2 Cut', 'body': 'Trim silence'},
        ],
      },
    });

    final scripts = {
      'piece-vid': TrendScriptJob(
        pieceId: 'piece-vid',
        calendarId: 'cal-1',
        status: 'done',
        piece: CalendarPiece(
          id: 'piece-vid',
          calendarId: 'cal-1',
          contentType: 'Reel',
          headline: 'Delete slow intros',
          videoScriptOrHooks: videoBrief,
          adCopyFull: 'Cut the intro greeting and get right to the payoff.',
        ),
      ),
      'piece-car': TrendScriptJob(
        pieceId: 'piece-car',
        calendarId: 'cal-1',
        status: 'done',
        piece: CalendarPiece(
          id: 'piece-car',
          calendarId: 'cal-1',
          contentType: 'Carousel',
          headline: '5 Editing Cuts',
          videoScriptOrHooks: carouselBrief,
          adCopyFull: 'Save these 5 cuts before your next edit.',
        ),
      ),
      'piece-txt': TrendScriptJob(
        pieceId: 'piece-txt',
        calendarId: 'cal-1',
        status: 'done',
        piece: CalendarPiece(
          id: 'piece-txt',
          calendarId: 'cal-1',
          contentType: 'Text',
          headline: 'Why intros fail',
          videoScriptOrHooks: '',
          adCopyFull: 'Most videos lose half their audience before second 2.',
        ),
      ),
    };

    // 1. Video format in bottom sheet
    await tester.pumpWidget(_wrapApp(
      const TrendScriptScreen(projectId: 'p1', pieceId: 'piece-vid', inBottomSheet: true),
      localScripts: scripts,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Your Video Script'), findsOneWidget);
    expect(find.text('Shoot'), findsOneWidget);
    expect(find.text('2D Video'), findsOneWidget);
    expect(find.text('Improve Hook'), findsOneWidget);
    expect(find.text('Check Script'), findsOneWidget);
    expect(find.text('Save to Library'), findsOneWidget);

    // 2. Carousel format in bottom sheet
    await tester.pumpWidget(_wrapApp(
      const TrendScriptScreen(key: ValueKey('car'), projectId: 'p1', pieceId: 'piece-car', inBottomSheet: true),
      localScripts: scripts,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Your Carousel'), findsOneWidget);
    expect(find.text('Slide 1 · Slide 1 Hook'), findsOneWidget);
    expect(find.text('Design Carousel Slides'), findsOneWidget);
    expect(find.text('Create Post'), findsOneWidget);
    expect(find.text('Check Copy'), findsOneWidget);

    // 3. Text format in bottom sheet
    await tester.pumpWidget(_wrapApp(
      const TrendScriptScreen(key: ValueKey('txt'), projectId: 'p1', pieceId: 'piece-txt', inBottomSheet: true),
      localScripts: scripts,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Your Text Post'), findsOneWidget);
    expect(find.text('Create Post from Copy'), findsOneWidget);
    expect(find.text('Humanize & Check'), findsOneWidget);
  });

  testWidgets('CheckTab runs closed-loop Check -> Improve with AI -> Before & After -> Apply & Re-Check cleanly', (tester) async {
    final fakeApi = _FakeSocialApi();

    // Caption closed loop
    await tester.pumpWidget(_wrapApp(
      const CheckTab(
        platform: 'instagram',
        tools: {'caption'},
        projectId: 'p1',
        initialText: 'Hey guys check out my new video #viral #fyp #explore #reels #editing #tips',
      ),
      api: fakeApi,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();
    expect(find.text('42/100'), findsOneWidget);

    await tester.tap(find.text('Improve with AI'));
    await tester.pumpAndSettle();
    expect(find.text('Before & After'), findsOneWidget);
    expect(find.text('+50'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Draft Post'), 200, scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(ListView).first, const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(find.text('Apply & Re-Check'), findsOneWidget);
    expect(find.text('Draft Post'), findsOneWidget);

    // Apply & Re-Check updates editor and re-runs lint -> score jumps to 92
    await tester.tap(find.text('Apply & Re-Check'));
    await tester.pumpAndSettle();
    expect(fakeApi.platformToolCalls, greaterThanOrEqualTo(2));
    expect(find.textContaining('92/100'), findsWidgets);

    // Humanize text closed loop
    await tester.pumpWidget(_wrapApp(
      const CheckTab(
        key: ValueKey('voice-loop'),
        platform: 'linkedin',
        tools: {'voice'},
        projectId: 'p1',
        initialText: 'In an ever-evolving landscape creators delve into growth.',
      ),
      api: fakeApi,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Deep Humanize'));
    await tester.pumpAndSettle();
    expect(find.text('Before & After'), findsOneWidget);
    expect(find.text('+40'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Apply & Re-Check'), 200, scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(ListView).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply & Re-Check'));
    await tester.pumpAndSettle();
    expect(find.textContaining('88/100'), findsWidgets);
  });

  testWidgets('CheckTab closed loops work for Hook, Script, Reaction, Profile, and Post Result tools without overflow', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final fakeApi = _FakeSocialApi();

    // 1. Hook loop: Score -> Improve -> Apply & Re-Score
    await tester.pumpWidget(_wrapApp(
      const CheckTab(key: ValueKey('hook-loop'), platform: 'instagram', tools: {'hook'}, projectId: 'p1', initialText: 'Hey guys tip'),
      api: fakeApi,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Score'));
    await tester.pumpAndSettle();
    expect(find.textContaining('38/100'), findsOneWidget);
    await tester.tap(find.text('Improve with AI'));
    await tester.pumpAndSettle();
    expect(find.text('+51'), findsOneWidget);
    await tester.tap(find.text('Apply & Re-Score'));
    await tester.pumpAndSettle();
    expect(find.textContaining('89/100'), findsWidgets);

    // 2. Script loop: Time it -> Tighten Script -> Apply & Re-Time
    await tester.pumpWidget(_wrapApp(
      const CheckTab(key: ValueKey('script-loop'), platform: 'instagram', tools: {'script'}, projectId: 'p1', initialText: 'Slow long opening line without punch'),
      api: fakeApi,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Time it'));
    await tester.pumpAndSettle();
    expect(find.text('No loop echo'), findsOneWidget);
    await tester.tap(find.text('Tighten Script'));
    await tester.pumpAndSettle();
    expect(find.text('+45'), findsOneWidget);
    await tester.tap(find.text('Apply & Re-Time'));
    await tester.pumpAndSettle();
    expect(find.text('Loop connected'), findsOneWidget);

    // 3. Reaction loop: Simulate -> Improve & Re-Test -> Apply & Re-Simulate
    await tester.pumpWidget(_wrapApp(
      const CheckTab(key: ValueKey('react-loop'), platform: 'instagram', tools: {'reaction'}, projectId: 'p1', initialText: 'General video tip'),
      api: fakeApi,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simulate'));
    await tester.pumpAndSettle();
    expect(find.text('Likely below your usual'), findsOneWidget);
    await tester.tap(find.text('Improve & Re-Test'));
    await tester.pumpAndSettle();
    expect(find.text('+42'), findsOneWidget);
    expect(find.text('UPDATED AUDIENCE SIMULATION'), findsOneWidget);
    await tester.tap(find.text('Apply & Re-Simulate'));
    await tester.pumpAndSettle();
    expect(find.text('Likely above your usual'), findsWidgets);

    // 4. Profile Audit loop: Optimize Bio -> Apply & Re-Audit
    await tester.pumpWidget(_wrapApp(
      const CheckTab(key: ValueKey('profile-loop'), platform: 'linkedin', tools: {'profile'}, projectId: 'p1', initialText: 'Founder'),
      api: fakeApi,
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Handle'), 'riya_founder');
    await tester.tap(find.text('Audit profile'));
    await tester.pumpAndSettle();
    expect(find.textContaining('35/100'), findsOneWidget);
    await tester.tap(find.text('Optimize Bio'));
    await tester.pumpAndSettle();
    expect(find.text('+56'), findsOneWidget);
    await tester.tap(find.text('Apply & Re-Audit'));
    await tester.pumpAndSettle();
    expect(find.textContaining('91/100'), findsWidgets);

    // 5. Post Result Next Moves loop: Read result -> Next Move Plan -> Draft Post & 2D Video
    await tester.pumpWidget(_wrapApp(
      const CheckTab(key: ValueKey('result-loop'), platform: 'instagram', tools: {'result'}, projectId: 'p1'),
      api: fakeApi,
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Views'), '420');
    await tester.tap(find.text('Read result'));
    await tester.pumpAndSettle();
    expect(find.text('0.3x'), findsOneWidget);
    await tester.tap(find.text('Next Move Plan'));
    await tester.pumpAndSettle();
    expect(find.text('FIX HOOK'), findsOneWidget);
    expect(find.text('Draft Post'), findsOneWidget);
    expect(find.text('2D Video'), findsOneWidget);
  });
}
