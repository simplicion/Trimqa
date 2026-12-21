import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/providers.dart';
import '../../core/services/push_notifications.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ai_brand_icon.dart';
import '../../core/widgets/common.dart';
import '../auth/auth_provider.dart';
import '../common/feature_lock_view.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  String _cacheSizeStr = 'Calculating...';
  bool _clearingCache = false;
  bool _sendingTest = false;

  @override
  void initState() {
    super.initState();
    _calcCacheSize();
  }

  Future<List<Directory>> _cacheDirs() async {
    if (kIsWeb) return const [];
    final tmp = await getTemporaryDirectory();
    final docs = await getApplicationDocumentsDirectory();
    return [Directory('${tmp.path}/studio_media'), Directory('${docs.path}/extracted_audio')];
  }

  static const _inUseWindow = Duration(minutes: 10);

  Future<List<File>> _cacheFiles() async {
    final out = <File>[];
    for (final d in await _cacheDirs()) {
      if (!await d.exists()) continue;
      await for (final e in d.list(recursive: true, followLinks: false)) {
        if (e is File) out.add(e);
      }
    }
    return out;
  }

  Future<void> _calcCacheSize() async {
    try {
      var totalBytes = 0;
      for (final f in await _cacheFiles()) {
        totalBytes += await f.length();
      }
      if (!mounted) return;
      setState(() => _cacheSizeStr = totalBytes < 1024 * 1024
          ? '${(totalBytes / 1024).toStringAsFixed(1)} KB'
          : '${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB');
    } catch (_) {
      if (mounted) setState(() => _cacheSizeStr = '0.0 KB');
    }
  }

  Future<void> _clearCache() async {
    setState(() => _clearingCache = true);
    try {
      final cutoff = DateTime.now().subtract(_inUseWindow);
      for (final f in await _cacheFiles()) {
        try {
          if ((await f.lastModified()).isBefore(cutoff)) await f.delete();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() => _clearingCache = false);
      await _calcCacheSize();
      if (mounted) showSuccess(context, 'Media & storage cache cleared.');
    } catch (e) {
      if (mounted) {
        setState(() => _clearingCache = false);
        showError(context, 'Error clearing cache: $e');
      }
    }
  }

  Future<void> _sendTestPush() async {
    setState(() => _sendingTest = true);
    try {
      await ref.read(apiClientProvider).post('/api/desktop/push/test');
      if (mounted) showSuccess(context, 'Test notification sent.');
    } catch (e) {
      if (mounted) showError(context, 'Test notification failed: $e');
    } finally {
      if (mounted) setState(() => _sendingTest = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider).valueOrNull;
    final billing = session?.entitlement.creatorBilling;

    String planTitle = 'Creator Access';
    String statusBadge = 'Active';
    Color statusColor = AppTheme.success;
    String planSubtitle = 'Active subscription or pass.';
    String actionButtonText = 'Manage Subscription & Recharge';

    if (billing?.isTrial == true) {
      planTitle = '3-Day Free Trial';
      statusBadge = '${billing?.trialDaysRemaining ?? 0}d left';
      statusColor = AppTheme.warning;
      planSubtitle = 'Creator trial active.';
      actionButtonText = 'Subscribe or Recharge';
    } else if (billing?.hasActivePass == true) {
      planTitle = 'Flexible Daily Pass';
      statusBadge = '${billing?.passDaysRemaining ?? 0}d left';
      statusColor = AppTheme.primary;
      planSubtitle = 'Daily pass active.';
      actionButtonText = 'Recharge More Days';
    } else if (billing?.hasActiveSubscription == true) {
      planTitle = 'Monthly Plan';
      statusBadge = '\$20/mo';
      statusColor = AppTheme.success;
      planSubtitle = 'Monthly subscription active.';
      actionButtonText = 'Manage Subscription';
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        children: [
          // Section: Notifications
          _sectionHeader(context, 'Notifications', Icons.notifications_outlined),
          const SizedBox(height: 8),
          _card(context, _pushPanel(context)),

          const SizedBox(height: 24),

          // Section: Media & Storage Cache
          _sectionHeader(context, 'Media & Storage Cache', Icons.storage_rounded),
          const SizedBox(height: 8),
          _card(
            context,
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Media & Storage Cache', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                      const SizedBox(height: 4),
                      Text(_cacheSizeStr, style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted)),
                    ],
                  ),
                ),
                FilledButton.tonal(
                  onPressed: _clearingCache ? null : _clearCache,
                  child: _clearingCache
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Clear'),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // Section: Creator Plan & Access
          _sectionHeader(context, 'Creator Plan & Access', Icons.workspace_premium_rounded),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: AppDecorations.card(
              color: Theme.of(context).cardColor,
              borderColor: AppTheme.primary.withValues(alpha: 0.3),
              radius: AppRadius.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        planTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: AppDecorations.statusBanner(statusColor, radius: AppRadius.md),
                      child: Text(statusBadge, style: TextStyle(color: statusColor, fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(planSubtitle, style: TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const FeatureLockView()),
                    ),
                    icon: const Icon(Icons.bolt_rounded, size: 18),
                    label: Text(
                      actionButtonText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // Section: AI Model (Compact single status row -> 2-action bottom sheet)
          _sectionHeader(context, 'AI Model', Icons.auto_awesome_rounded),
          const SizedBox(height: 8),
          _buildAiEnginePanel(context),

          const SizedBox(height: 24),

          // Section: More Info & Guide (navigates directly to /more-info)
          _card(
            context,
            Material(
              color: Colors.transparent,
              child: ListTile(
                key: const Key('settings.moreInfo'),
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: AppDecorations.iconBadge(AppTheme.primary, radius: 10),
                  child: Icon(Icons.menu_book_rounded, color: AppTheme.primary, size: 20),
                ),
                title: const Text('More Info & Guide', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                trailing: Icon(Icons.chevron_right_rounded, size: 20, color: AppTheme.textMuted),
                onTap: () => context.push('/more-info'),
              ),
            ),
          ),

          const SizedBox(height: 24),

          // Sign out button
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.error,
              side: BorderSide(color: AppTheme.error),
              minimumSize: const Size(double.infinity, 50),
            ),
            onPressed: () async {
              final ok = await confirm(
                context,
                title: 'Sign out?',
                message: 'Queued offline changes stay on this device until you sign back in.',
                action: 'Sign out',
              );
              if (ok) await ref.read(sessionProvider.notifier).logout();
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Sign out'),
          ),

          const SizedBox(height: 40),
        ],
      ),
    );
  }

  Widget _buildAiEnginePanel(BuildContext context) {
    final statusAsync = ref.watch(cloudAiStatusProvider);
    final String statusTitle;
    final String statusSubtitle;
    final Color dotColor;
    if (statusAsync.isLoading) {
      statusTitle = '180 Cloud AI';
      statusSubtitle = 'Checking managed cloud status...';
      dotColor = AppTheme.textMuted;
    } else if (statusAsync.hasValue && statusAsync.value!.isReady) {
      final count = statusAsync.value!.redundancyCount;
      statusTitle = '180 Cloud AI · Active';
      statusSubtitle = count > 1
          ? 'Managed cloud with $count-provider automatic failover.'
          : 'Managed cloud active. Zero device storage or battery drain.';
      dotColor = AppTheme.success;
    } else {
      statusTitle = '180 Cloud AI';
      statusSubtitle = 'Managed server-side AI — no local download or keys needed.';
      dotColor = AppTheme.warning;
    }

    return _card(
      context,
      Row(
        key: const Key('settings.ai.statusCard'),
        children: [
          const AiBrandIcon(size: 38, borderRadius: 10),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        statusTitle,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  statusSubtitle,
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, Widget child) => Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: AppDecorations.card(
          color: Theme.of(context).cardColor,
          borderColor: Theme.of(context).dividerColor,
          radius: AppRadius.lg,
        ),
        child: child,
      );

  Widget _pushPanel(BuildContext context) {
    final push = ref.watch(pushServiceProvider);
    final ok = push.state == PushState.enabled;
    final color = ok ? AppTheme.success : (push.state == PushState.unknown ? AppTheme.textMuted : AppTheme.warning);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(child: Text(push.label, key: const Key('settings.push.status'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
      ]),
      if (push.message != null && !ok) ...[
        const SizedBox(height: 4),
        Text(push.message!, style: TextStyle(fontSize: 12, color: AppTheme.textMuted), maxLines: 3, overflow: TextOverflow.ellipsis),
      ],
      const SizedBox(height: 4),
      Text('Live alerts for publishing and Auto Keeper jobs.',
          style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (!ok && push.state != PushState.notConfiguredOnDevice)
          FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: () => ref.read(pushServiceProvider.notifier).enable(),
            child: Text(push.state == PushState.error ? 'Retry' : 'Enable notifications'),
          ),
        if (push.state == PushState.permissionDenied)
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: () => openAppSettings(),
            child: const Text('Open system settings'),
          ),
        if (ok)
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: _sendingTest ? null : _sendTestPush,
            child: const Text('Send test notification'),
          ),
      ]),
    ]);
  }

  Widget _sectionHeader(BuildContext context, String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppTheme.primary),
        const SizedBox(width: 8),
        Flexible(child: Text(title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: -0.2))),
      ],
    );
  }
}
