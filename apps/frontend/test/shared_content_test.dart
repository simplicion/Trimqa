import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/share/share_intake_service.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/shared_content/shared_content_models.dart';
import 'package:social_studio_mobile/features/shared_content/shared_content_screen.dart';

void main() {
  test('ProjectSection renames Auto Keeper to Auto Clipper and adds Shared Content beside it', () {
    final labels = ProjectSection.all.map((s) => s.label).toList();
    expect(labels.contains('Auto Keeper'), isFalse);
    expect(labels.contains('Auto Clipper'), isTrue);
    expect(labels.contains('Shared Content'), isTrue);
    final clipperIdx = labels.indexOf('Auto Clipper');
    final sharedIdx = labels.indexOf('Shared Content');
    expect(sharedIdx, clipperIdx + 1);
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

  testWidgets('SharedContentDetailSheet flips Action buttons to View when outputs exist', (tester) async {
    final itemWithoutOutputs = SharedContentItem.fromJson({
      'id': 's1',
      'projectId': 'p1',
      'sourcePlatform': 'instagram',
      'sourceFormat': 'reel',
      'status': 'ready',
      'stage': 'done',
      'progress': 100,
      'title': 'Hook Formula Reel',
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
    expect(find.text('Repurpose as Reel Script'), findsOneWidget);
    expect(find.text('Turn into Carousel (5 slides)'), findsOneWidget);
    expect(find.text('View Script'), findsNothing);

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
    expect(find.text('Make with 2D Animator'), findsOneWidget);
  });
}
