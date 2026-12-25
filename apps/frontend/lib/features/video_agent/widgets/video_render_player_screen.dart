import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'video_agent_settings_screen.dart';
import 'video_job_actions.dart';

/// In-app R2 MP4 player with Share, Download, Post to Socials, Revise with AI,
/// Delete, and Checkpoint Recovery / Resume when paused by quota or error.
class VideoRenderPlayerScreen extends ConsumerStatefulWidget {
  const VideoRenderPlayerScreen({super.key, required this.job});

  final VideoRenderJob job;

  @override
  ConsumerState<VideoRenderPlayerScreen> createState() => _VideoRenderPlayerScreenState();
}

class _VideoRenderPlayerScreenState extends ConsumerState<VideoRenderPlayerScreen> {
  VideoPlayerController? _controller;
  String? _loadError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.job.isCompleted) {
      _initPlayer();
    }
  }

  Future<void> _initPlayer() async {
    final url = widget.job.outputVideoUrl;
    if (url == null || url.isEmpty) {
      setState(() => _loadError = 'No video URL available.');
      return;
    }
    try {
      final ctrl = VideoPlayerController.networkUrl(Uri.parse(url));
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.play();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() => _controller = ctrl);
    } catch (e) {
      if (mounted) setState(() => _loadError = 'Could not load video: ${errorText(e)}');
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _revise() async {
    final ctrl = TextEditingController();
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final instructions = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: bg,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: border),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Revise with AI',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
            ),
            const SizedBox(height: 6),
            Text(
              'Your previous draft is reused for faster edits.',
              style: TextStyle(fontSize: 12.5, color: textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              maxLines: 3,
              autofocus: true,
              style: TextStyle(color: textPrimary),
              decoration: InputDecoration(
                hintText: 'e.g. Make the title 25% larger and use warm orange highlight...',
                hintStyle: TextStyle(color: textSecondary, fontSize: 13),
                filled: true,
                fillColor: surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
                icon: const Icon(Icons.auto_fix_high_rounded),
                label: const Text('Queue Revision Render', style: TextStyle(fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (instructions == null || instructions.length < 4 || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(videoAgentApiProvider).reviseJob(
            parentJobId: widget.job.id,
            prompt: instructions,
          );
      ref.invalidate(videoRenderJobsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Revision queued! You will be notified when it is ready.')),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not start revision: ${errorText(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
      await ref.read(videoAgentApiProvider).deleteJob(widget.job.id);
      ref.invalidate(videoRenderJobsProvider);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete video: ${errorText(e)}')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF09090B),
        foregroundColor: Colors.white,
        title: Text(widget.job.provider.displayName),
        actions: [
          if (widget.job.outputVideoUrl != null)
            IconButton(
              icon: const Icon(Icons.share_rounded),
              tooltip: 'Share video link',
              onPressed: () => SharePlus.instance.share(
                ShareParams(text: widget.job.outputVideoUrl!),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFF87171)),
            tooltip: 'Delete video',
            onPressed: _busy ? null : _delete,
          ),
        ],
      ),
      body: !widget.job.isCompleted
          ? _PausedOrFailedRecoveryBody(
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
            )
          : Column(
        children: [
          Expanded(
            child: Center(
              child: _loadError != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_loadError!, style: const TextStyle(color: Color(0xFFF87171))),
                    )
                  : ctrl == null || !ctrl.value.isInitialized
                      ? const CircularProgressIndicator(color: Color(0xFF38BDF8))
                      : GestureDetector(
                          onTap: () {
                            setState(() {
                              ctrl.value.isPlaying ? ctrl.pause() : ctrl.play();
                            });
                          },
                          child: AspectRatio(
                            aspectRatio: ctrl.value.aspectRatio,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                VideoPlayer(ctrl),
                                if (!ctrl.value.isPlaying)
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: const BoxDecoration(
                                      color: Colors.black54,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 40),
                                  ),
                              ],
                            ),
                          ),
                        ),
            ),
          ),
          if (ctrl != null && ctrl.value.isInitialized)
            VideoProgressIndicator(
              ctrl,
              allowScrubbing: true,
              colors: const VideoProgressColors(
                playedColor: Color(0xFF38BDF8),
                bufferedColor: Colors.white24,
                backgroundColor: Colors.white10,
              ),
            ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            color: const Color(0xFF09090B),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.job.prompt,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : () => downloadVideoToGallery(context, widget.job),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Download', maxLines: 1, softWrap: false),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white24),
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _busy ? null : () => openSocialPostWithVideo(context, widget.job),
                        icon: const Icon(Icons.send_rounded, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Post to Socials', maxLines: 1, softWrap: false),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.black,
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: _busy ? null : _revise,
                    icon: const Icon(Icons.auto_fix_high_rounded),
                    label: Text(_busy ? 'Working...' : 'Revise with AI'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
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
