import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/providers.dart';
import '../../core/routing/app_router.dart';
import '../../core/share/share_intake_service.dart';
import '../../core/theme/app_theme.dart';
import 'shared_content_models.dart';
import 'shared_content_screen.dart';

/// Opens an instant modal sheet the moment an external share reaches Trimqa,
/// showing immediate local preview + live upload & analysis progress, then the ready video card.
Future<void> showInstantSharedContentPopup(
  BuildContext context,
  ShareIntakeSession session,
) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => SharedContentQuickPopup(session: session),
  );
}

class SharedContentQuickPopup extends ConsumerStatefulWidget {
  const SharedContentQuickPopup({super.key, required this.session});
  final ShareIntakeSession session;

  @override
  ConsumerState<SharedContentQuickPopup> createState() => _SharedContentQuickPopupState();
}

class _SharedContentQuickPopupState extends ConsumerState<SharedContentQuickPopup> {
  Timer? _pollTimer;
  VideoPlayerController? _localVideoCtl;
  bool _videoInitStarted = false;
  bool _videoReady = false;
  bool _navigatedOut = false;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onSessionChanged);
    _initLocalVideoPreview();
    _syncPolling();
  }

  Future<void> _initLocalVideoPreview() async {
    if (_videoInitStarted || _localVideoCtl != null) return;
    final videoFile = widget.session.payload.files.where((f) {
      final mime = (f['mimeType'] ?? '').toLowerCase();
      final p = f['path'] ?? '';
      return p.isNotEmpty && (mime.startsWith('video/') || p.toLowerCase().endsWith('.mp4') || p.toLowerCase().endsWith('.mov'));
    }).firstOrNull;
    if (videoFile == null) return;
    final path = videoFile['path'] ?? '';
    if (path.isEmpty || !File(path).existsSync()) return;
    _videoInitStarted = true;
    try {
      final ctl = VideoPlayerController.file(File(path));
      await ctl.initialize();
      await ctl.setVolume(0);
      await ctl.setLooping(true);
      if (!mounted) {
        await ctl.dispose();
        return;
      }
      setState(() {
        _localVideoCtl = ctl;
        _videoReady = true;
      });
    } catch (_) {
      // Headless / test environment without platform video decoder.
    }
  }

  void _onSessionChanged() {
    if (!mounted) return;
    _initLocalVideoPreview();
    if (widget.session.item != null) {
      ref.invalidate(sharedContentListProvider(widget.session.projectId));
    }
    _syncPolling();
    setState(() {});
  }

  void _syncPolling() {
    final item = widget.session.item;
    if (item != null && item.isProcessing && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _pollLatest());
    } else if ((item == null || !item.isProcessing) && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _pollLatest() async {
    final id = widget.session.item?.id;
    if (id == null || id.isEmpty) return;
    try {
      final res = await ref.read(apiClientProvider).get(
        '/api/v1/social-media/shared-content/$id',
        query: {'projectId': widget.session.projectId},
      );
      if (res['item'] is Map && mounted) {
        final updated = SharedContentItem.fromJson(Map<String, dynamic>.from(res['item'] as Map));
        widget.session.setItem(updated);
        if (!updated.isProcessing) {
          _pollTimer?.cancel();
          _pollTimer = null;
          ref.invalidate(sharedContentListProvider(widget.session.projectId));
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    widget.session.removeListener(_onSessionChanged);
    _localVideoCtl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final item = s.item;
    final maxH = MediaQuery.sizeOf(context).height * 0.82;
    final isPreparing = s.isPreparing && item == null && s.errorMessage == null;
    final isUploading = !s.isPreparing && item == null && s.errorMessage == null;
    final isProcessing = item != null && item.isProcessing;
    final isReady = item != null && !item.isProcessing && item.status != 'failed';
    final hasError = s.errorMessage != null || item?.status == 'failed';

    final platform = item?.sourcePlatform ?? s.payload.platformHint ?? 'shared';
    final platformTitle = switch (platform) {
      'instagram' => 'Instagram',
      'youtube' => 'YouTube',
      'facebook' => 'Facebook',
      'linkedin' => 'LinkedIn',
      _ => 'Shared Content',
    };

    final double? pct = isPreparing
        ? null
        : isUploading
            ? s.uploadProgress
            : (isProcessing ? (item.progress.clamp(5, 95) / 100.0) : null);

    final statusLabel = hasError
        ? 'Could not process share'
        : isPreparing
            ? 'Preparing shared video...'
            : isUploading
                ? (s.uploadProgress != null
                    ? 'Uploading video (${(s.uploadProgress! * 100).round()}%)...'
                    : 'Sending shared content...')
                : isProcessing
                    ? _friendlyStage(item.stage, item.progress)
                    : 'Ready to view & repurpose';

    final displayTitle = item?.title?.isNotEmpty == true
        ? item!.title!
        : (s.payload.files.isNotEmpty
            ? (s.payload.files.first['name'] ?? '$platformTitle video')
            : (s.payload.url ?? '$platformTitle post'));

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(context).viewInsets.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      item?.platformIcon ?? Icons.share_rounded,
                      color: AppTheme.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isReady ? 'Shared Video Ready' : 'Receiving $platformTitle',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: hasError
                                ? AppTheme.error
                                : (isReady ? AppTheme.success : AppTheme.primary),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (isPreparing || isUploading || isProcessing) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: pct,
                    minHeight: 6,
                    backgroundColor: AppTheme.surfaceElevated,
                    color: AppTheme.primary,
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Instant preview card (local video while uploading, or loaded thumbnail/video card)
                      Container(
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isReady ? AppTheme.success.withValues(alpha: 0.45) : AppTheme.border,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_videoReady && _localVideoCtl != null)
                              AspectRatio(
                                aspectRatio: _localVideoCtl!.value.aspectRatio.clamp(0.5, 2.0),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    VideoPlayer(_localVideoCtl!),
                                    IconButton.filled(
                                      style: IconButton.styleFrom(backgroundColor: Colors.black54),
                                      icon: Icon(
                                        _localVideoCtl!.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                        color: Colors.white,
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          if (_localVideoCtl!.value.isPlaying) {
                                            _localVideoCtl!.pause();
                                          } else {
                                            _localVideoCtl!.play();
                                          }
                                        });
                                      },
                                    ),
                                  ],
                                ),
                              )
                            else if (item?.thumbnailUrl != null && item!.thumbnailUrl!.isNotEmpty)
                              SizedBox(
                                height: 180,
                                child: Image.network(
                                  item.thumbnailUrl!,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Container(
                                    color: AppTheme.surface,
                                    child: Icon(Icons.play_circle_outline_rounded, size: 48, color: AppTheme.primary),
                                  ),
                                ),
                              ),
                            Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    displayTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                  ),
                                  if (item?.authorHandle != null && item!.authorHandle!.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      '@${item.authorHandle!.replaceFirst('@', '')}',
                                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                    ),
                                  ],
                                  if (item?.transcript != null && item!.transcript!.trim().isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      item.transcript!.trim(),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12.5, height: 1.4, color: AppTheme.textSecondary),
                                    ),
                                  ] else if (hasError) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      item?.errorMessage ?? s.errorMessage ?? 'Upload or analysis failed.',
                                      style: TextStyle(fontSize: 12.5, color: AppTheme.error),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _navigatedOut
                          ? null
                          : () {
                              _navigatedOut = true;
                              Navigator.of(context).pop();
                              ref.read(routerProvider).push('/projects/${s.projectId}/shared_content');
                            },
                      child: const Text('All Shared'),
                    ),
                  ),
                  if (item != null && !item.isProcessing) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        key: const Key('sharedPopup.openDetail'),
                        onPressed: () {
                          final router = ref.read(routerProvider);
                          final navCtx = router.routerDelegate.navigatorKey.currentContext ?? context;
                          Navigator.of(context).pop();
                          if (navCtx.mounted) {
                            showSharedContentDetailSheet(
                              navCtx,
                              item: item,
                              onChanged: () => ref.invalidate(sharedContentListProvider(s.projectId)),
                            );
                          }
                        },
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('Open & Repurpose'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _friendlyStage(String stage, int progress) => switch (stage) {
        'queued' => 'Queued for processing ($progress%)...',
        'extracting_media' => 'Extracting video & audio ($progress%)...',
        'transcribing' => 'Transcribing speech ($progress%)...',
        'analyzing' => 'Analyzing hook & structure ($progress%)...',
        _ => 'Loading video ($progress%)...',
      };
}
