import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/creator_billing.dart';
import '../../features/auth/auth_provider.dart';
import '../../features/planner/planner_providers.dart';
import '../../features/projects/project_provider.dart';
import '../../features/shared_content/carousel_jobs_provider.dart';
import '../../features/shared_content/content_viewer_sheet.dart';
import '../../features/video_agent/providers/video_agent_providers.dart';
import '../providers.dart';
import '../routing/app_navigation.dart';
import 'push_notifications.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

enum ActiveTaskStatus { running, completed, failed }

class ActiveTaskItem {
  const ActiveTaskItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.stage,
    required this.progress,
    required this.status,
    required this.updatedAt,
    this.projectId,
    this.route,
    this.errorMessage,
  });

  final String id;
  final String kind; // shared_content | calendar_swarm | carousel_render | video_export
  final String title;
  final String stage;
  final int progress; // 0..100
  final ActiveTaskStatus status;
  final DateTime updatedAt;
  final String? projectId;
  final String? route;
  final String? errorMessage;

  ActiveTaskItem copyWith({
    String? title,
    String? stage,
    int? progress,
    ActiveTaskStatus? status,
    DateTime? updatedAt,
    String? projectId,
    String? route,
    String? errorMessage,
  }) =>
      ActiveTaskItem(
        id: id,
        kind: kind,
        title: title ?? this.title,
        stage: stage ?? this.stage,
        progress: progress ?? this.progress,
        status: status ?? this.status,
        updatedAt: updatedAt ?? this.updatedAt,
        projectId: projectId ?? this.projectId,
        route: route ?? this.route,
        errorMessage: errorMessage ?? this.errorMessage,
      );

  IconData get icon => switch (kind) {
        'shared_content' => Icons.share_rounded,
        'calendar_swarm' => Icons.auto_awesome_rounded,
        'carousel_render' => Icons.view_carousel_rounded,
        'video_export' => Icons.movie_creation_rounded,
        'post_publish' => Icons.publish_rounded,
        _ => Icons.sync_rounded,
      };
}

class ActiveTasksNotifier extends StateNotifier<List<ActiveTaskItem>> {
  ActiveTasksNotifier() : super(const []);

  final Set<String> _notifiedTransitions = {};

  void upsert(ActiveTaskItem item, {bool notify = true}) {
    final prev = state.where((t) => t.id == item.id).firstOrNull;
    final next = [
      item,
      ...state.where((t) => t.id != item.id),
    ];
    // Keep at most 20 items so history stays crisp.
    state = next.take(20).toList();

    if (item.status == ActiveTaskStatus.running && item.kind == 'post_publish') {
      unawaited(PushNotificationService.showProgressNotification(
        tag: item.id,
        title: item.title,
        body: item.stage,
        progress: item.progress,
        route: item.route,
      ));
    }

    if (notify && prev != null && prev.status == ActiveTaskStatus.running && item.status != ActiveTaskStatus.running) {
      if (item.kind == 'post_publish') {
        unawaited(PushNotificationService.cancelNotification(item.id));
      }
      final token = '${item.id}:${item.status.name}';
      if (_notifiedTransitions.add(token)) {
        if (item.status == ActiveTaskStatus.completed) {
          showGlobalSuccess('${item.title} is ready');
          unawaited(PushNotificationService.showLocalNotification(
            title: '${item.title} is ready',
            body: item.stage,
            route: item.route,
          ));
        } else if (item.status == ActiveTaskStatus.failed) {
          final errMsg = item.errorMessage?.isNotEmpty == true
              ? '${item.title}: ${errorText(item.errorMessage!)}'
              : '${item.title} failed';
          showGlobalError(errMsg);
          unawaited(PushNotificationService.showLocalNotification(
            title: '${item.title} failed',
            body: errMsg,
            route: item.route,
          ));
        }
      }
    }
  }

  void complete(String id, {String? stage, String? route, bool notify = true}) {
    final existing = state.where((t) => t.id == id).firstOrNull;
    if (existing == null) return;
    upsert(
      existing.copyWith(
        stage: stage ?? 'Completed',
        progress: 100,
        status: ActiveTaskStatus.completed,
        updatedAt: DateTime.now(),
        route: route ?? existing.route,
      ),
      notify: notify,
    );
  }

  void fail(String id, String message, {bool notify = true}) {
    final existing = state.where((t) => t.id == id).firstOrNull;
    if (existing == null) return;
    upsert(
      existing.copyWith(
        stage: 'Failed',
        status: ActiveTaskStatus.failed,
        errorMessage: message,
        updatedAt: DateTime.now(),
      ),
      notify: notify,
    );
  }

  void dismiss(String id) {
    state = state.where((t) => t.id != id).toList();
  }

  void clearFinished() {
    state = state.where((t) => t.status == ActiveTaskStatus.running).toList();
  }

  /// Strict project isolation: when an active project is selected, return ONLY tasks belonging to that project.
  List<ActiveTaskItem> forProject(String? projectId) {
    if (projectId == null || projectId.isEmpty) return state;
    return state.where((t) => t.projectId == projectId).toList();
  }
}

const Set<String> kAccountLevelNotificationTypes = {
  'trial_active',
  'trial_expiring',
  'trial_expired',
  'billing_activated',
  'billing_paused',
  'billing_reactivated',
  'extra_project_activated',
  'subscription_expired',
};

List<ActiveTaskItem> filterTasksForProject(List<ActiveTaskItem> tasks, String? activeProjectId) {
  if (activeProjectId == null || activeProjectId.isEmpty) return tasks;
  return tasks.where((t) => t.projectId == activeProjectId).toList();
}

List<ServerNotificationItem> filterNotificationsForProject(
  List<ServerNotificationItem> notifications,
  String? activeProjectId,
) {
  if (activeProjectId == null || activeProjectId.isEmpty) return notifications;
  return notifications
      .where(
        (n) =>
            n.projectId == activeProjectId ||
            (n.projectId == null && kAccountLevelNotificationTypes.contains(n.type)),
      )
      .toList();
}

final activeTasksProvider = StateNotifierProvider<ActiveTasksNotifier, List<ActiveTaskItem>>(
  (ref) => ActiveTasksNotifier(),
);

class ServerNotificationItem {
  const ServerNotificationItem({
    required this.id,
    required this.type,
    required this.title,
    required this.message,
    required this.isRead,
    required this.createdAt,
    this.projectId,
    this.link,
  });

  final String id;
  final String type;
  final String title;
  final String message;
  final bool isRead;
  final DateTime createdAt;
  final String? projectId;
  final String? link;

  IconData get icon => switch (type) {
        'auto_post_published' => Icons.check_circle_rounded,
        'auto_post_scheduled' => Icons.schedule_send_rounded,
        'auto_post_ready' => Icons.view_carousel_rounded,
        'auto_post_failed' || 'social_publish_failed' => Icons.error_outline_rounded,
        'video_render_completed' => Icons.movie_creation_rounded,
        'video_render_failed' => Icons.movie_filter_rounded,
        'calendar_ready' => Icons.calendar_month_rounded,
        'calendar_failed' => Icons.event_busy_rounded,
        'trend_ready' => Icons.trending_up_rounded,
        'trend_failed' => Icons.warning_amber_rounded,
        'shared_content_ready' => Icons.share_rounded,
        'shared_content_error' => Icons.broken_image_outlined,
        'library_import' || 'library_media_ready' => Icons.folder_copy_rounded,
        'library_media_failed' => Icons.error_outline_rounded,
        'lead_captured' || 'social_lead_qualified' => Icons.person_add_alt_1_rounded,
        'post_outlier' => Icons.local_fire_department_rounded,
        'account_reauth' => Icons.vpn_key_off_rounded,
        'trial_active' || 'trial_expiring' => Icons.workspace_premium_rounded,
        'trial_expired' || 'subscription_expired' || 'billing_paused' => Icons.lock_clock_rounded,
        'billing_activated' || 'billing_reactivated' || 'extra_project_activated' => Icons.verified_rounded,
        _ => Icons.notifications_rounded,
      };
}

final serverNotificationsProvider = StateProvider<List<ServerNotificationItem>>((ref) => const []);

/// App-level background poller that hydrates in-flight `shared_content` and `calendar_swarm` jobs
/// on launch/resume (so the Live Tasks pill appears immediately on Home) and polls every 5s ONLY
/// while at least one task is running across any tab.
class ActiveTasksPoller extends ConsumerStatefulWidget {
  const ActiveTasksPoller({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<ActiveTasksPoller> createState() => _ActiveTasksPollerState();
}

class _ActiveTasksPollerState extends ConsumerState<ActiveTasksPoller> with WidgetsBindingObserver {
  Timer? _timer;
  int _idleTicks = 0;
  bool _inFlight = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pollOnce());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_foreground) return;
      final project = ref.read(activeProjectProvider).valueOrNull;
      final hasRunning = ref.read(activeTasksProvider).any((t) => t.status == ActiveTaskStatus.running);
      final hasPendingCalendar = project != null && (ref.read(activeAutopilotJobProvider(project.id))?.isNotEmpty ?? false);
      if (hasRunning || hasPendingCalendar) {
        _idleTicks = 0;
        _pollOnce();
      } else {
        // Also refresh server notifications every 60s while idle in the foreground so auto-posts surface live.
        _idleTicks += 1;
        if (_idleTicks >= 12) {
          _idleTicks = 0;
          _pollOnce();
        }
      }
    });
    ref.listenManual(sessionProvider, (prev, next) {
      if (prev?.valueOrNull?.user.id != next.valueOrNull?.user.id && next.valueOrNull != null) {
        unawaited(_pollOnce());
      }
    });
    ref.listenManual(activeProjectProvider, (prev, next) {
      if (prev?.valueOrNull?.id != next.valueOrNull?.id) {
        ref.read(serverNotificationsProvider.notifier).state = const [];
        if (next.valueOrNull != null) {
          unawaited(_pollOnce());
        }
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      unawaited(_pollOnce());
      unawaited(ref.read(sessionProvider.notifier).refreshEntitlement());
    }
  }

  Future<void> _pollOnce() async {
    if (_inFlight || !mounted) return;
    final session = ref.read(sessionProvider).valueOrNull;
    final project = ref.read(activeProjectProvider).valueOrNull;
    if (session == null) return;
    final currentBilling = session.entitlement.creatorBilling;
    if (session.entitlement.hasSocial &&
        currentBilling != null &&
        ((currentBilling.isTrial && currentBilling.trialEndDate != null && !currentBilling.isTrialLiveActive) ||
            (currentBilling.hasActivePlan && currentBilling.subscriptionEndDate != null && !currentBilling.isPassLiveActive))) {
      unawaited(ref.read(sessionProvider.notifier).refreshEntitlement());
    }
    _inFlight = true;
    try {
      final api = ref.read(apiClientProvider);
      final notifier = ref.read(activeTasksProvider.notifier);

      if (project != null) {
        // 0) Hydrate & track Carousel Engine v2 render & template sessions
        try {
          final carRes = await api.get('/api/v1/social-media/projects/${project.id}/creative/sessions');
          final rawSessions = carRes['sessions'];
          if (rawSessions is List) {
            for (final raw in rawSessions.whereType<Map>()) {
              final id = raw['id']?.toString() ?? '';
              if (id.isEmpty) continue;
              final status = raw['status']?.toString() ?? '';
              final kind = raw['kind']?.toString() ?? 'render_carousel';
              final progress = (raw['progressPercent'] as num?)?.toInt() ?? 0;
              final stage = raw['progressMessage']?.toString() ?? 'Rendering carousel…';
              final isRunning = const {
                'queued',
                'researching',
                'sourcing_assets',
                'building',
                'rendering_slides',
                'qa_checking',
                'uploading',
              }.contains(status);
              final label = kind == 'build_template'
                  ? 'Custom Carousel Template'
                  : 'Carousel: ${(raw['topicOrPrompt'] ?? 'Slides').toString()}';
              if (isRunning) {
                notifier.upsert(ActiveTaskItem(
                  id: 'carousel:$id',
                  kind: 'carousel_render',
                  projectId: project.id,
                  title: label,
                  stage: stage,
                  progress: progress.clamp(4, 98),
                  status: ActiveTaskStatus.running,
                  updatedAt: DateTime.now(),
                  route: '/library',
                ));
              } else if (status == 'completed') {
                notifier.complete(
                  'carousel:$id',
                  stage: kind == 'build_template' ? 'Custom template ready' : 'Saved to Library folder',
                  route: '/library',
                );
              } else if (status == 'failed') {
                notifier.fail(
                  'carousel:$id',
                  errorText(raw['errorMessage']?.toString() ?? 'Carousel generation failed'),
                );
              }
            }
          }
        } catch (_) {}

        // 1) Hydrate & track Shared Content processing jobs
        try {
          final res = await api.get('/api/v1/social-media/shared-content', query: {'projectId': project.id});
        final items = res['items'];
        if (items is List) {
          for (final raw in items.whereType<Map>()) {
            final id = raw['id']?.toString() ?? '';
            if (id.isEmpty) continue;
            final status = raw['status']?.toString() ?? '';
            final title = raw['title']?.toString() ?? 'Shared post';
            final stage = raw['stage']?.toString() ?? 'Analyzing…';
            final progress = (raw['progress'] as num?)?.toInt() ?? 0;
            final isRunning = status == 'queued' || status == 'extracting' || status == 'analyzing';
            if (isRunning) {
              notifier.upsert(ActiveTaskItem(
                id: 'shared:$id',
                kind: 'shared_content',
                projectId: project.id,
                title: title,
                stage: stage,
                progress: progress,
                status: ActiveTaskStatus.running,
                updatedAt: DateTime.now(),
                route: '/projects/${project.id}/shared_content',
              ));
            } else if (status == 'ready') {
              notifier.complete('shared:$id', stage: 'Ready to repurpose');
            } else if (status == 'failed') {
              notifier.fail('shared:$id', errorText(raw['errorMessage']?.toString() ?? 'Analysis failed'));
            }
          }
        }
        } catch (_) {}

        // 2) Hydrate & track active Autopilot Calendar swarm job (discover server-side jobs too)
        String? activeJobId = ref.read(activeAutopilotJobProvider(project.id));
        if (activeJobId == null || activeJobId.isEmpty) {
          try {
            final calRes = await api.get(
              '/api/v1/social-media/content-calendar',
              query: {'projectId': project.id},
            );
            final cals = calRes['calendars'];
            if (cals is List) {
              for (final raw in cals.whereType<Map>()) {
                if (raw['status']?.toString() == 'processing') {
                  final meta = raw['metadata'];
                  final discoveredId = meta is Map ? meta['autopilotJobId']?.toString() : null;
                  if (discoveredId != null && discoveredId.isNotEmpty) {
                    activeJobId = discoveredId;
                    await ref.read(activeAutopilotJobProvider(project.id).notifier).setActiveJob(discoveredId);
                    break;
                  }
                }
              }
            }
          } catch (_) {}
        }
        if (activeJobId != null && activeJobId.isNotEmpty) {
          try {
            final job = await ref.read(socialApiProvider).getAutopilotJob(project.id, activeJobId);
            notifier.upsert(ActiveTaskItem(
              id: 'swarm:$activeJobId',
              kind: 'calendar_swarm',
              projectId: project.id,
              title: 'Content Calendar Sprint',
              stage: job.stageLabel,
              progress: job.progress,
              status: job.isDone
                  ? ActiveTaskStatus.completed
                  : job.isFailed
                      ? ActiveTaskStatus.failed
                      : ActiveTaskStatus.running,
              updatedAt: DateTime.now(),
              route: '/planner',
              errorMessage: job.errorMessage,
            ));
            if (job.isFinished) {
              await ref.read(activeAutopilotJobProvider(project.id).notifier).clearActiveJob();
              ref.invalidate(calendarsProvider);
            }
          } catch (_) {}
        }
      }

      // 3) Hydrate server Notification Center items scoped strictly to the signed-in user and active project
      try {
        final notifRes = await api.get(
          '/api/v1/social-media/notifications',
          query: {'limit': '50', if (project != null) 'projectId': project.id},
        );
        // Prevent slower Project A responses from overwriting Project B after a quick project switch.
        if (!mounted || ref.read(activeProjectProvider).valueOrNull?.id != project?.id) {
          return;
        }
        final rawItems = notifRes['items'];
        final rawParsed = rawItems is List
            ? rawItems
                .whereType<Map>()
                .map((m) => ServerNotificationItem(
                      id: (m['id'] ?? '').toString(),
                      type: (m['type'] ?? 'system').toString(),
                      title: (m['title'] ?? '').toString(),
                      message: (m['message'] ?? '').toString(),
                      isRead: m['isRead'] == true,
                      createdAt: DateTime.tryParse((m['createdAt'] ?? '').toString()) ?? DateTime.now(),
                      projectId: m['projectId']?.toString(),
                      link: m['link']?.toString(),
                    ))
                .toList()
            : <ServerNotificationItem>[];
        final parsed = filterNotificationsForProject(rawParsed, project?.id);
        final billing = session.entitlement.creatorBilling;
        final isTrialActive = billing?.isTrial == true &&
            ((billing?.isTrialLiveActive == true) ||
                (billing?.trialEndDate == null && (billing?.trialDaysRemaining ?? 0) > 0));
        if (isTrialActive &&
            billing != null &&
            !parsed.any((n) => n.type == 'trial_active')) {
          final rem = billing.remainingTrialDuration();
          final label = billing.trialEndDate != null && rem != null
              ? CreatorBillingStatus.formatCompactRemaining(rem)
              : (billing.remainingLabel ?? '${billing.trialDaysRemaining}d left');
          parsed.insert(
            0,
            ServerNotificationItem(
              id: 'local_trial_active',
              type: 'trial_active',
              title: '1-Day Free Trial Active ($label)',
              message: billing.message ?? 'Your 1-day free trial is active ($label).',
              isRead: false,
              createdAt: DateTime.now(),
              link: '/billing',
            ),
          );
        }
        if (mounted) {
          ref.read(serverNotificationsProvider.notifier).state = parsed;
        }
      } catch (_) {}
    } finally {
      _inFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Re-hydrate immediately after sign-in or project switch.
    ref.listen(activeProjectProvider, (prev, next) {
      if (prev?.valueOrNull?.id != next.valueOrNull?.id) {
        ref.read(serverNotificationsProvider.notifier).state = const [];
        if (next.valueOrNull != null) {
          unawaited(_pollOnce());
        }
      }
    });
    return widget.child;
  }
}

/// Compact live progress pill displayed inside `workspaceAppBar` whenever background tasks are running or failed.
class LiveTasksAppBarButton extends ConsumerWidget {
  const LiveTasksAppBarButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeProjectId = ref.watch(activeProjectProvider).valueOrNull?.id;
    final tasks = filterTasksForProject(ref.watch(activeTasksProvider), activeProjectId);
    final notifications = filterNotificationsForProject(ref.watch(serverNotificationsProvider), activeProjectId);
    final unreadCount = notifications.where((n) => !n.isRead).length;
    final running = tasks.where((t) => t.status == ActiveTaskStatus.running).toList();
    final failed = tasks.where((t) => t.status == ActiveTaskStatus.failed).toList();
    if (running.isEmpty && failed.isEmpty && unreadCount == 0) return const SizedBox.shrink();

    final isRunning = running.isNotEmpty;
    final avgPct = isRunning
        ? (running.fold<int>(0, (s, t) => s + t.progress.clamp(0, 100)) / running.length).round()
        : 0;
    final color = isRunning
        ? AppTheme.primary
        : failed.isNotEmpty
            ? AppTheme.error
            : AppTheme.success;

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: InkWell(
        key: const Key('tasks.appBarPill'),
        borderRadius: BorderRadius.circular(999),
        onTap: () => showActiveTasksSheet(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withValues(alpha: 0.4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isRunning)
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2, color: color),
                )
              else if (failed.isNotEmpty)
                Icon(Icons.error_outline_rounded, size: 14, color: color)
              else
                Icon(Icons.notifications_active_rounded, size: 14, color: color),
              const SizedBox(width: 6),
              Text(
                isRunning
                    ? (running.length == 1 ? '$avgPct%' : '${running.length} · $avgPct%')
                    : failed.isNotEmpty
                        ? '${failed.length} failed'
                        : '$unreadCount new',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showActiveTasksSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const ActiveTasksSheet(),
  );
}

Future<void> showNotificationPreferencesSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const NotificationPreferencesSheet(),
  );
}

class NotificationPreferencesSheet extends ConsumerStatefulWidget {
  const NotificationPreferencesSheet({super.key});

  @override
  ConsumerState<NotificationPreferencesSheet> createState() => _NotificationPreferencesSheetState();
}

class _NotificationPreferencesSheetState extends ConsumerState<NotificationPreferencesSheet> {
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, bool> _prefs = {
    'videoRenders': true,
    'calendarAndPosts': true,
    'trendsAndResearch': true,
    'leadsAndEngagement': true,
    'billingAndSecurity': true,
  };

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final res = await ref.read(socialApiProvider).getNotificationPreferences();
      if (!mounted) return;
      setState(() {
        _prefs = {
          'videoRenders': res['videoRenders'] != false,
          'calendarAndPosts': res['calendarAndPosts'] != false,
          'trendsAndResearch': res['trendsAndResearch'] != false,
          'leadsAndEngagement': res['leadsAndEngagement'] != false,
          'billingAndSecurity': true,
        };
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = errorText(e);
      });
    }
  }

  Future<void> _toggle(String key, bool value) async {
    final prev = Map<String, bool>.from(_prefs);
    setState(() {
      _prefs[key] = value;
      _saving = true;
      _error = null;
    });
    try {
      final updated = await ref.read(socialApiProvider).updateNotificationPreferences({key: value});
      if (!mounted) return;
      setState(() {
        _prefs = {
          'videoRenders': updated['videoRenders'] != false,
          'calendarAndPosts': updated['calendarAndPosts'] != false,
          'trendsAndResearch': updated['trendsAndResearch'] != false,
          'leadsAndEngagement': updated['leadsAndEngagement'] != false,
          'billingAndSecurity': true,
        };
        _saving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _prefs = prev;
        _saving = false;
        _error = errorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Notification Preferences', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ),
                if (_saving)
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Choose which alerts reach your phone. Billing and account security alerts stay enabled.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(fontSize: 12, color: AppTheme.error)),
            ],
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('2D Studio & Renders', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Video ready, quota exhausted, and render failures', style: TextStyle(fontSize: 12)),
                value: _prefs['videoRenders'] ?? true,
                onChanged: (v) => _toggle('videoRenders', v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Calendar, Autopilot & Posts', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Calendar ready, scheduled auto-posts, viral milestones', style: TextStyle(fontSize: 12)),
                value: _prefs['calendarAndPosts'] ?? true,
                onChanged: (v) => _toggle('calendarAndPosts', v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Trends, Library & Shared Content', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Trend reports, URL imports, and shared post analysis', style: TextStyle(fontSize: 12)),
                value: _prefs['trendsAndResearch'] ?? true,
                onChanged: (v) => _toggle('trendsAndResearch', v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Leads & Engagement', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Captured leads, qualified handoffs, and inbox alerts', style: TextStyle(fontSize: 12)),
                value: _prefs['leadsAndEngagement'] ?? true,
                onChanged: (v) => _toggle('leadsAndEngagement', v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Billing & Account Security', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Trial expiry, paused projects, and token reconnects', style: TextStyle(fontSize: 12)),
                value: true,
                onChanged: null,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class ActiveTasksSheet extends ConsumerStatefulWidget {
  const ActiveTasksSheet({super.key});

  @override
  ConsumerState<ActiveTasksSheet> createState() => _ActiveTasksSheetState();
}

class _ActiveTasksSheetState extends ConsumerState<ActiveTasksSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String _filter = 'all'; // all | failed | automation | studio | published
  final Set<String> _retryingNotifIds = {};
  final Set<String> _selectedNotifIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshNotificationsNow());
  }

  Future<void> _refreshNotificationsNow() async {
    if (!mounted) return;
    try {
      final session = ref.read(sessionProvider).valueOrNull;
      if (session == null) return;
      final project = ref.read(activeProjectProvider).valueOrNull;
      final res = await ref.read(apiClientProvider).get(
        '/api/v1/social-media/notifications',
        query: {'limit': '50', if (project != null) 'projectId': project.id},
      );
      final rawItems = res['items'];
      if (!mounted || rawItems is! List) return;
      final rawParsed = rawItems
          .whereType<Map>()
          .map((m) => ServerNotificationItem(
                id: (m['id'] ?? '').toString(),
                type: (m['type'] ?? 'system').toString(),
                title: (m['title'] ?? '').toString(),
                message: (m['message'] ?? '').toString(),
                isRead: m['isRead'] == true,
                createdAt: DateTime.tryParse((m['createdAt'] ?? '').toString()) ?? DateTime.now(),
                projectId: m['projectId']?.toString(),
                link: m['link']?.toString(),
              ))
          .toList();
      final parsed = filterNotificationsForProject(rawParsed, project?.id);
      if (parsed.isNotEmpty) {
        ref.read(serverNotificationsProvider.notifier).state = parsed;
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static String? _extractRetryAutomationId(String? link) {
    if (link == null || link.isEmpty) return null;
    final parsed = Uri.tryParse(link);
    final id = parsed?.queryParameters['retryAutomationId']?.trim();
    return (id != null && id.isNotEmpty) ? id : null;
  }

  static String? _extractCalendarId(String? link) {
    if (link == null || link.isEmpty) return null;
    final parsed = Uri.tryParse(link);
    final qCal = parsed?.queryParameters['calendarId']?.trim();
    if (qCal != null && qCal.isNotEmpty) return qCal;
    final segs = parsed?.pathSegments ?? const <String>[];
    if (segs.length >= 2 && segs[0] == 'planner' && segs[1].isNotEmpty) {
      return segs[1];
    }
    return null;
  }

  bool _matchesNotif(ServerNotificationItem n) {
    final t = n.type.toLowerCase();
    final filterMatch = switch (_filter) {
      'failed' =>
        t.contains('failed') || t.contains('skipped') || t.contains('error') || t.contains('quota_paused'),
      'automation' => t.contains('auto_') || t.contains('automation_') || t.contains('calendar'),
      'studio' => t.contains('video_') || t.contains('library'),
      'published' => t == 'auto_post_published' || t.contains('publish') || t == 'post_outlier',
      _ => true,
    };
    if (!filterMatch) return false;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return n.title.toLowerCase().contains(q) ||
        n.message.toLowerCase().contains(q) ||
        t.contains(q);
  }

  bool _matchesTask(ActiveTaskItem t) {
    final filterMatch = switch (_filter) {
      'failed' => t.status == ActiveTaskStatus.failed,
      'automation' => t.kind == 'calendar_swarm',
      'studio' => t.kind == 'video_export' || t.kind == 'carousel_render',
      'published' => t.status == ActiveTaskStatus.completed,
      _ => true,
    };
    if (!filterMatch) return false;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return t.title.toLowerCase().contains(q) ||
        t.stage.toLowerCase().contains(q) ||
        (t.errorMessage?.toLowerCase().contains(q) ?? false);
  }

  Future<void> _retryFailedNotification(ServerNotificationItem n, String automationId) async {
    if (_retryingNotifIds.contains(n.id)) return;
    setState(() => _retryingNotifIds.add(n.id));
    try {
      await ref.read(videoAgentApiProvider).retryCalendarAutomation(automationId);
      final calId = _extractCalendarId(n.link);
      if (calId != null) {
        ref.invalidate(videoAgentCalendarAutomationsProvider(calId));
        ref.invalidate(calendarDetailProvider(calId));
      }
      if (!n.id.startsWith('local_') && !n.isRead) {
        await ref.read(apiClientProvider).post(
          '/api/v1/social-media/notifications/read',
          body: {'ids': [n.id]},
        ).catchError((_) => <String, dynamic>{});
      }
      final current = ref.read(serverNotificationsProvider);
      ref.read(serverNotificationsProvider.notifier).state = [
        for (final item in current)
          if (item.id == n.id)
            ServerNotificationItem(
              id: item.id,
              type: item.type,
              title: item.title,
              message: item.message,
              isRead: true,
              createdAt: item.createdAt,
              projectId: item.projectId,
              link: item.link,
            )
          else
            item,
      ];
      if (mounted) {
        showSuccess(context, 'Retry started cleanly.');
      }
    } catch (e) {
      if (mounted) {
        showError(context, 'Could not retry: ${errorText(e)}');
      }
    } finally {
      if (mounted) {
        setState(() => _retryingNotifIds.remove(n.id));
      }
    }
  }

  static IconData _attentionIcon(String type) => switch (type) {
    'approval_required' => Icons.verified_rounded,
    'publishing_failed' => Icons.report_rounded,
    'overdue_task' => Icons.alarm_rounded,
    'unread_inbox' => Icons.mark_chat_unread_rounded,
    'reauth_needed' => Icons.link_off_rounded,
    _ => Icons.info_rounded,
  };

  Future<void> _clearNotificationsByIds(
    List<String> ids, {
    required List<ServerNotificationItem> allNotifications,
    String? activeProjectId,
  }) async {
    if (ids.isEmpty) return;
    final idSet = ids.toSet();
    final serverIds = ids.where((id) => !id.startsWith('local_')).toList();
    ref.read(serverNotificationsProvider.notifier).state = [
      for (final item in allNotifications)
        if (!idSet.contains(item.id)) item,
    ];
    if (mounted) {
      setState(() => _selectedNotifIds.removeAll(idSet));
    }
    if (serverIds.isNotEmpty) {
      try {
        await ref.read(apiClientProvider).post(
          '/api/v1/social-media/notifications/clear',
          body: {
            'ids': serverIds,
            if (activeProjectId != null && activeProjectId.isNotEmpty) 'projectId': activeProjectId,
          },
        );
      } catch (_) {}
    }
  }

  Future<void> _clearAllNotifications({
    required List<ServerNotificationItem> allNotifications,
    required List<ServerNotificationItem> projectNotifications,
    String? activeProjectId,
  }) async {
    if (projectNotifications.isEmpty) return;
    final projectNotifIds = projectNotifications.map((e) => e.id).toSet();
    ref.read(serverNotificationsProvider.notifier).state = [
      for (final item in allNotifications)
        if (!projectNotifIds.contains(item.id)) item,
    ];
    if (mounted) {
      setState(() => _selectedNotifIds.clear());
    }
    try {
      await ref.read(apiClientProvider).post(
        '/api/v1/social-media/notifications/clear',
        body: {
          'all': true,
          if (activeProjectId != null && activeProjectId.isNotEmpty) 'projectId': activeProjectId,
        },
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final activeProjectId = ref.watch(activeProjectProvider).valueOrNull?.id;
    final dashboardAsync = (activeProjectId != null && activeProjectId.isNotEmpty)
        ? ref.watch(projectDashboardProvider(activeProjectId))
        : null;
    final filteredAttention = (dashboardAsync?.valueOrNull?.attentionItems ?? const [])
        .where(
          (item) =>
              item.type != 'approval_required' &&
              item.type != 'overdue_task' &&
              item.type != 'unread_inbox' &&
              !item.type.toLowerCase().contains('approval') &&
              !item.type.toLowerCase().contains('overdue') &&
              !item.type.toLowerCase().contains('unread') &&
              !item.title.toLowerCase().contains('inquir'),
        )
        .toList();

    final allTasks = filterTasksForProject(ref.watch(activeTasksProvider), activeProjectId);
    final allNotifications = ref.watch(serverNotificationsProvider);
    final projectNotifications = filterNotificationsForProject(allNotifications, activeProjectId);
    final notifications = projectNotifications.where(_matchesNotif).toList();
    final tasks = allTasks.where(_matchesTask).toList();
    final hasUnread = projectNotifications.any((n) => !n.isRead);
    final hasReadNotifications = projectNotifications.any((n) => n.isRead);
    final hasFinished = allTasks.any((t) => t.status != ActiveTaskStatus.running);
    final isSelectingNotifs = _selectedNotifIds.isNotEmpty;
    final failedCount = projectNotifications.where((n) {
          final t = n.type.toLowerCase();
          return t.contains('failed') || t.contains('skipped') || t.contains('error') || t.contains('quota_paused');
        }).length +
        allTasks.where((t) => t.status == ActiveTaskStatus.failed).length;

    const filters = [
      ('all', 'All'),
      ('failed', 'Failed'),
      ('automation', 'Automation'),
      ('studio', 'Studio'),
      ('published', 'Published'),
    ];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Live Tasks & Progress',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Notification settings',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.tune_rounded, size: 20, color: AppTheme.textSecondary),
                      onPressed: () => showNotificationPreferencesSheet(context),
                    ),
                  ],
                ),
                if (hasUnread || hasReadNotifications || projectNotifications.isNotEmpty || hasFinished || isSelectingNotifs)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (isSelectingNotifs) ...[
                          Text(
                            '${_selectedNotifIds.length} selected',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          TextButton(
                            key: const Key('notifications.selectAllButton'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () {
                              setState(() {
                                if (_selectedNotifIds.length >= notifications.length) {
                                  _selectedNotifIds.clear();
                                } else {
                                  _selectedNotifIds.addAll(notifications.map((e) => e.id));
                                }
                              });
                            },
                            child: Text(_selectedNotifIds.length >= notifications.length ? 'Unselect' : 'Select all'),
                          ),
                          TextButton(
                            key: const Key('notifications.clearSelectedButton'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              foregroundColor: AppTheme.error,
                            ),
                            onPressed: () => _clearNotificationsByIds(
                              _selectedNotifIds.toList(),
                              allNotifications: allNotifications,
                              activeProjectId: activeProjectId,
                            ),
                            child: const Text('Clear', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => setState(() => _selectedNotifIds.clear()),
                            child: const Text('Cancel'),
                          ),
                        ] else ...[
                          if (hasUnread)
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () async {
                                try {
                                  await ref.read(apiClientProvider).post(
                                    '/api/v1/social-media/notifications/read',
                                    body: {
                                      'all': true,
                                      if (activeProjectId != null && activeProjectId.isNotEmpty) 'projectId': activeProjectId,
                                    },
                                  );
                                  ref.read(serverNotificationsProvider.notifier).state = [
                                    for (final n in allNotifications)
                                      ServerNotificationItem(
                                        id: n.id,
                                        type: n.type,
                                        title: n.title,
                                        message: n.message,
                                        isRead: true,
                                        createdAt: n.createdAt,
                                        projectId: n.projectId,
                                        link: n.link,
                                      ),
                                  ];
                                } catch (_) {}
                              },
                              child: const Text('Mark read'),
                            ),
                          if (projectNotifications.isNotEmpty)
                            TextButton(
                              key: const Key('notifications.clearAllButton'),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                foregroundColor: AppTheme.error,
                              ),
                              onPressed: () => _clearAllNotifications(
                                allNotifications: allNotifications,
                                projectNotifications: projectNotifications,
                                activeProjectId: activeProjectId,
                              ),
                              child: const Text('Clear All', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          if (hasFinished)
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => ref.read(activeTasksProvider.notifier).clearFinished(),
                              child: const Text('Clear tasks'),
                            ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('notifications.searchField'),
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Search notifications & tasks...',
                hintStyle: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                prefixIcon: Icon(Icons.search_rounded, size: 18, color: AppTheme.textMuted),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                      ),
                isDense: true,
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppTheme.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppTheme.border),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (key, label) in filters) ...[
                    ChoiceChip(
                      key: Key('notifications.filter.$key'),
                      label: Text(
                        key == 'failed' && failedCount > 0 ? '$label ($failedCount)' : label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _filter == key
                              ? Colors.white
                              : (key == 'failed' && failedCount > 0 ? AppTheme.error : AppTheme.textSecondary),
                        ),
                      ),
                      selected: _filter == key,
                      selectedColor: key == 'failed' ? AppTheme.error : AppTheme.primary,
                      backgroundColor: AppTheme.surfaceElevated,
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(
                        color: _filter == key
                            ? (key == 'failed' ? AppTheme.error : AppTheme.primary)
                            : AppTheme.border,
                      ),
                      onSelected: (_) => setState(() => _filter = key),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (tasks.isEmpty && notifications.isEmpty && filteredAttention.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  children: [
                    Icon(Icons.check_circle_outline_rounded, size: 36, color: AppTheme.textMuted),
                    const SizedBox(height: 8),
                    Text(
                      (_query.isNotEmpty || _filter != 'all')
                          ? 'No matching notifications or tasks.'
                          : 'All caught up — no background tasks running.',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                    ),
                  ],
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.6),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (filteredAttention.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          'Action required',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                        ),
                      ),
                      for (final item in filteredAttention)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.surfaceElevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: item.priority == 'high'
                                    ? AppTheme.error.withValues(alpha: 0.5)
                                    : AppTheme.warning.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _attentionIcon(item.type),
                                  size: 18,
                                  color: item.priority == 'high' ? AppTheme.error : AppTheme.warning,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(item.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                      if (item.description != null && item.description!.trim().isNotEmpty)
                                        Text(
                                          item.description!,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                        ),
                                    ],
                                  ),
                                ),
                                if (item.targetTab != null && activeProjectId != null)
                                  TextButton(
                                    onPressed: () {
                                      final router = GoRouter.maybeOf(context);
                                      Navigator.of(context).pop();
                                      navigateToAppRoute(context, '/projects/$activeProjectId/${item.targetTab}', router: router);
                                    },
                                    child: const Text('Resolve'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 6),
                    ],
                    if (tasks.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text('Live Tasks', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                      ),
                    ],
                    for (var i = 0; i < tasks.length; i++) ...[
                      () {
                    final t = tasks[i];
                    final statusColor = switch (t.status) {
                      ActiveTaskStatus.running => AppTheme.primary,
                      ActiveTaskStatus.completed => AppTheme.success,
                      ActiveTaskStatus.failed => AppTheme.error,
                    };
                    return Material(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          final hostCtx = Navigator.of(context, rootNavigator: true).context;
                          final pid = t.projectId ?? activeProjectId ?? '';
                          if (t.kind == 'carousel_render' &&
                              t.id.startsWith('carousel:') &&
                              !t.title.startsWith('Custom')) {
                            final sessionId = t.id.substring('carousel:'.length);
                            Navigator.of(context).pop();
                            if (hostCtx.mounted) {
                              showContentViewerSheet(
                                hostCtx,
                                target: ContentViewerTarget.carouselSession(
                                  projectId: pid,
                                  sessionId: sessionId,
                                  title: t.title,
                                ),
                              );
                            }
                            return;
                          }
                          if (t.kind == 'video_export' && t.id.startsWith('video:')) {
                            final jobId = t.id.substring('video:'.length);
                            Navigator.of(context).pop();
                            if (hostCtx.mounted) {
                              showContentViewerSheet(
                                hostCtx,
                                target: ContentViewerTarget.videoJob(
                                  projectId: pid,
                                  jobId: jobId,
                                ),
                              );
                            }
                            return;
                          }
                          if (t.route == null) return;
                          final router = GoRouter.maybeOf(context);
                          final carouselFolderId = t.kind == 'carousel_render' && t.id.startsWith('carousel:')
                              ? ref.read(carouselJobsProvider)[t.id.substring('carousel:'.length)]?.session.libraryFolderId
                              : null;
                          Navigator.of(context).pop();
                          if (t.route == '/library' && carouselFolderId != null) {
                            navigateToLibraryFolder(context, ref, folderId: carouselFolderId, router: router);
                          } else {
                            navigateToAppRoute(context, t.route!, router: router);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(t.icon, size: 18, color: statusColor),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      t.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                                    ),
                                  ),
                                  Text(
                                    t.status == ActiveTaskStatus.running
                                        ? '${t.progress.clamp(0, 100)}%'
                                        : t.status == ActiveTaskStatus.completed
                                            ? 'Done'
                                            : 'Failed',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: statusColor),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                t.status == ActiveTaskStatus.failed && t.errorMessage?.isNotEmpty == true
                                    ? errorText(t.errorMessage!)
                                    : t.stage,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: t.status == ActiveTaskStatus.failed ? AppTheme.error : AppTheme.textSecondary,
                                ),
                              ),
                              if (t.status == ActiveTaskStatus.running) ...[
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(99),
                                  child: LinearProgressIndicator(
                                    value: t.progress > 0 ? t.progress / 100.0 : null,
                                    minHeight: 4,
                                    backgroundColor: statusColor.withValues(alpha: 0.16),
                                    color: statusColor,
                                  ),
                                ),
                              ],
                              if (t.status == ActiveTaskStatus.failed) ...[
                                const SizedBox(height: 6),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton.icon(
                                    key: Key('tasks.retry.${t.id}'),
                                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                    onPressed: () async {
                                      if (t.kind == 'shared_content' && t.id.startsWith('shared:')) {
                                        final itemId = t.id.substring('shared:'.length);
                                        try {
                                          await ref.read(apiClientProvider).post(
                                            '/api/v1/social-media/shared-content/$itemId/retry',
                                            body: {
                                              if ((t.projectId ?? activeProjectId) != null)
                                                'projectId': t.projectId ?? activeProjectId,
                                            },
                                          );
                                          ref.read(activeTasksProvider.notifier).upsert(
                                                t.copyWith(
                                                  stage: 'Queued for retry…',
                                                  progress: 5,
                                                  status: ActiveTaskStatus.running,
                                                  errorMessage: '',
                                                  updatedAt: DateTime.now(),
                                                ),
                                                notify: false,
                                              );
                                        } catch (e) {
                                          if (context.mounted) showError(context, 'Could not retry: ${errorText(e)}');
                                        }
                                      } else {
                                        final router = GoRouter.maybeOf(context);
                                        Navigator.of(context).pop();
                                        navigateToAppRoute(context, t.route ?? '/planner/new', router: router);
                                      }
                                    },
                                    icon: const Icon(Icons.refresh_rounded, size: 15),
                                    label: const Text('Retry', style: TextStyle(fontSize: 12)),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                      }(),
                      const SizedBox(height: 8),
                    ],
                    if (notifications.isNotEmpty) ...[
                      if (tasks.isNotEmpty) const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text('Notifications', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                      ),
                      for (final n in notifications.take(30))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Dismissible(
                            key: ValueKey('notif_${n.id}'),
                            direction: DismissDirection.endToStart,
                            onDismissed: (_) {
                              ref.read(serverNotificationsProvider.notifier).state = [
                                for (final item in allNotifications)
                                  if (item.id != n.id) item,
                              ];
                              if (!n.id.startsWith('local_')) {
                                unawaited(
                                  ref.read(apiClientProvider).delete('/api/v1/social-media/notifications/${n.id}').catchError((_) => <String, dynamic>{}),
                                );
                              }
                            },
                            background: Container(
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 16),
                              decoration: BoxDecoration(
                                color: AppTheme.error.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Icon(Icons.delete_outline_rounded, color: AppTheme.error, size: 20),
                            ),
                            child: Material(
                              color: _selectedNotifIds.contains(n.id)
                                  ? AppTheme.primary.withValues(alpha: 0.14)
                                  : AppTheme.surfaceElevated,
                              borderRadius: BorderRadius.circular(14),
                              child: InkWell(
                                key: Key('notif.card.${n.id}'),
                                borderRadius: BorderRadius.circular(14),
                                onLongPress: () {
                                  setState(() {
                                    if (_selectedNotifIds.contains(n.id)) {
                                      _selectedNotifIds.remove(n.id);
                                    } else {
                                      _selectedNotifIds.add(n.id);
                                    }
                                  });
                                },
                                onTap: () {
                                  if (_selectedNotifIds.isNotEmpty) {
                                    setState(() {
                                      if (_selectedNotifIds.contains(n.id)) {
                                        _selectedNotifIds.remove(n.id);
                                      } else {
                                        _selectedNotifIds.add(n.id);
                                      }
                                    });
                                    return;
                                  }
                                  final link = n.link;
                                  if (link != null && link.startsWith('/')) {
                                    final router = GoRouter.maybeOf(context);
                                    Navigator.of(context).pop();
                                    navigateToAppRoute(context, link, router: router);
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: _selectedNotifIds.contains(n.id)
                                          ? AppTheme.primary
                                          : n.isRead
                                              ? AppTheme.border
                                              : (n.type.contains('failed') || n.type.contains('skipped')
                                                  ? AppTheme.error.withValues(alpha: 0.55)
                                                  : AppTheme.primary.withValues(alpha: 0.45)),
                                      width: _selectedNotifIds.contains(n.id) ? 1.8 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        _selectedNotifIds.contains(n.id)
                                            ? Icons.check_circle_rounded
                                            : (isSelectingNotifs ? Icons.radio_button_unchecked_rounded : n.icon),
                                        size: 18,
                                        color: _selectedNotifIds.contains(n.id)
                                            ? AppTheme.primary
                                            : (n.type.contains('failed') || n.type.contains('skipped'))
                                                ? AppTheme.error
                                                : n.type == 'auto_post_published'
                                                    ? AppTheme.success
                                                    : AppTheme.primary,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(n.title, style: TextStyle(fontWeight: n.isRead ? FontWeight.w600 : FontWeight.w800, fontSize: 13)),
                                            const SizedBox(height: 2),
                                            Text(n.message, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                                            if (_extractRetryAutomationId(n.link) != null) ...[
                                              const SizedBox(height: 6),
                                              Align(
                                                alignment: Alignment.centerRight,
                                                child: TextButton.icon(
                                                  key: Key('notif.retry.${n.id}'),
                                                  style: TextButton.styleFrom(
                                                    visualDensity: VisualDensity.compact,
                                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                    minimumSize: Size.zero,
                                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                    foregroundColor: AppTheme.error,
                                                  ),
                                                  onPressed: _retryingNotifIds.contains(n.id)
                                                      ? null
                                                      : () => _retryFailedNotification(n, _extractRetryAutomationId(n.link)!),
                                                  icon: _retryingNotifIds.contains(n.id)
                                                      ? const SizedBox(
                                                          width: 12,
                                                          height: 12,
                                                          child: CircularProgressIndicator(strokeWidth: 2),
                                                        )
                                                      : const Icon(Icons.refresh_rounded, size: 14),
                                                  label: Text(
                                                    _retryingNotifIds.contains(n.id) ? 'Retrying...' : 'Retry Now',
                                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

