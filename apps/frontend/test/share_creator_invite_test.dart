import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/routing/deep_links.dart';
import 'package:social_studio_mobile/core/services/install_referrer_service.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/features/share/shared_showcase_screen.dart';

class _FakeShareApiClient extends ApiClient {
  _FakeShareApiClient()
      : super(tokens: TokenStore(InMemoryKeyValueStore()), baseUrl: 'https://test.local');

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? query,
    Duration? timeout,
    bool auth = true,
    bool device = false,
    CancelToken? cancelToken,
  }) async {
    if (path.contains('/share/Inv12345')) {
      return {
        'success': true,
        'share': {
          'code': 'Inv12345',
          'targetType': 'creator_invite',
          'targetId': 'u_inviter',
          'title': 'Prince invited you to Trimqa',
          'subtitle': 'Create 2D animated videos & automate your socials. Try free for 3 days.',
          'creatorName': 'Prince',
          'canRemix': false,
        },
      };
    }
    return {'success': true};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('DeepLinkService & InstallReferrerService resolve 180workspace.com/s/<code> and deferred referrers cleanly', () {
    final dl = DeepLinkService();
    expect(dl.routeFor(Uri.parse('https://180workspace.com/s/Inv12345')), '/watch/Inv12345');
    expect(dl.routeFor(Uri.parse('https://www.180workspace.com/s/Inv12345')), '/watch/Inv12345');
    expect(dl.routeFor(Uri.parse('workspace180://s/Inv12345')), '/watch/Inv12345');

    expect(InstallReferrerService.parseRouteFromReferrer('trimqa_share=Inv12345'), '/watch/Inv12345');
    expect(
      InstallReferrerService.parseRouteFromReferrer(Uri.encodeComponent('utm_source=wa&trimqa_share=Inv12345')),
      '/watch/Inv12345',
    );
  });

  testWidgets('SharedShowcaseViewerScreen displays dedicated Creator Invite card and CTA', (tester) async {
    final fakeApi = _FakeShareApiClient();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(fakeApi),
        ],
        child: const MaterialApp(
          home: SharedShowcaseViewerScreen(code: 'Inv12345'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('share.creatorInviteHero')), findsOneWidget);
    expect(find.text('CREATOR INVITE · 3-DAY FREE TRIAL'), findsOneWidget);
    expect(find.text('Invited by Prince'), findsOneWidget);
    expect(find.byKey(const Key('share.showcasePrimaryAction')), findsOneWidget);
  });
}
