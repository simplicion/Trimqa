import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/platform.dart';
import '../posts/post_providers.dart';

class LeadsScreen extends ConsumerStatefulWidget {
  const LeadsScreen({super.key, this.projectId});

  final String? projectId;

  @override
  ConsumerState<LeadsScreen> createState() => _LeadsScreenState();
}

class _LeadsScreenState extends ConsumerState<LeadsScreen> {
  final _searchCtl = TextEditingController();
  String _search = '';
  String? _platformFilter;
  String? _postIdFilter;
  DateTimeRange? _dateRange;
  bool _loading = true;
  Object? _error;
  List<Map<String, dynamic>> _leads = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref.read(socialApiProvider).listLeads(
            projectId: widget.projectId,
            search: _search.isEmpty ? null : _search,
            platform: _platformFilter,
            postId: _postIdFilter,
            from: _dateRange?.start.toIso8601String(),
            to: _dateRange?.end.toIso8601String(),
          );
      if (!mounted) return;
      setState(() {
        _leads = res;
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

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: now.add(const Duration(days: 1)),
      initialDateRange: _dateRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 30)),
            end: now,
          ),
    );
    if (picked != null) {
      setState(() => _dateRange = picked);
      _load();
    }
  }

  Future<void> _openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final postsAsync = widget.projectId != null
        ? ref.watch(projectPostsProvider(PostQuery(projectId: widget.projectId!)))
        : null;
    final posts = postsAsync?.valueOrNull ?? const [];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Leads'),
        actions: [
          IconButton(
            tooltip: 'Refresh leads',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtl,
                  onChanged: (v) {
                    _search = v.trim();
                    _load();
                  },
                  decoration: fieldDecoration(
                    'Search leads',
                    hint: 'Name, @handle, phone, email, or request',
                    prefix: const Icon(Icons.search_rounded, size: 18),
                    suffix: _search.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _searchCtl.clear();
                              _search = '';
                              _load();
                            },
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      // Date Filter Chip
                      FilterChip(
                        avatar: const Icon(Icons.date_range_rounded, size: 16),
                        label: Text(
                          _dateRange == null
                              ? 'Date'
                              : '${DateFormat.MMMd().format(_dateRange!.start)} - ${DateFormat.MMMd().format(_dateRange!.end)}',
                        ),
                        selected: _dateRange != null,
                        onSelected: (_) {
                          if (_dateRange != null) {
                            setState(() => _dateRange = null);
                            _load();
                          } else {
                            _pickDateRange();
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      // Platform Filter Chips
                      for (final p in SocialPlatform.connectable) ...[
                        FilterChip(
                          avatar: PlatformBrandIcon(platform: p, size: 15),
                          label: Text(p.label),
                          selected: _platformFilter == p.name,
                          onSelected: (sel) {
                            setState(() => _platformFilter = sel ? p.name : null);
                            _load();
                          },
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                if (posts.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String?>(
                    isExpanded: true,
                    initialValue: _postIdFilter,
                    dropdownColor: AppTheme.surfaceElevated,
                    decoration: fieldDecoration(
                      'Filter by Reel / Post',
                      prefix: const Icon(Icons.video_collection_outlined, size: 18),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All Reels & Posts'),
                      ),
                      for (final post in posts)
                        DropdownMenuItem<String?>(
                          value: post.id,
                          child: Text(
                            (post.title != null && post.title!.isNotEmpty)
                                ? post.title!
                                : post.content,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      setState(() => _postIdFilter = val);
                      _load();
                    },
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.all(16),
                    child: UniversalSkeleton(type: SkeletonType.table),
                  )
                : _error != null
                    ? ErrorView(error: _error!, onRetry: _load)
                    : _leads.isEmpty
                        ? EmptyView(
                            icon: Icons.person_search_rounded,
                            title: 'No captured leads yet',
                            message:
                                'When viewers share their contact details or request offers in DMs, their details appear here.',
                            actionLabel: 'Refresh',
                            onAction: _load,
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                              itemCount: _leads.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (_, i) {
                                final lead = _leads[i];
                                final platform = SocialPlatform.parse(lead['platform'] as String?);
                                final name = (lead['name'] as String?) ?? 'Lead';
                                final handle = (lead['handle'] as String?) ?? '';
                                final email = lead['email'] as String?;
                                final phone = lead['phone'] as String?;
                                final need = lead['need'] as String?;
                                final notes = lead['notes'] as String?;
                                final snippet = lead['lastMessageSnippet'] as String?;
                                final cleanHandle = handle.replaceFirst('@', '').trim();
                                final rawProfileUrl = lead['profileUrl'] as String?;
                                final profileUrl = (rawProfileUrl != null && rawProfileUrl.isNotEmpty)
                                    ? rawProfileUrl
                                    : (cleanHandle.isNotEmpty ? 'https://instagram.com/$cleanHandle' : null);
                                final convId = lead['conversationId'] as String?;
                                final stage = ((lead['leadStage'] as String?) ?? 'new').toUpperCase();
                                final capturedRaw = lead['capturedAt'] as String?;
                                final capturedAt = capturedRaw != null ? DateTime.tryParse(capturedRaw) : null;

                                return Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surface,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: AppTheme.borderSubtle),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          PlatformBrandIcon(platform: platform, size: 22),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  name,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                if (handle.isNotEmpty)
                                                  Text(
                                                    '@${handle.replaceFirst('@', '')}',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: AppTheme.textSecondary,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          StatusChip(label: stage, color: AppTheme.success),
                                        ],
                                      ),
                                      if (phone != null && phone.isNotEmpty || email != null && email.isNotEmpty) ...[
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          children: [
                                            if (phone != null && phone.isNotEmpty)
                                              ActionChip(
                                                avatar: const Icon(Icons.call_rounded, size: 15),
                                                label: Text(phone),
                                                onPressed: () => _openExternalUrl('tel:$phone'),
                                              ),
                                            if (email != null && email.isNotEmpty)
                                              ActionChip(
                                                avatar: const Icon(Icons.email_outlined, size: 15),
                                                label: Text(email),
                                                onPressed: () => _openExternalUrl('mailto:$email'),
                                              ),
                                          ],
                                        ),
                                      ],
                                      if ((need != null && need.isNotEmpty) ||
                                          (notes != null && notes.isNotEmpty) ||
                                          (snippet != null && snippet.isNotEmpty)) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          need?.isNotEmpty == true
                                              ? 'Request: $need'
                                              : (notes?.isNotEmpty == true ? notes! : snippet!),
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppTheme.textSecondary,
                                            height: 1.35,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          if (capturedAt != null)
                                            Expanded(
                                              child: Text(
                                                DateFormat.yMMMd().format(capturedAt.toLocal()),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                              ),
                                            )
                                          else
                                            const Spacer(),
                                          if (convId != null && convId.isNotEmpty)
                                            TextButton.icon(
                                              style: TextButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                                minimumSize: Size.zero,
                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              ),
                                              onPressed: () => context.push('/inbox/$convId'),
                                              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 15),
                                              label: const Text('Chat'),
                                            ),
                                          if (convId != null && convId.isNotEmpty && profileUrl != null && profileUrl.isNotEmpty)
                                            const SizedBox(width: 6),
                                          if (profileUrl != null && profileUrl.isNotEmpty)
                                            Flexible(
                                              fit: FlexFit.loose,
                                              child: FilledButton.tonalIcon(
                                                style: FilledButton.styleFrom(
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                                  minimumSize: Size.zero,
                                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                ),
                                                onPressed: () => _openExternalUrl(profileUrl),
                                                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                                                label: const Text(
                                                  'Open Profile',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}

