import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/media/social_media_image_prep.dart';
import 'package:social_studio_mobile/features/studio/remote_caption_catalog_service.dart';
import 'package:social_studio_mobile/features/studio/text_style_pickers.dart';

void main() {
  test('SocialMediaImagePrep identifies image extensions and falls back gracefully off-Android', () async {
    expect(SocialMediaImagePrep.isImagePath('/tmp/slide.png'), isTrue);
    expect(SocialMediaImagePrep.isImagePath('/tmp/photo.HEIC'), isTrue);
    expect(SocialMediaImagePrep.isImagePath('/tmp/clip.mp4'), isFalse);

    final out = await SocialMediaImagePrep.prepareForUpload('/tmp/clip.mp4');
    expect(out.path, '/tmp/clip.mp4');
    expect(out.aspectRatio, isNull);
  });

  test('CommunityCaptionPreset validates templateId and normalizes @handle', () {
    final valid = CommunityCaptionPreset.fromJson({
      'id': 'p1',
      'name': 'Clean Gold',
      'handle': 'founder',
      'templateId': 'FOUNDER_PUNCH',
      'overrides': {'colors': {'active': '#FACC15'}},
      'likes': 42,
      'isNew': true,
    });
    expect(valid, isNotNull);
    expect(valid!.handle, '@founder');
    expect(valid.likes, 42);
    expect(valid.isNew, isTrue);

    final badTemplate = CommunityCaptionPreset.fromJson({
      'id': 'p2',
      'name': 'Broken',
      'handle': '@x',
      'templateId': 'DOES_NOT_EXIST',
    });
    expect(badTemplate, isNull);
  });

  testWidgets('StylePickerRow renders label, value and handles tap', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StylePickerRow(
            label: 'Font',
            valueLabel: 'Montserrat',
            onTap: () => tapped = true,
          ),
        ),
      ),
    );
    expect(find.text('Font'), findsOneWidget);
    expect(find.text('Montserrat'), findsOneWidget);
    await tester.tap(find.text('Montserrat'));
    expect(tapped, isTrue);
  });
}
