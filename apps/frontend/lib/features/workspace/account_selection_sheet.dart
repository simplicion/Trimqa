import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/social_account.dart';
import '../projects/project_provider.dart';

/// After OAuth returns `status=select`: the user picks which Pages / Instagram accounts / LinkedIn
/// organisations / YouTube channels to connect (with Select All). Nothing is connected until they confirm.
Future<void> showAccountSelectionSheet(BuildContext context, String selectionId) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => FractionallySizedBox(
        heightFactor: 0.8,
        child: Material(
          color: Theme.of(sheetCtx).colorScheme.surfaceContainerHigh,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: AccountSelectionSheet(selectionId: selectionId),
        ),
      ),
    );

final _selectionProvider = FutureProvider.autoDispose.family(
  (ref, String id) => ref.watch(socialApiProvider).getOAuthSelection(id),
);

class AccountSelectionSheet extends ConsumerStatefulWidget {
  const AccountSelectionSheet({super.key, required this.selectionId});
  final String selectionId;

  @override
  ConsumerState<AccountSelectionSheet> createState() => _AccountSelectionSheetState();
}

class _AccountSelectionSheetState extends ConsumerState<AccountSelectionSheet> {
  final _picked = <String>{};
  bool _initialized = false;
  bool _saving = false;

  Future<void> _connect() async {
    setState(() => _saving = true);
    final accounts = await guarded(
        context, () => ref.read(socialApiProvider).completeOAuthSelection(widget.selectionId, _picked.toList()));
    if (!mounted) return;
    setState(() => _saving = false);
    if (accounts == null) return;
    showSuccess(context, accounts.length == 1 ? '${accounts.first.accountName} connected' : '${accounts.length} accounts connected');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selAsync = ref.watch(_selectionProvider(widget.selectionId));
    final resolved = selAsync.valueOrNull;
    if (!_initialized && resolved != null && resolved.candidates.isNotEmpty) {
      _initialized = true;
      // Pre-select all discovered candidates so users can quickly keep all or untick what they don't need.
      _picked.addAll(resolved.candidates.map((c) => c.candidateId));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Row(children: [
          Expanded(child: Text('Choose accounts to connect', style: Theme.of(context).textTheme.titleMedium)),
          IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
        ]),
      ),
      Expanded(
        child: AsyncBody<({String platform, List<OAuthCandidate> candidates})>(
          value: selAsync,
          onRetry: () => ref.invalidate(_selectionProvider(widget.selectionId)),
          builder: (sel) {
            if (sel.candidates.isEmpty) {
              return EmptyView(
                icon: Icons.account_circle_outlined,
                title: 'No accounts were found',
                message: 'Make sure you gave access to at least one page or organisation, then connect again.',
                actionLabel: 'Close',
                onAction: () => Navigator.pop(context),
              );
            }
            final allSelected = sel.candidates.isNotEmpty && _picked.length == sel.candidates.length;
            final isFacebookSingle = sel.platform == 'facebook' && sel.candidates.length == 1;
            return ListView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 16), children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${sel.candidates.length} found · ${_picked.length} selected',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (sel.candidates.length > 1)
                      TextButton(
                        key: const Key('oauth.selectAll'),
                        onPressed: () => setState(() {
                          if (allSelected) {
                            _picked.clear();
                          } else {
                            _picked.addAll(sel.candidates.map((c) => c.candidateId));
                          }
                        }),
                        child: Text(allSelected ? 'Clear all' : 'Select all'),
                      ),
                  ],
                ),
              ),
              if (isFacebookSingle)
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.warning.withValues(alpha: 0.35)),
                  ),
                  child: Text(
                    'Only 1 Facebook Page was shared in this sign-in. To add more pages, reconnect Facebook and check every page in Meta\'s permission dialog.',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
              for (final c in sel.candidates)
                () {
                  final linked = ref.watch(activeProjectProvider).valueOrNull?.socialAccounts.any(
                        (a) =>
                            a.platform.name.toLowerCase() == sel.platform.toLowerCase() &&
                            ((c.username != null && c.username!.isNotEmpty && (a.username ?? '').toLowerCase() == c.username!.toLowerCase()) ||
                                a.accountName.toLowerCase() == c.accountName.toLowerCase()),
                      ) ??
                      false;
                  return CheckboxListTile(
                    value: _picked.contains(c.candidateId),
                    onChanged: (on) => setState(() => on == true ? _picked.add(c.candidateId) : _picked.remove(c.candidateId)),
                    secondary: CircleAvatar(
                      backgroundColor: cs.surfaceContainer,
                      foregroundImage: c.profileImageUrl == null ? null : NetworkImage(c.profileImageUrl!),
                      child: Text(c.accountName.isEmpty ? '?' : c.accountName[0].toUpperCase()),
                    ),
                    title: Row(
                      children: [
                        Expanded(child: Text(c.accountName, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (linked) ...[
                          const SizedBox(width: 6),
                          Container(
                            key: ValueKey('oauth-linked-${c.candidateId}'),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.success.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: AppTheme.success.withValues(alpha: 0.35)),
                            ),
                            child: Text(
                              'Linked',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.success),
                            ),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text([c.kindLabel, if (c.username != null) '@${c.username}'].join(' · ')),
                  );
                }(),
            ]);
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: ElevatedButton(
          onPressed: _saving || _picked.isEmpty ? null : _connect,
          child: _saving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(_picked.isEmpty ? 'Pick at least one' : 'Connect ${_picked.length}'),
        ),
      ),
    ]);
  }
}
