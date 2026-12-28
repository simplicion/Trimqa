import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/features/inbox/conversation_screen.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

/// PRODUCTION_READINESS_PLAN P1 on the phone: inbox deep link, AI auto-reply settings, composer comment funnel.
void main() {
  appTest('Inbox deep link /inbox?conversationId= opens that conversation', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/inbox?conversationId=conv1');
    expect(find.byType(ConversationScreen), findsOneWidget);
    expect(b.last('GET', '$sm/inbox/conversations/conv1'), isNotNull);
  });

  appTest('Auto-DM sheet from Engage tab: master toggle & platform checkboxes + per-account mode send the right requests', (tester) async {
    final igA = {'id': 'a1', 'platform': 'instagram', 'accountName': 'Acme IG', 'username': 'acme', 'aiInboxMode': 'off', 'dmSupported': true};
    final igB = {'id': 'a3', 'platform': 'instagram', 'accountName': 'Acme Shop', 'username': 'acmeshop', 'aiInboxMode': 'off', 'dmSupported': true};
    final li = {'id': 'a2', 'platform': 'linkedin', 'accountName': 'Acme LinkedIn', 'aiInboxMode': 'off', 'dmSupported': true};
    final b = seededBackend()
      ..json('GET', '$sm/inbox/ai-settings', {'success': true, 'accounts': [igA, igB, li]})
      ..json('PUT', '$sm/inbox/ai-settings/accounts/:id', {'success': true, 'account': {...igA, 'aiInboxMode': 'qualify'}})
      ..json('PUT', '$sm/inbox/ai-settings/bulk', {'success': true, 'updated': 2, 'mode': 'qualify'});
    await pumpApp(tester, b, location: '/engagement');
    await tapVisible(tester, find.byKey(const Key('engagement.autoDmCard')));
    expect(find.text('Enable Auto-DM'), findsOneWidget);

    await tapVisible(tester, find.text('Enable Auto-DM'));
    expect(find.text('Select platforms for Auto-DM'), findsOneWidget);
    await tapVisible(tester, find.text('Save Auto-DM'));
    expect(b.last('PUT', '$sm/inbox/ai-settings/bulk'), isNotNull);

    // Inline switch on Auto-DM card toggles bulk Auto-DM directly from Engagement screen
    await tapVisible(tester, find.byKey(const Key('engagement.autoDmSwitch')));
    expect(b.last('PUT', '$sm/inbox/ai-settings/bulk')!.json['mode'], 'qualify');

    // Reopen sheet to check per-account mode customization inside ExpansionTile
    await tapVisible(tester, find.byKey(const Key('engagement.autoDmCard')));
    await tapVisible(tester, find.text('Per-account modes & instructions'));
    await tapVisible(tester, find.descendant(of: find.byType(SegmentedButton<String>).first, matching: find.text('Qualify leads')));
    expect(b.last('PUT', '$sm/inbox/ai-settings/accounts/a1')!.json, {'mode': 'qualify'});
  });

  appTest('Engagement New Automation form hides DM Keyword, defaults Send Private DM off, and saves simplified Comment Funnel', (tester) async {
    final b = seededBackend()
      ..json('POST', '$sm/engagement/rules', {
        'success': true,
        'rule': {
          'id': 'r-new-1',
          'userId': 'u1',
          'name': 'IG Reel DM Funnel',
          'status': 'active',
          'triggerType': 'comment_keyword',
          'triggerKeywords': ['GUIDE'],
          'actionAutoLike': true,
          'actionSendDm': true,
          'actionDmTemplate': 'Grab the guide here: https://trimqa.com/guide',
          'actionDmDeliverableUrl': 'https://trimqa.com/guide',
          'actionEnableAiAgent': true,
        },
      }, status: 201);
    await pumpApp(tester, b, location: '/engagement');
    await tapVisible(tester, find.byKey(const Key('engagement.fab.main')));
    await settle(tester);
    expect(find.byKey(const Key('engagement.fab.existingPost')), findsOneWidget);
    expect(find.byKey(const Key('engagement.fab.commentFunnel')), findsOneWidget);
    expect(find.text('DM Keyword'), findsNothing);

    await tapVisible(tester, find.byKey(const Key('engagement.fab.commentFunnel')));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Automation Name *'), 'IG Reel DM Funnel');
    await tester.enterText(find.widgetWithText(TextField, 'Trigger Keywords *'), 'GUIDE');

    // Send Private DM starts OFF by default
    final dmSwitch = tester.widget<Switch>(find.byKey(const Key('engagement.sendDmSwitch')));
    expect(dmSwitch.value, isFalse);

    // Enable Private DM and fill unified DM Message & Link field
    await tapVisible(tester, find.byKey(const Key('engagement.sendDmSwitch')));
    await settle(tester);
    expect(find.text('Verify Instagram follow before sending link'), findsNothing);

    await tester.enterText(
      find.byKey(const Key('engagement.dmMessageLinkField')),
      'Grab the guide here: https://trimqa.com/guide',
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
    expect(sent['actionAutoLike'], isTrue);
    expect(sent['actionSendDm'], isTrue);
    expect(sent['actionEnableAiAgent'], isTrue);
    expect(sent['actionDmDeliverableUrl'], 'https://trimqa.com/guide');
    expect(sent['actionAiPublicReply'], isFalse);
    expect(sent['triggerType'], 'comment_keyword');
  });

  appTest('Composer funnel: Enable Auto-DM & Comment attaches selected saved automation rule to post', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/engagement/rules', {
        'success': true,
        'rules': [
          {
            'id': 'r1',
            'userId': 'u1',
            'name': 'Lead Delivery Flow',
            'status': 'paused',
            'triggerType': 'comment_any',
            'triggerKeywords': <String>[],
            'actionPublicReplies': ['Sent it to your DMs!'],
            'actionDmTemplate': 'Here: https://acme.test/g',
          }
        ],
      })
      ..json('POST', '$sm/posts', {'success': true, 'post': postJson(id: 'post9', title: 'New drop')}, status: 201)
      ..json('GET', '$sm/posts/post9', {'success': true, 'post': postJson(id: 'post9', title: 'New drop')})
      ..json('PUT', '$sm/engagement/rules/r1', {
        'success': true,
        'rule': {'id': 'r1', 'userId': 'u1', 'name': 'Lead Delivery Flow', 'status': 'active', 'postId': 'post9'},
      });
    await pumpApp(tester, b, location: '/posts/new?projectId=p1');
    await tester.enterText(find.widgetWithText(TextField, 'Caption *'), 'Our new drop lands Friday.');
    await tapVisible(tester, find.text('Instagram'));
    if (find.text('Save Instagram Settings').evaluate().isNotEmpty) await tapVisible(tester, find.text('Save Instagram Settings'));
    await tapVisible(tester, find.widgetWithText(ElevatedButton, 'Next'));
    await tapVisible(tester, find.text('Enable Auto-DM & Comment'));
    await tapVisible(tester, find.text('Lead Delivery Flow'));
    await tapVisible(tester, find.text('Create Post'));

    final rule = b.last('PUT', '$sm/engagement/rules/r1')!.json;
    expect(rule['postId'], 'post9');
    expect(rule['status'], 'active');
  });
}
