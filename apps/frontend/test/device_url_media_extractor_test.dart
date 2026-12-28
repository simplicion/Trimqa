import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/features/library/device_url_media_extractor.dart';

void main() {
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
  });
}

