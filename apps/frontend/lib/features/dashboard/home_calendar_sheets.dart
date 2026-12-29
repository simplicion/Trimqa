import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/autopilot.dart';
import '../../data/models/content_calendar.dart';
import '../../data/models/social_post.dart';
import '../../data/models/vault_item.dart';
import '../planner/calendar_detail_screen.dart';
import '../planner/planner_providers.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/calendar_ai_automation_sheet.dart';

const Color kCalendarVideoRed = Color(0xFFEF4444);
const Color kCalendarCarouselGreen = Color(0xFF22C55E);
const Color kCalendarTextWhite = Color(0xFFFFFFFF);
const Color kCalendarAiBlue = Color(0xFF3B82F6);

/// Maps a planned [CalendarPiece] to its exact calendar dot color:
/// Red = Video, Green = Carousel, White = Text Post.
Color calendarPieceFormatColor(CalendarPiece piece) {
  final kind = classifyCalendarPieceType(piece);
  return switch (kind) {
    'video' => kCalendarVideoRed,
    'carousel' => kCalendarCarouselGreen,
    _ => kCalendarTextWhite,
  };
}

/// Maps a scheduled/published [SocialPost] to its exact calendar line color:
/// Red = Video, Green = Carousel, White = Text Post.
Color scheduledPostFormatColor(SocialPost post) {
  final mt = (post.mediaType ?? '').toLowerCase().trim();
  if (mt.contains('video') ||
      mt.contains('reel') ||
      mt.contains('short') ||
      (post.finalVideoUrl?.isNotEmpty ?? false)) {
    return kCalendarVideoRed;
  }
  if (mt.contains('carousel') || mt.contains('slides') || post.mediaUrls.length > 1) {
    return kCalendarCarouselGreen;
  }
  return kCalendarTextWhite;
}

/// Result returned when the user chooses an action in [BulkCalendarSelectionSheet].
enum BulkSelectionAction { automate, delete }

class BulkSelectionResult {
  const BulkSelectionResult({
    required this.selectedIds,
    this.action,
  });

  final Set<String> selectedIds;
  final BulkSelectionAction? action;
}

/// Creative bottom sheet for inspecting/editing multi-date calendar selections
/// (including `Select All`) without expanding 30+ chips onto the Home screen.
class BulkCalendarSelectionSheet extends ConsumerStatefulWidget {
  const BulkCalendarSelectionSheet({
    super.key,
    required this.calendar,
    required this.initialSelectedIds,
    required this.automationByPieceId,
    this.onSelectionChanged,
  });

  final ContentCalendar calendar;
  final Set<String> initialSelectedIds;
  final Map<String, VideoCalendarAutomation> automationByPieceId;
  final ValueChanged<Set<String>>? onSelectionChanged;

  static Future<BulkSelectionResult?> show(
    BuildContext context, {
    required ContentCalendar calendar,
    required Set<String> initialSelectedIds,
    required Map<String, VideoCalendarAutomation> automationByPieceId,
    ValueChanged<Set<String>>? onSelectionChanged,
  }) {
    return showModalBottomSheet<BulkSelectionResult>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BulkCalendarSelectionSheet(
        calendar: calendar,
        initialSelectedIds: initialSelectedIds,
        automationByPieceId: automationByPieceId,
        onSelectionChanged: onSelectionChanged,
      ),
    );
  }

  @override
  ConsumerState<BulkCalendarSelectionSheet> createState() => _BulkCalendarSelectionSheetState();
}

String _pieceDetailedMeta(CalendarPiece p, DateTime date) {
  final kind = classifyCalendarPieceType(p);
  final kindLabel = switch (kind) {
    'video' => 'Video',
    'carousel' => 'Carousel',
    _ => 'Text Post',
  };
  final brief = PieceBrief.parse(p.videoScriptOrHooks);
  String? lengthLabel;
  if (kind == 'carousel') {
    final slides = brief?.carouselSlides.length ?? 0;
    if (slides > 0) {
      lengthLabel = '$slides slide${slides == 1 ? '' : 's'}';
    } else if (p.adCopyFull.trim().isNotEmpty) {
      lengthLabel = '${p.adCopyFull.trim().length} chars';
    }
  } else if (kind == 'video') {
    final sec = brief?.durationSec ??
        ((brief != null && brief.timedBeats.isNotEmpty) ? brief.spokenSeconds.round() : null);
    if (sec != null && sec > 0) {
      lengthLabel = '${sec}s';
    } else if (brief != null && brief.body.isNotEmpty) {
      lengthLabel = '${brief.body.length} beats';
    } else if (p.adCopyFull.trim().isNotEmpty) {
      final words = p.adCopyFull.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
      lengthLabel = '$words words';
    }
  } else {
    final len = p.adCopyFull.trim().length;
    if (len > 0) {
      final words = p.adCopyFull.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
      lengthLabel = '$words words · $len chars';
    }
  }

  final parts = <String>[
    kindLabel,
    if (p.platform.trim().isNotEmpty) p.platform.trim(),
    ?lengthLabel,
    if (p.postingTimeTz.trim().isNotEmpty) p.postingTimeTz.trim() else DateFormat('MMM d').format(date),
  ];
  return parts.join(' · ');
}

String? _piecePreviewLine(CalendarPiece p) {
  final brief = PieceBrief.parse(p.videoScriptOrHooks);
  final hook = brief?.spokenHook?.trim() ?? brief?.openingHook?.trim();
  if (hook != null && hook.isNotEmpty) return hook;
  final copy = p.adCopyFull.trim().replaceAll(RegExp(r'\s+'), ' ');
  return copy.isNotEmpty ? copy : null;
}

class _BulkCalendarSelectionSheetState extends ConsumerState<BulkCalendarSelectionSheet> {
  late final Set<String> _selectedIds = Set<String>.from(widget.initialSelectedIds);
  bool _onlyEligibleFuture = false;

  void _emitSelection() {
    widget.onSelectionChanged?.call(Set<String>.from(_selectedIds));
  }

  void _togglePieceSelection(String pieceId) {
    if (pieceId.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedIds.contains(pieceId)) {
        _selectedIds.remove(pieceId);
      } else {
        _selectedIds.add(pieceId);
      }
    });
    _emitSelection();
  }

  Future<void> _openPieceDetail(ContentCalendar activeCal, CalendarPiece piece) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      builder: (_) => PieceSheet(calendar: activeCal, piece: piece),
    );
  }

  @override
  Widget build(BuildContext context) {
    final liveCal = ref.watch(calendarDetailProvider(widget.calendar.id)).valueOrNull ?? widget.calendar;
    final pieces = liveCal.pieces;
    final validPieceIds = pieces.map((p) => p.id).toSet();
    _selectedIds.removeWhere((id) => !validPieceIds.contains(id));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final byDate = <DateTime, List<CalendarPiece>>{};
    for (final p in pieces) {
      if (p.dateScheduled == null) continue;
      final d = DateTime(p.dateScheduled!.year, p.dateScheduled!.month, p.dateScheduled!.day);
      byDate.putIfAbsent(d, () => []).add(p);
    }
    final sortedDates = byDate.keys.toList()..sort();

    bool isEligiblePiece(CalendarPiece p) {
      if (p.dateScheduled != null) {
        final d = DateTime(p.dateScheduled!.year, p.dateScheduled!.month, p.dateScheduled!.day);
        if (d.isBefore(today)) return false;
      }
      final a = widget.automationByPieceId[p.id];
      return a == null || !a.enabled || a.status == 'DISABLED';
    }

    final visibleDates = _onlyEligibleFuture
        ? sortedDates.where((d) => (byDate[d] ?? const []).any(isEligiblePiece)).toList()
        : sortedDates;

    final selectedPieces = pieces.where((p) => _selectedIds.contains(p.id)).toList();
    final selectedDates = selectedPieces
        .map((p) => p.dateScheduled)
        .whereType<DateTime>()
        .map((d) => DateTime(d.year, d.month, d.day))
        .toSet()
        .toList()
      ..sort();

    final videoCount = selectedPieces.where((p) => classifyCalendarPieceType(p) == 'video').length;
    final carouselCount = selectedPieces.where((p) => classifyCalendarPieceType(p) == 'carousel').length;
    final textCount = selectedPieces.length - videoCount - carouselCount;
    final eligibleSelectedCount = selectedPieces.where(isEligiblePiece).length;
    final allSelected = pieces.isNotEmpty && pieces.every((p) => _selectedIds.contains(p.id));

    final isNonConsecutive = selectedDates.length > 1 &&
        selectedDates.last.difference(selectedDates.first).inDays + 1 != selectedDates.length;
    final rangeSummary = selectedDates.isEmpty
        ? 'Pick dates below to configure AI Auto Post or bulk delete'
        : isNonConsecutive
            ? '${DateFormat('MMM d').format(selectedDates.first)} – ${DateFormat('MMM d').format(selectedDates.last)} · ${selectedDates.length} dates (non-consecutive)'
            : '${DateFormat('MMM d').format(selectedDates.first)} – ${DateFormat('MMM d').format(selectedDates.last)} · ${selectedDates.length} day${selectedDates.length == 1 ? '' : 's'}';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !mounted) return;
        Navigator.of(context).pop(BulkSelectionResult(selectedIds: _selectedIds));
      },
      child: Container(
        key: const Key('homeCalendar.selectionSheet'),
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.84),
      decoration: AppDecorations.sheet(),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            const AppSheetGrabHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: AppDecorations.iconBadge(kCalendarAiBlue, radius: 11),
                    child: const Icon(Icons.date_range_rounded, color: kCalendarAiBlue, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${selectedPieces.length} item${selectedPieces.length == 1 ? '' : 's'} selected',
                          style: AppTextStyles.sheetTitle(AppTheme.textPrimary).copyWith(fontSize: 16),
                        ),
                        Text(
                          rangeSummary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Tap item to view & transform · Hold item to select',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (allSelected) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(pieces.where((p) => p.id.isNotEmpty).map((p) => p.id));
                        }
                      });
                      _emitSelection();
                    },
                    child: Text(allSelected ? 'Clear all' : 'Select all (${pieces.length})'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _MiniMixPill(color: kCalendarVideoRed, label: '$videoCount Video'),
                  _MiniMixPill(color: kCalendarCarouselGreen, label: '$carouselCount Carousel'),
                  _MiniMixPill(color: kCalendarTextWhite, label: '$textCount Text'),
                  FilterChip(
                    visualDensity: VisualDensity.compact,
                    label: const Text('AI-ready only', style: TextStyle(fontSize: 11)),
                    selected: _onlyEligibleFuture,
                    onSelected: (v) => setState(() => _onlyEligibleFuture = v),
                  ),
                ],
              ),
            ),
            Divider(color: AppTheme.borderSubtle, height: 1),
            Flexible(
              child: visibleDates.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          _onlyEligibleFuture
                              ? 'All future dates are already automated or no upcoming items remain.'
                              : 'No dated items found in this calendar.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      shrinkWrap: true,
                      itemCount: visibleDates.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, idx) {
                        final date = visibleDates[idx];
                        final dayPieces = byDate[date] ?? const <CalendarPiece>[];
                        final selectedOnDay = dayPieces.where((p) => _selectedIds.contains(p.id)).length;
                        final allOnDaySelected = dayPieces.isNotEmpty && selectedOnDay == dayPieces.length;
                        final isPast = date.isBefore(today);

                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: allOnDaySelected
                                ? kCalendarAiBlue.withValues(alpha: 0.10)
                                : AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: allOnDaySelected
                                  ? kCalendarAiBlue.withValues(alpha: 0.5)
                                  : AppTheme.border,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  setState(() {
                                    if (allOnDaySelected) {
                                      _selectedIds.removeAll(dayPieces.map((e) => e.id));
                                    } else {
                                      _selectedIds.addAll(dayPieces.map((e) => e.id));
                                    }
                                  });
                                  _emitSelection();
                                },
                                child: Row(
                                  children: [
                                    Checkbox(
                                      visualDensity: VisualDensity.compact,
                                      value: allOnDaySelected
                                          ? true
                                          : (selectedOnDay > 0 ? null : false),
                                      tristate: true,
                                      activeColor: kCalendarAiBlue,
                                      onChanged: (_) {
                                        setState(() {
                                          if (allOnDaySelected) {
                                            _selectedIds.removeAll(dayPieces.map((e) => e.id));
                                          } else {
                                            _selectedIds.addAll(dayPieces.map((e) => e.id));
                                          }
                                        });
                                        _emitSelection();
                                      },
                                    ),
                                    Expanded(
                                      child: Text(
                                        DateFormat('EEE, MMM d').format(date),
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                          color: isPast ? AppTheme.textMuted : AppTheme.textPrimary,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      '$selectedOnDay/${dayPieces.length} selected',
                                      style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (int pi = 0; pi < dayPieces.length; pi++) ...[
                                    if (pi > 0) const SizedBox(height: 6),
                                    () {
                                      final p = dayPieces[pi];
                                      final isChecked = _selectedIds.contains(p.id);
                                      final dotColor = calendarPieceFormatColor(p);
                                      final auto = widget.automationByPieceId[p.id];
                                      final hasAi = auto != null && auto.enabled && auto.status != 'DISABLED';
                                      final metaLine = _pieceDetailedMeta(p, date);
                                      final previewLine = _piecePreviewLine(p);
                                      return Material(
                                        color: isChecked
                                            ? kCalendarAiBlue.withValues(alpha: 0.14)
                                            : AppTheme.surface,
                                        borderRadius: BorderRadius.circular(10),
                                        child: InkWell(
                                          key: Key('selectionSheet.piece.${p.id}'),
                                          borderRadius: BorderRadius.circular(10),
                                          onTap: () => _openPieceDetail(liveCal, p),
                                          onLongPress: () => _togglePieceSelection(p.id),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8.5),
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(
                                                color: isChecked
                                                    ? kCalendarAiBlue.withValues(alpha: 0.65)
                                                    : AppTheme.borderSubtle,
                                              ),
                                            ),
                                            child: Row(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Padding(
                                                  padding: const EdgeInsets.only(top: 4),
                                                  child: _ColorDot(color: dotColor, size: 8),
                                                ),
                                                const SizedBox(width: 9),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(
                                                        p.headline.trim().isNotEmpty ? p.headline.trim() : p.contentType,
                                                        maxLines: 2,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 12.5,
                                                          fontWeight: FontWeight.w700,
                                                          height: 1.22,
                                                          color: AppTheme.textPrimary,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        metaLine,
                                                        key: Key('selectionSheet.pieceMeta.${p.id}'),
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 10.5,
                                                          fontWeight: FontWeight.w600,
                                                          color: AppTheme.textSecondary,
                                                        ),
                                                      ),
                                                      if (previewLine != null) ...[
                                                        const SizedBox(height: 2.5),
                                                        Text(
                                                          previewLine,
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 10.5,
                                                            color: AppTheme.textMuted,
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Column(
                                                  crossAxisAlignment: CrossAxisAlignment.end,
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      isChecked
                                                          ? Icons.check_circle_rounded
                                                          : Icons.chevron_right_rounded,
                                                      size: 17,
                                                      color: isChecked ? kCalendarAiBlue : AppTheme.textMuted,
                                                    ),
                                                    if (hasAi) ...[
                                                      const SizedBox(height: 4),
                                                      const Icon(Icons.auto_awesome_rounded, size: 12, color: kCalendarAiBlue),
                                                    ],
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    }(),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: OutlinedButton.icon(
                      key: const Key('calendar.deleteSelectedBtn'),
                      onPressed: _selectedIds.isEmpty
                          ? null
                          : () => Navigator.pop(
                                context,
                                BulkSelectionResult(
                                  selectedIds: _selectedIds,
                                  action: BulkSelectionAction.delete,
                                ),
                              ),
                      icon: Icon(Icons.delete_outline_rounded, size: 17, color: AppTheme.error),
                      label: Text(
                        'Delete (${_selectedIds.length})',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppTheme.error, fontWeight: FontWeight.w600),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: AppTheme.error.withValues(alpha: 0.45)),
                        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: ElevatedButton.icon(
                      key: const Key('calendar.setAutomationBtn'),
                      onPressed: eligibleSelectedCount == 0
                          ? null
                          : () => Navigator.pop(
                                context,
                                BulkSelectionResult(
                                  selectedIds: _selectedIds,
                                  action: BulkSelectionAction.automate,
                                ),
                              ),
                      icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                      label: Text(
                        eligibleSelectedCount == 0
                            ? 'Already automated'
                            : 'Set Automation ($eligibleSelectedCount)',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kCalendarAiBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class _MiniMixPill extends StatelessWidget {
  const _MiniMixPill({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ColorDot(color: color, size: 7),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color, required this.size});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final needsLightBorder = color == kCalendarTextWhite && AppTheme.isLightOf(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: needsLightBorder ? Border.all(color: const Color(0xFF52525B), width: 0.8) : null,
      ),
    );
  }
}

/// 2-tab Bottom Sheet displayed when tapping a date box in the Home Content Calendar.
/// Defaults to **Upcoming** (scheduled posts & day assets) and toggles smoothly to **Content Calendar** (planned pieces).
class UnifiedDayContentSheet extends ConsumerStatefulWidget {
  const UnifiedDayContentSheet({
    super.key,
    required this.outerContext,
    required this.projectId,
    required this.day,
    required this.dayPosts,
    required this.dayPieces,
    required this.dayVaultItems,
    required this.folderNames,
    required this.allVaultItems,
    this.activeCalendar,
    required this.onSchedulePost,
    required this.onOpenPost,
    required this.onDeletePost,
    required this.onOpenLibraryItem,
    required this.onOpenCalendarPieceScript,
    required this.onCreate2dForPiece,
  });

  final BuildContext outerContext;
  final String projectId;
  final DateTime day;
  final List<SocialPost> dayPosts;
  final List<CalendarPiece> dayPieces;
  final List<VaultItem> dayVaultItems;
  final Map<String, String> folderNames;
  final List<VaultItem> allVaultItems;
  final ContentCalendar? activeCalendar;
  final VoidCallback onSchedulePost;
  final void Function(String postId) onOpenPost;
  final Future<void> Function(SocialPost post) onDeletePost;
  final void Function(VaultItem item) onOpenLibraryItem;
  final void Function(String calendarId, String pieceId) onOpenCalendarPieceScript;
  final Future<void> Function(ContentCalendar cal, CalendarPiece piece) onCreate2dForPiece;

  @override
  ConsumerState<UnifiedDayContentSheet> createState() => _UnifiedDayContentSheetState();
}

class _UnifiedDayContentSheetState extends ConsumerState<UnifiedDayContentSheet> {
  // Always starts on Upcoming tab (0) per design specification.
  int _selectedTab = 0;
  bool _applyingAutomation = false;

  VaultItem? _findLinkedVaultItem(SocialPost post) {
    if (post.calendarPieceId != null && post.calendarPieceId!.isNotEmpty) {
      final byPiece = widget.allVaultItems.where((it) => it.pieceId == post.calendarPieceId).firstOrNull;
      if (byPiece != null) return byPiece;
    }
    final media = <String>[
      if (post.finalVideoUrl != null) post.finalVideoUrl!,
      ...post.rawMediaUrls,
      ...post.mediaUrls,
    ];
    for (final raw in media) {
      final seg = raw.split('/').last.split('?').first;
      if (seg.isEmpty) continue;
      final match = widget.allVaultItems
          .where((it) => (it.localPath?.endsWith(seg) ?? false) || it.name == seg)
          .firstOrNull;
      if (match != null) return match;
    }
    return null;
  }

  Future<void> _applyAutomationToNewPieces(
    ContentCalendar cal,
    List<CalendarPiece> newPieces,
    VideoCalendarAutomation template,
  ) async {
    if (_applyingAutomation || newPieces.isEmpty) return;
    setState(() => _applyingAutomation = true);
    try {
      final accountIds = template.socialAccountIds.values.toSet().toList();
      await ref.read(videoAgentApiProvider).scheduleCalendarAi2dBatch(
            calendarId: cal.id,
            calendarPieceIds: newPieces.map((p) => p.id).toList(),
            provider: template.provider ?? VideoAgentProvider.claudeCode,
            styleId: template.styleId,
            skillIds: template.skillIds,
            voiceMode: template.voiceMode,
            voiceId: template.voiceId,
            aspectRatio: template.aspectRatio,
            durationSec: template.durationSec,
            postingTime: template.postingTime,
            timezone: template.timezone,
            delayedPolicy: 'auto_publish_when_ready',
            socialAccountIds: accountIds,
          );
      ref.invalidate(videoAgentCalendarAutomationsProvider(cal.id));
      if (mounted) {
        showSuccess(context, 'Automation applied to ${newPieces.length} new item(s).');
      }
    } catch (e) {
      if (mounted) {
        showError(context, 'Could not apply automation: ${errorText(e)}');
      }
    } finally {
      if (mounted) setState(() => _applyingAutomation = false);
    }
  }

  void _handleAddTap() {
    final cal = widget.activeCalendar;
    if (cal == null || _selectedTab == 0) {
      Navigator.pop(context);
      widget.onSchedulePost();
      return;
    }
    Navigator.pop(context);
    showModalBottomSheet<bool>(
      context: widget.outerContext,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      builder: (_) => AddContentPieceSheet(calendar: cal, initialDate: widget.day),
    ).then((created) {
      if (created == true) {
        ref.invalidate(calendarDetailProvider(cal.id));
        ref.invalidate(calendarsProvider);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final upcomingCount = widget.dayPosts.length + widget.dayVaultItems.length;
    final plannedCount = widget.dayPieces.length;
    final cal = widget.activeCalendar;
    final autoOverview = cal != null
        ? ref.watch(optimisticCalendarAutomationsProvider(cal.id)).valueOrNull
        : null;
    final automationByPieceId = autoOverview?.byPieceId ?? const <String, VideoCalendarAutomation>{};

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dateOnly = DateTime(widget.day.year, widget.day.month, widget.day.day);
    final isPastDate = dateOnly.isBefore(today);

    final activeAutomations = (autoOverview?.automations ?? const <VideoCalendarAutomation>[])
        .where((a) => a.enabled && a.status != 'DISABLED')
        .toList();
    final dayActive = widget.dayPieces
        .map((p) => automationByPieceId[p.id])
        .whereType<VideoCalendarAutomation>()
        .where((a) => a.enabled && a.status != 'DISABLED')
        .toList();
    final templateAutomation = dayActive.firstOrNull ?? activeAutomations.lastOrNull;
    final unautomatedPieces = isPastDate
        ? const <CalendarPiece>[]
        : widget.dayPieces.where((p) {
            final a = automationByPieceId[p.id];
            return a == null || !a.enabled || a.status == 'DISABLED';
          }).toList();

    return Container(
      key: const Key('homeCalendar.daySheet'),
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
      decoration: AppDecorations.sheet(),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AppSheetGrabHandle(),
              const SizedBox(height: 8),
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: AppTheme.primary.withValues(alpha: 0.28)),
                    ),
                    child: Icon(Icons.event_note_rounded, color: AppTheme.accent, size: 17),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          DateFormat('EEE, d MMM yyyy').format(widget.day),
                          style: AppTextStyles.sheetTitle(AppTheme.textPrimary).copyWith(fontSize: 15),
                        ),
                        Text(
                          '$upcomingCount upcoming · $plannedCount planned',
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                  if (cal != null)
                    PopupMenuButton<String>(
                      key: const Key('calendarDaySheet.addPost'),
                      color: AppTheme.surfaceElevated,
                      onSelected: (choice) {
                        if (choice == 'post') {
                          Navigator.pop(context);
                          widget.onSchedulePost();
                        } else if (choice == 'piece') {
                          Navigator.pop(context);
                          showModalBottomSheet<bool>(
                            context: widget.outerContext,
                            useRootNavigator: true,
                            isScrollControlled: true,
                            useSafeArea: true,
                            backgroundColor: AppTheme.surface,
                            builder: (_) => AddContentPieceSheet(calendar: cal, initialDate: widget.day),
                          ).then((created) {
                            if (created == true) {
                              ref.invalidate(calendarDetailProvider(cal.id));
                              ref.invalidate(calendarsProvider);
                            }
                          });
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'post', child: Text('Schedule Post')),
                        PopupMenuItem(value: 'piece', child: Text('Add Calendar Piece')),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppTheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.add_rounded, size: 17, color: AppTheme.accent),
                            const SizedBox(width: 3),
                            Text('Add', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: AppTheme.accent)),
                          ],
                        ),
                      ),
                    )
                  else
                    TextButton.icon(
                      key: const Key('calendarDaySheet.addPost'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.accent,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      ),
                      onPressed: _handleAddTap,
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('Add', style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                ],
              ),
              const SizedBox(height: 9),
              // 2-Tab Toggle: Upcoming (default) | Content Calendar
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _SheetTabButton(
                        key: const Key('daySheet.tab.upcoming'),
                        label: 'Upcoming ($upcomingCount)',
                        selected: _selectedTab == 0,
                        onTap: () => setState(() => _selectedTab = 0),
                      ),
                    ),
                    const SizedBox(width: 3),
                    Expanded(
                      child: _SheetTabButton(
                        key: const Key('daySheet.tab.calendar'),
                        label: 'Content Calendar ($plannedCount)',
                        selected: _selectedTab == 1,
                        onTap: () => setState(() => _selectedTab = 1),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (_selectedTab == 0 && dayActive.any((a) => a.isFailed)) ...[
                Material(
                  key: const Key('daySheet.failedBanner'),
                  color: AppTheme.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(11),
                    onTap: () => setState(() => _selectedTab = 1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: AppTheme.error.withValues(alpha: 0.45)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline_rounded, size: 17, color: AppTheme.error),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${dayActive.where((a) => a.isFailed).length} automated item(s) paused or skipped — Tap to Retry',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.error),
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.error),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Flexible(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: _selectedTab == 0
                      ? _buildUpcomingTab(context, upcomingCount)
                      : _buildCalendarTab(
                          context,
                          cal: cal,
                          isPastDate: isPastDate,
                          dayActive: dayActive,
                          unautomatedPieces: unautomatedPieces,
                          templateAutomation: templateAutomation,
                          automationByPieceId: automationByPieceId,
                          autoOverview: autoOverview,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUpcomingTab(BuildContext context, int upcomingCount) {
    if (upcomingCount == 0) {
      return ListView(
        key: const ValueKey('upcoming_empty'),
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Column(
              children: [
                Icon(Icons.calendar_today_outlined, size: 28, color: AppTheme.textMuted),
                const SizedBox(height: 8),
                Text(
                  'No upcoming posts on this date.',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onSchedulePost();
                  },
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Schedule Post'),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ListView(
      key: const ValueKey('upcoming_list'),
      shrinkWrap: true,
      children: [
        if (widget.dayPosts.isNotEmpty) ...[
          for (final post in widget.dayPosts)
            DayPostTile(
              post: post,
              linkedLibraryItem: _findLinkedVaultItem(post),
              onOpenPost: () {
                Navigator.pop(context);
                widget.onOpenPost(post.id);
              },
              onDeletePost: post.status == PostStatus.publishing
                  ? null
                  : () async {
                      Navigator.pop(context);
                      await widget.onDeletePost(post);
                    },
              onOpenLibrary: (item) {
                Navigator.pop(context);
                widget.onOpenLibraryItem(item);
              },
              onOpenCalendar: (calId, pieceId) {
                Navigator.pop(context);
                widget.onOpenCalendarPieceScript(calId, pieceId);
              },
            ),
        ],
        if (widget.dayVaultItems.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'LIBRARY (${widget.dayVaultItems.length})',
            style: AppTextStyles.sectionLabel(AppTheme.textMuted),
          ),
          const SizedBox(height: 6),
          for (final item in widget.dayVaultItems)
            _DayVaultItemTile(
              item: item,
              folderName: item.folderId != null ? widget.folderNames[item.folderId] : null,
              onTap: () {
                Navigator.pop(context);
                widget.onOpenLibraryItem(item);
              },
            ),
        ],
      ],
    );
  }

  Widget _buildCalendarTab(
    BuildContext context, {
    required ContentCalendar? cal,
    required bool isPastDate,
    required List<VideoCalendarAutomation> dayActive,
    required List<CalendarPiece> unautomatedPieces,
    required VideoCalendarAutomation? templateAutomation,
    required Map<String, VideoCalendarAutomation> automationByPieceId,
    required CalendarAutomationOverview? autoOverview,
  }) {
    if (cal == null) {
      return ListView(
        key: const ValueKey('calendar_none'),
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Column(
              children: [
                Icon(Icons.auto_awesome_outlined, size: 28, color: AppTheme.textMuted),
                const SizedBox(height: 8),
                Text(
                  'No AI Content Calendar yet for this project.',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    widget.outerContext.push('/planner/new');
                  },
                  icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                  label: const Text('Generate Calendar'),
                ),
              ],
            ),
          ),
        ],
      );
    }

    if (widget.dayPieces.isEmpty) {
      return ListView(
        key: const ValueKey('calendar_empty'),
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Column(
              children: [
                Icon(Icons.event_available_rounded, size: 28, color: AppTheme.textMuted),
                const SizedBox(height: 8),
                Text(
                  'No calendar pieces planned for this date.',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _handleAddTap,
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add Calendar Piece'),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ListView(
      key: const ValueKey('calendar_list'),
      shrinkWrap: true,
      children: [
        if (!isPastDate && dayActive.isNotEmpty && unautomatedPieces.isNotEmpty && templateAutomation != null) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: kCalendarAiBlue.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kCalendarAiBlue.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                const Icon(Icons.auto_awesome_rounded, size: 18, color: kCalendarAiBlue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${unautomatedPieces.length} new item(s) added on this automated date',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('daySheet.applyAutomation'),
                  onPressed: _applyingAutomation
                      ? null
                      : () => _applyAutomationToNewPieces(cal, unautomatedPieces, templateAutomation),
                  style: FilledButton.styleFrom(
                    backgroundColor: kCalendarAiBlue,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  child: Text(_applyingAutomation ? 'Applying...' : 'Apply Automation'),
                ),
              ],
            ),
          ),
        ],
        for (final piece in widget.dayPieces) ...[
          DayPieceCard(
            calendar: cal,
            piece: piece,
            automation: automationByPieceId[piece.id],
            autoOverview: autoOverview,
            onCreate2dForPiece: (p) => widget.onCreate2dForPiece(cal, p),
          ),
          const SizedBox(height: 7),
        ],
      ],
    );
  }
}

class _SheetTabButton extends StatelessWidget {
  const _SheetTabButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? Colors.white : AppTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class DayPostTile extends StatelessWidget {
  const DayPostTile({
    super.key,
    required this.post,
    required this.onOpenPost,
    this.onDeletePost,
    this.linkedLibraryItem,
    this.onOpenLibrary,
    this.onOpenCalendar,
  });

  final SocialPost post;
  final VaultItem? linkedLibraryItem;
  final VoidCallback onOpenPost;
  final VoidCallback? onDeletePost;
  final void Function(VaultItem item)? onOpenLibrary;
  final void Function(String calendarId, String pieceId)? onOpenCalendar;

  @override
  Widget build(BuildContext context) {
    final timeStr = post.scheduledFor != null ? DateFormat('HH:mm').format(post.scheduledFor!.toLocal()) : '';
    final hasCal = (post.calendarId?.isNotEmpty ?? false) && (post.calendarPieceId?.isNotEmpty ?? false);
    final formatColor = scheduledPostFormatColor(post);

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onOpenPost,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 3,
                      height: 28,
                      decoration: BoxDecoration(
                        color: formatColor,
                        borderRadius: BorderRadius.circular(2),
                        border: formatColor == kCalendarTextWhite && AppTheme.isLightOf(context)
                            ? Border.all(color: const Color(0xFF52525B), width: 0.6)
                            : null,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            post.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              for (final p in post.platforms.take(3))
                                Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Icon(p.icon, size: 12, color: p.color),
                                ),
                              Flexible(
                                child: Text(
                                  '${post.status.label}${timeStr.isNotEmpty ? ' · $timeStr' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (onDeletePost != null)
                      IconButton(
                        tooltip: 'Delete post',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        icon: Icon(Icons.delete_outline_rounded, size: 17, color: AppTheme.textMuted),
                        onPressed: onDeletePost,
                      ),
                    Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
                  ],
                ),
                if (linkedLibraryItem != null || hasCal) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (linkedLibraryItem != null && onOpenLibrary != null)
                        _LocationJumpPill(
                          icon: Icons.folder_outlined,
                          label: 'Open in Library',
                          onTap: () => onOpenLibrary!(linkedLibraryItem!),
                        ),
                      if (hasCal && onOpenCalendar != null)
                        _LocationJumpPill(
                          icon: Icons.calendar_today_outlined,
                          label: 'Calendar Script',
                          onTap: () => onOpenCalendar!(post.calendarId!, post.calendarPieceId!),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DayVaultItemTile extends StatelessWidget {
  const _DayVaultItemTile({required this.item, this.folderName, required this.onTap});
  final VaultItem item;
  final String? folderName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, color, kind) = switch (item.type) {
      VaultItemType.video => (Icons.videocam_outlined, AppTheme.success, 'Video'),
      VaultItemType.audio => (Icons.audiotrack_outlined, AppTheme.accent, 'Audio'),
      VaultItemType.image => (Icons.image_outlined, AppTheme.primary, 'Image'),
      VaultItemType.document => (Icons.article_outlined, AppTheme.textSecondary, 'Doc'),
      VaultItemType.note => (
          Icons.description_outlined,
          item.noteCategory.color,
          item.noteCategory.label,
        ),
    };
    final location = folderName != null ? 'Library · $folderName' : 'Library';
    final timeStr = DateFormat('HH:mm').format(item.updatedAt.toLocal());

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: AppDecorations.iconBadge(color, radius: 9),
                  child: Icon(icon, color: color, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$kind · $location · $timeStr',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocationJumpPill extends StatelessWidget {
  const _LocationJumpPill({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: AppTheme.accent),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
