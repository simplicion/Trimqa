import 'package:flutter/foundation.dart';

/// Lightweight structured telemetry hook for Trimqa Studio.
/// Records export crashes, latency, transcription fallbacks, and remote catalog sync events.
/// Ready to forward straight to Sentry / Firebase Crashlytics when DSN keys are enabled.
class StudioTelemetry {
  StudioTelemetry._();

  static final List<({DateTime at, String event, Map<String, Object?> data})> _breadcrumbs = [];
  static void Function(String event, Map<String, Object?> data)? sink;

  static List<({DateTime at, String event, Map<String, Object?> data})> get recentBreadcrumbs =>
      List.unmodifiable(_breadcrumbs);

  static void record(String event, [Map<String, Object?> data = const {}]) {
    final entry = (at: DateTime.now(), event: event, data: Map<String, Object?>.unmodifiable(data));
    _breadcrumbs.add(entry);
    if (_breadcrumbs.length > 100) _breadcrumbs.removeAt(0);
    sink?.call(event, entry.data);
    if (kDebugMode) {
      debugPrint('[StudioTelemetry] $event ${entry.data}');
    }
  }

  static void recordError(String event, Object error, [StackTrace? stack, Map<String, Object?> data = const {}]) {
    record('$event.error', {
      ...data,
      'error': error.toString(),
      if (stack != null) 'stackTop': stack.toString().split('\n').take(3).join(' | '),
    });
  }
}
