import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/ai/ai_inference_router.dart';
import 'package:social_studio_mobile/core/ai/local_script_generator.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/features/director/ai_director_service.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

void main() {
  test('Cloud AiInferenceRouter calls server /complete and /status cleanly', () async {
    final seenPaths = <String>[];
    final seenBodies = <Map<String, dynamic>>[];

    final adapter = _StubAdapter((opts) async {
      seenPaths.add(opts.path);
      if (opts.path.endsWith('/ai/status')) {
        return ResponseBody.fromString(
          jsonEncode({
            'success': true,
            'available': true,
            'mode': 'managed_cloud',
            'status': 'ready',
            'redundancyCount': 2,
          }),
          200,
          headers: {Headers.contentTypeHeader: ['application/json']},
        );
      }
      if (opts.data is Map) {
        seenBodies.add((opts.data as Map).cast<String, dynamic>());
      }
      return ResponseBody.fromString(
        jsonEncode({
          'success': true,
          'text': '```json\n{"headline":"Hook","ok":true}\n```',
          'engineLabel': '180 Cloud AI',
          'cached': false,
        }),
        200,
        headers: {Headers.contentTypeHeader: ['application/json']},
      );
    });

    final api = ApiClient(
      tokens: TokenStore(InMemoryKeyValueStore()),
      baseUrl: 'https://api.test',
      adapter: adapter,
    );
    final router = AiInferenceRouter(api);

    final status = await router.fetchStatus();
    expect(status.isReady, isTrue);
    expect(status.redundancyCount, 2);

    final res = await router.complete(
      task: 'script',
      systemPrompt: 'sys',
      userPrompt: 'write a script',
      expectJson: true,
    );
    expect(res.source, AiExecutionSource.studioServer);
    expect(res.engineLabel, '180 Cloud AI');
    expect(res.usedFallback, isFalse);
    expect(AiInferenceRouter.decodeJsonObject(res.text)['headline'], 'Hook');
    expect(seenBodies.single['task'], 'script');
    expect(seenBodies.single['expectJson'], isTrue);
    expect(seenPaths.any((p) => p.endsWith('/ai/status')), isTrue);
    expect(seenPaths.any((p) => p.endsWith('/ai/complete')), isTrue);
  });

  test('LocalHookScorer ranks concise concrete hooks ahead of cliches', () {
    expect(LocalHookScorer.score('Stop scrolling right now'), lessThan(40));
    expect(
      LocalHookScorer.score('3 editing cuts that double your watch time'),
      greaterThan(75),
    );
  });

  test('DirectorResponse treats cloud_ai as a real AI badge, not a deterministic rule fallback', () {
    final ir = MobileEditIr(
      projectId: 'p',
      canvas: EditIrCanvas(width: 1080, height: 1920),
      durationMs: 5000,
      clips: [EditIrClip(id: 'c1', sourceStartMs: 0, sourceEndMs: 5000, timelineStartMs: 0, timelineEndMs: 5000)],
    ).toJson();
    final cloud = DirectorResponse.fromData({
      'plannerSource': 'cloud_ai',
      'plannerReason': '180 Cloud AI',
      'summary': 'Added captions',
      'editIR': ir,
    });
    expect(cloud.isCloudAi, isTrue);
    expect(cloud.hasCustomAiBadge, isTrue);
    expect(cloud.isFallback, isFalse);
  });
}
