import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'video_agent_settings_screen.dart';

enum _CliFilter { all, connected, freeTier }

/// Searchable sheet to connect, prioritize, switch, and manage all 9 autonomous CLI video engines.
/// Used both from Profile -> Configure CLI Agents and from AI 2D Studio's searchable engine selector.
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
  final _searchController = TextEditingController();
  String _query = '';
  _CliFilter _filter = _CliFilter.all;
  bool _busy = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String? get _effectiveProjectId =>
      widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);

  Future<void> _connectProvider(VideoAgentProvider provider) async {
    final linked = await AgentConnectFlowSheet.show(
      context,
      provider: provider,
      projectId: _effectiveProjectId,
    );
    if (linked == true && mounted) {
      ref.invalidate(videoAgentAccountsProvider);
      if (widget.selectionMode) {
        Navigator.of(context).pop(provider);
      }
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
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
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(videoAgentApiProvider).disconnect(provider, projectId: _effectiveProjectId);
      ref.invalidate(videoAgentAccountsProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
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
                Icon(provider.icon, color: provider.accentColor, size: 22),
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
            const SizedBox(height: 12),
            if (account.connected && !account.isDefault)
              ListTile(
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
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.swap_horiz_rounded, color: provider.accentColor),
              title: Text(account.connected ? 'Reconnect / Switch Account' : 'Connect Engine',
                  style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600)),
              onTap: () {
                Navigator.of(ctx).pop();
                _connectProvider(provider);
              },
            ),
            ListTile(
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

  List<VideoAgentAccount> _orderedFiltered(VideoAgentAccountsSnapshot? snap) {
    final baseList = VideoAgentProvider.values.map((p) {
      return snap?.accountFor(p) ??
          VideoAgentAccount(provider: p, connected: false, status: 'DISCONNECTED', isDefault: false);
    }).toList();

    baseList.sort((a, b) {
      if (a.connected != b.connected) return a.connected ? -1 : 1;
      if (a.connected && a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
      return a.provider.index.compareTo(b.provider.index);
    });

    final q = _query.trim().toLowerCase();
    return baseList.where((acc) {
      if (_filter == _CliFilter.connected && !acc.connected) return false;
      if (_filter == _CliFilter.freeTier && !acc.provider.badgeLabel.toLowerCase().contains('free')) {
        return false;
      }
      if (q.isEmpty) return true;
      final hay = [
        acc.provider.displayName,
        acc.provider.shortLabel,
        acc.provider.subtitle,
        acc.provider.badgeLabel,
        acc.accountLabel ?? '',
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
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
    final items = _orderedFiltered(snap);
    final connectedCount = snap?.accounts.where((a) => a.connected).length ?? 0;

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
                      widget.selectionMode ? 'Select or Connect AI Engine' : 'Configure CLI Agents',
                      style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.bold, color: textPrimary),
                    ),
                    Text(
                      'Priority order · Auto-failover enabled ($connectedCount connected)',
                      style: TextStyle(fontSize: 11.5, color: textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, color: textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('cliAgents.searchInput'),
            controller: _searchController,
            onChanged: (v) => setState(() => _query = v),
            style: TextStyle(color: textPrimary, fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Search AI engines (Antigravity, Claude, Codex, Kilo, Gemini...)',
              hintStyle: TextStyle(color: textSecondary, fontSize: 12.5),
              prefixIcon: Icon(Icons.search_rounded, size: 19, color: textSecondary),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      icon: Icon(Icons.clear_rounded, size: 18, color: textSecondary),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: surface,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppTheme.primary)),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _FilterPill(
                  label: 'All (${VideoAgentProvider.values.length})',
                  selected: _filter == _CliFilter.all,
                  surface: surface,
                  border: border,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                  onTap: () => setState(() => _filter = _CliFilter.all),
                ),
                const SizedBox(width: 8),
                _FilterPill(
                  label: 'Connected ($connectedCount)',
                  selected: _filter == _CliFilter.connected,
                  surface: surface,
                  border: border,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                  onTap: () => setState(() => _filter = _CliFilter.connected),
                ),
                const SizedBox(width: 8),
                _FilterPill(
                  label: 'Free Tier',
                  selected: _filter == _CliFilter.freeTier,
                  surface: surface,
                  border: border,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                  onTap: () => setState(() => _filter = _CliFilter.freeTier),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Flexible(
            child: asyncSnap.isLoading && snap == null
                ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                : items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          child: Text('No AI CLI engines match "$_query".', style: TextStyle(color: textSecondary)),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final acc = items[idx];
                          final p = acc.provider;
                          final isSelected = widget.selectionMode && widget.selectedProvider == p;
                          final isExhausted = acc.connected && acc.isQuotaActivelyExhausted;

                          return InkWell(
                            key: Key('cliAgents.item.${p.apiValue}'),
                            onTap: _busy
                                ? null
                                : () {
                                    if (!acc.connected) {
                                      _connectProvider(p);
                                    } else if (widget.selectionMode) {
                                      Navigator.of(context).pop(p);
                                    } else {
                                      _openActionsSheet(acc);
                                    }
                                  },
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                              decoration: BoxDecoration(
                                color: isSelected ? AppTheme.primary.withValues(alpha: 0.12) : surface,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isSelected
                                      ? AppTheme.primary
                                      : (isExhausted ? AppTheme.warning.withValues(alpha: 0.6) : border),
                                  width: isSelected ? 1.4 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: p.accentColor.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(p.icon, size: 19, color: p.accentColor),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              p.displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: textPrimary,
                                              ),
                                            ),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: (acc.connected
                                                        ? (isExhausted ? AppTheme.warning : AppTheme.success)
                                                        : p.accentColor)
                                                    .withValues(alpha: 0.14),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                acc.connected
                                                    ? (isExhausted
                                                        ? (acc.quotaResetLabel != null
                                                            ? 'Reset ${acc.quotaResetLabel}'
                                                            : 'Quota Out')
                                                        : (acc.isDefault ? 'Primary' : 'Ready'))
                                                    : p.badgeLabel,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: acc.connected
                                                      ? (isExhausted ? AppTheme.warning : AppTheme.success)
                                                      : p.accentColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          acc.connected
                                              ? (acc.accountLabel?.trim().isNotEmpty == true
                                                  ? acc.accountLabel!
                                                  : p.subtitle)
                                              : p.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11.5, color: textSecondary),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (!acc.connected)
                                    SizedBox(
                                      height: 32,
                                      child: ElevatedButton(
                                        key: Key('cliAgents.connect.${p.apiValue}'),
                                        onPressed: _busy ? null : () => _connectProvider(p),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: p.accentColor,
                                          foregroundColor: Colors.white,
                                          elevation: 0,
                                          padding: const EdgeInsets.symmetric(horizontal: 12),
                                          minimumSize: const Size(0, 32),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                        ),
                                        child: const Text('Connect', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                                      ),
                                    )
                                  else ...[
                                    if (widget.selectionMode)
                                      Icon(
                                        isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                        size: 20,
                                        color: isSelected ? AppTheme.primary : textSecondary,
                                      ),
                                    IconButton(
                                      key: Key('cliAgents.menu.${p.apiValue}'),
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(Icons.more_vert_rounded, size: 18, color: textSecondary),
                                      onPressed: () => _openActionsSheet(acc),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
                );
              },
              icon: const Icon(Icons.history_rounded, size: 17),
              label: const Text('Render History & Editing Styles'),
              style: OutlinedButton.styleFrom(
                foregroundColor: textPrimary,
                side: BorderSide(color: border),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.symmetric(vertical: 11),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary.withValues(alpha: 0.16) : surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? AppTheme.primary : border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: selected ? AppTheme.primary : textSecondary,
          ),
        ),
      ),
    );
  }
}
