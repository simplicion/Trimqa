import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'editing_style_sheet.dart';
import 'render_job_status_card.dart';
import 'video_render_player_screen.dart';

/// AI 2D Studio detail screen:
/// Displays real account & quota status, renderer usage metrics, Editing Style shortcut,
/// and Render History & Checkpoints with individual and multi-select safe deletion.
/// Provider Connect/Disconnect controls stay centralized on the main Studio screen.
class VideoAgentSettingsScreen extends ConsumerStatefulWidget {
  const VideoAgentSettingsScreen({super.key, this.focusProvider});

  final VideoAgentProvider? focusProvider;

  @override
  ConsumerState<VideoAgentSettingsScreen> createState() => _VideoAgentSettingsScreenState();
}

class _VideoAgentSettingsScreenState extends ConsumerState<VideoAgentSettingsScreen> {
  bool _selectionMode = false;
  final Set<String> _selectedJobIds = {};
  bool _deleting = false;

  String _formatSeconds(int sec) {
    if (sec <= 0) return '0s';
    final mins = sec ~/ 60;
    final rem = sec % 60;
    if (mins == 0) return '${rem}s';
    return rem == 0 ? '${mins}m' : '${mins}m ${rem}s';
  }

  Future<void> _openProviderMenuSheet(VideoAgentAccount activeAcc) async {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : AppTheme.surface;
    final border = isLight ? const Color(0xFFE4E4E7) : AppTheme.borderSubtle;
    final textPrimary = isLight ? const Color(0xFF09090B) : AppTheme.textPrimary;
    final textSecondary = isLight ? const Color(0xFF52525B) : AppTheme.textSecondary;

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: bg,
      builder: (ctx) => Container(
        padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(ctx).padding.bottom + 20),
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: border)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              activeAcc.provider.displayName,
              style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              activeAcc.connected
                  ? (activeAcc.accountLabel ?? 'Connected')
                  : 'Not connected',
              style: TextStyle(color: textSecondary, fontSize: 12.5),
            ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.swap_horiz_rounded, color: AppTheme.primary),
              title: Text(
                activeAcc.connected ? 'Reconnect / Switch Account' : 'Connect Account',
                style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 14),
              ),
              subtitle: Text(
                'Sign in with a new ${activeAcc.provider.displayName} account',
                style: TextStyle(color: textSecondary, fontSize: 12),
              ),
              onTap: () async {
                Navigator.of(ctx).pop();
                final ok = await AgentConnectFlowSheet.show(context, provider: activeAcc.provider);
                if (ok == true) ref.invalidate(videoAgentAccountsProvider);
              },
            ),
            if (activeAcc.connected) ...[
              Divider(color: border, height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.link_off_rounded, color: AppTheme.error),
                title: Text(
                  'Disconnect ${activeAcc.provider.displayName}',
                  style: TextStyle(color: AppTheme.error, fontWeight: FontWeight.w600, fontSize: 14),
                ),
                subtitle: Text(
                  'Remove linked credentials from this studio',
                  style: TextStyle(color: textSecondary, fontSize: 12),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final ok = await confirm(
                    context,
                    title: 'Disconnect ${activeAcc.provider.displayName}?',
                    message: 'Future cloud renders using this provider will pause until you sign in again.',
                    action: 'Disconnect',
                    destructive: true,
                  );
                  if (!ok || !mounted) return;
                  try {
                    await ref.read(videoAgentApiProvider).disconnect(activeAcc.provider);
                    ref.invalidate(videoAgentAccountsProvider);
                    if (mounted) showSuccess(context, '${activeAcc.provider.displayName} disconnected');
                  } catch (e) {
                    if (mounted) showError(context, e);
                  }
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _toggleSelection(String jobId) {
    setState(() {
      if (_selectedJobIds.contains(jobId)) {
        _selectedJobIds.remove(jobId);
      } else {
        _selectedJobIds.add(jobId);
      }
    });
  }

  Future<void> _deleteSingleJob(VideoRenderJob job) async {
    if (job.isActive) {
      showError(context, 'Active rendering jobs cannot be deleted. Cancel it first.');
      return;
    }
    final ok = await confirm(
      context,
      title: 'Delete render history entry?',
      message: 'Removes this video from your history. Shared files remain safe.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    try {
      await ref.read(videoAgentApiProvider).deleteJob(job.id);
      ref.invalidate(videoRenderJobsProvider);
      ref.invalidate(videoAgentAccountsProvider);
      if (mounted) showSuccess(context, 'Render entry deleted');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _deleteSingleCheckpoint(VideoRenderJob job) async {
    if (job.isActive || !job.hasSourceBundle) return;
    final ok = await confirm(
      context,
      title: 'Delete checkpoint?',
      message: 'Removes this saved progress unless another video still needs it.',
      action: 'Delete Checkpoint',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    try {
      await ref.read(videoAgentApiProvider).deleteCheckpoint(job.id);
      ref.invalidate(videoRenderJobsProvider);
      if (mounted) showSuccess(context, 'Checkpoint deleted');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _batchDelete(String target, List<VideoRenderJob> allJobs) async {
    final eligibleIds = allJobs
        .where((j) =>
            _selectedJobIds.contains(j.id) &&
            !j.isActive &&
            (target == 'history' || j.hasSourceBundle))
        .map((j) => j.id)
        .toList();
    if (eligibleIds.isEmpty) {
      showInfo(
        context,
        target == 'checkpoints'
            ? 'Select completed/paused entries that have checkpoints.'
            : 'Select finished or failed entries to delete (active renders are protected).',
      );
      return;
    }

    final isCheckpoints = target == 'checkpoints';
    final ok = await confirm(
      context,
      title: isCheckpoints
          ? 'Delete ${eligibleIds.length} checkpoint(s)?'
          : 'Delete ${eligibleIds.length} history entry(s)?',
      message: isCheckpoints
          ? 'Removes saved checkpoints from cloud storage. Active renders and shared assets are kept safe.'
          : 'Removes selected render records and unreferenced storage assets. Active renders and shared assets are kept safe.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    try {
      final res = await ref.read(videoAgentApiProvider).batchDeleteJobs(
            jobIds: eligibleIds,
            target: target,
          );
      final deleted = (res['deletedIds'] as List?)?.length ?? 0;
      ref.invalidate(videoRenderJobsProvider);
      ref.invalidate(videoAgentAccountsProvider);
      if (mounted) {
        setState(() {
          _selectionMode = false;
          _selectedJobIds.clear();
        });
        showSuccess(
          context,
          isCheckpoints ? 'Deleted $deleted checkpoint(s)' : 'Deleted $deleted render entry(s)',
        );
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncSnap = ref.watch(videoAgentAccountsProvider);
    final allJobs = ref.watch(videoRenderJobsProvider).valueOrNull ?? const <VideoRenderJob>[];
    final jobs = widget.focusProvider != null
        ? allJobs.where((j) => j.provider == widget.focusProvider).toList()
        : allJobs;

    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFF8FAFC) : const Color(0xFF09090B);
    final surface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surfaceElevated = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final snapshotValue = asyncSnap.valueOrNull;
    final headerFocused = widget.focusProvider ??
        snapshotValue?.defaultProvider ??
        VideoAgentProvider.antigravity;
    final headerAccount = snapshotValue?.accountFor(headerFocused);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        foregroundColor: textPrimary,
        title: const Text('AI 2D Studio'),
        actions: [
          if (headerAccount != null)
            IconButton(
              key: const Key('videoAgentSettings.moreMenu'),
              icon: const Icon(Icons.more_vert_rounded),
              tooltip: 'Account options',
              onPressed: () => _openProviderMenuSheet(headerAccount),
            ),
        ],
      ),
      body: asyncSnap.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => ErrorView(
          error: err,
          onRetry: () {
            ref.invalidate(videoAgentAccountsProvider);
            ref.invalidate(videoRenderJobsProvider);
          },
        ),
        data: (snapshot) {
          final focusedProvider = widget.focusProvider ??
              snapshot.defaultProvider ??
              VideoAgentProvider.antigravity;
          final activeAcc = snapshot.accountFor(focusedProvider);
          final isExhausted = activeAcc.connected && activeAcc.isQuotaActivelyExhausted;

          final totalCreated = widget.focusProvider != null
              ? activeAcc.usage.jobsCompleted
              : snapshot.usageSummary.jobsCompleted;
          final totalRuns = widget.focusProvider != null
              ? activeAcc.usage.jobsTotal
              : snapshot.usageSummary.jobsTotal;
          final totalOutputSec = widget.focusProvider != null
              ? activeAcc.usage.renderDurationSec
              : snapshot.usageSummary.renderDurationSec;
          final totalComputeSec = widget.focusProvider != null
              ? activeAcc.usage.computeDurationSec
              : snapshot.usageSummary.computeDurationSec;

          final creditsValue = !activeAcc.connected
              ? 'Not connected'
              : isExhausted
                  ? (activeAcc.quotaResetLabel != null
                      ? 'Exhausted · Resets in ${activeAcc.quotaResetLabel}'
                      : 'Exhausted')
                  : 'Active';

          final selectableJobs = jobs.where((j) => !j.isActive).toList();

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(videoAgentAccountsProvider);
              ref.invalidate(videoRenderJobsProvider);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                // Minimal Provider & AI Credits Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: isExhausted ? AppTheme.warning.withValues(alpha: 0.6) : border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _InfoLine(
                        label: activeAcc.provider.displayName,
                        value: activeAcc.connected ? 'Connected' : 'Disconnected',
                        valueColor: activeAcc.connected ? AppTheme.success : textSecondary,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                      _InfoLine(
                        label: 'AI Credits',
                        value: creditsValue,
                        valueColor: !activeAcc.connected
                            ? textSecondary
                            : isExhausted
                                ? AppTheme.warning
                                : AppTheme.success,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        isLast: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Usage Statistics Card (Exact database metrics)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: surfaceElevated,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.bar_chart_rounded, color: AppTheme.primary, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'Usage Statistics',
                            style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14.5),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _UsageMetricTile(label: 'Videos Created', value: '$totalCreated', textPrimary: textPrimary, textSecondary: textSecondary),
                          const SizedBox(width: 12),
                          _UsageMetricTile(label: 'Total Runs', value: '$totalRuns', textPrimary: textPrimary, textSecondary: textSecondary),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _UsageMetricTile(label: 'Output Duration', value: _formatSeconds(totalOutputSec), textPrimary: textPrimary, textSecondary: textSecondary),
                          const SizedBox(width: 12),
                          _UsageMetricTile(label: 'Processing Time', value: _formatSeconds(totalComputeSec), textPrimary: textPrimary, textSecondary: textSecondary),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Direct Editing Style shortcut (opens management bottom sheet)
                InkWell(
                  onTap: () => EditingStylesManagerSheet.show(context),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: border),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.palette_rounded, color: AppTheme.primary, size: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Editing Style',
                            style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14.5),
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: textSecondary, size: 20),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // Render History & Checkpoints with Safe Deletion & Multi-Select
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Render History & Checkpoints',
                        style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ),
                    if (selectableJobs.isNotEmpty)
                      TextButton(
                        onPressed: _deleting
                            ? null
                            : () => setState(() {
                                  _selectionMode = !_selectionMode;
                                  if (!_selectionMode) _selectedJobIds.clear();
                                }),
                        child: Text(_selectionMode ? 'Cancel' : 'Select'),
                      ),
                  ],
                ),
                if (_selectionMode && selectableJobs.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ActionChip(
                        avatar: Icon(
                          _selectedJobIds.length == selectableJobs.length
                              ? Icons.deselect_rounded
                              : Icons.select_all_rounded,
                          size: 16,
                        ),
                        label: Text(
                          _selectedJobIds.length == selectableJobs.length ? 'Clear All' : 'Select All',
                        ),
                        onPressed: () {
                          setState(() {
                            if (_selectedJobIds.length == selectableJobs.length) {
                              _selectedJobIds.clear();
                            } else {
                              _selectedJobIds
                                ..clear()
                                ..addAll(selectableJobs.map((j) => j.id));
                            }
                          });
                        },
                      ),
                      if (_selectedJobIds.isNotEmpty) ...[
                        OutlinedButton.icon(
                          onPressed: _deleting ? null : () => _batchDelete('checkpoints', jobs),
                          icon: const Icon(Icons.layers_clear_rounded, size: 16),
                          label: Text('Delete Checkpoints (${_selectedJobIds.length})'),
                        ),
                        ElevatedButton.icon(
                          onPressed: _deleting ? null : () => _batchDelete('history', jobs),
                          icon: const Icon(Icons.delete_outline_rounded, size: 16),
                          label: Text('Delete Selected (${_selectedJobIds.length})'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.error,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                if (jobs.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: border),
                    ),
                    child: Text(
                      'No render history yet.',
                      style: TextStyle(color: textSecondary, fontSize: 13),
                    ),
                  )
                else
                  for (final job in jobs) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_selectionMode)
                          Padding(
                            padding: const EdgeInsets.only(top: 8, right: 4),
                            child: Checkbox(
                              value: _selectedJobIds.contains(job.id),
                              onChanged: job.isActive ? null : (_) => _toggleSelection(job.id),
                            ),
                          ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              RenderJobStatusCard(
                                job: job,
                                onCancel: job.isActive
                                    ? () async {
                                        await ref.read(videoAgentApiProvider).cancelJob(job.id);
                                        ref.invalidate(videoRenderJobsProvider);
                                      }
                                    : null,
                                onRevise: job.isCompleted
                                    ? () => Navigator.of(context).push(
                                          MaterialPageRoute(builder: (_) => VideoRenderPlayerScreen(job: job)),
                                        )
                                    : null,
                                onDeleteHistory: !job.isActive ? () => _deleteSingleJob(job) : null,
                                onDeleteCheckpoint:
                                    (!job.isActive && job.hasSourceBundle) ? () => _deleteSingleCheckpoint(job) : null,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({
    required this.label,
    required this.value,
    required this.textPrimary,
    required this.textSecondary,
    this.valueColor,
    this.isLast = false,
  });

  final String label;
  final String value;
  final Color textPrimary;
  final Color textSecondary;
  final Color? valueColor;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: TextStyle(color: textSecondary, fontSize: 12.5)),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: valueColor ?? textPrimary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UsageMetricTile extends StatelessWidget {
  const _UsageMetricTile({
    required this.label,
    required this.value,
    required this.textPrimary,
    required this.textSecondary,
  });
  final String label;
  final String value;
  final Color textPrimary;
  final Color textSecondary;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(color: textSecondary, fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }
}
