import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/engagement_rule.dart';
import '../../data/models/platform.dart';
import '../../data/models/social_account.dart';

/// Opens Step 1 (Platform / Channel selection if >1 account) -> Step 2 (Real Posts/Videos grid)
/// and returns both the selected [SocialAccount] and [AccountMediaItem].
Future<({SocialAccount account, AccountMediaItem media})?> pickExistingPostAcrossAccounts(
  BuildContext context,
  List<SocialAccount> accounts,
) async {
  final eligible = accounts
      .where((a) =>
          a.platform == SocialPlatform.instagram ||
          a.platform == SocialPlatform.facebook ||
          a.platform == SocialPlatform.youtube ||
          a.platform == SocialPlatform.linkedin)
      .toList();
  if (eligible.isEmpty) {
    showError(context, 'Connect an Instagram, Facebook, YouTube, or LinkedIn account first.');
    return null;
  }

  SocialAccount? chosenAccount;
  if (eligible.length == 1) {
    chosenAccount = eligible.first;
  } else {
    chosenAccount = await showModalBottomSheet<SocialAccount>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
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
              Text('Choose Channel', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                'Select which platform account’s videos or posts you want to pick from.',
                style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 14),
              for (final acc in eligible) ...[
                Material(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => Navigator.of(ctx).pop(acc),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: Row(
                        children: [
                          PlatformBrandIcon(platform: acc.platform, size: 22),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  acc.platform.label,
                                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                                ),
                                Text(
                                  '@${acc.username?.isNotEmpty == true ? acc.username! : acc.accountName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }

  if (chosenAccount == null || !context.mounted) return null;
  final picked = await showModalBottomSheet<AccountMediaItem>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surface,
    builder: (_) => AccountMediaPickerSheet(account: chosenAccount!),
  );
  if (picked == null) return null;
  return (account: chosenAccount, media: picked);
}

/// The picked existing post, shown in place of the post dropdown; ✕ goes back to "All videos & posts".
class SelectedMediaCard extends StatelessWidget {
  const SelectedMediaCard({super.key, required this.item, required this.onClear, this.platform});
  final AccountMediaItem item;
  final VoidCallback onClear;
  final SocialPlatform? platform;

  @override
  Widget build(BuildContext context) {
    final typeLabel = switch (item.mediaType) {
      'REEL' => 'Existing Reel',
      'VIDEO' => 'Existing Video',
      _ => 'Existing Post',
    };
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.4)),
      ),
      child: Row(children: [
        MediaThumb(url: item.thumbnailUrl, size: 48),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(
              children: [
                if (platform != null) ...[
                  PlatformBrandIcon(platform: platform!, size: 13),
                  const SizedBox(width: 4),
                ],
                Text(typeLabel, style: TextStyle(fontSize: 11, color: AppTheme.accent, fontWeight: FontWeight.w600)),
              ],
            ),
            Text(_caption(item), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
          ]),
        ),
        IconButton(tooltip: 'Remove post target', onPressed: onClear, icon: const Icon(Icons.close_rounded)),
      ]),
    );
  }
}

String _caption(AccountMediaItem m) => m.caption?.trim().isNotEmpty == true ? m.caption!.trim() : '(no caption)';

/// Square thumbnail decoded at display size; a neutral placeholder when there is no https image.
class MediaThumb extends StatelessWidget {
  const MediaThumb({super.key, required this.url, required this.size});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      color: AppTheme.surface,
      child: Icon(Icons.movie_rounded, color: AppTheme.textSecondary, size: size * 0.4),
    );
    final u = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: u == null || !u.startsWith('https://')
          ? placeholder
          : Image.network(
              u,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

/// Grid of the account's real, already-published posts (newest first, paged). Pops with the tapped item.
class AccountMediaPickerSheet extends ConsumerStatefulWidget {
  const AccountMediaPickerSheet({super.key, required this.account});
  final SocialAccount account;

  @override
  ConsumerState<AccountMediaPickerSheet> createState() => _AccountMediaPickerSheetState();
}

class _AccountMediaPickerSheetState extends ConsumerState<AccountMediaPickerSheet> {
  final _items = <AccountMediaItem>[];
  final _searchCtl = TextEditingController();
  String _search = '';
  String? _cursor;
  bool _loading = true;
  bool _hasMore = true;
  Object? _error;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      _items.clear();
      _cursor = null;
      _hasMore = true;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref.read(socialApiProvider).listAccountMedia(widget.account.id, cursor: _cursor);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _cursor = page.nextCursor;
        _hasMore = page.nextCursor != null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final handle = widget.account.username ?? widget.account.accountName;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Pick a post from @$handle', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('The automation runs only on comments under this post.', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
            const SizedBox(height: 10),
            TextField(
              controller: _searchCtl,
              onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
              decoration: fieldDecoration(
                'Search videos & posts',
                hint: 'Filter by title or caption',
                prefix: const Icon(Icons.search_rounded, size: 18),
                suffix: _search.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchCtl.clear();
                          setState(() => _search = '');
                        },
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(child: _body()),
          ]),
        ),
      ),
    );
  }

  Widget _body() {
    if (_items.isEmpty && _loading) return const UniversalSkeleton(type: SkeletonType.projects);
    if (_items.isEmpty && _error != null) {
      return ListView(children: [
        ErrorView(error: _error!, onRetry: () => _load(reset: true)),
        // Second recovery path: the rule can still run on every post of the account.
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => Navigator.pop(context),
          child: const Text('Use "All videos & posts" instead'),
        ),
      ]);
    }
    if (_items.isEmpty) {
      return EmptyView(
        icon: Icons.video_library_outlined,
        title: 'No posts on this account yet',
        message: 'Publish a post, or apply the automation to all future posts.',
        actionLabel: 'Back to the rule',
        onAction: () => Navigator.pop(context),
      );
    }
    final visible = _search.isEmpty
        ? _items
        : _items.where((m) {
            final cap = (m.caption ?? '').toLowerCase();
            final mt = (m.mediaType ?? '').toLowerCase();
            return cap.contains(_search) || mt.contains(_search);
          }).toList();
    if (visible.isEmpty && _search.isNotEmpty) {
      return EmptyView(
        icon: Icons.search_off_rounded,
        title: 'No matching posts',
        message: 'No loaded videos or posts match "$_search".',
        actionLabel: 'Clear search',
        onAction: () {
          _searchCtl.clear();
          setState(() => _search = '');
        },
      );
    }
    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 140,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 0.7,
      ),
      itemCount: visible.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= visible.length) {
          if (_error != null) {
            return Center(child: IconButton(tooltip: 'Load more', onPressed: _load, icon: const Icon(Icons.refresh_rounded)));
          }
          if (!_loading) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
          return const UniversalSkeleton(type: SkeletonType.detail);
        }
        final m = visible[i];
        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => Navigator.pop(context, m),
          onLongPress: m.permalink == null ? null : () => launchUrl(Uri.parse(m.permalink!), mode: LaunchMode.externalApplication),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: LayoutBuilder(builder: (_, c) => MediaThumb(url: m.thumbnailUrl, size: c.maxWidth))),
            const SizedBox(height: 4),
            Text(_caption(m), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
            if (m.commentsCount != null)
              Text('${m.commentsCount} comments', style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
          ]),
        );
      },
    );
  }
}
