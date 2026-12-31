import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/billing/plan_access_guard.dart';
import '../../../core/services/install_referrer_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/util/audit_timestamps.dart';
import '../../../core/widgets/brand_logo.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'revise_video_sheet.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

/// Shows downloadable `.srt` / `.vtt` / `.ass` subtitle tracks & extracted audio for completed Caption Editor renders.
Future<void> showCaptionOutputsSheet(BuildContext context, VideoRenderJob job) async {
  final outputs = job.captionEditorOutputs;
  if (outputs == null || !outputs.hasAny) return;
  final isLight = AppTheme.isLightOf(context);
  final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
  final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
  final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
  final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

  final items = <(String, String, String, IconData)>[
    if (outputs.srtUrl?.isNotEmpty ?? false)
      ('Subtitles (.SRT)', 'Standard timecoded subtitles', outputs.srtUrl!, Icons.subtitles_rounded),
    if (outputs.vttUrl?.isNotEmpty ?? false)
      ('Web Subtitles (.VTT)', 'Web & player caption track', outputs.vttUrl!, Icons.closed_caption_rounded),
    if (outputs.assUrl?.isNotEmpty ?? false)
      ('Styled Subtitles (.ASS)', 'Rich styled Advanced SubStation track', outputs.assUrl!, Icons.style_rounded),
    if (outputs.extractedAudioUrl?.isNotEmpty ?? false)
      (
        'Extracted Audio (${(outputs.extractedAudioFormat ?? 'mp3').toUpperCase()})',
        'Mastered standalone audio track',
        outputs.extractedAudioUrl!,
        Icons.audiotrack_rounded,
      ),
  ];

  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Container(
      padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(ctx).padding.bottom + 20),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 14),
          Text('Subtitles & Audio Files', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: textPrimary)),
          const SizedBox(height: 4),
          Text('Generated alongside your Shorts export.', style: TextStyle(fontSize: 12, color: textSecondary)),
          const SizedBox(height: 12),
          for (final item in items)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: AppTheme.primary.withValues(alpha: 0.14),
                child: Icon(item.$4, color: AppTheme.primary, size: 19),
              ),
              title: Text(item.$1, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: textPrimary)),
              subtitle: Text(item.$2, style: TextStyle(fontSize: 11.5, color: textSecondary)),
              trailing: const Icon(Icons.download_rounded, size: 20),
              onTap: () => launchUrl(Uri.parse(item.$3), mode: LaunchMode.externalApplication),
            ),
        ],
      ),
    ),
  );
}

/// Drag-down Action Bottom Sheet opened when tapping a Studio video card.
/// No top-right X close icon — drag down to dismiss cleanly.
class StudioVideoActionsSheet extends ConsumerWidget {
  const StudioVideoActionsSheet({
    super.key,
    required this.job,
    this.parentContext,
    this.parentRef,
    this.onRevise,
    this.onCancel,
    this.onDismiss,
    this.onDeleteHistory,
    this.onDeleteCheckpoint,
  });

  final VideoRenderJob job;
  final BuildContext? parentContext;
  final WidgetRef? parentRef;
  final VoidCallback? onRevise;
  final VoidCallback? onCancel;
  final VoidCallback? onDismiss;
  final VoidCallback? onDeleteHistory;
  final VoidCallback? onDeleteCheckpoint;

  static Future<void> show(
    BuildContext context, {
    required VideoRenderJob job,
    BuildContext? parentContext,
    WidgetRef? parentRef,
    VoidCallback? onRevise,
    VoidCallback? onCancel,
    VoidCallback? onDismiss,
    VoidCallback? onDeleteHistory,
    VoidCallback? onDeleteCheckpoint,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => StudioVideoActionsSheet(
        job: job,
        parentContext: parentContext,
        parentRef: parentRef,
        onRevise: onRevise,
        onCancel: onCancel,
        onDismiss: onDismiss,
        onDeleteHistory: onDeleteHistory,
        onDeleteCheckpoint: onDeleteCheckpoint,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final billing = watchCreatorBilling(ref);
    final canDeleteVideo = !job.isCompleted || (billing?.allowDeleteCreatedVideos ?? false);
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);
    final versionLabel = job.versionCount > 1 ? 'v${job.versionNumber} · ${job.versionCount} versions' : 'v1 · Original';

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: AppSheetGrabHandle()),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MiniJobThumb(job: job, width: 64, height: 84),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                versionLabel,
                                style: TextStyle(
                                  color: AppTheme.primary,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${job.stageLabel} · ${job.provider.shortLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: textSecondary, fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          job.cleanFirstLineTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        AuditMicroLine(
                          padding: const EdgeInsets.only(top: 4),
                          fontSize: 10,
                          color: textSecondary,
                          text: buildAuditSummary(
                            createdAt: job.queuedAt,
                            completedAt: job.completedAt,
                            updatedAt: job.updatedAt,
                            createdVerb: 'Created',
                            updatedVerb: 'Updated',
                            isRevised: job.isRevision,
                            revisionCount: job.revisionCount,
                            showOriginBadgeForVideo: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (job.isFailed) ...[
                Container(
                  key: const Key('studioVideoActions.errorBox'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: (job.isQuotaExhausted ? AppTheme.warning : AppTheme.error)
                        .withValues(alpha: isLight ? 0.08 : 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: (job.isQuotaExhausted ? AppTheme.warning : AppTheme.error)
                          .withValues(alpha: 0.42),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        job.isQuotaExhausted ? Icons.bolt_rounded : Icons.error_outline_rounded,
                        color: job.isQuotaExhausted ? AppTheme.warning : AppTheme.error,
                        size: 18,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              job.isQuotaExhausted
                                  ? 'AI Credits Exhausted (${job.provider.displayName})'
                                  : 'Build Failed · ${job.provider.displayName}'
                                      '${job.errorCode != null && job.errorCode!.trim().isNotEmpty ? ' (${job.errorCode})' : ''}',
                              style: TextStyle(
                                color: job.isQuotaExhausted ? AppTheme.warning : AppTheme.error,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              (job.errorMessage?.trim().isNotEmpty ?? false)
                                  ? job.errorMessage!.trim()
                                  : ((job.progressMessage?.trim().isNotEmpty ?? false)
                                      ? humanizeTechnicalText(job.progressMessage!)
                                      : 'Render could not complete. Switch model or tap Continue to retry.'),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 12,
                                height: 1.32,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (job.isCompleted && job.outputVideoUrl != null)
                      _SheetActionTile(
                        key: const Key('studioVideoActions.watch'),
                        icon: Icons.play_circle_filled_rounded,
                        iconColor: AppTheme.success,
                        title: 'Watch Video',
                        subtitle: 'Play current version (v${job.versionNumber})',
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: () {
                          final hostCtx = (parentContext != null && parentContext!.mounted)
                              ? parentContext!
                              : Navigator.of(context, rootNavigator: true).context;
                          Navigator.of(context).pop();
                          VideoRenderPlayerScreen.open(hostCtx, job);
                        },
                      ),
                    if (job.isCompleted)
                      _SheetActionTile(
                        key: const Key('studioVideoActions.revise'),
                        icon: Icons.auto_fix_high_rounded,
                        iconColor: AppTheme.primary,
                        title: 'Revise Video',
                        subtitle: 'Edit in place & preserve previous versions',
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: () {
                          final hostCtx = (parentContext != null && parentContext!.mounted)
                              ? parentContext!
                              : Navigator.of(context, rootNavigator: true).context;
                          Navigator.of(context).pop();
                          if (onRevise != null) {
                            onRevise!();
                          } else {
                            ReviseVideoSheet.show(hostCtx, job: job, projectId: job.projectId);
                          }
                        },
                      ),
                    _SheetActionTile(
                      key: const Key('studioVideoActions.versions'),
                      icon: Icons.history_rounded,
                      iconColor: const Color(0xFF38BDF8),
                      title: 'Video Versions (${job.versionCount})',
                      subtitle: 'Inspect edit prompts, changes & watch past versions',
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                      onTap: () {
                        final hostCtx = (parentContext != null && parentContext!.mounted)
                            ? parentContext!
                            : Navigator.of(context, rootNavigator: true).context;
                        Navigator.of(context).pop();
                        VideoVersionsSheet.show(hostCtx, job: job);
                      },
                    ),
                    if (job.isCompleted && job.outputVideoUrl != null)
                      _SheetActionTile(
                        key: const Key('studioVideoActions.share'),
                        icon: Icons.share_rounded,
                        iconColor: AppTheme.textSecondary,
                        title: 'Share Smart Link',
                        subtitle: 'Opens directly in Trimqa or Google Play',
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: () {
                          final hostCtx = (parentContext != null && parentContext!.mounted)
                              ? parentContext!
                              : Navigator.of(context, rootNavigator: true).context;
                          final activeRef = parentRef ?? ref;
                          Navigator.of(context).pop();
                          ShareLinkHelper.shareTarget(
                            context: hostCtx,
                            ref: activeRef,
                            targetType: 'video_render',
                            targetId: job.id,
                            projectId: job.projectId,
                            title: job.socialTitle ?? job.cleanFirstLineTitle,
                            subtitle: job.socialCaption,
                            previewImageUrl: job.outputThumbnailUrl,
                            mediaUrl: job.outputVideoUrl,
                          );
                        },
                      ),
                    if (job.isCompleted && (job.captionEditorOutputs?.hasAny == true))
                      _SheetActionTile(
                        key: const Key('studioVideoActions.captionOutputs'),
                        icon: Icons.subtitles_rounded,
                        iconColor: const Color(0xFF0EA5E9),
                        title: 'Subtitles & Audio Files',
                        subtitle: 'Download .SRT, .VTT, .ASS or extracted audio',
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: () {
                          final hostCtx = (parentContext != null && parentContext!.mounted)
                              ? parentContext!
                              : Navigator.of(context, rootNavigator: true).context;
                          Navigator.of(context).pop();
                          showCaptionOutputsSheet(hostCtx, job);
                        },
                      ),
                    if (job.canContinue)
                      _SheetActionTile(
                        key: const Key('studioVideoActions.resume'),
                        icon: job.isQuotaExhausted ? Icons.swap_horiz_rounded : Icons.play_arrow_rounded,
                        iconColor: job.isQuotaExhausted ? AppTheme.warning : AppTheme.primary,
                        title: job.isQuotaExhausted ? 'Switch ID & Continue' : 'Continue Video',
                        subtitle: 'Resume from saved progress checkpoint',
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: () {
                          final hostCtx = (parentContext != null && parentContext!.mounted)
                              ? parentContext!
                              : Navigator.of(context, rootNavigator: true).context;
                          final activeRef = parentRef ?? ref;
                          Navigator.of(context).pop();
                          resumeOrSwitchAccountForJob(hostCtx, activeRef, job);
                        },
                      ),
                    if (job.isCompleted && (job.captionEditorOutputs?.hasAny == true))
                      _SheetActionTile(
                        key: const Key('studioVideoActions.captionOutputs'),
                        icon: Icons.subtitles_rounded,
                        iconColor: const Color(0xFF0EA5E9),
                        title: 'Subtitles & Audio Files',
                        subtitle: 'Download .SRT, .VTT, .ASS or extracted audio',
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: () {
                          final hostCtx = (parentContext != null && parentContext!.mounted)
                              ? parentContext!
                              : Navigator.of(context, rootNavigator: true).context;
                          Navigator.of(context).pop();
                          showCaptionOutputsSheet(hostCtx, job);
                        },
                      ),
                    if (job.canContinue)
                      _SheetActionTile(
                        key: const Key('studioVideoActions.switchModel'),
                        icon: Icons.swap_horiz_rounded,
                        iconColor: AppTheme.accentBlue,
                        title: 'Switch Model',
                        subtitle: 'Pick or configure another AI CLI (${job.provider.displayName})',
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: () {
                          final hostCtx = (parentContext != null && parentContext!.mounted)
                              ? parentContext!
                              : Navigator.of(context, rootNavigator: true).context;
                          final activeRef = parentRef ?? ref;
                          Navigator.of(context).pop();
                          switchModelAndResumeJob(hostCtx, activeRef, job);
                        },
                      ),
                    if (job.isActive && onCancel != null)
                      _SheetActionTile(
                        key: const Key('studioVideoActions.cancel'),
                        icon: Icons.cancel_outlined,
                        iconColor: AppTheme.error,
                        title: 'Cancel Render',
                        subtitle: 'Stop active build',
                        textPrimary: AppTheme.error,
                        textSecondary: textSecondary,
                        onTap: () {
                          Navigator.of(context).pop();
                          onCancel!();
                        },
                      ),
                    if (!job.isActive && onDeleteCheckpoint != null)
                      _SheetActionTile(
                        key: const Key('studioVideoActions.deleteCheckpoint'),
                        icon: Icons.layers_clear_outlined,
                        iconColor: AppTheme.textSecondary,
                        title: 'Delete Checkpoint',
                        subtitle: 'Clear saved resume checkpoint',
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onTap: () {
                          Navigator.of(context).pop();
                          onDeleteCheckpoint!();
                        },
                      ),
                    if (!job.isActive && canDeleteVideo)
                      _SheetActionTile(
                        key: const Key('studioVideoActions.delete'),
                        icon: Icons.delete_outline_rounded,
                        iconColor: AppTheme.error,
                        title: 'Delete Video',
                        subtitle: job.versionCount > 1
                            ? 'Permanently delete all ${job.versionCount} versions'
                            : 'Delete permanently from Studio & database',
                        textPrimary: AppTheme.error,
                        textSecondary: textSecondary,
                        showDivider: false,
                        onTap: () async {
                          final rootNavigator = Navigator.of(context, rootNavigator: true);
                          final rootContext = rootNavigator.context;
                          final container = ProviderScope.containerOf(context, listen: false);
                          Navigator.of(context).pop();
                          if (onDeleteHistory != null) {
                            onDeleteHistory!();
                            return;
                          }
                          final ok = await confirm(
                            rootContext.mounted ? rootContext : context,
                            title: 'Delete video?',
                            message: job.versionCount > 1
                                ? 'All ${job.versionCount} versions of this video and its unreferenced assets will be permanently deleted.'
                                : 'This video and its unreferenced assets will be permanently deleted.',
                            action: 'Delete',
                            destructive: true,
                          );
                          if (ok) {
                            final deleted = await deleteVideoJobFromContainer(
                              container,
                              job,
                              deleteFamily: true,
                            );
                            if (deleted) {
                              onDismiss?.call();
                            }
                          }
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Drag-down Video Versions Bottom Sheet (long-press card or tap Video Versions).
/// Shows all versions in the video family; tapping any version opens [VideoVersionDetailSheet].
class VideoVersionsSheet extends ConsumerStatefulWidget {
  const VideoVersionsSheet({super.key, required this.job});

  final VideoRenderJob job;

  static Future<void> show(BuildContext context, {required VideoRenderJob job}) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => VideoVersionsSheet(job: job),
    );
  }

  @override
  ConsumerState<VideoVersionsSheet> createState() => _VideoVersionsSheetState();
}

class _VideoVersionsSheetState extends ConsumerState<VideoVersionsSheet> {
  late List<VideoRenderVersion> _versions;
  late String _rootPrompt;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _rootPrompt = widget.job.rootPrompt;
    _versions = widget.job.versions.isNotEmpty
        ? widget.job.versions
        : [
            VideoRenderVersion(
              id: widget.job.id,
              parentJobId: widget.job.parentJobId,
              rootJobId: widget.job.rootJobId,
              versionNumber: widget.job.versionNumber,
              isOriginal: !widget.job.isRevision,
              isRevised: widget.job.isRevision,
              prompt: widget.job.prompt,
              editPrompt: widget.job.prompt,
              styleName: widget.job.customStyleName ?? widget.job.stylePreset,
              voiceId: widget.job.voiceId,
              aspectRatio: widget.job.aspectRatio,
              provider: widget.job.provider.apiValue,
              status: widget.job.status,
              progressPercent: widget.job.progressPercent,
              progressMessage: widget.job.progressMessage,
              outputVideoUrl: widget.job.outputVideoUrl,
              outputThumbnailUrl: widget.job.outputThumbnailUrl,
              durationMs: widget.job.durationMs,
              fileSizeBytes: widget.job.fileSizeBytes,
              createdAt: widget.job.queuedAt,
              completedAt: widget.job.completedAt,
              updatedAt: widget.job.updatedAt,
            ),
          ];
    _fetchVersions();
  }

  Future<void> _fetchVersions() async {
    try {
      final res = await ref.read(videoAgentApiProvider).getJobVersions(
            widget.job.id,
            projectId: widget.job.projectId,
          );
      if (!mounted) return;
      setState(() {
        if (res.versions.isNotEmpty) _versions = res.versions;
        if (res.rootPrompt.trim().isNotEmpty) _rootPrompt = res.rootPrompt;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _versions.isEmpty ? errorText(e) : null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final maxH = MediaQuery.of(context).size.height * 0.78;

    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            const Center(child: AppSheetGrabHandle()),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.history_rounded, color: AppTheme.primary, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Video Versions (${_versions.length})',
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (_loading)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _rootPrompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textSecondary, fontSize: 12),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: border),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(_error!, style: TextStyle(color: AppTheme.error)),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  itemCount: _versions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (ctx, i) {
                    final v = _versions[i];
                    final isLatest = i == 0;
                    final firstLine = v.editPrompt
                        .split(RegExp(r'[\r\n]+'))
                        .map((s) => s.trim())
                        .firstWhere((s) => s.isNotEmpty, orElse: () => v.prompt);
                    return Material(
                      color: surface,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        key: Key('videoVersion.row.${v.versionNumber}'),
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => VideoVersionDetailSheet.show(
                          context,
                          version: v,
                          rootPrompt: _rootPrompt,
                          projectId: widget.job.projectId,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isLatest ? AppTheme.primary.withValues(alpha: 0.45) : border,
                            ),
                          ),
                          child: Row(
                            children: [
                              _VersionThumbnailBox(
                                thumbnailUrl: v.outputThumbnailUrl,
                                isCompleted: v.isCompleted,
                                isActive: v.isActive,
                                isFailed: v.isFailed,
                                width: 54,
                                height: 68,
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: (v.isOriginal
                                                    ? AppTheme.success
                                                    : AppTheme.primary)
                                                .withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            v.isOriginal
                                                ? 'v${v.versionNumber} · Original'
                                                : isLatest
                                                    ? 'v${v.versionNumber} · Latest'
                                                    : 'v${v.versionNumber} · Revised',
                                            style: TextStyle(
                                              color: v.isOriginal ? AppTheme.success : AppTheme.primary,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        if (v.changedFields.isNotEmpty)
                                          Flexible(
                                            child: Text(
                                              v.changedFields.join(' · '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(color: textSecondary, fontSize: 10.5),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      firstLine,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: textPrimary,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    AuditMicroLine(
                                      padding: const EdgeInsets.only(top: 4),
                                      fontSize: 9.5,
                                      color: textSecondary,
                                      text: buildAuditSummary(
                                        createdAt: v.createdAt,
                                        completedAt: v.completedAt,
                                        updatedAt: v.updatedAt,
                                        createdVerb: v.isOriginal ? 'Created' : 'Edited',
                                        isRevised: v.isRevised,
                                        showOriginBadgeForVideo: false,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right_rounded, color: textSecondary, size: 18),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Nested Version Details Bottom Sheet displaying exact edit prompt, changed fields,
/// timestamps, settings, and direct playback for any chosen version.
class VideoVersionDetailSheet extends StatelessWidget {
  const VideoVersionDetailSheet({
    super.key,
    required this.version,
    required this.rootPrompt,
    this.projectId,
  });

  final VideoRenderVersion version;
  final String rootPrompt;
  final String? projectId;

  static Future<void> show(
    BuildContext context, {
    required VideoRenderVersion version,
    required String rootPrompt,
    String? projectId,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => VideoVersionDetailSheet(
        version: version,
        rootPrompt: rootPrompt,
        projectId: projectId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final playable = version.isCompleted && (version.outputVideoUrl?.trim().isNotEmpty ?? false);
    final voiceOpt = kVideoAgentVoices.where((e) => e.id == version.voiceId).firstOrNull;

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: AppSheetGrabHandle()),
              const SizedBox(height: 12),
              Row(
                children: [
                  _VersionThumbnailBox(
                    thumbnailUrl: version.outputThumbnailUrl,
                    isCompleted: version.isCompleted,
                    isActive: version.isActive,
                    isFailed: version.isFailed,
                    width: 66,
                    height: 86,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppTheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                version.isOriginal
                                    ? 'Version v${version.versionNumber} · Original'
                                    : 'Version v${version.versionNumber} · Edited',
                                style: TextStyle(
                                  color: AppTheme.primary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: surface,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: border),
                              ),
                              child: Text(
                                version.providerEnum.shortLabel,
                                style: TextStyle(color: textSecondary, fontSize: 10.5, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (version.createdAt != null)
                          Text(
                            '${version.isOriginal ? "Created" : "Edited"}: ${fmtAuditDateTime(version.createdAt!)}',
                            style: TextStyle(color: textSecondary, fontSize: 11.5),
                          ),
                        if (version.completedAt != null)
                          Text(
                            'Completed: ${fmtAuditDateTime(version.completedAt!)}',
                            style: TextStyle(color: textSecondary, fontSize: 11.5),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      version.isOriginal ? 'ORIGINAL PROMPT' : 'WHAT WAS CHANGED / REVISION PROMPT',
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      version.editPrompt.trim().isNotEmpty ? version.editPrompt.trim() : version.prompt,
                      style: TextStyle(color: textPrimary, fontSize: 13, height: 1.38),
                    ),
                    if (version.isRevised && rootPrompt.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Divider(height: 1, color: border),
                      const SizedBox(height: 8),
                      Text(
                        'BASE VIDEO CONCEPT',
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        rootPrompt,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textSecondary, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final f in version.changedFields)
                    _MetaChip(label: f, color: AppTheme.primary, surface: surface, border: border),
                  if (version.aspectRatio != null && version.aspectRatio!.isNotEmpty)
                    _MetaChip(label: version.aspectRatio!, color: textPrimary, surface: surface, border: border),
                  if (voiceOpt != null || (version.voiceId?.isNotEmpty ?? false))
                    _MetaChip(
                      label: voiceOpt?.label ?? version.voiceId!,
                      color: textPrimary,
                      surface: surface,
                      border: border,
                    ),
                  if (version.styleName != null && version.styleName!.isNotEmpty)
                    _MetaChip(label: version.styleName!, color: textPrimary, surface: surface, border: border),
                ],
              ),
              if (playable) ...[
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  key: const Key('videoVersionDetail.watchBtn'),
                  onPressed: () {
                    Navigator.of(context).pop();
                    VideoRenderPlayerScreen.open(
                      context,
                      version.toRenderJob(projectId: projectId),
                    );
                  },
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text('Watch Version v${version.versionNumber}'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.success,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetActionTile extends StatelessWidget {
  const _SheetActionTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.textPrimary,
    required this.textSecondary,
    required this.onTap,
    this.showDivider = true,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon, color: iconColor, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textSecondary, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (showDivider) Divider(height: 1, color: AppTheme.border),
      ],
    );
  }
}

class _MiniJobThumb extends StatelessWidget {
  const _MiniJobThumb({required this.job, required this.width, required this.height});
  final VideoRenderJob job;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return _VersionThumbnailBox(
      thumbnailUrl: job.outputThumbnailUrl,
      isCompleted: job.isCompleted,
      isActive: job.isActive,
      isFailed: job.isFailed,
      width: width,
      height: height,
    );
  }
}

class _VersionThumbnailBox extends StatelessWidget {
  const _VersionThumbnailBox({
    required this.thumbnailUrl,
    required this.isCompleted,
    required this.isActive,
    required this.isFailed,
    required this.width,
    required this.height,
  });

  final String? thumbnailUrl;
  final bool isCompleted;
  final bool isActive;
  final bool isFailed;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final url = thumbnailUrl?.trim() ?? '';
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: width,
        height: height,
        color: const Color(0xFF0E131F),
        child: url.isNotEmpty
            ? Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _fallback(),
              )
            : _fallback(),
      ),
    );
  }

  Widget _fallback() {
    if (isActive) {
      return const Center(
        child: BrandLogoIcon(size: 26, padding: 3, circular: true),
      );
    }
    return Center(
      child: Icon(
        isFailed
            ? Icons.error_outline_rounded
            : isCompleted
                ? Icons.movie_rounded
                : Icons.hourglass_top_rounded,
        color: isFailed ? AppTheme.error : Colors.white70,
        size: 22,
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.label,
    required this.color,
    required this.surface,
    required this.border,
  });

  final String label;
  final Color color;
  final Color surface;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}
