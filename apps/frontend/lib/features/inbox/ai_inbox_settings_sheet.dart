import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/state/optimistic_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ai_brand_icon.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/inbox.dart';
import '../../data/models/platform.dart';

final aiInboxSettingsProvider = FutureProvider.autoDispose.family<List<AiInboxAccount>, String?>(
  (ref, projectId) => ref.watch(socialApiProvider).aiInboxSettings(projectId: projectId),
);

const _modes = [
  ('off', 'Off', 'You answer every message yourself.'),
  ('reply', 'Reply', 'The AI answers every DM in your brand voice.'),
  ('qualify', 'Qualify leads', 'The AI answers, asks one qualifying question and captures contact info.'),
];

const _autoDmPlatforms = [
  SocialPlatform.instagram,
  SocialPlatform.facebook,
  SocialPlatform.linkedin,
];

/// Opens the Auto-DM configuration bottom sheet (master toggle + platform checkboxes + Save).
Future<void> showAiInboxSettings(BuildContext context, {String? projectId}) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => AiInboxSettingsSheet(projectId: projectId),
    );

class AiInboxSettingsSheet extends ConsumerStatefulWidget {
  const AiInboxSettingsSheet({super.key, this.projectId});
  final String? projectId;

  @override
  ConsumerState<AiInboxSettingsSheet> createState() => _AiInboxSettingsSheetState();
}

class _AiInboxSettingsSheetState extends ConsumerState<AiInboxSettingsSheet> {
  final _busy = <String>{};
  bool _initialized = false;
  bool _masterEnabled = false;
  final _selectedPlatforms = <String>{};
  bool _saving = false;

  void _syncFromAccounts(List<AiInboxAccount> accounts) {
    if (_initialized) return;
    _initialized = true;
    final activePlatforms = accounts
        .where((a) => a.mode != 'off')
        .map((a) => a.platform.id)
        .toSet();
    _masterEnabled = activePlatforms.isNotEmpty;
    if (activePlatforms.isNotEmpty) {
      _selectedPlatforms.addAll(activePlatforms);
    } else {
      for (final p in _autoDmPlatforms) {
        if (accounts.any((a) => a.platform == p)) {
          _selectedPlatforms.add(p.id);
        }
      }
    }
  }

  Future<void> _saveAutoDm(List<AiInboxAccount> accounts) async {
    final actionKey = 'engagement:auto_dm_save:${widget.projectId ?? "all"}';
    await ref.read(inFlightActionsProvider.notifier).runExclusive(actionKey, () async {
      final boolKey = widget.projectId != null ? 'auto_dm:${widget.projectId}' : null;
      final desired = _masterEnabled && _selectedPlatforms.isNotEmpty;
      final epoch = boolKey != null
          ? ref.read(optimisticBoolMapProvider.notifier).setOptimistic(boolKey, desired)
          : null;
      setState(() => _saving = true);
      final api = ref.read(socialApiProvider);
      final ok = await guarded(context, () async {
        for (final p in _autoDmPlatforms) {
          if (!accounts.any((a) => a.platform == p)) continue;
          final shouldEnable = _masterEnabled && _selectedPlatforms.contains(p.id);
          await api.setAiInboxModeBulk(
            shouldEnable ? 'qualify' : 'off',
            platform: p.id,
            projectId: widget.projectId,
          );
        }
        return true;
      });
      if (!mounted) {
        if (boolKey != null && epoch != null) {
          ref.read(optimisticBoolMapProvider.notifier).clearIfCurrent(boolKey, epoch);
        }
        return;
      }
      setState(() => _saving = false);
      if (ok == true) {
        ref.invalidate(aiInboxSettingsProvider(widget.projectId));
        if (boolKey != null && epoch != null) {
          Future<void>(() async {
            try {
              await ref.read(aiInboxSettingsProvider(widget.projectId).future);
            } catch (_) {}
            ref.read(optimisticBoolMapProvider.notifier).clearIfCurrent(boolKey, epoch);
          });
        }
        showInfo(
          context,
          _masterEnabled
              ? 'Auto-DM enabled for ${_selectedPlatforms.length} platform(s).'
              : 'Auto-DM turned off.',
          color: AppTheme.success,
        );
        Navigator.pop(context);
      } else if (boolKey != null && epoch != null) {
        ref.read(optimisticBoolMapProvider.notifier).clearIfCurrent(boolKey, epoch);
      }
    });
  }

  Future<void> _setMode(AiInboxAccount a, String mode) async {
    setState(() => _busy.add(a.id));
    final ok = await guarded(context, () async {
      await ref.read(socialApiProvider).setAiInboxMode(a.id, mode);
      return true;
    });
    if (!mounted) return;
    setState(() => _busy.remove(a.id));
    if (ok == true) ref.invalidate(aiInboxSettingsProvider(widget.projectId));
  }

  Future<void> _editInstructions(AiInboxAccount a) async {
    final ctl = TextEditingController(text: a.instructions ?? '');
    final saved = await AppBottomSheet.show<String>(
      context: context,
      title: 'Instructions for @${a.username ?? a.accountName}',
      icon: const AiBrandIcon(size: 24, borderRadius: 7),
      actionsBuilder: (sheetCtx) => [
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: AppTheme.border),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () => Navigator.pop(sheetCtx),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 12),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () => Navigator.pop(sheetCtx, ctl.text.trim()),
          child: const Text('Save'),
        ),
      ],
      builder: (ctx) => TextField(
        controller: ctl,
        autofocus: true,
        minLines: 4,
        maxLines: 8,
        maxLength: 2000,
        decoration: fieldDecoration(
          'What should the AI know?',
          hint: 'Your offer, pricing details, qualification questions, and booking link.',
        ),
      ),
    );
    ctl.dispose();
    if (saved == null || !mounted) return;
    final ok = await guarded(context, () async {
      await ref.read(socialApiProvider).setAiInboxMode(a.id, a.mode, instructions: saved);
      return true;
    });
    if (ok == true && mounted) ref.invalidate(aiInboxSettingsProvider(widget.projectId));
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(aiInboxSettingsProvider(widget.projectId));
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.78,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              Row(
                children: [
                  const AiBrandIcon(size: 32, borderRadius: 9),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Auto-DM', style: Theme.of(context).textTheme.titleLarge),
                        Text(
                          'Reply to random inbound direct messages automatically and capture leads.',
                          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: AsyncBody<List<AiInboxAccount>>(
                  value: settings,
                  skeleton: SkeletonType.form,
                  onRetry: () => ref.invalidate(aiInboxSettingsProvider(widget.projectId)),
                  isEmpty: (l) => l.isEmpty,
                  empty: EmptyView(
                    icon: Icons.link_off_rounded,
                    title: 'No connected accounts',
                    message: 'Connect an Instagram, Facebook, or LinkedIn account to enable Auto-DM.',
                    actionLabel: 'Close',
                    onAction: () => Navigator.pop(context),
                  ),
                  builder: (accounts) {
                    _syncFromAccounts(accounts);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: ListView(
                            children: [
                              Material(
                                color: AppTheme.surfaceElevated,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(
                                    color: _masterEnabled ? AppTheme.primary.withValues(alpha: 0.45) : AppTheme.border,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: SwitchListTile.adaptive(
                                  value: _masterEnabled,
                                  activeTrackColor: AppTheme.primary,
                                  title: const Text('Enable Auto-DM', style: TextStyle(fontWeight: FontWeight.w700)),
                                  subtitle: Text(
                                    _masterEnabled
                                        ? 'AI replies to inbound DMs on selected platforms'
                                        : 'Auto-DM is paused for direct messages',
                                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                  ),
                                  onChanged: (v) => setState(() => _masterEnabled = v),
                                ),
                              ),
                              if (_masterEnabled) ...[
                                const SizedBox(height: 14),
                                Text(
                                  'Select platforms for Auto-DM',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Material(
                                  color: AppTheme.surfaceElevated,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    side: BorderSide(color: AppTheme.border),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    children: [
                                      for (final p in _autoDmPlatforms)
                                        CheckboxListTile(
                                          value: _selectedPlatforms.contains(p.id),
                                          activeColor: AppTheme.primary,
                                          secondary: PlatformBrandIcon(platform: p, size: 22),
                                          title: Text(p.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                                          subtitle: Text(
                                            accounts.where((a) => a.platform == p).isEmpty
                                                ? 'No ${p.label} account connected'
                                                : '${accounts.where((a) => a.platform == p).length} connected account(s)',
                                            style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                          ),
                                          onChanged: (checked) {
                                            setState(() {
                                              if (checked == true) {
                                                _selectedPlatforms.add(p.id);
                                              } else {
                                                _selectedPlatforms.remove(p.id);
                                              }
                                            });
                                          },
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 14),
                              ExpansionTile(
                                title: const Text(
                                  'Per-account modes & instructions',
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                children: [
                                  for (final a in accounts)
                                    _AccountRow(
                                      account: a,
                                      busy: _busy.contains(a.id),
                                      onMode: (m) => _setMode(a, m),
                                      onInstructions: () => _editInstructions(a),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 48,
                          child: FilledButton.icon(
                            onPressed: _saving ? null : () => _saveAutoDm(accounts),
                            icon: _saving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                  )
                                : const Icon(Icons.check_rounded, size: 18),
                            label: Text(_saving ? 'Saving...' : 'Save Auto-DM'),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({required this.account, required this.busy, required this.onMode, required this.onInstructions});
  final AiInboxAccount account;
  final bool busy;
  final ValueChanged<String> onMode;
  final VoidCallback onInstructions;

  @override
  Widget build(BuildContext context) {
    final a = account;
    final desc = _modes.firstWhere((m) => m.$1 == a.mode, orElse: () => _modes.first).$3;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            PlatformBrandIcon(platform: a.platform, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '@${a.username ?? a.accountName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (a.dmSupported)
              IconButton(
                tooltip: 'AI instructions',
                onPressed: onInstructions,
                icon: const Icon(Icons.edit_note_rounded),
              ),
          ]),
          if (!a.dmSupported)
            Text(
              '${a.platform.label} DMs are not supported.',
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            )
          else ...[
            if (a.reauthRequired)
              Text(
                'Reconnect this account first: the AI cannot reply with an expired login.',
                style: TextStyle(fontSize: 12, color: AppTheme.error),
              ),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              style: const ButtonStyle(
                padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
              ),
              segments: [
                for (final m in _modes)
                  ButtonSegment(
                    value: m.$1,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        m.$2,
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
              ],
              selected: {a.mode},
              showSelectedIcon: false,
              onSelectionChanged: busy ? null : (s) => onMode(s.first),
            ),
            const SizedBox(height: 6),
            Text(desc, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
          ],
        ]),
      ),
    );
  }
}
