import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/core/routing/deep_links.dart';
import 'package:social_studio_mobile/features/studio/timeline_ops.dart';

void main() {
  test('DeepLinkService routes custom-scheme non-OAuth links without hijacking them to oauth-callback', () {
    final router = DeepLinkService();
    expect(router.routeFor(Uri.parse('workspace180://posts/p123')), '/posts/p123');
    expect(router.routeFor(Uri.parse('one80://inbox/c99')), '/inbox/c99');
    expect(router.routeFor(Uri.parse('workspace180://projects/proj1?tab=content')), '/projects/proj1/content');
    expect(router.routeFor(Uri.parse('workspace180://review/rev7')), '/review/rev7');

    // Genuine OAuth callbacks still route to /oauth-callback.
    expect(
      router.routeFor(Uri.parse('workspace180://oauth-callback?code=abc&state=xyz')),
      '/oauth-callback?code=abc&state=xyz',
    );
    expect(
      router.routeFor(Uri.parse('one80://oauth?accountId=a1&status=connected')),
      '/oauth-callback?accountId=a1&status=connected',
    );
  });

  test('TimelineOps.updateCaptionPosition updates nested styleV2 custom x/y and preserves language', () {
    final ir = MobileEditIr(
      projectId: 'p1',
      canvas: EditIrCanvas(width: 1080, height: 1920, fps: 30),
      durationMs: 5000,
      clips: [
        EditIrClip(
          id: 'c1',
          assetId: 'a1',
          sourceStartMs: 0,
          sourceEndMs: 5000,
          timelineStartMs: 0,
          timelineEndMs: 5000,
        ),
      ],
      captions: [
        EditIrCaption(
          id: 'cap1',
          startMs: 0,
          endMs: 2000,
          text: 'Namaste India',
          language: 'hi',
          style: {
            'positionX': 0.5,
            'positionY': 0.72,
            'styleV2': {'version': 2, 'position': 'lower-third', 'x': 0.5, 'y': 0.68},
          },
        ),
      ],
    );

    final moved = TimelineOps.updateCaptionPosition(ir, 'cap1', positionX: 0.3, positionY: 0.25);
    final cap = moved.captions.single;
    expect(cap.language, 'hi');
    expect(cap.style['positionX'], closeTo(0.3, 0.001));
    expect(cap.style['positionY'], closeTo(0.25, 0.001));
    final v2 = cap.style['styleV2'] as Map<String, dynamic>;
    expect(v2['position'], 'custom');
    expect(v2['x'], closeTo(0.3, 0.001));
    expect(v2['y'], closeTo(0.25, 0.001));
  });

  test('TimelineOps.styleCaptions preserves caption language', () {
    final ir = MobileEditIr(
      projectId: 'p1',
      canvas: EditIrCanvas(width: 1080, height: 1920, fps: 30),
      durationMs: 4000,
      clips: [
        EditIrClip(
          id: 'c1',
          assetId: 'a1',
          sourceStartMs: 0,
          sourceEndMs: 4000,
          timelineStartMs: 0,
          timelineEndMs: 4000,
        ),
      ],
      captions: [
        EditIrCaption(id: 'cap1', startMs: 0, endMs: 2000, text: 'Hello', language: 'te'),
      ],
    );

    final styled = TimelineOps.styleCaptions(ir, 'bold');
    expect(styled.captions.single.language, 'te');
  });
}
