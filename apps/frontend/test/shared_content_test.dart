import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/share/share_intake_service.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_slide_renderer.dart';
import 'package:social_studio_mobile/features/shared_content/shared_content_models.dart';
import 'package:social_studio_mobile/features/shared_content/shared_content_popup.dart';
import 'package:social_studio_mobile/features/shared_content/shared_content_screen.dart';
import 'package:social_studio_mobile/features/studio/auto_clipper_sheet.dart';
import 'package:social_studio_mobile/features/studio/studio_feature_flags.dart';

void main() {
  test('ProjectSection renames Auto Keeper to Auto Clipper and adds Shared Content beside it', () {
    final labels = ProjectSection.all.map((s) => s.label).toList();
    expect(labels.contains('Auto Keeper'), isFalse);
    expect(labels.contains('Auto Clipper'), isTrue);
    expect(labels.contains('Shared Content'), isTrue);
    expect(labels.indexOf('Shared Content'), labels.indexOf('Auto Clipper') + 1);
  });

  test('IncomingSharePayload parses URL, text, platformHint, and media files', () {
    final payload = IncomingSharePayload.fromMap({
      'url': 'https://www.instagram.com/reel/abc123/',
      'text': 'Check this Reel https://www.instagram.com/reel/abc123/',
      'platformHint': 'instagram',
      'mimeType': 'text/plain',
      'files': [
        {'path': '/tmp/slide1.jpg', 'name': 'slide1.jpg', 'mimeType': 'image/jpeg'},
      ],
    });
    expect(payload.isEmpty, isFalse);
    expect(payload.platformHint, 'instagram');
    expect(payload.files.length, 1);
  });

  test('renderCarouselSlidePngBytes outputs valid 1080x1350 PNG bytes', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final bytes = await renderCarouselSlidePngBytes(
      index: 1,
      total: 5,
      role: 'hook',
      headline: 'Stop Losing Viewers in 2 Seconds',
      body: 'Lead with tension, show proof quickly, close with one clear ask.',
      brandLabel: 'TRIMQA',
    );
    expect(bytes.length, greaterThan(1000));
    expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]); // PNG magic header
  });

  testWidgets('SharedContentDetailSheet flips Action buttons to View including View 2D Video and toggles transcript',
      (tester) async {
    final itemWithoutOutputs = SharedContentItem.fromJson({
      'id': 's1',
      'projectId': 'p1',
      'sourcePlatform': 'instagram',
      'sourceFormat': 'reel',
      'status': 'ready',
      'stage': 'done',
      'progress': 100,
      'title': 'Hook Formula Reel',
      'transcript': 'Stop starting videos with hey guys.',
      'analysisJson': {
        'summary': 'Strong 3-second tension opener.',
        'hookScore': 84,
        'whyItWorks': ['Fast opener'],
        'recommendedSlideCount': 5,
      },
      'outputs': [],
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SharedContentDetailSheet(initialItem: itemWithoutOutputs, onChanged: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Repurpose as Reel Script'), 120, scrollable: find.byType(Scrollable).first);
    expect(find.text('Repurpose as Reel Script'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Turn into Carousel (5 slides)'), 120, scrollable: find.byType(Scrollable).first);
    expect(find.text('Turn into Carousel (5 slides)'), findsOneWidget);
    expect(find.text('View Script'), findsNothing);
    await tester.scrollUntilVisible(find.text('Show Transcript / Slides'), -120, scrollable: find.byType(Scrollable).first);

    await tester.tap(find.text('Show Transcript / Slides'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Stop starting videos with hey guys.'), findsOneWidget);

    final itemWithOutputs = SharedContentItem.fromJson({
      'id': 's2',
      'projectId': 'p1',
      'sourcePlatform': 'linkedin',
      'sourceFormat': 'carousel',
      'status': 'ready',
      'stage': 'done',
      'progress': 100,
      'title': 'Growth Carousel',
      'outputs': [
        {
          'id': 'o1',
          'outputType': 'reel_script',
          'status': 'ready',
          'title': 'Script',
          'payloadJson': {'script': 'Hook line', 'lines': ['Hook line']},
        },
        {
          'id': 'o2',
          'outputType': 'carousel',
          'status': 'ready',
          'title': 'Carousel',
          'payloadJson': {'slides': []},
        },
        {
          'id': 'o3',
          'outputType': 'video_2d',
          'status': 'ready',
          'title': '2D Video',
          'payloadJson': {'localVideoPath': 'draft_1'},
        },
      ],
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SharedContentDetailSheet(initialItem: itemWithOutputs, onChanged: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('View Script'), findsOneWidget);
    expect(find.text('View Carousel'), findsOneWidget);
    // V1 launch default gates AI 2D behind Coming Soon; enabling the flag restores View 2D Video.
    expect(find.text('2D Animator · Coming Soon'), findsOneWidget);

    StudioFeatureFlags.ai2dVideo = true;
    addTearDown(StudioFeatureFlags.resetDefaults);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SharedContentDetailSheet(
              key: const ValueKey('reopen-2d-enabled'),
              initialItem: itemWithOutputs,
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('View 2D Video'), findsOneWidget);
  });

  testWidgets('SharedContentDetailSheet orders Carousel button primary when sourceFormat is carousel', (tester) async {
    final carouselItem = SharedContentItem.fromJson({
      'id': 's3',
      'projectId': 'p1',
      'sourcePlatform': 'linkedin',
      'sourceFormat': 'carousel',
      'status': 'ready',
      'stage': 'done',
      'progress': 100,
      'title': '5 Design Principles',
      'outputs': [],
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SharedContentDetailSheet(initialItem: carouselItem, onChanged: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final carouselY = tester.getTopLeft(find.byKey(const Key('shared.action.carousel'))).dy;
    final scriptY = tester.getTopLeft(find.byKey(const Key('shared.action.script'))).dy;
    expect(carouselY, lessThan(scriptY));
  });

  testWidgets('SharedContentDetailSheet shows error banner and Retry Analysis button when status is failed',
      (tester) async {
    final failedItem = SharedContentItem.fromJson({
      'id': 's_fail',
      'projectId': 'p1',
      'sourcePlatform': 'youtube',
      'sourceFormat': 'reel',
      'status': 'failed',
      'stage': 'failed',
      'progress': 0,
      'title': 'Timed Out Short',
      'errorMessage': 'Network timeout fetching metadata',
      'outputs': [],
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SharedContentDetailSheet(initialItem: failedItem, onChanged: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Network timeout fetching metadata'), findsOneWidget);
    expect(find.byKey(const Key('shared.retry')), findsOneWidget);
  });

  testWidgets('SharedContentQuickPopup renders loading immediately then transitions to ready card without navigation delay',
      (tester) async {
    final session = ShareIntakeSession(
      projectId: 'p1',
      payload: const IncomingSharePayload(
        url: 'https://www.instagram.com/reel/xyz999/',
        platformHint: 'instagram',
      ),
      isPreparing: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: SharedContentQuickPopup(session: session)),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Receiving Instagram'), findsOneWidget);
    expect(find.text('Preparing shared video...'), findsOneWidget);

    session.updatePayload(const IncomingSharePayload(
      url: 'https://www.instagram.com/reel/xyz999/',
      platformHint: 'instagram',
    ));
    session.setUploadProgress(0.45);
    await tester.pump();
    expect(find.text('Uploading video (45%)...'), findsOneWidget);
    expect(find.text('https://www.instagram.com/reel/xyz999/'), findsOneWidget);

    session.setItem(SharedContentItem.fromJson({
      'id': 's_live_1',
      'projectId': 'p1',
      'sourcePlatform': 'instagram',
      'sourceFormat': 'reel',
      'status': 'ready',
      'stage': 'done',
      'progress': 100,
      'title': 'Instant Share Ready Reel',
      'authorHandle': 'creator',
      'transcript': 'Here is how it works in 3 steps.',
      'outputs': [],
    }));
    await tester.pump();
    expect(find.text('Shared Video Ready'), findsOneWidget);
    expect(find.text('Instant Share Ready Reel'), findsOneWidget);
    expect(find.byKey(const Key('sharedPopup.openDetail')), findsOneWidget);
  });

  testWidgets('AutoClipperComingSoonView renders COMING SOON state', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AutoClipperComingSoonView()),
      ),
    );
    expect(find.text('COMING SOON'), findsOneWidget);
    expect(find.text('Auto Clipper'), findsOneWidget);
  });
}
