import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../../core/billing/plan_access_guard.dart';
import '../../../core/config/app_config.dart';
import '../../../core/providers.dart';
import '../../../core/routing/app_navigation.dart';
import '../../../core/services/install_referrer_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/util/audit_timestamps.dart';
import '../../../core/widgets/common.dart';
import '../../library/save_to_folder_sheet.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'revise_video_sheet.dart';
import 'video_agent_settings_screen.dart';
import 'video_job_actions.dart';
import 'video_versions_sheet.dart';

/// Full-screen in-app MP4 player with CDN + authenticated API streaming fallback,
/// back-and-forth scrubbing (-10s / Seek Slider / +10s), speed/mute/fit controls,
/// gallery download with progress, Share, Post to Socials, Revise with AI, and Delete.
class VideoRenderPlayerScreen extends ConsumerStatefulWidget {
  const VideoRenderPlayerScreen({super.key, required this.job});

  final VideoRenderJob job;

  /// Pushes the player on the root navigator so bottom tabs never obscure full-screen playback.
  static Future<T?> open<T>(BuildContext context, VideoRenderJob job) {
    return Navigator.of(context, rootNavigator: true).push<T>(
      MaterialPageRoute<T>(builder: (_) => VideoRenderPlayerScreen(job: job)),
    );
  }

  @override
  ConsumerState<VideoRenderPlayerScreen> createState() => _VideoRenderPlayerScreenState();
}

class _VideoRenderPlayerScreenState extends ConsumerState<VideoRenderPlayerScreen> {
  VideoPlayerController? _controller;
  String? _loadError;
  bool _busy = false;
  String? _prefetchedTitle;
  String? _prefetchedCaption;
  bool _showChrome = true;
  bool _fillScreen = false;
  bool _muted = false;
  double _playbackSpeed = 1.0;
  double? _scrubValueMs;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _prefetchedTitle = widget.job.socialTitle;
    _prefetchedCaption = widget.job.socialCaption;
    if (widget.job.isCompleted) {
      _initPlayer();
      unawaited(_prefetchSocialCopyIfNeeded());
    }
  }

  Future<void> _prefetchSocialCopyIfNeeded() async {
    final hasTitle = _prefetchedTitle != null && _prefetchedTitle!.trim().isNotEmpty;
    final hasCaption = _prefetchedCaption != null &&
        _prefetchedCaption!.trim().isNotEmpty &&
        !looksLikeRenderDirectivePrompt(_prefetchedCaption);
    if (hasTitle && hasCaption) return;
    try {
      final res = await ref.read(videoAgentApiProvider).generateSocialCopy(
            widget.job.id,
            projectId: widget.job.projectId,
          );
      if (!mounted) return;
      setState(() {
        if (res.title.isNotEmpty) _prefetchedTitle = res.title;
        if (res.caption.isNotEmpty) _prefetchedCaption = res.caption;
      });
    } catch (_) {
      // PostComposerScreen also generates on demand if needed
    }
  }

  void _onControllerTick() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _initPlayer() async {
    setState(() => _loadError = null);
    final url = widget.job.outputVideoUrl;
    final token = await ref.read(tokenStoreProvider).accessToken;
    final proxyUrl = '${AppConfig.apiBaseUrl}/api/v1/video-agent/jobs/${widget.job.id}/media';

    final candidates = <({String uri, Map<String, String> headers})>[
      if (url != null && url.isNotEmpty) (uri: url, headers: const <String, String>{}),
      if (widget.job.id.isNotEmpty)
        (
          uri: proxyUrl,
          headers: <String, String>{
            if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
        ),
    ];

    if (candidates.isEmpty) {
      if (mounted) setState(() => _loadError = 'No video URL available.');
      return;
    }

    Object? lastErr;
    for (final c in candidates) {
      VideoPlayerController? ctrl;
      try {
        ctrl = VideoPlayerController.networkUrl(Uri.parse(c.uri), httpHeaders: c.headers);
        await ctrl.initialize().timeout(const Duration(seconds: 8));
        await ctrl.setLooping(true);
        await ctrl.setPlaybackSpeed(_playbackSpeed);
        await ctrl.setVolume(_muted ? 0.0 : 1.0);
        await ctrl.play();
        if (!mounted) {
          await ctrl.dispose();
          return;
        }
        ctrl.addListener(_onControllerTick);
        setState(() {
          _controller = ctrl;
          _loadError = null;
        });
        _scheduleAutoHide();
        return;
      } catch (e) {
        lastErr = e;
        try {
          await ctrl?.dispose();
        } catch (_) {}
      }
    }

    if (mounted) {
      setState(() => _loadError = 'Could not load video: ${errorText(lastErr ?? 'Network error')}');
    }
  }

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    if (_controller?.value.isPlaying == true) {
      _hideTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _controller?.value.isPlaying == true && _scrubValueMs == null) {
          setState(() => _showChrome = false);
        }
      });
    }
  }

  void _toggleChrome() {
    setState(() => _showChrome = !_showChrome);
    if (_showChrome) _scheduleAutoHide();
  }

  void _togglePlayPause() {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    setState(() {
      if (ctrl.value.isPlaying) {
        ctrl.pause();
        _showChrome = true;
        _hideTimer?.cancel();
      } else {
        ctrl.play();
        _scheduleAutoHide();
      }
    });
  }

  Future<void> _seekRelative(Duration delta) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final dur = ctrl.value.duration;
    final pos = ctrl.value.position + delta;
    final clamped = pos < Duration.zero ? Duration.zero : (pos > dur ? dur : pos);
    await ctrl.seekTo(clamped);
    _scheduleAutoHide();
  }

  Future<void> _toggleMute() async {
    final ctrl = _controller;
    setState(() => _muted = !_muted);
    if (ctrl != null && ctrl.value.isInitialized) {
      await ctrl.setVolume(_muted ? 0.0 : 1.0);
    }
    _scheduleAutoHide();
  }

  Future<void> _cycleSpeed() async {
    const speeds = [1.0, 1.25, 1.5, 2.0, 0.5];
    final nextIdx = (speeds.indexOf(_playbackSpeed) + 1) % speeds.length;
    final nextSpeed = speeds[nextIdx];
    setState(() => _playbackSpeed = nextSpeed);
    if (_controller != null && _controller!.value.isInitialized) {
      await _controller!.setPlaybackSpeed(nextSpeed);
    }
    _scheduleAutoHide();
  }

  String _formatDuration(Duration d) {
    final totalSecs = d.inSeconds.clamp(0, 86400);
    final mins = (totalSecs ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSecs % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller?.removeListener(_onControllerTick);
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _download() async {
    if (_busy) return;
    await downloadVideoToGallery(
      context,
      widget.job.copyWith(socialTitle: _prefetchedTitle, socialCaption: _prefetchedCaption),
      ref: ref,
    );
  }

  Future<void> _saveToLibrary() async {
    if (_busy) return;
    final token = await ref.read(tokenStoreProvider).accessToken;
    final dlState = VideoDownloadManager.states.value[widget.job.id];
    final localCached = dlState?.status == 'completed' ? dlState?.savedPath : null;
    final fallbackProxy = '${AppConfig.apiBaseUrl}/api/v1/video-agent/jobs/${widget.job.id}/media';
    final remoteUrl = (widget.job.outputVideoUrl != null && widget.job.outputVideoUrl!.isNotEmpty)
        ? widget.job.outputVideoUrl!
        : fallbackProxy;
    if (!mounted) return;
    final rawTitle = (_prefetchedTitle != null && _prefetchedTitle!.trim().isNotEmpty)
        ? _prefetchedTitle!.trim()
        : widget.job.cleanFirstLineTitle;
    await SaveToFolderSheet.showVideo(
      context,
      defaultTitle: rawTitle.isEmpty ? 'Trimqa Video' : rawTitle,
      localVideoPath: localCached,
      remoteVideoUrl: remoteUrl,
      videoAuthToken: remoteUrl == fallbackProxy ? token : null,
      durationMs: (_controller?.value.duration.inMilliseconds ?? 0) > 0
          ? _controller!.value.duration.inMilliseconds
          : (widget.job.durationMs ?? 0),
      tags: const ['studio-render', 'local-only'],
    );
  }

  void _openPostComposer() {
    final jobWithCopy = widget.job.copyWith(
      socialTitle: _prefetchedTitle,
      socialCaption: _prefetchedCaption,
    );
    openSocialPostWithVideo(context, jobWithCopy, projectId: widget.job.projectId);
  }

  Future<void> _revise() async {
    final created = await ReviseVideoSheet.show(
      context,
      job: widget.job,
      projectId: widget.job.projectId ?? ref.read(activeVideoAgentProjectIdProvider),
    );
    if (created == null || !mounted) return;
    final router = GoRouter.maybeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    ref.invalidate(videoRenderJobsProvider);
    final msg = widget.job.hasSourceBundle
        ? 'Fast delta revision queued! You will be notified when ready.'
        : 'Revision queued! You will be notified when ready.';
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    if (router != null && router.routerDelegate.currentConfiguration.uri.path != '/studio') {
      navigateToRouter(router, '/studio');
    }
    messenger?.showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _delete() async {
    final confirmDelete = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121214),
        title: const Text('Delete rendered video?', style: TextStyle(color: Color(0xFFFAFAFA))),
        content: const Text(
          'This permanently removes the video and its saved project files.',
          style: TextStyle(color: Color(0xFFA1A1AA)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmDelete != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(videoAgentApiProvider).deleteJob(
            widget.job.id,
            projectId: widget.job.projectId ?? ref.read(activeVideoAgentProjectIdProvider),
          );
      ref.invalidate(videoRenderJobsProvider);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        final handled = await handlePlanLockError(context, ref, e);
        if (!handled && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete video: ${errorText(e)}')));
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final billing = watchCreatorBilling(ref);
    final canDeleteVideo = !(widget.job.isCompleted) || (billing?.allowDeleteCreatedVideos ?? false);
    final ctrl = _controller;
    final initialized = ctrl != null && ctrl.value.isInitialized;
    final duration = initialized ? ctrl.value.duration : Duration.zero;
    final position = initialized ? ctrl.value.position : Duration.zero;
    final totalMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
    final currentMs = (_scrubValueMs ?? position.inMilliseconds.toDouble()).clamp(0.0, totalMs);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: !widget.job.isCompleted
            ? SafeArea(
                child: Column(
                  children: [
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        Expanded(
                          child: Text(
                            widget.job.provider.displayName,
                            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFF87171)),
                          onPressed: _busy ? null : _delete,
                        ),
                      ],
                    ),
                    Expanded(
                      child: _PausedOrFailedRecoveryBody(
                        job: widget.job,
                        busy: _busy,
                        onResume: () async {
                          final nav = Navigator.of(context);
                          setState(() => _busy = true);
                          try {
                            final resumed = await resumeOrSwitchAccountForJob(context, ref, widget.job);
                            if (resumed != null && nav.mounted) nav.pop();
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                        onOpenSettings: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  // ── Full-screen video stage ──────────────────────────────────
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleChrome,
                    child: Center(
                      child: _loadError != null
                          ? Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _loadError!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Color(0xFFF87171), fontSize: 13.5),
                                  ),
                                  const SizedBox(height: 14),
                                  OutlinedButton.icon(
                                    onPressed: _initPlayer,
                                    icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                                    label: const Text('Retry Video', style: TextStyle(color: Colors.white)),
                                  ),
                                ],
                              ),
                            )
                          : !initialized
                              ? CircularProgressIndicator(color: AppTheme.primary)
                              : _fillScreen
                                  ? SizedBox.expand(
                                      child: FittedBox(
                                        fit: BoxFit.cover,
                                        clipBehavior: Clip.hardEdge,
                                        child: SizedBox(
                                          width: ctrl.value.size.width > 0 ? ctrl.value.size.width : 1080,
                                          height: ctrl.value.size.height > 0 ? ctrl.value.size.height : 1920,
                                          child: VideoPlayer(ctrl),
                                        ),
                                      ),
                                    )
                                  : Center(
                                      child: AspectRatio(
                                        aspectRatio: ctrl.value.aspectRatio > 0
                                            ? ctrl.value.aspectRatio
                                            : (ctrl.value.size.width > 0 && ctrl.value.size.height > 0
                                                ? ctrl.value.size.width / ctrl.value.size.height
                                                : 9 / 16),
                                        child: VideoPlayer(ctrl),
                                      ),
                                    ),
                    ),
                  ),

                  // ── Center quick transport overlay (-10s · Play/Pause · +10s) ──
                  if (_showChrome && initialized)
                    IgnorePointer(
                      ignoring: !_showChrome,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: const Key('player.rewind10'),
                                tooltip: 'Back 10s',
                                icon: const Icon(Icons.replay_10_rounded, color: Colors.white, size: 30),
                                onPressed: () => _seekRelative(const Duration(seconds: -10)),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                key: const Key('player.playPause'),
                                tooltip: ctrl.value.isPlaying ? 'Pause' : 'Play',
                                icon: Icon(
                                  ctrl.value.isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                                  color: Colors.white,
                                  size: 52,
                                ),
                                onPressed: _togglePlayPause,
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                key: const Key('player.forward10'),
                                tooltip: 'Forward 10s',
                                icon: const Icon(Icons.forward_10_rounded, color: Colors.white, size: 30),
                                onPressed: () => _seekRelative(const Duration(seconds: 10)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // ── Top translucent header bar ─────────────────────────────────
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: AnimatedOpacity(
                      opacity: _showChrome ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: IgnorePointer(
                        ignoring: !_showChrome,
                        child: Container(
                          padding: EdgeInsets.fromLTRB(8, MediaQuery.of(context).padding.top + 4, 8, 12),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.black87, Colors.transparent],
                            ),
                          ),
                          child: Row(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      widget.job.provider.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                                    ),
                                    AuditMicroLine(
                                      showIcon: false,
                                      fontSize: 10,
                                      color: Colors.white70,
                                      text: buildAuditSummary(
                                        createdAt: widget.job.queuedAt,
                                        completedAt: widget.job.completedAt,
                                        updatedAt: widget.job.updatedAt,
                                        createdVerb: 'Created',
                                        updatedVerb: 'Updated',
                                        isRevised: widget.job.isRevision,
                                        revisionCount: widget.job.revisionCount,
                                        showOriginBadgeForVideo: true,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                key: const Key('player.fitToggle'),
                                tooltip: _fillScreen ? 'Fit video' : 'Fill screen',
                                icon: Icon(
                                  _fillScreen ? Icons.fit_screen_rounded : Icons.fullscreen_rounded,
                                  color: Colors.white,
                                ),
                                onPressed: () => setState(() => _fillScreen = !_fillScreen),
                              ),
                              if (widget.job.outputVideoUrl != null)
                                IconButton(
                                  key: const Key('player.shareSmartLink'),
                                  icon: const Icon(Icons.share_rounded, color: Colors.white),
                                  tooltip: 'Share video link',
                                  onPressed: () => ShareLinkHelper.shareTarget(
                                    context: context,
                                    ref: ref,
                                    targetType: 'video_render',
                                    targetId: widget.job.id,
                                    projectId: widget.job.projectId,
                                    title: widget.job.socialTitle ??
                                        widget.job.socialCaption ??
                                        '2D Animation made with Trimqa',
                                    subtitle: widget.job.socialCaption,
                                    previewImageUrl: widget.job.outputThumbnailUrl,
                                    mediaUrl: widget.job.outputVideoUrl,
                                  ),
                                ),
                              if (canDeleteVideo)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFF87171)),
                                  tooltip: 'Delete video',
                                  onPressed: _busy ? null : _delete,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // ── Bottom seek scrubber + playback bar + action controls ───────
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: AnimatedOpacity(
                      opacity: _showChrome ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: IgnorePointer(
                        ignoring: !_showChrome,
                        child: Container(
                          padding: EdgeInsets.fromLTRB(14, 18, 14, MediaQuery.of(context).padding.bottom + 14),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: [Colors.black, Color(0xCC09090B), Colors.transparent],
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (initialized) ...[
                                Row(
                                  children: [
                                    Text(
                                      _formatDuration(Duration(milliseconds: currentMs.round())),
                                      style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                                    ),
                                    Expanded(
                                      child: SliderTheme(
                                        data: SliderTheme.of(context).copyWith(
                                          trackHeight: 3.5,
                                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                                          activeTrackColor: AppTheme.primary,
                                          inactiveTrackColor: Colors.white24,
                                          thumbColor: Colors.white,
                                        ),
                                        child: Slider(
                                          key: const Key('player.seekSlider'),
                                          min: 0.0,
                                          max: totalMs,
                                          value: currentMs,
                                          onChangeStart: (v) {
                                            _hideTimer?.cancel();
                                            setState(() => _scrubValueMs = v);
                                          },
                                          onChanged: (v) => setState(() => _scrubValueMs = v),
                                          onChangeEnd: (v) async {
                                            await ctrl.seekTo(Duration(milliseconds: v.round()));
                                            if (mounted) {
                                              setState(() => _scrubValueMs = null);
                                              _scheduleAutoHide();
                                            }
                                          },
                                        ),
                                      ),
                                    ),
                                    Text(
                                      _formatDuration(duration),
                                      style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                                    ),
                                    const SizedBox(width: 6),
                                    InkWell(
                                      onTap: _cycleSpeed,
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: Colors.white12,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          '${_playbackSpeed}x',
                                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                      icon: Icon(
                                        _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                      onPressed: _toggleMute,
                                    ),
                                  ],
                                ),
                              ],
                              Text(
                                widget.job.prompt,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                              ),
                              if (widget.job.captionEditorOutputs?.hasAny == true) ...[
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: ActionChip(
                                    key: const Key('player.captionOutputsChip'),
                                    avatar: const Icon(Icons.subtitles_rounded, size: 15, color: Colors.white),
                                    label: const Text(
                                      'Subtitles (SRT/VTT/ASS) & Audio',
                                      style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                                    ),
                                    backgroundColor: Colors.white.withValues(alpha: 0.14),
                                    side: const BorderSide(color: Colors.white30),
                                    onPressed: () => showCaptionOutputsSheet(context, widget.job),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: ValueListenableBuilder<Map<String, VideoDownloadState>>(
                                      valueListenable: VideoDownloadManager.states,
                                      builder: (_, dlMap, _) {
                                        final dl = dlMap[widget.job.id];
                                        final isDownloading = dl?.isDownloading == true;
                                        final dlProgress = dl?.progress ?? 0.0;
                                        return OutlinedButton.icon(
                                          key: const Key('player.downloadBtn'),
                                          onPressed: (_busy || isDownloading) ? null : _download,
                                          icon: isDownloading
                                              ? const SizedBox(
                                                  width: 15,
                                                  height: 15,
                                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                                )
                                              : const Icon(Icons.download_rounded, size: 17),
                                          label: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text(
                                              isDownloading
                                                  ? (dlProgress > 0
                                                      ? '${(dlProgress * 100).round()}%'
                                                      : 'Downloading...')
                                                  : 'Download',
                                              maxLines: 1,
                                              softWrap: false,
                                            ),
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: Colors.white,
                                            side: const BorderSide(color: Colors.white30),
                                            backgroundColor: Colors.white.withValues(alpha: 0.08),
                                            minimumSize: const Size(0, 42),
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  OutlinedButton.icon(
                                    key: const Key('player.saveLibraryBtn'),
                                    onPressed: _busy ? null : _saveToLibrary,
                                    icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                                    label: const Text('Library', maxLines: 1, softWrap: false),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: const BorderSide(color: Colors.white30),
                                      backgroundColor: Colors.white.withValues(alpha: 0.08),
                                      minimumSize: const Size(0, 42),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      key: const Key('player.postBtn'),
                                      onPressed: _busy ? null : _openPostComposer,
                                      icon: const Icon(Icons.send_rounded, size: 16),
                                      label: const FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text('Post', maxLines: 1, softWrap: false),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.success,
                                        foregroundColor: Colors.black,
                                        minimumSize: const Size(0, 42),
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  OutlinedButton.icon(
                                    key: const Key('player.saveLibraryBtn'),
                                    onPressed: _busy ? null : _saveToLibrary,
                                    icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                                    label: const Text('Library', maxLines: 1, softWrap: false),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: const BorderSide(color: Colors.white30),
                                      backgroundColor: Colors.white.withValues(alpha: 0.08),
                                      minimumSize: const Size(0, 42),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      onPressed: _busy ? null : _revise,
                                      icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                                      label: const FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text('Revise AI', maxLines: 1, softWrap: false),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.primary,
                                        foregroundColor: Colors.white,
                                        minimumSize: const Size(0, 42),
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _PausedOrFailedRecoveryBody extends StatelessWidget {
  const _PausedOrFailedRecoveryBody({
    required this.job,
    required this.busy,
    required this.onResume,
    required this.onOpenSettings,
  });

  final VideoRenderJob job;
  final bool busy;
  final VoidCallback onResume;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final isQuota = job.isQuotaExhausted;
    final accent = isQuota ? const Color(0xFFF59E0B) : const Color(0xFFEF4444);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF121214),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: accent.withValues(alpha: 0.5)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isQuota ? Icons.hourglass_bottom_rounded : Icons.pause_circle_outline_rounded,
                    color: accent,
                    size: 28,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isQuota ? 'AI Credits Exhausted' : job.stageLabel,
                      style: TextStyle(color: accent, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                errorText(job.progressMessage ?? job.errorMessage ?? 'Could not finish this video.'),
                style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.4),
              ),
              if (job.hasSourceBundle) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.save_rounded, color: Color(0xFF34D399), size: 16),
                      SizedBox(width: 6),
                      Text(
                        'Progress saved — ready to continue',
                        style: TextStyle(color: Color(0xFF34D399), fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              if (job.canContinue)
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: busy ? null : onResume,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(
                      busy
                          ? 'Resuming...'
                          : (isQuota ? 'Switch Account & Continue' : 'Continue Video'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.black,
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onOpenSettings,
                  icon: const Icon(Icons.bar_chart_rounded, size: 18),
                  label: const Text('View AI Credits & Usage'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white24),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
