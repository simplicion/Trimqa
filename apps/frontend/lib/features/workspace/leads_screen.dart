import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers.dart';
import '../../core/state/optimistic_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/platform.dart';
import '../projects/project_provider.dart';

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
  String _statusTab = 'leads'; // 'leads' (default) | 'converted' | 'all'
  DateTimeRange? _dateRange;
  bool _loading = true;
  bool _scanning = false;
  bool _converting = false;
  Object? _error;
  List<Map<String, dynamic>> _leads = const [];
  final Set<String> _selectedIds = {};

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
            status: _statusTab,
            from: _dateRange?.start.toIso8601String(),
            to: _dateRange?.end.toIso8601String(),
          );
      if (!mounted) return;
      final validIds = res.map((l) => (l['id'] as String?) ?? '').where((s) => s.isNotEmpty).toSet();
      setState(() {
        _leads = res;
        _selectedIds.removeWhere((id) => !validIds.contains(id));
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

  Future<void> _scanNow() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final r = await ref.read(socialApiProvider).scanLeads(
            projectId: widget.projectId,
            platform: _platformFilter,
          );
      if (!mounted) return;
      final found = (r['leadsFound'] as num?)?.toInt() ?? 0;
      final updated = (r['leadsUpdated'] as num?)?.toInt() ?? 0;
      final dms = (r['scannedDms'] as num?)?.toInt() ?? 0;
      final comments = (r['scannedComments'] as num?)?.toInt() ?? 0;
      showSuccess(context, 'Scanned $dms DMs & $comments comments · $found found, $updated updated');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _bulkConvert({required bool convert}) async {
    if (_selectedIds.isEmpty || _converting) return;
    await ref.read(inFlightActionsProvider.notifier).runExclusive(
      'leads:convert:${widget.projectId ?? "all"}',
      () async {
        final ids = _selectedIds.toList();
        final idSet = ids.toSet();
        final prevLeads = _leads;
        final prevSelected = Set<String>.from(_selectedIds);
        setState(() {
          _converting = true;
          if (_statusTab != 'all') {
            _leads = _leads.where((l) => !idSet.contains((l['id'] as String?) ?? '')).toList();
          } else {
            final nextStatus = convert ? 'converted' : 'new';
            _leads = _leads
                .map((l) => idSet.contains((l['id'] as String?) ?? '') ? {...l, 'status': nextStatus} : l)
                .toList();
          }
          _selectedIds.clear();
        });
        showSuccess(context, convert ? '${ids.length} marked as converted' : '${ids.length} moved back to leads');
        try {
          await ref.read(socialApiProvider).setLeadsStatus(ids, status: convert ? 'converted' : 'new');
          if (mounted) {
            setState(() => _converting = false);
            await _load();
          }
        } catch (e) {
          if (mounted) {
            setState(() {
              _leads = prevLeads;
              _selectedIds
                ..clear()
                ..addAll(prevSelected);
              _converting = false;
            });
            showError(context, e);
          } else {
            showGlobalError('Could not update leads: ${errorText(e)}');
          }
        }
      },
    );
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
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http' || uri.scheme == 'tel' || uri.scheme == 'mailto')) {
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _toggleAll() {
    setState(() {
      final allIds = _leads.map((l) => (l['id'] as String?) ?? '').where((s) => s.isNotEmpty).toSet();
      if (_selectedIds.length == allIds.length && allIds.isNotEmpty) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(allIds);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selectableCount = _leads.where((l) => ((l['id'] as String?) ?? '').isNotEmpty).length;
    final allSelected = selectableCount > 0 && _selectedIds.length == selectableCount;
    final isConvertedTab = _statusTab == 'converted';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Leads'),
        actions: [
          IconButton(
            key: const Key('leads.scan'),
            tooltip: 'Scan DMs & comments',
            icon: _scanning
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.radar_rounded),
            onPressed: _scanning ? null : _scanNow,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<String>(
                  key: const Key('leads.statusTabs'),
                  segments: const [
                    ButtonSegment(value: 'leads', label: Text('Leads')),
                    ButtonSegment(value: 'converted', label: Text('Converted')),
                    ButtonSegment(value: 'all', label: Text('All')),
                  ],
                  selected: {_statusTab},
                  onSelectionChanged: (s) {
                    setState(() {
                      _statusTab = s.first;
                      _selectedIds.clear();
                    });
                    _load();
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _searchCtl,
                  onChanged: (v) {
                    _search = v.trim();
                    _load();
                  },
                  decoration: fieldDecoration(
                    'Search leads',
                    hint: 'Name, @handle, phone, email, or comment',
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
                      for (final p in () {
                        final accounts = ref.watch(activeProjectProvider).valueOrNull?.socialAccounts ?? const [];
                        final connected = SocialPlatform.connectable
                            .where((plat) => accounts.any((a) => a.platform == plat && a.isActive))
                            .toList();
                        return connected;
                      }()) ...[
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
                if (!_loading && _leads.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Checkbox(
                        key: const Key('leads.selectAll'),
                        value: allSelected,
                        onChanged: (_) => _toggleAll(),
                        visualDensity: VisualDensity.compact,
                      ),
                      Text(
                        _selectedIds.isEmpty
                            ? '${_leads.length} ${_leads.length == 1 ? 'lead' : 'leads'}'
                            : '${_selectedIds.length} selected',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _scanning ? null : _scanNow,
                        icon: const Icon(Icons.sync_rounded, size: 16),
                        label: Text(_scanning ? 'Scanning…' : 'Scan now'),
                      ),
                    ],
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
                            title: isConvertedTab
                                ? 'No converted leads yet'
                                : 'No leads found yet',
                            message: isConvertedTab
                                ? 'Mark leads as converted to track them here.'
                                : 'Tap Scan to check DMs and comments across Instagram, Facebook, YouTube, and LinkedIn.',
                            actionLabel: isConvertedTab ? 'Refresh' : 'Scan DMs & Comments',
                            onAction: isConvertedTab ? _load : _scanNow,
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: EdgeInsets.fromLTRB(16, 4, 16, _selectedIds.isNotEmpty ? 92 : 28),
                              itemCount: _leads.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (_, i) {
                                final lead = _leads[i];
                                final id = (lead['id'] as String?) ?? '';
                                final platform = SocialPlatform.parse(lead['platform'] as String?);
                                final name = (lead['name'] as String?) ?? 'Lead';
                                final handle = (lead['handle'] as String?) ?? '';
                                final email = lead['email'] as String?;
                                final phone = lead['phone'] as String?;
                                final need = lead['need'] as String?;
                                final notes = lead['notes'] as String?;
                                final snippet = lead['lastMessageSnippet'] as String?;
                                final sourceKind = ((lead['sourceKind'] as String?) ?? 'dm').toUpperCase();
                                final sourcePostTitle = lead['sourcePostTitle'] as String?;
                                final profileUrl = (lead['profileUrl'] as String?) ?? '';
                                final isConverted = lead['isConverted'] == true ||
                                    ((lead['leadStage'] as String?) ?? '').toLowerCase() == 'converted';
                                final capturedRaw = lead['capturedAt'] as String?;
                                final capturedAt = capturedRaw != null ? DateTime.tryParse(capturedRaw) : null;
                                final selected = id.isNotEmpty && _selectedIds.contains(id);

                                return Container(
                                  padding: const EdgeInsets.fromLTRB(6, 12, 14, 12),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? AppTheme.primary.withValues(alpha: 0.08)
                                        : cs.surface,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: selected ? AppTheme.primary : cs.outlineVariant,
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Checkbox(
                                        value: selected,
                                        onChanged: id.isEmpty
                                            ? null
                                            : (on) => setState(() => on == true ? _selectedIds.add(id) : _selectedIds.remove(id)),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                PlatformBrandIcon(platform: platform, size: 20),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: InkWell(
                                                    onTap: profileUrl.isNotEmpty ? () => _openExternalUrl(profileUrl) : null,
                                                    borderRadius: BorderRadius.circular(6),
                                                    child: Padding(
                                                      padding: const EdgeInsets.symmetric(vertical: 1),
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        children: [
                                                          Row(
                                                            children: [
                                                              Flexible(
                                                                child: Text(
                                                                  name,
                                                                  maxLines: 1,
                                                                  overflow: TextOverflow.ellipsis,
                                                                  style: TextStyle(
                                                                    fontSize: 15,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: profileUrl.isNotEmpty ? AppTheme.primary : cs.onSurface,
                                                                    decoration: profileUrl.isNotEmpty ? TextDecoration.underline : null,
                                                                    decorationColor: AppTheme.primary.withValues(alpha: 0.45),
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                          if (handle.isNotEmpty)
                                                            Text(
                                                              '@${handle.replaceFirst('@', '')}',
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                StatusChip(
                                                  label: isConverted ? 'CONVERTED' : sourceKind,
                                                  color: isConverted ? AppTheme.success : AppTheme.accentBlue,
                                                ),
                                              ],
                                            ),
                                            if ((phone != null && phone.isNotEmpty) || (email != null && email.isNotEmpty)) ...[
                                              const SizedBox(height: 8),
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
                                              const SizedBox(height: 6),
                                              Text(
                                                snippet?.isNotEmpty == true
                                                    ? snippet!
                                                    : (need?.isNotEmpty == true ? need! : notes!),
                                                maxLines: 3,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant, height: 1.35),
                                              ),
                                            ],
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                if (sourcePostTitle != null && sourcePostTitle.isNotEmpty)
                                                  Expanded(
                                                    child: Text(
                                                      'On: $sourcePostTitle',
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                                                    ),
                                                  )
                                                else
                                                  const Spacer(),
                                                if (capturedAt != null)
                                                  Text(
                                                    fmtAuditDateTime(capturedAt),
                                                    style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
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
      bottomNavigationBar: _selectedIds.isEmpty
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  border: Border(top: BorderSide(color: cs.outline)),
                ),
                child: FilledButton.icon(
                  key: const Key('leads.bulkConvert'),
                  onPressed: _converting ? null : () => _bulkConvert(convert: !isConvertedTab),
                  icon: _converting
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Icon(isConvertedTab ? Icons.undo_rounded : Icons.check_circle_rounded),
                  label: Text(
                    isConvertedTab
                        ? 'Move ${_selectedIds.length} back to Leads'
                        : 'Mark ${_selectedIds.length} as Converted',
                  ),
                ),
              ),
            ),
    );
  }
}
