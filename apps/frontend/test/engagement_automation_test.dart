import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_harness.dart';
import 'support/fixtures.dart';

void main() {
  appTest('Engage animated + FAB reveals Existing Post & Comment Funnel (no DM Keyword) and saves simplified funnel', (tester) async {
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
          'actionAutoLike': true,
          'actionPublicReplies': ['Check DM @{handle}', 'Sent!'],
          'actionAiPublicReply': false,
          'actionSendDm': true,
          'actionDmDeliverableUrl': 'https://trimqa.com/app',
          'actionEnableAiAgent': true,
        },
      }, status: 201);

    await pumpApp(tester, b, location: '/projects/p1/engagement');
    expect(find.text('AI Inbox Reply'), findsNothing);
    expect(find.byKey(const Key('engagement.autoDmCard')), findsNothing);

    // 1. Expandable animated + FAB reveals Existing Post & Comment Funnel (DM Keyword removed)
    await tapVisible(tester, find.byKey(const Key('engagement.fab.main')));
    await settle(tester);
    expect(find.byKey(const Key('engagement.fab.existingPost')), findsOneWidget);
    expect(find.byKey(const Key('engagement.fab.commentFunnel')), findsOneWidget);
    expect(find.byKey(const Key('engagement.fab.dmKeyword')), findsNothing);
    expect(find.text('DM Keyword'), findsNothing);

    // 2. Existing Post -> Choose Channel -> YouTube hides Auto-Like & Private DM sections automatically
    await tapVisible(tester, find.byKey(const Key('engagement.fab.existingPost')));
    await settle(tester);
    expect(find.text('Choose Channel'), findsOneWidget);
    await tapVisible(tester, find.text('YouTube'));
    await tapVisible(tester, find.text('My 2D AI Workflow Video'));
    await settle(tester);
    expect(find.text('Existing Post Funnel'), findsOneWidget);
    expect(find.text('Existing Video'), findsOneWidget);
    expect(find.text('Auto-Like'), findsNothing);
    expect(find.byKey(const Key('engagement.sendDmSwitch')), findsNothing);

    Navigator.of(tester.element(find.text('Existing Post Funnel'))).pop();
    await settle(tester);

    // 3. Comment Funnel: compact Universal scope dropdown beside Where It Runs, compressed When Someone Comments actions row,
    // Private DM OFF by default -> toggling ON reveals clean Required Follow + unified DM Message & Link
    await tapVisible(tester, find.byKey(const Key('engagement.fab.main')));
    await tapVisible(tester, find.byKey(const Key('engagement.fab.commentFunnel')));
    await settle(tester);
    expect(find.text('Comment Funnel'), findsOneWidget);
    expect(find.byKey(const Key('engagement.scopeDropdown')), findsOneWidget);
    expect(find.text('Account Scope'), findsNothing);
    expect(find.text('Comment Actions'), findsNothing);
    expect(find.byKey(const Key('engagement.commentActionsRow')), findsOneWidget);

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
    await tester.enterText(find.widgetWithText(TextField, 'Reply 1'), 'Check DM @{handle}');
    await tester.enterText(find.widgetWithText(TextField, 'Reply 2'), 'Sent!');

    // Enable Send Private DM (starts OFF) then toggle Required Follow (no old subtitle or handle tags)
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const Key('engagement.sendDmSwitch')));
    await settle(tester);
    expect(find.text('Verify Instagram follow before sending link'), findsNothing);

    await tapVisible(tester, find.byKey(const Key('engagement.requireFollowCheckbox')));
    await settle(tester);
    expect(find.text("I've Followed"), findsNothing);
    expect(find.text('Step 2 · Send Link After Follow Verified'), findsNothing);
    expect(find.byKey(const Key('engagement.beforeFollowField')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('engagement.dmMessageLinkField')),
      'Unlocked! Tap here: https://trimqa.com/app',
    );
    await settle(tester);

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
    expect(sent['actionSendDm'], isTrue);
    expect(sent['actionDmDeliverableUrl'], 'https://trimqa.com/app');
    expect(sent['requireFollow'], isTrue);
    expect(sent['actionEnableAiAgent'], isTrue);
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
