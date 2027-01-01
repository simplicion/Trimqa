import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/content_calendar.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'create_2d_video_sheet.dart';

export 'create_2d_video_sheet.dart' show classifyCalendarPieceType;

/// Unified AI Auto Post sheet: delegates directly to our existing AI 2D/3D Studio sheet
/// ([Create2dVideoSheet]) configured with [CalendarAutomationConfig] so all AI engines,
/// styles, skills, 2D/3D toggles, voiceovers, media settings, posting schedule & target
/// platforms share one canonical interface.
class CalendarAiAutomationSheet extends ConsumerWidget {
  const CalendarAiAutomationSheet({
    super.key,
    required this.calendarId,
    required this.pieces,
    this.initialOverview,
  });

  final String calendarId;
  final List<CalendarPiece> pieces;
  final CalendarAutomationOverview? initialOverview;

  static Future<bool?> show(
    BuildContext context, {
    required String calendarId,
    required List<CalendarPiece> pieces,
    CalendarAutomationOverview? overview,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => CalendarAiAutomationSheet(
        calendarId: calendarId,
        pieces: pieces,
        initialOverview: overview,
      ),
    );
  }

  static const _emptySnapshot = VideoAgentAccountsSnapshot(
    accounts: [],
    hasConnectedAgent: false,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull ?? _emptySnapshot;
    return Create2dVideoSheet(
      snapshot: accountsSnap,
      calendarAutomation: CalendarAutomationConfig(
        calendarId: calendarId,
        pieces: pieces,
        initialOverview: initialOverview,
      ),
    );
  }
}
