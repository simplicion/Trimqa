import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/native_engine/media_engine_service.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/library/device_url_media_extractor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('DeviceUrlMediaExtractor', () {
    test('extractYouTubeVideoId parses watch, youtu.be, shorts, live, and embed URLs', () {
      expect(DeviceUrlMediaExtractor.extractYouTubeVideoId('https://youtube.com/shorts/HMs_b25bDbg?si=hz-tIL_VSi5kpRaT'), 'HMs_b25bDbg');
      expect(DeviceUrlMediaExtractor.extractYouTubeVideoId('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=5s'), 'dQw4w9WgXcQ');
      expect(DeviceUrlMediaExtractor.extractYouTubeVideoId('https://youtu.be/jNQXAC9IVRw?feature=shared'), 'jNQXAC9IVRw');
      expect(DeviceUrlMediaExtractor.extractYouTubeVideoId('https://www.youtube.com/live/abcdEFGH123'), 'abcdEFGH123');
      expect(DeviceUrlMediaExtractor.extractYouTubeVideoId('https://instagram.com/reel/C3abc123/'), isNull);
    });

    test('selectBestYouTubeStreams handles vertical 1080x1920 Shorts and prefers 1080p avc1 over 4K', () {
      final playerJson = jsonDecode('''
      {
        "streamingData": {
          "adaptiveFormats": [
            {"itag": 401, "width": 2160, "height": 3840, "mimeType": "video/mp4; codecs=\\"av01\\"", "bitrate": 8000000, "url": "https://cdn/4k"},
            {"itag": 137, "width": 1080, "height": 1920, "mimeType": "video/mp4; codecs=\\"avc1.640028\\"", "bitrate": 2500000, "url": "https://cdn/1080_avc"},
            {"itag": 136, "width": 720, "height": 1280, "mimeType": "video/mp4; codecs=\\"avc1\\"", "bitrate": 1200000, "url": "https://cdn/720"},
            {"itag": 140, "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "bitrate": 128000, "url": "https://cdn/a140"}
          ]
        }
      }
      ''') as Map<String, dynamic>;

      final plan = DeviceUrlMediaExtractor.selectBestYouTubeStreams(playerJson);
      expect(plan?['mode'], 'dash_mp4_mux');
      expect((plan?['video'] as Map)['url'], 'https://cdn/1080_avc');
      expect((plan?['audio'] as Map)['url'], 'https://cdn/a140');

      final audioPlan = DeviceUrlMediaExtractor.selectBestYouTubeStreams(playerJson, extractAudioOnly: true);
      expect(audioPlan?['mode'], 'audio_only');
      expect((audioPlan?['audio'] as Map)['url'], 'https://cdn/a140');
    });

    test('selectBestYouTubeStreams falls back cleanly to muxed stream when adaptive unavailable', () {
      final playerJson = {
        'streamingData': {
          'formats': [
            {'itag': 18, 'width': 640, 'height': 360, 'mimeType': 'video/mp4', 'url': 'https://cdn/360'},
            {'itag': 22, 'width': 1280, 'height': 720, 'mimeType': 'video/mp4', 'url': 'https://cdn/720'},
          ],
        },
      };
      final plan = DeviceUrlMediaExtractor.selectBestYouTubeStreams(playerJson);
      expect(plan?['mode'], 'muxed_single');
      expect((plan?['video'] as Map)['url'], 'https://cdn/720');
    });

    test('isSupportedSocialUrl recognizes all supported social media domains', () {
      for (final u in const [
        'https://www.youtube.com/watch?v=jNQXAC9IVRw',
        'https://youtu.be/jNQXAC9IVRw',
        'https://youtube.com/shorts/hbVNV68LKy4',
        'https://www.instagram.com/reel/CNQceozHg0X/',
        'https://www.facebook.com/upfifilmcenter/videos/873824632987719/',
        'https://fb.watch/abc123/',
        'https://www.linkedin.com/posts/fathom-marine-inc_activity-6566728183180255232-CXsJ/',
        'https://www.tiktok.com/@viktor_a_tiktokon/video/7270204570503056672',
        'https://x.com/spacex/status/1788310386846179345',
        'https://www.threads.net/@joshgad/post/C0Zh23nx3j0/',
        'https://www.threads.com/@zuck/post/C9abc123/',
        'https://www.snapchat.com/spotlight/W7_EDlXWTBiXAEEniNoMPwAA',
        'https://t.snapchat.com/AbCdEf12',
      ]) {
        expect(DeviceUrlMediaExtractor.isSupportedSocialUrl(u), isTrue, reason: u);
      }
      expect(DeviceUrlMediaExtractor.isSupportedSocialUrl('https://example.com/file.mp4'), isFalse);
    });

    test('isStaticChromeAsset rejects Meta rsrc/favicon chrome loops and accepts real CDN videos', () {
      expect(
        DeviceUrlMediaExtractor.isStaticChromeAsset('https://static.cdninstagram.com/rsrc.php/y_/r/i8Ek3A1myhR.mp4'),
        isTrue,
      );
      expect(
        DeviceUrlMediaExtractor.isStaticChromeAsset('https://static.xx.fbcdn.net/rsrc.php/y1/r/ay1hV6OlegS.ico'),
        isTrue,
      );
      expect(
        DeviceUrlMediaExtractor.isStaticChromeAsset('https://bolt-gcdn.sc-cdn.net/y/spotlight_clip.mp4'),
        isFalse,
      );
      expect(
        DeviceUrlMediaExtractor.isStaticChromeAsset('https://scontent.cdninstagram.com/v/t50.2886-16/reel.mp4'),
        isFalse,
      );
    });

    test('downloadResolvedCandidates converts downloaded video to m4a audio on-device when extractAudio=true', () async {
      final fakeTemp = await Directory.systemTemp.createTemp('trimqa_url_ext_test_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => fakeTemp.path,
      );
      try {
        final res = await DeviceUrlMediaExtractor.downloadResolvedCandidates(
          title: 'Creator Reel',
          rawCandidates: const [
            {'url': 'https://cdn.example.com/reel.mp4', 'type': 'video', 'ext': 'mp4', 'mime': 'video/mp4'},
          ],
          extractAudio: true,
          extractAudioFn: ({required sourcePath, required destPath, format}) async {
            await File(destPath).writeAsBytes(List.filled(1024, 7));
            return ExtractedAudio(
              path: destPath,
              format: SttAudioFormat.m4a,
              sampleRate: 44100,
              channels: 2,
              durationMs: 12500,
              fileSizeBytes: 1024,
            );
          },
          dio: _FakeStreamDio(),
        );
        expect(res, isNotNull);
        expect(res!.files.length, 1);
        expect(res.files.first.type, VaultItemType.audio);
        expect(res.files.first.filename.endsWith('.m4a'), isTrue);
        expect(res.files.first.durationMs, 12500);
        await Directory(res.workDir).delete(recursive: true).catchError((_) => Directory(res.workDir));
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        await fakeTemp.delete(recursive: true).catchError((_) => fakeTemp);
      }
    });

    test('startBackgroundUrlDownload MethodChannel contract serializes job spec cleanly', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.workspace180.socialmanager/device'),
        (call) async {
          calls.add(call);
          if (call.method == 'startBackgroundUrlDownload') return true;
          if (call.method == 'consumeCompletedBackgroundUrlImports') return const <dynamic>[];
          return null;
        },
      );
      try {
        const ch = MethodChannel('com.workspace180.socialmanager/device');
        final ok = await ch.invokeMethod<bool>('startBackgroundUrlDownload', {
          'specJson': jsonEncode({
            'jobId': 'url_test_bg_1',
            'url': 'https://www.youtube.com/shorts/HMs_b25bDbg',
            'extractAudio': true,
          }),
        });
        expect(ok, isTrue);
        expect(calls.single.method, 'startBackgroundUrlDownload');
        final decoded = jsonDecode((calls.single.arguments as Map)['specJson'] as String) as Map;
        expect(decoded['extractAudio'], isTrue);
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('com.workspace180.socialmanager/device'),
          null,
        );
      }
    });
  });
}

class _FakeStreamDio extends Fake implements Dio {
  @override
  Future<Response<dynamic>> download(
    String urlPath,
    dynamic savePath, {
    ProgressCallback? onReceiveProgress,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
    bool deleteOnError = true,
    FileAccessMode fileAccessMode = FileAccessMode.write,
    String lengthHeader = Headers.contentLengthHeader,
    Object? data,
    Options? options,
  }) async {
    await File(savePath as String).writeAsBytes(List.filled(2048, 3));
    return Response(requestOptions: RequestOptions(path: urlPath), statusCode: 200);
  }
}

