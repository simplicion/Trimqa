import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/widgets/sync_indicator.dart';
import 'package:social_studio_mobile/core/widgets/universal_skeleton.dart';
import 'package:social_studio_mobile/data/models/platform.dart';
import 'package:social_studio_mobile/features/posts/post_detail_screen.dart';
import 'package:social_studio_mobile/features/posts/publish_status.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

Future<void> _fillComposer(WidgetTester tester) async {
  await tester.enterText(find.widgetWithText(TextField, 'Caption *'), 'Our new drop lands Friday.');
  await tapVisible(tester, find.text('Instagram'));
  if (find.text('Save Instagram Settings').evaluate().isNotEmpty) {
    await tapVisible(tester, find.text('Save Instagram Settings'));
  }
}

Future<void> _tapCreate(WidgetTester tester) async {
  await tapVisible(tester, find.text('Next'));
  if (find.text('Create Post').evaluate().isNotEmpty) {
    await tapVisible(tester, find.text('Create Post'));
  }
}

void main() {
  appTest('Composer: create sends projectId, variants and metadata, then opens the post', (tester) async {
    final b = seededBackend()
      ..json('POST', '$sm/posts', {'success': true, 'post': postJson(id: 'post9', title: 'New drop')}, status: 201)
      ..json('GET', '$sm/posts/post9', {'success': true, 'post': postJson(id: 'post9', title: 'New drop')});
    await pumpApp(tester, b, location: '/posts/new?projectId=p1');
    await _fillComposer(tester);
    await _tapCreate(tester);

    final req = b.last('POST', '$sm/posts')!;
    expect(req.json['projectId'], 'p1');
    expect(req.json.containsKey('clientId'), isFalse);
    expect(req.json['content'], 'Our new drop lands Friday.');
    expect(req.json['mediaType'], 'video');
    expect(req.json['variants'], [
      {'platform': 'instagram', 'customContent': ''},
    ]);
    expect(req.json['metadata'], {'visibility': 'public'});
    expect(req.idempotencyKey, isNotEmpty);
    expect(find.byType(PostDetailScreen), findsOneWidget);
    expect(find.text('New drop'), findsWidgets);
  });

  appTest('Composer: empty caption is rejected locally, nothing is sent', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/posts/new?projectId=p1');
    await _tapCreate(tester);
    expect(find.text('The caption cannot be empty.'), findsOneWidget);
    expect(b.calls('POST', '$sm/posts'), isEmpty);
  });

  appTest('Composer: a 400 {success:false,error} is shown verbatim and the form stays', (tester) async {
    final b = seededBackend()..fail('POST', '$sm/posts', 400, 'socialAccountId does not belong to this project');
    await pumpApp(tester, b, location: '/posts/new?projectId=p1');
    await _fillComposer(tester);
    await _tapCreate(tester);
    expect(find.text('socialAccountId does not belong to this project'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Next'), 250, scrollable: find.byType(Scrollable).first);
    expect(find.text('Next'), findsOneWidget);
  });

  appTest('Offline: a create while offline is queued, shown on the sync badge, and replayed with the same key', (tester) async {
    final b = seededBackend()..networkError('POST', '$sm/posts');
    final h = await pumpApp(tester, b);
    h.router.push('/posts/new?projectId=p1');
    await settle(tester);
    await _fillComposer(tester);
    await _tapCreate(tester);

    expect(find.text('Saved offline. It will sync when you are back online.'), findsOneWidget);
    final outbox = h.container.read(outboxProvider);
    expect(outbox.pendingCount, 1);
    expect(h.outboxStorage.rows.single['path'], '$sm/posts');
    // Back on Home: the app-bar sync indicator shows the queued write.
    final badge = find.descendant(of: find.byType(SyncIndicator), matching: find.text('1'));
    expect(badge, findsOneWidget);

    await tester.tap(find.byType(SyncIndicator));
    await settle(tester);
    expect(find.text('Create post'), findsOneWidget);
    expect(find.text('Sync status · Offline'), findsOneWidget);

    final firstKey = b.last('POST', '$sm/posts')!.idempotencyKey;
    b.json('POST', '$sm/posts', {'success': true, 'post': postJson(id: 'post9')}, status: 201);
    await tester.tap(find.byTooltip('Sync now'));
    await settle(tester);
    expect(b.last('POST', '$sm/posts')!.idempotencyKey, firstKey);
    expect(outbox.pendingCount, 0);
    expect(find.text('Everything is synced.'), findsOneWidget);
  });

  appTest('Offline: a replay rejected by the server is kept for attention, not dropped', (tester) async {
    final b = seededBackend()..networkError('POST', '$sm/posts');
    final h = await pumpApp(tester, b);
    h.router.push('/posts/new?projectId=p1');
    await settle(tester);
    await _fillComposer(tester);
    await _tapCreate(tester);
    b.fail('POST', '$sm/posts', 400, 'content is required');
    await drive(tester, h.container.read(outboxProvider).drain(force: true));
    await settle(tester);
    final outbox = h.container.read(outboxProvider);
    expect(outbox.attentionCount, 1);
    expect(outbox.mine.single.lastError, 'content is required');
  });

  appTest('Post detail: skeleton, then content; 404 shows retry and Go to Home', (tester) async {
    final b = seededBackend();
    final gate = b.hold('GET', '$sm/posts/post1', {'success': true, 'post': postJson()});
    final h = await pumpApp(tester, b, location: '/posts/post1');
    expect(find.byType(UniversalSkeleton), findsWidgets);
    gate.complete();
    await settle(tester);
    expect(find.text('Launch teaser'), findsWidgets);
    expect(find.text('Wait for it'), findsOneWidget);

    b.fail('GET', '$sm/posts/gone', 404, 'Post not found');
    h.router.go('/posts/gone');
    await settle(tester);
    expect(find.text('Post not found'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Go to Home'), findsOneWidget);
    await tester.tap(find.text('Go to Home'));
    await settle(tester);
    expect(h.router.routerDelegate.currentConfiguration.uri.path, '/home');
  });

  appTest('Post detail: publish validates first and shows the server result verbatim', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/posts/:id/validate-publish', {'success': true, 'isReady': true, 'issues': []})
      ..json('POST', '$sm/posts/:id/publish', {
        'success': true,
        'status': 'partially_published',
        'message': '1 of 2 platforms published',
        'publishedLinks': {'instagram': 'https://instagram.com/p/1'},
        'errors': {'linkedin': 'Token expired'},
      });
    await pumpApp(tester, b, location: '/posts/post1');
    await tester.tap(find.text('Publish').last);
    await settle(tester);
    expect(find.text('Publish now?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Publish'));
    await settle(tester);
    expect(b.calls('POST', '$sm/posts/post1/publish'), hasLength(1));
    expect(find.text('Publish Results'), findsOneWidget);
    expect(find.text('linkedin: Token expired'), findsOneWidget);
  });

  appTest('Post detail: not-ready posts never reach the publish endpoint', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/posts/:id/validate-publish', {'success': true, 'isReady': false, 'issues': ['No media attached']});
    await pumpApp(tester, b, location: '/posts/post1');
    await tester.tap(find.text('Publish').last);
    await settle(tester);
    expect(find.text('Not ready to publish'), findsOneWidget);
    expect(find.textContaining('No media attached'), findsOneWidget);
    expect(b.calls('POST', '$sm/posts/post1/publish'), isEmpty);
  });

  appTest('Post detail: hides redundant variant caption matching main caption and labels CTA Retry Failed on partial publish', (tester) async {
    final partialPost = {
      ...postJson(),
      'status': 'partially_published',
      'content': 'Shipping product fast.\nSave this!',
      'variants': [
        {
          'platform': 'facebook',
          'publishStatus': 'published',
          'customContent': 'Shipping product fast.\nSave this!',
          'externalUrl': 'https://facebook.com/p/1',
        },
        {
          'platform': 'youtube',
          'publishStatus': 'failed',
          'customContent': 'Shipping product fast.\nSave this!',
          'lastError': 'Upload interrupted',
        },
      ],
    };
    final b = seededBackend()
      ..json('GET', '$sm/posts/post1', {'success': true, 'post': partialPost});
    await pumpApp(tester, b, location: '/posts/post1');
    await settle(tester);

    // Main Caption renders once; identical per-variant copies are hidden.
    expect(find.text('Shipping product fast.\nSave this!'), findsOneWidget);
    expect(find.text('Retry Failed'), findsOneWidget);
    expect(find.text('Publish'), findsNothing);
  });

  appTest('Post detail: clean AppBar, sanitized hashtags, inline carousel & multi-platform YouTube Community preview', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/posts/post_car', {
        'success': true,
        'post': {
          'id': 'post_car',
          'title': 'Adult Content Monetization Guide',
          'content': 'Stop ad bans.\n\n#["#AdultMarketing" "#SexualWellness"]',
          'mediaType': 'carousel',
          'mediaUrls': ['https://cdn.example/s1.jpg', 'https://cdn.example/s2.jpg'],
          'status': 'scheduled',
          'scheduledFor': DateTime.now().add(const Duration(hours: 3)).toIso8601String(),
          'variants': [
            {'id': 'v1', 'platform': 'instagram', 'publishStatus': 'pending', 'platformMeta': {}},
            {'id': 'v2', 'platform': 'youtube', 'publishStatus': 'pending', 'platformMeta': {}},
          ],
        },
      });
    await pumpApp(tester, b, location: '/posts/post_car');

    // AppBar has clean 3 icons (Share, Edit, Delete), no truncated title beside back arrow, and no eye button
    expect(find.byIcon(Icons.share_rounded), findsOneWidget);
    expect(find.byIcon(Icons.edit_rounded), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.remove_red_eye_rounded), findsNothing);

    // Carousel renders inline counter 1 / 2 and sanitized hashtags
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.textContaining('#AdultMarketing #SexualWellness'), findsOneWidget);
    expect(find.textContaining('#["'), findsNothing);

    // Tapping All Platforms opens Preview with Instagram & YouTube Community switcher
    await tester.tap(find.text('All Platforms'));
    await settle(tester);
    expect(find.text('Preview'), findsWidgets);
    expect(find.text('Instagram'), findsWidgets);
    expect(find.text('YouTube'), findsWidgets);
    await tester.tap(find.text('YouTube').last);
    await settle(tester);
    expect(find.text('Community'), findsOneWidget);
  });

  testWidgets('PublishingProgress renders real server percentage bar and per-platform status', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PublishingProgress(
            platforms: [SocialPlatform.instagram, SocialPlatform.youtube],
            overallPercent: 64,
            stage: 'Uploading slide 4/5...',
            variantProgress: {
              'instagram': (percent: 80, stage: 'Uploading slide 4/5', status: 'running'),
              'youtube': (percent: 48, stage: 'Preparing Community slides', status: 'running'),
            },
          ),
        ),
      ),
    );
    expect(find.text('64%'), findsOneWidget);
    expect(find.text('80%'), findsOneWidget);
    expect(find.text('48%'), findsOneWidget);
    expect(find.text('Uploading slide 4/5...'), findsOneWidget);
  });
}
