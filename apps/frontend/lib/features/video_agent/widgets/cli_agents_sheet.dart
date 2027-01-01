import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'ai_provider_logo.dart';
import 'video_agent_settings_screen.dart';

/// App-launcher style sheet to configure & switch autonomous AI CLI engines.
/// - Top box: auto-enabled Default Free AI pool (real logos only + `Free` tag, no text names).
/// - Middle grid: 4-per-row Direct Browser/Device Sign-In apps (auto-launches browser on tap).
/// - Bottom small `Custom` button: opens Select Model (searchable) + Email + API Key with live credit verification.
/// - Holding (`onLongPress`) or tapping any connected icon opens Engine Actions (`Set as Primary Engine`, `Render History & Usage`, `Disconnect`).
class CliAgentsManagerSheet extends ConsumerStatefulWidget {
  const CliAgentsManagerSheet({
    super.key,
    this.projectId,
    this.selectionMode = false,
    this.selectedProvider,
  });

  final String? projectId;
  final bool selectionMode;
  final VideoAgentProvider? selectedProvider;

  /// One-shot project ID queued after account onboarding or project creation so
  /// Configure CLI Agents opens cleanly as soon as the user lands on Home.
  static String? pendingAutoPromptProjectId;

  static String? consumePendingAutoPromptProjectId() {
    final pid = pendingAutoPromptProjectId;
    pendingAutoPromptProjectId = null;
    return pid;
  }

  static Future<bool?> showManager(BuildContext context, {String? projectId}) {
    return showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => CliAgentsManagerSheet(projectId: projectId, selectionMode: false),
    );
  }

  static Future<VideoAgentProvider?> showSelector(
    BuildContext context, {
    String? projectId,
    VideoAgentProvider? selectedProvider,
  }) {
    return showModalBottomSheet<VideoAgentProvider>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => CliAgentsManagerSheet(
        projectId: projectId,
        selectionMode: true,
        selectedProvider: selectedProvider,
      ),
    );
  }

  @override
  ConsumerState<CliAgentsManagerSheet> createState() => _CliAgentsManagerSheetState();
}

class _CliAgentsManagerSheetState extends ConsumerState<CliAgentsManagerSheet> {
  bool _busy = false;

  String? get _effectiveProjectId =>
      widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);

  Future<void> _connectDirectApp(VideoAgentProvider provider) async {
    final linked = await AgentConnectFlowSheet.show(
      context,
      provider: provider,
      projectId: _effectiveProjectId,
      autoLaunchSignIn: true,
    );
    if (linked == true && mounted) {
      ref.invalidate(videoAgentAccountsProvider);
      if (widget.selectionMode) {
        Navigator.of(context).pop(provider);
      }
    }
  }

  Future<void> _openCustomSheet() async {
    final linked = await CustomAgentConnectSheet.show(
      context,
      projectId: _effectiveProjectId,
    );
    if (linked == true && mounted) {
      ref.invalidate(videoAgentAccountsProvider);
    }
  }

  Future<void> _enableFreeTier(VideoAgentProvider provider) async {
    setState(() => _busy = true);
    try {
      await ref.read(videoAgentApiProvider).connectFreeTier(
            provider,
            projectId: _effectiveProjectId,
          );
      ref.invalidate(videoAgentAccountsProvider);
      if (mounted && widget.selectionMode) {
        Navigator.of(context).pop(provider);
      }
    } catch (e) {
      if (mounted) {
        showError(context, errorText(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setDefault(VideoAgentProvider provider) async {
    setState(() => _busy = true);
    try {
      await ref.read(videoAgentApiProvider).setDefault(provider, projectId: _effectiveProjectId);
      ref.invalidate(videoAgentAccountsProvider);
      if (mounted && widget.selectionMode) {
        Navigator.of(context).pop(provider);
      }
    } catch (e) {
      if (mounted) {
        showError(context, errorText(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect(VideoAgentProvider provider) async {
    final ok = await confirm(
      context,
      title: 'Disconnect ${provider.displayName}?',
      message: 'Encrypted credentials for this project will be removed.',
      action: 'Disconnect',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(videoAgentApiProvider).disconnect(provider, projectId: _effectiveProjectId);
      ref.invalidate(videoAgentAccountsProvider);
      if (mounted) showSuccess(context, '${provider.displayName} disconnected');
    } catch (e) {
      if (mounted) {
        showError(context, errorText(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openActionsSheet(VideoAgentAccount account) async {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);
    final provider = account.provider;

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: bg,
      builder: (ctx) => Container(
        padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(ctx).padding.bottom + 18),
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
            const SizedBox(height: 14),
            Row(
              children: [
                AiProviderLogo(provider: provider, size: 32, borderRadius: 9),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    provider.displayName,
                    style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            if (account.accountLabel != null && account.accountLabel!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(account.accountLabel!, style: TextStyle(color: textSecondary, fontSize: 12.5)),
            ],
            if (account.isQuotaActivelyExhausted) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.warning.withValues(alpha: 0.45)),
                ),
                child: Text(
                  account.quotaResetLabel != null
                      ? 'Credits exhausted · Resets in ${account.quotaResetLabel}'
                      : 'Credits exhausted for this account.',
                  style: TextStyle(color: AppTheme.warning, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (account.connected && !account.isDefault)
              ListTile(
                key: Key('cliActions.setPrimary.${provider.apiValue}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.star_rounded, color: AppTheme.primary),
                title: Text('Set as Primary Engine', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600)),
                subtitle: Text('Used first before auto-failover to other connected CLIs', style: TextStyle(color: textSecondary, fontSize: 12)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _setDefault(provider);
                },
              ),
            ListTile(
              key: Key('cliActions.history.${provider.apiValue}'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.history_rounded, color: textSecondary),
              title: Text('Render History & Usage', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600)),
              onTap: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => VideoAgentSettingsScreen(focusProvider: provider)),
                );
              },
            ),
            if (account.connected)
              ListTile(
                key: Key('cliActions.disconnect.${provider.apiValue}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.link_off_rounded, color: AppTheme.error),
                title: Text('Disconnect', style: TextStyle(color: AppTheme.error, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _disconnect(provider);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusDot({
    required bool connected,
    required bool isDefault,
    required bool isExhausted,
    required Color bg,
  }) {
    if (!connected && !isDefault && !isExhausted) return const SizedBox.shrink();
    final Color badgeColor = isExhausted
        ? AppTheme.warning
        : (isDefault ? AppTheme.primary : AppTheme.success);
    final IconData badgeIcon = isExhausted
        ? Icons.priority_high_rounded
        : (isDefault ? Icons.star_rounded : Icons.check_rounded);
    return Container(
      width: 17,
      height: 17,
      decoration: BoxDecoration(
        color: badgeColor,
        shape: BoxShape.circle,
        border: Border.all(color: bg, width: 1.6),
      ),
      alignment: Alignment.center,
      child: Icon(badgeIcon, size: 10, color: Colors.white),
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

    final asyncSnap = ref.watch(videoAgentAccountsProvider);
    final snap = asyncSnap.valueOrNull;

    final freeProviders = VideoAgentProvider.values.where((p) => p.isDefaultFreePool).toList();
    final directAppProviders = VideoAgentProvider.values.where((p) => p.isDirectBrowserApp).toList();
    final connectedCustom = VideoAgentProvider.values
        .where((p) => !p.isDefaultFreePool && !p.isDirectBrowserApp)
        .map((p) => snap?.accountFor(p))
        .whereType<VideoAgentAccount>()
        .where((a) => a.connected)
        .toList();

    final connectedCount = snap?.accounts.where((a) => a.connected).length ?? 0;
    final hasExplicitDefault = snap?.accounts.any((a) => a.connected && a.isDefault) ?? false;
    final onlyFreeExhausted = snap?.areOnlyFreeModelsExhausted == true;

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      padding: EdgeInsets.only(
        left: 18,
        right: 18,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 16,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: asyncSnap.isLoading && snap == null
          ? const SizedBox(height: 220, child: Center(child: CircularProgressIndicator()))
          : SingleChildScrollView(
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
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(Icons.hub_rounded, color: AppTheme.primary, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.selectionMode ? 'Select AI Engine' : 'Configure CLI Agents',
                              style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.bold, color: textPrimary),
                            ),
                            Text(
                              widget.selectionMode
                                  ? 'Tap an engine to run ($connectedCount active)'
                                  : 'Free AI active · Connect more or Skip ($connectedCount)',
                              style: TextStyle(fontSize: 11.5, color: textSecondary),
                            ),
                          ],
                        ),
                      ),
                      if (!widget.selectionMode)
                        TextButton(
                          key: const Key('cliAgents.skipBtn'),
                          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: const Size(0, 32),
                          ),
                          child: Text(
                            'Skip',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // ── 1. Auto-Enabled Free Models Box (Logos only + Free tag, no words) ──
                  Container(
                    key: const Key('cliAgents.freeBox'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: onlyFreeExhausted ? AppTheme.warning.withValues(alpha: 0.65) : border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: (onlyFreeExhausted ? AppTheme.warning : AppTheme.success)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Free',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: onlyFreeExhausted ? AppTheme.warning : AppTheme.success,
                                ),
                              ),
                            ),
                            const Spacer(),
                            for (final p in freeProviders) ...[
                              Builder(builder: (_) {
                                final acc = snap?.accountFor(p) ??
                                    VideoAgentAccount(
                                      provider: p,
                                      connected: true,
                                      status: 'CONNECTED',
                                      authMode: 'free_tier',
                                      isDefault: p == VideoAgentProvider.kiloCode,
                                    );
                                final showPrimary = acc.isDefault ||
                                    (!hasExplicitDefault && acc.connected && p == VideoAgentProvider.kiloCode);
                                final isExhausted = acc.isQuotaActivelyExhausted;
                                final isSelected = widget.selectionMode && widget.selectedProvider == p;
                                return Padding(
                                  padding: const EdgeInsets.only(left: 10),
                                  child: Tooltip(
                                    message: p.displayName,
                                    child: InkWell(
                                      key: Key('cliAgents.item.${p.apiValue}'),
                                      onTap: _busy
                                          ? null
                                          : () {
                                              if (!acc.connected) {
                                                _enableFreeTier(p);
                                              } else if (widget.selectionMode) {
                                                Navigator.of(context).pop(p);
                                              } else {
                                                _openActionsSheet(acc);
                                              }
                                            },
                                      onLongPress: _busy || !acc.connected
                                          ? null
                                          : () => _openActionsSheet(acc),
                                      borderRadius: BorderRadius.circular(13),
                                      child: Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Container(
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(13),
                                              border: Border.all(
                                                color: isSelected
                                                    ? AppTheme.primary
                                                    : (isExhausted
                                                        ? AppTheme.warning
                                                        : (acc.connected
                                                            ? AppTheme.success.withValues(alpha: 0.45)
                                                            : border)),
                                                width: isSelected ? 1.8 : 1.1,
                                              ),
                                            ),
                                            child: AiProviderLogo(
                                              provider: p,
                                              size: 42,
                                              borderRadius: 12,
                                              dimmed: !acc.connected,
                                            ),
                                          ),
                                          Positioned(
                                            right: -4,
                                            top: -4,
                                            child: _buildStatusDot(
                                              connected: acc.connected,
                                              isDefault: showPrimary,
                                              isExhausted: isExhausted,
                                              bg: surface,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ],
                        ),
                        if (onlyFreeExhausted) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Icon(Icons.warning_amber_rounded, size: 16, color: AppTheme.warning),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Free AI model credits are exhausted. Add your own AI account below to continue.',
                                  style: TextStyle(
                                    color: AppTheme.warning,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // ── 2. Direct Browser / Device Sign-In App Icons (4 per row) ──
                  Text(
                    'Quick Sign-In Apps',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSecondary),
                  ),
                  const SizedBox(height: 10),
                  GridView.builder(
                    key: const Key('cliAgents.appsGrid'),
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: directAppProviders.length,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.84,
                    ),
                    itemBuilder: (_, idx) {
                      final p = directAppProviders[idx];
                      final acc = snap?.accountFor(p) ??
                          VideoAgentAccount(
                            provider: p,
                            connected: false,
                            status: 'DISCONNECTED',
                            isDefault: false,
                          );
                      final isSelected = widget.selectionMode && widget.selectedProvider == p;
                      final isExhausted = acc.connected && acc.isQuotaActivelyExhausted;

                      return InkWell(
                        key: Key('cliAgents.item.${p.apiValue}'),
                        onTap: _busy
                            ? null
                            : () {
                                if (!acc.connected) {
                                  _connectDirectApp(p);
                                } else if (widget.selectionMode) {
                                  Navigator.of(context).pop(p);
                                } else {
                                  _openActionsSheet(acc);
                                }
                              },
                        onLongPress: _busy || !acc.connected
                            ? null
                            : () => _openActionsSheet(acc),
                        borderRadius: BorderRadius.circular(16),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(15),
                                    border: Border.all(
                                      color: isSelected
                                          ? AppTheme.primary
                                          : (isExhausted
                                              ? AppTheme.warning
                                              : (acc.connected
                                                  ? AppTheme.success.withValues(alpha: 0.65)
                                                  : border)),
                                      width: isSelected || acc.connected ? 1.6 : 1,
                                    ),
                                  ),
                                  child: AiProviderLogo(
                                    provider: p,
                                    size: 52,
                                    borderRadius: 14,
                                    dimmed: !acc.connected,
                                  ),
                                ),
                                Positioned(
                                  right: -4,
                                  top: -4,
                                  child: _buildStatusDot(
                                    connected: acc.connected,
                                    isDefault: acc.isDefault,
                                    isExhausted: isExhausted,
                                    bg: bg,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              p.shortLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: acc.connected ? FontWeight.w700 : FontWeight.w500,
                                color: acc.connected ? textPrimary : textSecondary,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),

                  // ── 3. Connected Custom Models (if user linked any API-key engines) ──
                  if (connectedCustom.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Connected Custom Models',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSecondary),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        for (final acc in connectedCustom)
                          InkWell(
                            key: Key('cliAgents.item.${acc.provider.apiValue}'),
                            onTap: _busy
                                ? null
                                : () {
                                    if (widget.selectionMode) {
                                      Navigator.of(context).pop(acc.provider);
                                    } else {
                                      _openActionsSheet(acc);
                                    }
                                  },
                            onLongPress: _busy ? null : () => _openActionsSheet(acc),
                            borderRadius: BorderRadius.circular(14),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: acc.isQuotaActivelyExhausted
                                              ? AppTheme.warning
                                              : AppTheme.success.withValues(alpha: 0.65),
                                          width: 1.5,
                                        ),
                                      ),
                                      child: AiProviderLogo(
                                        provider: acc.provider,
                                        size: 46,
                                        borderRadius: 13,
                                      ),
                                    ),
                                    Positioned(
                                      right: -4,
                                      top: -4,
                                      child: _buildStatusDot(
                                        connected: true,
                                        isDefault: acc.isDefault,
                                        isExhausted: acc.isQuotaActivelyExhausted,
                                        bg: bg,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  acc.provider.shortLabel,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 16),

                  // ── 4. Compact Bottom Controls: Small "Custom" Button + History ──
                  Row(
                    children: [
                      OutlinedButton.icon(
                        key: const Key('cliAgents.customBtn'),
                        onPressed: _busy ? null : _openCustomSheet,
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Custom', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: textPrimary,
                          side: BorderSide(color: border),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        key: const Key('cliAgents.historyBtn'),
                        tooltip: 'Render History & Editing Styles',
                        icon: Icon(Icons.history_rounded, color: textSecondary, size: 20),
                        onPressed: () {
                          Navigator.of(context).pop();
                          Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
