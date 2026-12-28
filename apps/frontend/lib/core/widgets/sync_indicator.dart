import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../offline/outbox.dart';
import '../providers.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// App-bar badge for the offline outbox: offline, pending writes, or writes needing attention.
class SyncIndicator extends ConsumerWidget {
  const SyncIndicator({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final outbox = ref.watch(outboxProvider);
    final pending = outbox.pendingCount;
    final attention = outbox.attentionCount;
    if (outbox.online && pending == 0 && attention == 0) return const SizedBox.shrink();
    final color = attention > 0
        ? AppTheme.error
        : outbox.online
            ? AppTheme.accentBlue
            : AppTheme.warning;
    final icon = !outbox.online
        ? Icons.cloud_off_rounded
        : outbox.state == SyncState.syncing
            ? Icons.sync_rounded
            : Icons.cloud_upload_rounded;
    return IconButton(
      tooltip: 'Sync status',
      onPressed: onPressed ?? () => showInlineSyncSheet(context),
      icon: Badge(
        isLabelVisible: pending + attention > 0,
        backgroundColor: color,
        label: Text('${pending + attention}'),
        child: Icon(icon, color: color),
      ),
    );
  }
}

/// Inline sync status section shared inside the Profile bottom sheet and SyncIndicator fallback.
class InlineSyncStatusSection extends ConsumerWidget {
  const InlineSyncStatusSection({
    super.key,
    this.compactTextOnly = false,
    this.cardColor,
    this.borderColor,
    this.textColor,
    this.subColor,
  });

  /// Renders a clean, icon-free corporate layout when embedded inside the Profile sheet.
  final bool compactTextOnly;
  final Color? cardColor;
  final Color? borderColor;
  final Color? textColor;
  final Color? subColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final outbox = ref.watch(outboxProvider);
    final items = outbox.mine;
    final statusIcon = outbox.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded;
    final statusColor = outbox.online ? AppTheme.success : AppTheme.warning;
    final statusText = switch (outbox.state) {
      SyncState.authRequired => 'Sign in again to sync queued changes.',
      SyncState.error => 'Retrying queued changes automatically.',
      SyncState.syncing => 'Syncing...',
      _ => items.isEmpty ? 'Everything is synced.' : '${items.length} change(s) waiting to sync.',
    };

    final resolvedCard = cardColor ?? AppTheme.surface;
    final resolvedBorder = borderColor ?? AppTheme.borderSubtle;
    final resolvedText = textColor ?? AppTheme.textPrimary;
    final resolvedSub = subColor ?? AppTheme.textSecondary;

    return Container(
      padding: compactTextOnly
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 9)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: AppDecorations.card(
        color: resolvedCard,
        borderColor: resolvedBorder,
        radius: compactTextOnly ? 10 : AppRadius.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (compactTextOnly) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor,
                  ),
                ),
                const SizedBox(width: 8),
              ] else ...[
                Icon(statusIcon, color: statusColor, size: 19),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sync status · ${outbox.online ? 'Online' : 'Offline'}',
                      style: TextStyle(
                        fontSize: compactTextOnly ? 12.5 : 13,
                        fontWeight: FontWeight.w600,
                        color: resolvedText,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      statusText,
                      style: TextStyle(
                        fontSize: compactTextOnly ? 11 : 11.5,
                        color: resolvedSub,
                      ),
                    ),
                  ],
                ),
              ),
              if (compactTextOnly)
                Tooltip(
                  message: 'Sync now',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => outbox.drain(force: true),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: resolvedBorder),
                      ),
                      child: Text(
                        outbox.state == SyncState.syncing ? 'Syncing' : 'Sync',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: resolvedText,
                        ),
                      ),
                    ),
                  ),
                )
              else
                IconButton(
                  tooltip: 'Sync now',
                  icon: Icon(Icons.sync_rounded, size: 19, color: AppTheme.primary),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => outbox.drain(force: true),
                ),
            ],
          ),
          if (items.isNotEmpty) ...[
            const Divider(height: 12),
            for (final m in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: resolvedText,
                            ),
                          ),
                          Text(
                            [m.status.name, if (m.lastError != null) errorText(m.lastError!)].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.5, color: resolvedSub),
                          ),
                        ],
                      ),
                    ),
                    if (compactTextOnly) ...[
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => outbox.retry(m.id),
                        child: const Text('Retry', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: AppTheme.error,
                        ),
                        onPressed: () => outbox.discard(m.id),
                        child: const Text('Discard', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                      ),
                    ] else
                      PopupMenuButton<String>(
                        iconSize: 18,
                        onSelected: (v) => v == 'retry' ? outbox.retry(m.id) : outbox.discard(m.id),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'retry', child: Text('Retry now')),
                          PopupMenuItem(value: 'discard', child: Text('Discard')),
                        ],
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

void showInlineSyncSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: const [
            InlineSyncStatusSection(),
          ],
        ),
      ),
    ),
  );
}
