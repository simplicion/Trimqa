import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../data/models/platform.dart';
import '../planner/planner_providers.dart';

/// Builds a standardized piece payload suitable for `POST /content-calendar/project/:projectId/assign`.
Json buildCalendarAssignPiecePayload({
  required String title,
  required String format, // video | reel | carousel | text
  String platform = 'instagram',
  String pillar = 'Content Studio',
  String? hook,
  String? scriptText,
  List<String>? scriptBeats,
  String? loopLine,
  List<Json>? slides,
  String? caption,
  String? cta,
  List<String>? hashtags,
  int? durationSec,
  String? notes,
}) {
  final fmtNorm = (format == 'video' || format == 'reel')
      ? 'reel'
      : format == 'carousel'
          ? 'carousel'
          : 'text';
  final contentType = fmtNorm == 'reel'
      ? 'Reel'
      : fmtNorm == 'carousel'
          ? 'Carousel'
          : 'Text Post';

  final beats = <Map<String, String>>[
    if (scriptBeats != null)
      for (final b in scriptBeats)
        if (b.trim().isNotEmpty) {'beat': b.trim()},
    if ((scriptBeats == null || scriptBeats.isEmpty) && (scriptText ?? '').trim().isNotEmpty)
      for (final line in scriptText!.trim().split(RegExp(r'\n+')))
        if (line.trim().isNotEmpty) {'beat': line.trim()},
  ];

  final briefMap = <String, dynamic>{
    'format': fmtNorm,
    if ((hook ?? '').trim().isNotEmpty) 'spokenHook': hook!.trim(),
    if (fmtNorm == 'reel')
      'script': {
        'hook': (hook ?? title).trim(),
        'estimatedDurationSec': ?durationSec,
        'body': beats,
        if ((loopLine ?? '').trim().isNotEmpty) 'retentionLoop': loopLine!.trim(),
        if ((cta ?? '').trim().isNotEmpty) 'cta': cta!.trim(),
      },
    if (fmtNorm == 'carousel' && (slides?.isNotEmpty ?? false))
      'carouselBrief': {
        'title': title,
        'slides': [
          for (final s in slides!)
            {
              'headline': jStrOr(s['headline'], ''),
              if (jStrOr(s['body'], '').isNotEmpty) 'body': jStrOr(s['body'], ''),
            },
        ],
      },
  };

  final cleanTags = [
    for (final h in (hashtags ?? const <String>[]))
      if (h.trim().isNotEmpty) (h.trim().startsWith('#') ? h.trim() : '#${h.trim()}'),
  ];

  return {
    'platform': platform,
    'contentType': contentType,
    'pillar': pillar,
    'headline': title.trim().isEmpty ? 'Content Post' : title.trim(),
    'adCopyFull': (caption ?? '').trim().isNotEmpty ? caption!.trim() : (scriptText ?? title).trim(),
    'videoScriptOrHooks': briefMap,
    'hashtags': cleanTags,
    'callToAction': (cta ?? '').trim(),
    if ((notes ?? '').trim().isNotEmpty) 'notes': notes!.trim(),
  };
}

/// Reusable bottom sheet for placing either a single generated piece onto any selected calendar date
/// OR assigning a multi-day Identity batch (e.g. 7 / 14 / 30 days) onto upcoming unoccupied dates.
class AssignToCalendarSheet extends ConsumerStatefulWidget {
  const AssignToCalendarSheet({
    super.key,
    required this.projectId,
    required this.pieces,
    required this.isBatch,
  });

  final String projectId;
  final List<Json> pieces;
  final bool isBatch;

  static Future<Json?> showSingle(
    BuildContext context, {
    required String projectId,
    required Json piece,
  }) =>
      showModalBottomSheet<Json>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: AppTheme.surfaceElevated,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        builder: (_) => AssignToCalendarSheet(projectId: projectId, pieces: [piece], isBatch: false),
      );

  static Future<Json?> showBatch(
    BuildContext context, {
    required String projectId,
    required List<Json> pieces,
  }) =>
      showModalBottomSheet<Json>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: AppTheme.surfaceElevated,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        builder: (_) => AssignToCalendarSheet(projectId: projectId, pieces: pieces, isBatch: true),
      );

  @override
  ConsumerState<AssignToCalendarSheet> createState() => _AssignToCalendarSheetState();
}

class _AssignToCalendarSheetState extends ConsumerState<AssignToCalendarSheet> {
  bool _loadingSlots = true;
  bool _saving = false;
  Map<String, int> _occupiedDates = const {};
  String? _calendarName;
  late DateTime _viewMonth;
  late DateTime _selectedDate;
  late String _platformOverride;
  bool _skipOccupiedDates = true;
  final _timeCtl = TextEditingController(text: '10:00 AM');

  @override
  void initState() {
    super.initState();
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    _selectedDate = DateTime(tomorrow.year, tomorrow.month, tomorrow.day);
    _viewMonth = DateTime(tomorrow.year, tomorrow.month);
    _platformOverride = jStrOr(widget.pieces.firstOrNull?['platform'], 'instagram');
    _loadSlots();
  }

  @override
  void dispose() {
    _timeCtl.dispose();
    super.dispose();
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _loadSlots() async {
    setState(() => _loadingSlots = true);
    try {
      final res = await ref.read(socialApiProvider).getCalendarSlotAvailability(widget.projectId);
      final rawOcc = jMap(res['occupiedDates']);
      final occ = <String, int>{
        for (final e in rawOcc.entries) e.key: jInt(e.value) ?? 1,
      };
      final suggested = DateTime.tryParse(jStrOr(res['suggestedNextEmptyStart'], ''));
      if (!mounted) return;
      setState(() {
        _occupiedDates = occ;
        _calendarName = jStr(res['calendarName']);
        if (suggested != null) {
          _selectedDate = DateTime(suggested.year, suggested.month, suggested.day);
          _viewMonth = DateTime(suggested.year, suggested.month);
        }
        _loadingSlots = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingSlots = false);
    }
  }

  List<String> _previewDates() {
    final occ = Set<String>.from(_occupiedDates.keys);
    final out = <String>[];
    var cursor = _selectedDate;
    for (var i = 0; i < widget.pieces.length; i++) {
      if (i > 0) cursor = cursor.add(const Duration(days: 1));
      var guard = 0;
      while (_skipOccupiedDates && occ.contains(_ymd(cursor)) && guard < 180) {
        cursor = cursor.add(const Duration(days: 1));
        guard++;
      }
      final k = _ymd(cursor);
      occ.add(k);
      out.add(k);
    }
    return out;
  }

  Future<void> _submit() async {
    setState(() => _saving = true);
    try {
      final startKey = _ymd(_selectedDate);
      final payloadPieces = [
        for (final p in widget.pieces)
          {
            ...p,
            if (!widget.isBatch) 'platform': _platformOverride,
            if (!widget.isBatch) 'dateScheduled': startKey,
            'postingTimeTz': _timeCtl.text.trim().isEmpty ? '10:00 AM' : _timeCtl.text.trim(),
          },
      ];
      final res = await ref.read(socialApiProvider).assignToCalendar(
            widget.projectId,
            pieces: payloadPieces,
            startDate: startKey,
            skipOccupiedDates: widget.isBatch ? _skipOccupiedDates : false,
          );
      ref.invalidate(calendarsProvider);
      ref.invalidate(projectCalendarsProvider(widget.projectId));
      final cid = jStr(res['calendarId']);
      if (cid != null && cid.isNotEmpty) {
        ref.invalidate(calendarDetailProvider(cid));
      }
      if (!mounted) return;
      final count = jInt(res['assignedCount']) ?? payloadPieces.length;
      showSuccess(
        context,
        count == 1
            ? 'Added to ${DateFormat.MMMd().format(_selectedDate)} in Content Calendar'
            : 'Assigned $count days to Content Calendar',
      );
      Navigator.of(context).pop(res);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateUtils.getDaysInMonth(_viewMonth.year, _viewMonth.month);
    final firstWeekday = DateTime(_viewMonth.year, _viewMonth.month, 1).weekday % 7;
    final preview = widget.isBatch ? _previewDates() : const <String>[];

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Center(child: AppSheetGrabHandle()),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.calendar_month_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isBatch ? 'Assign Plan to Calendar' : 'Add to Content Calendar',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          _calendarName ?? 'Master Content Calendar',
                          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (widget.isBatch) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.primary.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.event_available_rounded, size: 18, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${widget.pieces.length} pieces starting ${DateFormat.yMMMd().format(_selectedDate)}'
                          '${preview.isNotEmpty ? ' through ${DateFormat.MMMd().format(DateTime.parse(preview.last))}' : ''}',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Skip dates that already have content', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    'Places days only on empty upcoming slots without overwriting existing posts.',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                  value: _skipOccupiedDates,
                  onChanged: (v) => setState(() => _skipOccupiedDates = v),
                ),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () => setState(() => _viewMonth = DateTime(_viewMonth.year, _viewMonth.month - 1)),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Text(DateFormat.yMMMM().format(_viewMonth), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                  IconButton(
                    onPressed: () => setState(() => _viewMonth = DateTime(_viewMonth.year, _viewMonth.month + 1)),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              if (_loadingSlots)
                const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: LinearProgressIndicator()),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 1.0,
                ),
                itemCount: firstWeekday + daysInMonth,
                itemBuilder: (ctx, idx) {
                  if (idx < firstWeekday) return const SizedBox.shrink();
                  final day = idx - firstWeekday + 1;
                  final date = DateTime(_viewMonth.year, _viewMonth.month, day);
                  final key = _ymd(date);
                  final occupied = (_occupiedDates[key] ?? 0) > 0;
                  final isSelected = _ymd(_selectedDate) == key;
                  final inBatchRange = widget.isBatch && preview.contains(key);

                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(() => _selectedDate = date),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.primary
                            : inBatchRange
                                ? AppTheme.primary.withValues(alpha: 0.18)
                                : AppTheme.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? AppTheme.primary
                              : inBatchRange
                                  ? AppTheme.primary.withValues(alpha: 0.5)
                                  : AppTheme.border,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '$day',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                              color: isSelected ? Colors.white : AppTheme.textPrimary,
                            ),
                          ),
                          if (occupied)
                            Container(
                              margin: const EdgeInsets.only(top: 2),
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: isSelected ? Colors.white : AppTheme.accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Container(width: 7, height: 7, decoration: BoxDecoration(color: AppTheme.accent, shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Text('Has scheduled content · Tap any date', style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted)),
                ],
              ),
              if (!widget.isBatch) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in SocialPlatform.connectable)
                      ChoiceChip(
                        avatar: Icon(p.icon, size: 15, color: p.color),
                        label: Text(p.label, style: const TextStyle(fontSize: 12)),
                        selected: _platformOverride == p.id,
                        onSelected: (_) => setState(() => _platformOverride = p.id),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _timeCtl,
                  decoration: fieldDecoration('Preferred Posting Time', hint: 'e.g. 10:00 AM or 6:30 PM'),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _saving ? null : _submit,
                icon: _saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_circle_rounded),
                label: Text(
                  _saving
                      ? 'Assigning…'
                      : widget.isBatch
                          ? 'Assign ${widget.pieces.length} Days to Calendar'
                          : 'Add to ${DateFormat.MMMd().format(_selectedDate)}',
                ),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
