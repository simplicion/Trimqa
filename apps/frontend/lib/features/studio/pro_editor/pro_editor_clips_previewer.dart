import 'dart:io' as io;

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:pro_video_editor/pro_video_editor.dart';
import 'package:video_player/video_player.dart';

/// Displays an interactive clip trim/preview player inside ProImageEditor's
/// Grounded Clips sub-editor (merged from `hm21/pro_video_editor`).
class ClipsPreviewer extends StatefulWidget {
  const ClipsPreviewer({
    super.key,
    required this.proController,
    required this.videoConfigs,
    required this.videoClip,
  });

  final ProVideoController proController;
  final VideoEditorConfigs videoConfigs;
  final VideoClip videoClip;

  @override
  State<ClipsPreviewer> createState() => _ClipsPreviewerState();
}

class _ClipsPreviewerState extends State<ClipsPreviewer> {
  VideoPlayerController? _controller;
  bool _isInitialized = false;
  bool _isSeeking = false;
  TrimDurationSpan? _durationSpan;
  TrimDurationSpan? _tempDurationSpan;
  Duration _clipDuration = Duration.zero;

  @override
  void initState() {
    super.initState();
    widget.proController.initialize(
      callbacksAudioFunction: () => const AudioEditorCallbacks(),
      callbacksFunction: () => VideoEditorCallbacks(
        onPause: () => _controller?.pause(),
        onPlay: () => _controller?.play(),
        onMuteToggle: (isMuted) {
          _controller?.setVolume(isMuted ? 0 : 100);
        },
        onTrimSpanUpdate: (durationSpan) {
          if (_controller?.value.isPlaying == true) {
            widget.proController.pause();
          }
        },
        onTrimSpanEnd: _seekToPosition,
      ),
      configsFunction: () => widget.videoConfigs,
    );
    _initializePlayer();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _initializePlayer() async {
    final video = widget.videoClip.clip;
    final VideoPlayerController ctrl;
    if (video.hasFile) {
      ctrl = VideoPlayerController.file(io.File(video.file!.path));
    } else if (video.hasAssetPath) {
      ctrl = VideoPlayerController.asset(video.assetPath!);
    } else if (video.hasNetworkUrl) {
      ctrl = VideoPlayerController.networkUrl(Uri.parse(video.networkUrl!));
    } else {
      final directory = await getApplicationCacheDirectory();
      final file = io.File('${directory.path}/clip_preview_${widget.videoClip.id}.mp4');
      await file.writeAsBytes(video.bytes!);
      ctrl = VideoPlayerController.file(file);
    }
    _controller = ctrl;

    await Future.wait([
      ctrl.initialize(),
      ctrl.setVolume(widget.videoConfigs.initialMuted ? 0 : 100),
    ]);

    try {
      final meta = await ProVideoEditor.instance.getMetadata(
        EditorVideo.autoSource(
          file: video.file,
          byteArray: video.bytes,
          assetPath: video.assetPath,
          networkUrl: video.networkUrl,
        ),
      );
      _clipDuration = meta.duration;
    } catch (_) {
      _clipDuration = widget.videoClip.duration;
    }
    if (!mounted) return;

    ctrl.addListener(() {
      if (!mounted) return;
      final duration = ctrl.value.position;
      widget.proController.setPlayTime(duration);
      if (_isSeeking) return;
      if (_durationSpan != null && duration >= _durationSpan!.end) {
        _seekToPosition(_durationSpan!);
      } else if (_clipDuration > Duration.zero && duration >= _clipDuration) {
        _seekToPosition(
          TrimDurationSpan(start: Duration.zero, end: widget.videoClip.duration),
        );
      }
    });

    setState(() => _isInitialized = true);
  }

  Future<void> _seekToPosition(TrimDurationSpan span) async {
    _durationSpan = span;
    if (_isSeeking) {
      _tempDurationSpan = span;
      return;
    }
    _isSeeking = true;
    widget.proController.pause();
    widget.proController.setPlayTime(span.start);
    await _controller?.pause();
    await _controller?.seekTo(span.start);
    _isSeeking = false;

    if (_tempDurationSpan != null) {
      final next = _tempDurationSpan!;
      _tempDurationSpan = null;
      await _seekToPosition(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 300),
      opacity: _isInitialized && ctrl != null ? 1 : 0,
      child: _isInitialized && ctrl != null
          ? Center(
              child: AspectRatio(
                aspectRatio: ctrl.value.aspectRatio > 0 ? ctrl.value.aspectRatio : 9 / 16,
                child: VideoPlayer(ctrl),
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}
