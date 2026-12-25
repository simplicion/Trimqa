import 'dart:io' as io;

import 'package:audioplayers/audioplayers.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:video_player/video_player.dart';

/// Manages secondary audio playback alongside [VideoPlayerController] inside
/// the Pro Video Editor session (merged from `hm21/pro_video_editor`).
class AudioHelperService {
  AudioHelperService({required this.videoController});

  final _audioPlayer = AudioPlayer();
  final VideoPlayerController videoController;
  double _lastVolumeBalance = 0;

  Future<void> initialize() {
    return _audioPlayer.setAudioContext(
      AudioContext(
        android: const AudioContextAndroid(
          isSpeakerphoneOn: false,
          stayAwake: false,
          contentType: AndroidContentType.music,
          usageType: AndroidUsageType.media,
          audioFocus: AndroidAudioFocus.none,
        ),
        iOS: AudioContextIOS(
          category: AVAudioSessionCategory.playback,
          options: const {
            AVAudioSessionOptions.mixWithOthers,
            AVAudioSessionOptions.duckOthers,
          },
        ),
      ),
    );
  }

  Future<void> dispose() async {
    await _audioPlayer.dispose();
  }

  Future<void> play(AudioTrack track) async {
    final audio = track.audio;
    Source source;
    if (audio.hasAssetPath) {
      source = AssetSource(audio.assetPath!);
    } else if (audio.hasFile) {
      source = DeviceFileSource(audio.file!.path);
    } else if (audio.hasNetworkUrl) {
      source = UrlSource(audio.networkUrl!);
    } else {
      source = BytesSource(audio.bytes!);
    }

    await _audioPlayer.setReleaseMode(ReleaseMode.loop);
    await _audioPlayer.play(source, position: track.startTime);
  }

  Future<void> pause() => _audioPlayer.pause();

  Future<void> setVolume(double volume) => _audioPlayer.setVolume(volume.clamp(0.0, 1.0));

  Future<void> seek(Duration startTime) => _audioPlayer.seek(startTime);

  /// Balances original video volume vs music/overlay track volume (`-1.0 .. 1.0`).
  Future<void> balanceAudio([double? volumeBalance]) async {
    volumeBalance ??= _lastVolumeBalance;
    double overlayVolume = 1;
    double originalVolume = 1;
    if (volumeBalance < 0) {
      overlayVolume += volumeBalance;
    } else {
      originalVolume -= volumeBalance;
    }
    await Future.wait([
      setVolume(overlayVolume),
      videoController.setVolume(originalVolume.clamp(0.0, 1.0)),
    ]);
    _lastVolumeBalance = volumeBalance;
  }

  /// Resolves an [AudioTrack]'s underlying [EditorAudio] into a local file path.
  Future<String?> safeCustomAudioPath(AudioTrack? track) async {
    final audio = track?.audio;
    if (audio == null) return null;
    if (audio.hasFile) return audio.file!.path;

    final directory = await getTemporaryDirectory();
    final filePath = '${directory.path}/pro_audio_${DateTime.now().microsecondsSinceEpoch}.mp3';
    final file = io.File(filePath);

    if (audio.hasNetworkUrl) {
      await Dio().download(audio.networkUrl!, file.path);
      return file.path;
    } else if (audio.hasAssetPath) {
      try {
        final data = await rootBundle.load('assets/${audio.assetPath!}');
        await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
        return file.path;
      } catch (e) {
        debugPrint('AudioHelperService asset write skipped: $e');
        return null;
      }
    } else if (audio.bytes != null) {
      await file.writeAsBytes(audio.bytes!, flush: true);
      return file.path;
    }
    return null;
  }
}
