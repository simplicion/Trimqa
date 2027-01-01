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
/// - Unified 4-per-row app grid: Antigravity, Claude Code, Devin, Codex / Copilot, Kilo Code, OpenCode, Custom.
/// - Connected & currently selected engines are sorted first with green checkmark badges.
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
    required bool isSelected,
    required bool isExhausted,
    required Color bg,
  }) {
    if (!connected && !isSelected && !isExhausted) return const SizedBox.shrink();
    final Color badgeColor = isExhausted
        ? AppTheme.warning
        : (isSelected ? AppTheme.primary : AppTheme.success);
    final IconData badgeIcon = isExhausted
        ? Icons.priority_high_rounded
        : Icons.check_rounded;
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

    const canonicalOrder = [
      VideoAgentProvider.antigravity,
      VideoAgentProvider.claudeCode,
      VideoAgentProvider.devin,
      VideoAgentProvider.codexCli,
      VideoAgentProvider.githubCopilot,
      VideoAgentProvider.kiloCode,
      VideoAgentProvider.opencode,
    ];

    VideoAgentAccount accountFor(VideoAgentProvider p) {
      final existing = snap?.accountFor(p);
      if (existing != null) return existing;
      if (p.isDefaultFreePool) {
        return VideoAgentAccount(
          provider: p,
          connected: true,
          status: 'CONNECTED',
          authMode: 'free_tier',
          isDefault: p == VideoAgentProvider.kiloCode,
        );
      }
      return VideoAgentAccount(
        provider: p,
        connected: false,
        status: 'DISCONNECTED',
        isDefault: false,
      );
    }

    final connectedCustom = snap == null
        ? const <VideoAgentProvider>[]
        : VideoAgentProvider.values
            .where((p) => !canonicalOrder.contains(p) && snap.accountFor(p).connected)
            .toList();
    final baseList = [...canonicalOrder, ...connectedCustom];
    final indexMap = {for (var i = 0; i < baseList.length; i++) baseList[i]: i};

    int sortRank(VideoAgentProvider p) {
      final acc = accountFor(p);
      if (widget.selectionMode && widget.selectedProvider == p) return 0;
      if (acc.connected && acc.isDefault) return 1;
      if (acc.connected) return 2;
      return 3;
    }

    final orderedProviders = [...baseList]
      ..sort((a, b) {
        final r = sortRank(a).compareTo(sortRank(b));
        if (r != 0) return r;
        return (indexMap[a] ?? 0).compareTo(indexMap[b] ?? 0);
      });

    final connectedCount = snap?.accounts.where((a) => a.connected).length ?? 0;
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
                                  : 'Tap any AI app to connect or manage ($connectedCount active)',
                              style: TextStyle(fontSize: 11.5, color: textSecondary),
                            ),
                          ],
                        ),
                      ),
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
                  if (onlyFreeExhausted) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.65)),
                      ),
                      child: Row(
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
                    ),
                  ],
                  const SizedBox(height: 16),

                  // ── Unified 4-Col AI App Grid (Connected/Selected first + Custom app tile) ──
                  GridView.builder(
                    key: const Key('cliAgents.appsGrid'),
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: orderedProviders.length + 1,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.84,
                    ),
                    itemBuilder: (_, idx) {
                      if (idx == orderedProviders.length) {
                        return InkWell(
                          key: const Key('cliAgents.customBtn'),
                          onTap: _busy ? null : _openCustomSheet,
                          borderRadius: BorderRadius.circular(16),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 52,
                                height: 52,
                                decoration: BoxDecoration(
                                  color: surface,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: border),
                                ),
                                child: Icon(Icons.tune_rounded, size: 24, color: textPrimary),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                'Custom',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: textSecondary,
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      final p = orderedProviders[idx];
                      final acc = accountFor(p);
                      final isSelected = widget.selectionMode && widget.selectedProvider == p;
                      final isExhausted = acc.connected && acc.isQuotaActivelyExhausted;

                      return InkWell(
                        key: Key('cliAgents.item.${p.apiValue}'),
                        onTap: _busy
                            ? null
                            : () {
                                if (!acc.connected) {
                                  if (p.isDefaultFreePool) {
                                    _enableFreeTier(p);
                                  } else {
                                    _connectDirectApp(p);
                                  }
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
                                    dimmed: !acc.connected && !isSelected,
                                  ),
                                ),
                                Positioned(
                                  right: -4,
                                  top: -4,
                                  child: _buildStatusDot(
                                    connected: acc.connected,
                                    isSelected: isSelected,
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
                                fontWeight: acc.connected || isSelected ? FontWeight.w700 : FontWeight.w500,
                                color: acc.connected || isSelected ? textPrimary : textSecondary,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
    );
  }
}
