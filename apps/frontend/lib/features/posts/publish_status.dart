import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/platform.dart';

/// "Publishes in 2 h 14 min" for a scheduled post, refreshed every 30 s. When the time passes it calls [onDue]
/// once (the screen reloads the post) and says it is being published.
class PublishCountdown extends StatefulWidget {
  const PublishCountdown({super.key, required this.scheduledFor, this.onDue, this.now});
  final DateTime scheduledFor;
  final VoidCallback? onDue;

  /// Test clock.
  final DateTime Function()? now;

  @override
  State<PublishCountdown> createState() => _PublishCountdownState();
}

class _PublishCountdownState extends State<PublishCountdown> {
  Timer? _timer;
  bool _dueFired = false;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
  }

  void _tick() {
    if (!mounted) return;
    setState(() {});
    if (!_dueFired && !_now.isBefore(widget.scheduledFor)) {
      _dueFired = true;
      widget.onDue?.call();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.scheduledFor.difference(_now);
    final text = left.isNegative || left.inSeconds < 30 ? 'Publishing now…' : 'Publishes in ${formatLeft(left)}';
    return Row(children: [
      Icon(Icons.schedule_send_rounded, size: 18, color: AppTheme.primary),
      const SizedBox(width: 6),
      Flexible(child: Text(text, style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w600))),
    ]);
  }
}

/// "3 d 4 h", "2 h 14 min", "9 min", "< 1 min".
String formatLeft(Duration d) {
  if (d.inDays >= 1) return '${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes >= 1) return '${d.inMinutes} min';
  return '< 1 min';
}

/// One row per platform while a publish request is running. Shows real server-reported upload & container
/// progress (`1%..100%`) as ticks arrive, with an indeterminate fallback only before the first server tick.
class PublishingProgress extends StatelessWidget {
  const PublishingProgress({
    super.key,
    required this.platforms,
    this.overallPercent,
    this.stage,
    this.variantProgress = const {},
  });

  final List<SocialPlatform> platforms;
  final int? overallPercent;
  final String? stage;
  final Map<String, ({int percent, String stage, String status})> variantProgress;

  @override
  Widget build(BuildContext context) {
    final hasPct = overallPercent != null && overallPercent! > 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (hasPct || (stage?.isNotEmpty ?? false)) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                stage?.isNotEmpty == true ? stage! : 'Publishing to platforms…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
              ),
            ),
            if (hasPct)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$overallPercent%',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.primary),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            minHeight: 5,
            value: hasPct ? (overallPercent!.clamp(0, 100) / 100.0) : null,
          ),
        ),
        const SizedBox(height: 8),
      ],
      for (final pl in platforms)
        Builder(
          builder: (_) {
            final vp = variantProgress[pl.id.toLowerCase()];
            final vPct = vp?.percent;
            final vStage = vp?.stage;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Icon(pl.icon, color: pl.color, size: 17),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    vStage?.isNotEmpty == true ? '${pl.label} · $vStage' : 'Posting to ${pl.label}…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                if (vPct != null && vPct > 0)
                  Text('$vPct%', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: pl.color))
                else
                  const SizedBox(width: 44, child: LinearProgressIndicator()),
              ]),
            );
          },
        ),
    ]);
  }
}
