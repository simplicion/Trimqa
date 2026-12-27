import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_harness.dart';
import 'support/fixtures.dart';

void main() {
  appTest('Engage expandable + FAB reveals Existing Post, Comment Funnel, and DM Keyword with mode-specific UI', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/accounts', {
        'success': true,
        'accounts': [
          {'id': 'a_ig', 'projectId': 'p1', 'platform': 'instagram', 'accountName': 'Creator IG', 'username': 'creator', 'isActive': true},
          {'id': 'a_yt', 'projectId': 'p1', 'platform': 'youtube', 'accountName': 'Creator YT', 'username': 'creatoryt', 'isActive': true},
        ],
      })
      ..json('GET', '$sm/accounts/a_yt/media', {
        'success': true,
        'items': [
          {
            'id': 'yt_vid_1',
            'platform': 'youtube',
            'caption': 'My 2D AI Workflow Video',
            'mediaType': 'VIDEO',
            'thumbnailUrl': null,
            'permalink': 'https://www.youtube.com/watch?v=yt_vid_1',
            'commentsCount': 9,
          }
        ],
        'nextCursor': null,
      })
      ..json('POST', '$sm/engagement/rules', {
        'success': true,
        'rule': {
          'id': 'r_mode_1',
          'userId': 'u1',
          'name': 'Saved Flow',
          'status': 'active',
          'triggerType': 'comment_keyword',
          'triggerKeywords': ['LINK'],
          'actionAutoLike': false,
          'actionPublicReplies': ['Check DM @{handle}', 'Sent!'],
          'actionAiPublicReply': false,
          'actionSendDm': true,
          'actionEnableAiAgent': true,
        },
      }, status: 201);

    await pumpApp(tester, b, location: '/projects/p1/engagement');
    expect(find.text('AI Inbox Reply'), findsOneWidget);

    // 1. Expandable + FAB reveals the 3 clear entry options
    await tapVisible(tester, find.byKey(const Key('engagement.fab.main')));
    expect(find.byKey(const Key('engagement.fab.existingPost')), findsOneWidget);
    expect(find.byKey(const Key('engagement.fab.commentFunnel')), findsOneWidget);
    expect(find.byKey(const Key('engagement.fab.dmKeyword')), findsOneWidget);

    // 2. DM Keyword mode hides comment-only and follow-gate fields completely
    await tapVisible(tester, find.byKey(const Key('engagement.fab.dmKeyword')));
    expect(find.text('DM Keyword Funnel'), findsOneWidget);
    expect(find.text('Comment Actions'), findsNothing);
    expect(find.text('Required Follow'), findsNothing);
    expect(find.text('Auto-Like Comment'), findsNothing);
    expect(find.text('Universal (All)'), findsOneWidget);

    // Close sheet cleanly via route pop (drag-to-dismiss sheet) and test Existing Post -> Choose Channel
    Navigator.of(tester.element(find.text('DM Keyword Funnel'))).pop();
    await settle(tester);
    await tapVisible(tester, find.byKey(const Key('engagement.fab.main')));
    await tapVisible(tester, find.byKey(const Key('engagement.fab.existingPost')));
    expect(find.text('Choose Channel'), findsOneWidget);
    await tapVisible(tester, find.text('YouTube'));
    await tapVisible(tester, find.text('My 2D AI Workflow Video'));
    expect(find.text('Existing Post Funnel'), findsOneWidget);
    expect(find.text('Existing Video'), findsOneWidget);
    // YouTube-specific post hides Auto-Like & DM sections automatically
    expect(find.text('Auto-Like Comment'), findsNothing);
    expect(find.text('Private DM Delivery'), findsNothing);

    Navigator.of(tester.element(find.text('Existing Post Funnel'))).pop();
    await settle(tester);

    // 3. Comment Funnel supports Universal targeting, rotating reply variations, and explicit Off/Custom/AI control
    await tapVisible(tester, find.byKey(const Key('engagement.fab.main')));
    await tapVisible(tester, find.byKey(const Key('engagement.fab.commentFunnel')));
    expect(find.text('Comment Funnel'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Automation Name *'), 'Universal Comment Funnel');
    await tester.enterText(find.widgetWithText(TextField, 'Trigger Keywords *'), 'LINK, PROMPT');

    // Add second public reply variation
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -350));
    await tester.pumpAndSettle();
    final addVarBtn = find.text('Add Variation');
    await tester.ensureVisible(addVarBtn);
    await tester.pumpAndSettle();
    await tester.tap(addVarBtn);
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Reply Variation 1'), 'Check DM @{handle}');
    await tester.enterText(find.widgetWithText(TextField, 'Reply Variation 2'), 'Sent!');

    // Toggle Required Follow to reveal 2-step stepper
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    final reqFollow = find.text('Required Follow');
    await tester.ensureVisible(reqFollow);
    await tester.pumpAndSettle();
    await tester.tap(reqFollow);
    await settle(tester);
    expect(find.text('Step 1 · Ask Them to Follow'), findsOneWidget);
    expect(find.text('Step 2 · Send Link After Follow Verified'), findsOneWidget);

    final saveBtn = find.text('Save Automation');
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.ensureVisible(saveBtn);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await settle(tester);

    final sent = b.last('POST', '$sm/engagement/rules')!.json;
    expect(sent['socialAccountId'], isNull); // Universal scope!
    expect(sent['triggerKeywords'], ['LINK', 'PROMPT']);
    expect(sent['actionPublicReplies'], ['Check DM @{handle}', 'Sent!']);
    expect(sent['actionAiPublicReply'], isFalse);
    expect(sent['requireFollow'], isTrue);
  });

  appTest('Engage rule cards display Universal (All Channels) & DM Keyword pills cleanly', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/engagement/rules', {
        'success': true,
        'rules': [
          {
            'id': 'r_dm_card',
            'userId': 'u1',
            'projectId': 'p1',
            'socialAccountId': null,
            'name': 'Pricing DM Keyword',
            'status': 'active',
            'triggerType': 'dm_inbound',
            'triggerKeywords': ['PRICE', 'DEMO'],
            'actionSendDm': true,
            'actionDmTemplate': 'Plans start at ₹1499',
            'totalDmsSent': 4,
            'totalCommentReplies': 0,
            'totalLiked': 0,
          },
        ],
      });

    await pumpApp(tester, b, location: '/projects/p1/engagement');
    expect(find.text('Pricing DM Keyword'), findsOneWidget);
    expect(find.text('Universal (All Channels) · DM Keyword'), findsOneWidget);
    expect(find.text('#PRICE #DEMO'), findsOneWidget);
  });
}
