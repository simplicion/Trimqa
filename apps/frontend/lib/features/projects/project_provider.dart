import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers.dart';
import '../../core/util/json.dart';
import '../../data/models/brand_voice.dart';
import '../../data/models/project.dart';

/// Base number of projects included in the ₹1,499/mo Pro Plan (Starter & Creator include 1 project).
/// Extra projects can be added at ₹650/month per project (+35 AI videos/slot).
const int kMaxProjectsPerUser = 2;
const int kExtraProjectPriceInr = 650;

/// Filter of the projects list screen (search + status chip).
class ProjectFilter {
  ProjectFilter({this.search = '', this.status});
  final String search;
  final String? status;

  @override
  bool operator ==(Object other) => other is ProjectFilter && other.search == search && other.status == status;

  @override
  int get hashCode => Object.hash(search, status);
}

final projectListProvider = FutureProvider.autoDispose.family<List<Project>, ProjectFilter>((ref, f) {
  return ref.watch(socialApiProvider).listProjects(search: f.search, status: f.status);
});

/// All projects, for the persistent switcher.
final allProjectsProvider = FutureProvider<List<Project>>((ref) {
  ref.watch(currentUserIdProvider); // reload per user
  return ref.watch(socialApiProvider).listProjects(limit: 100);
});

/// The selected project id, remembered per user (not sensitive, so SharedPreferences).
final activeProjectIdProvider = NotifierProvider<ActiveProjectController, String?>(ActiveProjectController.new);

class ActiveProjectController extends Notifier<String?> {
  String _key(String? uid) => 'activeProject.${uid ?? 'anon'}';

  @override
  String? build() {
    final uid = ref.watch(currentUserIdProvider);
    _load(uid);
    return null;
  }

  Future<void> _load(String? uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_key(uid));
      if (saved != null && state == null) state = saved;
    } catch (_) {}
  }

  Future<void> select(String? projectId) async {
    state = projectId;
    try {
      final prefs = await SharedPreferences.getInstance();
      final k = _key(ref.read(currentUserIdProvider));
      if (projectId == null) {
        await prefs.remove(k);
      } else {
        await prefs.setString(k, projectId);
      }
    } catch (_) {}
  }
}

/// The active project, falling back to the first project when nothing (valid) is selected.
final activeProjectProvider = Provider<AsyncValue<Project?>>((ref) {
  final list = ref.watch(allProjectsProvider);
  final id = ref.watch(activeProjectIdProvider);
  return list.whenData((projects) {
    if (projects.isEmpty) return null;
    return projects.where((p) => p.id == id).firstOrNull ?? projects.first;
  });
});

final projectDetailProvider = FutureProvider.autoDispose.family<ProjectDetail, String>((ref, id) {
  return ref.watch(socialApiProvider).getProject(id);
});

final projectDashboardProvider = FutureProvider.autoDispose.family<ProjectDashboard, String>((ref, id) {
  final range = ref.watch(dashboardAnalyticsRangeProvider(id));
  return ref.watch(socialApiProvider).projectDashboard(id, range: range);
});

final projectActivityProvider = FutureProvider.autoDispose.family<List<ActivityItem>, String>((ref, id) {
  return ref.watch(socialApiProvider).projectActivity(id, limit: 10);
});

final brandVoiceProvider = FutureProvider.autoDispose.family<BrandVoice, String>((ref, projectId) {
  return ref.watch(socialApiProvider).getBrandVoice(projectId);
});

final projectLiveMetricsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, id) {
  return ref.watch(socialApiProvider).getLivePlatformMetrics(id);
});

final dashboardAnalyticsRangeProvider = StateProvider.family<String, String>(
  (ref, projectId) => 'current_month',
);

final projectPlatformSummariesProvider = FutureProvider.autoDispose.family<List<Json>, String>((ref, id) {
  final range = ref.watch(dashboardAnalyticsRangeProvider(id));
  return ref.watch(socialApiProvider).projectPlatformSummaries(id, range: range);
});

final projectPlatformSummariesRangeProvider = FutureProvider.autoDispose
    .family<List<Json>, ({String projectId, String range})>((ref, key) {
  return ref.watch(socialApiProvider).projectPlatformSummaries(key.projectId, range: key.range);
});

/// Invalidates everything derived from a project after a mutation.
extension WidgetRefInvalidate on WidgetRef {
  void refreshProjectData(String projectId) {
    invalidate(projectDetailProvider(projectId));
    invalidate(projectDashboardProvider(projectId));
    invalidate(projectActivityProvider(projectId));
    invalidate(projectLiveMetricsProvider(projectId));
    invalidate(projectPlatformSummariesProvider(projectId));
    invalidate(allProjectsProvider);
  }
}

/// Reactive unread social inbox inquiries count for the active project.
final unreadInboxCountProvider = Provider<int>((ref) {
  final project = ref.watch(activeProjectProvider).valueOrNull;
  if (project == null) return 0;
  final dashboard = ref.watch(projectDashboardProvider(project.id)).valueOrNull;
  return dashboard?.metric('unreadInboxCount') ?? 0;
});

/// Total number of high/medium attention items requiring action for the active project.
final actionRequiredCountProvider = Provider<int>((ref) {
  final project = ref.watch(activeProjectProvider).valueOrNull;
  if (project == null) return 0;
  final dashboard = ref.watch(projectDashboardProvider(project.id)).valueOrNull;
  return dashboard?.attentionItems.length ?? 0;
});

/// Active AI-managed milestones (max 3) for a project.
final projectMilestonesProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, projectId) async {
  try {
    return await ref.watch(socialApiProvider).listMilestones(projectId);
  } catch (_) {
    return const [];
  }
});

/// Unified Master Calendar for a project (single timeline + campaign breakdown).
final masterCalendarProvider = FutureProvider.autoDispose.family<Json, String>((ref, projectId) async {
  return ref.watch(socialApiProvider).getMasterCalendar(projectId);
});

/// Captured social leads for a project (used by Home Leads card and LeadsScreen).
final projectLeadsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, projectId) async {
  try {
    return await ref.watch(socialApiProvider).listLeads(projectId: projectId);
  } catch (_) {
    return const [];
  }
});
