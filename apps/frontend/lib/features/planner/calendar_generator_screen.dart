import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/content_calendar.dart';
import '../projects/project_provider.dart';
import 'autopilot_generator.dart';

/// Streamlined generator entrypoint. Directly loads the AI Autopilot Generator.
/// When extending a calendar ([extendFrom]), it passes the continuation context
/// so the new sprint starts immediately after the previous calendar ends.
/// When regenerating ([replaceFrom]), it replaces the same calendar cleanly.
class CalendarGeneratorScreen extends ConsumerWidget {
  const CalendarGeneratorScreen({super.key, this.extendFrom, this.replaceFrom});
  final ContentCalendar? extendFrom;
  final ContentCalendar? replaceFrom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeProjectProvider).valueOrNull;
    final title = extendFrom != null
        ? 'Extend calendar'
        : replaceFrom != null
            ? 'Regenerate calendar'
            : 'Generate calendar';
    if (active == null) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
      ),
      body: AutopilotGenerator(
        project: active,
        extendFrom: extendFrom,
        replaceFrom: replaceFrom,
      ),
    );
  }
}
