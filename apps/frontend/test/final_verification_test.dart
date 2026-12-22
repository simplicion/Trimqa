import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/core/network/audio_transcription_service.dart';
import 'package:social_studio_mobile/features/studio/caption_presets_store.dart';
import 'package:social_studio_mobile/features/studio/caption_template_apply.dart';
import 'package:social_studio_mobile/features/studio/timeline_ops.dart';
import 'package:social_studio_mobile/features/workspace/account_selection_sheet.dart';

import 'support/app_harness.dart';
import 'support/fixtures.dart';

void main() {
  test('TimelineOps.highlightStressedWords emphasizes words overlapping RMS peak timestamps', () {
    final base = TimelineOps.initial(projectId: 'p1', durationMs: 6000, width: 1080, height: 1920);
    final words = <TranscriptWord>[
      TranscriptWord(text: 'This', startMs: 100, endMs: 300),
      TranscriptWord(text: 'works', startMs: 320, endMs: 650),
      TranscriptWord(text: 'fast', startMs: 680, endMs: 950),
    ];
    var ir = TimelineOps.autoCaptions(base, words, wordsPerCaption: 3);
    ir = TimelineOps.highlightStressedWords(ir, const [480]);
    final w = ir.captions.single.words;
    expect(w[0].highlight, isFalse);
    expect(w[1].highlight, isTrue);
    expect(w[1].scale, greaterThanOrEqualTo(1.15));
    expect(w[2].highlight, isFalse);
  });

  test('CaptionPresetsStore persists, exports JSON, imports JSON, and removes custom presets', () async {
    SharedPreferences.setMockInitialValues({});
    final saved = await CaptionPresetsStore.save(
      name: 'Founder Gold',
      templateId: 'BLACK_GOLD',
      overrides: const CaptionOverrides(colors: {'active': '#FFD700'}, sizePx: 54),
    );
    expect(saved.length, 1);
    final jsonText = CaptionPresetsStore.exportJson(saved.first);
    final parsed = CaptionPresetsStore.parseImportJson(jsonText);
    expect(parsed, isNotNull);
    expect(parsed!.name, 'Founder Gold');
    expect(parsed.templateId, 'BLACK_GOLD');
    expect(parsed.overrides.colors['active'], '#FFD700');
    expect(parsed.overrides.sizePx, 54);
    final afterRemove = await CaptionPresetsStore.remove(saved.first.id);
    expect(afterRemove, isEmpty);
  });

  test('CaptionTools + hotword AudioTranscriptionService contract sanity check', () {
    final t = TranscriptWord(text: '180Studio', startMs: 0, endMs: 300, speaker: 'S1');
    expect(t.toJson()['speaker'], 'S1');
    final ir = EditIrCaption(id: 'c1', startMs: 0, endMs: 300, text: '180Studio');
    expect(ir.text, '180Studio');
  });

  appTest('AccountSelectionSheet displays Linked badge for already-connected account', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/accounts/oauth/selections/:id', {
        'success': true,
        'selectionId': 'sel_linked',
        'platform': 'instagram',
        'candidates': [
          {'candidateId': 'c_existing', 'kind': 'instagram_business', 'accountName': 'Acme IG', 'username': 'acme'},
          {'candidateId': 'c_new', 'kind': 'instagram_business', 'accountName': 'Acme Studio 2', 'username': 'acme2'},
        ],
      });
    await pumpApp(tester, b);
    final ctx = tester.element(find.byType(Navigator).first);
    showAccountSelectionSheet(ctx, 'sel_linked');
    await settle(tester);
    expect(find.byKey(const ValueKey('oauth-linked-c_existing')), findsOneWidget);
    expect(find.byKey(const ValueKey('oauth-linked-c_new')), findsNothing);
    expect(find.text('Linked'), findsOneWidget);
  });
}
