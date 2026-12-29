import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme/app_theme.dart';

/// Shared compact timestamp & edit-history formatting utilities across Trimqa.
///
/// Uses local wall-clock time (`Dec 28, 7:05 PM` for current year; `Dec 28, 2025, 7:05 PM`
/// for prior years) and omits noisy `Edited`/`Updated` labels when an untouched record's
/// `updatedAt` falls within 60 seconds of creation or initial async completion.
String fmtAuditDateTime(DateTime dt) {
  final local = dt.toLocal();
  final now = DateTime.now();
  return local.year == now.year
      ? DateFormat('MMM d, h:mm a').format(local)
      : DateFormat('MMM d, yyyy, h:mm a').format(local);
}

/// Ultra-compact date & 24h time with vertical pipe separator: `29 Dec | 18:19`.
String fmtCompactDateTimePipe(DateTime dt) {
  final local = dt.toLocal();
  final now = DateTime.now();
  return local.year == now.year
      ? DateFormat('d MMM | HH:mm').format(local)
      : DateFormat('d MMM yy | HH:mm').format(local);
}

String fmtAuditDateShort(DateTime dt) {
  final local = dt.toLocal();
  final now = DateTime.now();
  return local.year == now.year
      ? DateFormat('MMM d').format(local)
      : DateFormat('MMM d, yy').format(local);
}

String fmtAuditDuration(Duration d) {
  final secs = d.inSeconds.abs();
  if (secs < 60) return '${secs}s';
  final mins = secs ~/ 60;
  final rem = secs % 60;
  if (mins < 60) return rem == 0 ? '${mins}m' : '${mins}m ${rem}s';
  final hrs = mins ~/ 60;
  final remM = mins % 60;
  return remM == 0 ? '${hrs}h' : '${hrs}h ${remM}m';
}

/// True only when the entity was genuinely edited/revised or modified meaningfully
/// later than initial creation/completion (`>= 60` seconds drift).
bool isMeaningfullyUpdated(
  DateTime? createdAt,
  DateTime? updatedAt, {
  DateTime? baselineAt,
  int? versionNumber,
  bool isRevised = false,
}) {
  if (isRevised || (versionNumber ?? 1) > 1) return true;
  if (updatedAt == null) return false;
  final anchor = baselineAt ?? createdAt;
  if (anchor == null) return false;
  return updatedAt.toUtc().difference(anchor.toUtc()).inSeconds.abs() >= 60;
}

/// Builds a concise single-line audit summary string (`null` if no timestamps exist).
String? buildAuditSummary({
  DateTime? createdAt,
  DateTime? updatedAt,
  DateTime? completedAt,
  DateTime? lastActivityAt,
  String createdVerb = 'Created',
  String updatedVerb = 'Edited',
  String activityVerb = 'Last run',
  int? versionNumber,
  bool isRevised = false,
  int? revisionCount,
  bool showOriginBadgeForVideo = false,
}) {
  final parts = <String>[];
  if (createdAt != null) {
    parts.add('$createdVerb ${fmtAuditDateTime(createdAt)}');
  }

  if (completedAt != null) {
    final dur = createdAt != null && !completedAt.isBefore(createdAt)
        ? ' (${fmtAuditDuration(completedAt.difference(createdAt))})'
        : '';
    parts.add('Done ${fmtAuditDateTime(completedAt)}$dur');
  }

  final baseline = completedAt ?? createdAt;
  final edited = isMeaningfullyUpdated(
    createdAt,
    updatedAt,
    baselineAt: baseline,
    versionNumber: versionNumber,
    isRevised: isRevised,
  );
  if (updatedAt != null && (edited || createdAt == null)) {
    final ver = (versionNumber ?? 1) > 1 ? ' (v$versionNumber)' : '';
    parts.add('$updatedVerb$ver ${fmtAuditDateTime(updatedAt)}');
  }

  if (lastActivityAt != null) {
    parts.add('$activityVerb ${fmtAuditDateTime(lastActivityAt)}');
  }

  if (showOriginBadgeForVideo && createdAt != null) {
    if (isRevised) {
      parts.add('Revised');
    } else if ((revisionCount ?? 0) > 0) {
      parts.add('$revisionCount ${revisionCount == 1 ? 'edit' : 'edits'}');
    } else if (completedAt != null && !edited) {
      parts.add('Original');
    }
  }

  if (parts.isEmpty) return null;
  return parts.join(' · ');
}

/// Compact micro-text audit line (`10px`, muted) used across cards and detail views.
class AuditMicroLine extends StatelessWidget {
  const AuditMicroLine({
    super.key,
    required this.text,
    this.icon = Icons.schedule_rounded,
    this.showIcon = true,
    this.maxLines = 1,
    this.fontSize = 10,
    this.color,
    this.padding = EdgeInsets.zero,
  });

  final String? text;
  final IconData icon;
  final bool showIcon;
  final int maxLines;
  final double fontSize;
  final Color? color;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final value = text?.trim() ?? '';
    if (value.isEmpty) return const SizedBox.shrink();
    final c = color ?? AppTheme.textMuted;
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: maxLines == 1 ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          if (showIcon) ...[
            Padding(
              padding: EdgeInsets.only(top: maxLines == 1 ? 0 : 2),
              child: Icon(icon, size: fontSize + 1.5, color: c),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              value,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: fontSize,
                height: 1.25,
                color: c,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
