import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../data/models/content_calendar.dart';
import '../automation/content_automation_screen.dart';
import '../common/feature_lock_view.dart';
import '../dashboard/recent_activity_screen.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../inbox/conversation_screen.dart';
import '../workspace/engagement_tab.dart';
import '../info/more_info_screen.dart';
import '../library/library_screen.dart';
import '../planner/calendar_detail_screen.dart';
import '../planner/calendar_generator_screen.dart';
import '../posts/post_composer_screen.dart';
import '../posts/post_detail_screen.dart';
import '../projects/create_project_screen.dart';
import '../projects/projects_list_screen.dart';
import '../studio/camera_screen.dart';
import '../studio/studio_drafts_service.dart';
import '../studio/studio_feature_flags.dart';
import '../studio/studio_screen.dart';
import '../studio/studio_session_screen.dart';
import '../workspace/leads_screen.dart';
import '../workspace/oauth_callback_screen.dart';
import '../workspace/project_workspace_screen.dart';
import '../planner/detailed_script_screen.dart';
import '../planner/planner_providers.dart';
import '../projects/project_provider.dart';
import '../trend_lab/trend_report_screen.dart';
import '../trend_lab/trend_script_screen.dart';
import '../trend_lab/content_check_screens.dart';
import '../trend_lab/more_create_screen.dart';

String? _q(GoRouterState s, String k) {
  final v = s.uri.queryParameters[k];
  return v == null || v.isEmpty ? null : v;
}

Json _extra(GoRouterState s) => s.extra is Map ? (s.extra as Map).cast<String, dynamic>() : {};

/// Bottom-nav branches after Home, in [AppShell] order: Engage, Library, Studio.
List<StatefulShellBranch> shellBranches() => [
      StatefulShellBranch(routes: [
        GoRoute(
          path: '/engagement',
          builder: (_, _) => const EngagementNavScreen(),
        ),
      ]),
      StatefulShellBranch(routes: [GoRoute(path: '/library', builder: (_, _) => LibraryScreen())]),
      StatefulShellBranch(routes: [GoRoute(path: '/studio', builder: (_, _) => StudioScreen())]),
    ];

/// Top-level Engagement tab screen wrapping [EngagementTab] for the active project.
class EngagementNavScreen extends ConsumerWidget {
  const EngagementNavScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeProject = ref.watch(activeProjectProvider);
    final project = activeProject.valueOrNull;
    return Scaffold(
      appBar: workspaceAppBar(context, ref),
      body: project != null
          ? EngagementTab(project: project)
          : activeProject.isLoading
              ? const Center(child: LoadingView())
              : EmptyView(
                  icon: Icons.bolt_rounded,
                  title: 'No active project',
                  message: 'Create or select a project to configure Auto-DM, comment automations, and leads.',
                  actionLabel: 'Projects',
                  onAction: () => context.push('/projects'),
                ),
    );
  }
}

/// Full-screen routes outside the bottom navigation.
List<RouteBase> extraRoutes() => [
      GoRoute(path: '/billing', builder: (_, _) => const FeatureLockView()),
      GoRoute(
        path: '/inbox',
        redirect: (_, s) {
          final id = s.uri.queryParameters['conversationId'];
          if (id != null && id.isNotEmpty) return '/inbox/${Uri.encodeComponent(id)}';
          if (s.uri.queryParameters['tab'] == 'leads') return '/leads';
          return '/engagement';
        },
      ),
      GoRoute(
        path: '/review/:id',
        redirect: (_, s) => '/posts/${s.pathParameters['id'] ?? ''}',
      ),
      GoRoute(path: '/more-info', builder: (_, s) => MoreInfoScreen(initialTopicId: _q(s, 'topic'))),
      // Trend Lab: the project comes from ?projectId= (deep links) or the active project.
      GoRoute(
        path: '/trend-lab/create-more',
        builder: (_, s) => Consumer(builder: (_, ref, _) {
          final projectId = _q(s, 'projectId') ?? ref.watch(activeProjectProvider).valueOrNull?.id;
          return projectId == null ? const Scaffold(body: LoadingView()) : MoreCreateScreen(projectId: projectId);
        }),
      ),
      GoRoute(
        path: '/trend-lab/check',
        builder: (_, s) => Consumer(builder: (_, ref, _) {
          final projectId = _q(s, 'projectId') ?? ref.watch(activeProjectProvider).valueOrNull?.id;
          return projectId == null ? const Scaffold(body: LoadingView()) : ContentCheckScreen(projectId: projectId);
        }),
      ),
      GoRoute(
        path: '/trend-lab/check/:tool',
        builder: (_, s) => Consumer(builder: (_, ref, _) {
          final projectId = _q(s, 'projectId') ?? ref.watch(activeProjectProvider).valueOrNull?.id;
          return projectId == null ? const Scaffold(body: LoadingView()) : CheckToolScreen(projectId: projectId, tool: s.pathParameters['tool']!);
        }),
      ),
      GoRoute(
        path: '/trend-lab/report/:id',
        redirect: (_, s) => '/trend-lab/reports/${s.pathParameters['id'] ?? ''}',
      ),
      GoRoute(
        path: '/trend-lab/reports/:id',
        builder: (_, s) => Consumer(builder: (_, ref, _) {
          final projectId = _q(s, 'projectId') ?? ref.watch(activeProjectProvider).valueOrNull?.id;
          return projectId == null ? const Scaffold(body: LoadingView()) : TrendReportScreen(projectId: projectId, reportId: s.pathParameters['id']!);
        }),
      ),
      GoRoute(
        path: '/trend-lab/scripts/:pieceId',
        builder: (_, s) => Consumer(builder: (_, ref, _) {
          final projectId = _q(s, 'projectId') ?? ref.watch(activeProjectProvider).valueOrNull?.id;
          return projectId == null ? const Scaffold(body: LoadingView()) : TrendScriptScreen(projectId: projectId, pieceId: s.pathParameters['pieceId']!);
        }),
      ),
      GoRoute(path: '/projects', builder: (_, _) => ProjectsListScreen()),
      GoRoute(
        path: '/activity',
        builder: (_, s) => RecentActivityScreen(projectId: _q(s, 'projectId')),
      ),
      GoRoute(path: '/projects/new', builder: (_, _) => CreateProjectScreen()),
      GoRoute(
        path: '/leads',
        builder: (_, s) => LeadsScreen(projectId: _q(s, 'projectId')),
      ),
      GoRoute(
        path: '/projects/:id/leads',
        builder: (_, s) => LeadsScreen(projectId: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/projects/:id/auto-publish',
        builder: (_, s) => ContentAutomationScreen(projectId: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/projects/:id/:tab',
        redirect: (_, s) => switch (s.pathParameters['tab']) {
          'media' => '/library',
          'calendar' => '/home',
          _ => null,
        },
        builder: (_, s) => ProjectWorkspaceScreen(
          projectId: s.pathParameters['id']!,
          tab: s.pathParameters['tab']!,
          query: s.uri.queryParameters,
        ),
      ),
      GoRoute(
        path: '/posts/new',
        builder: (_, s) => PostComposerScreen(
          projectId: _q(s, 'projectId'),
          date: DateTime.tryParse(_q(s, 'date') ?? ''),
          calendarId: _q(s, 'calendarId'),
          pieceId: _q(s, 'pieceId'),
          prefill: _extra(s),
        ),
      ),
      GoRoute(path: '/posts/:id', builder: (_, s) => PostDetailScreen(postId: s.pathParameters['id']!)),
      GoRoute(path: '/posts/:id/edit', builder: (_, s) => PostComposerScreen(postId: s.pathParameters['id']!)),
      GoRoute(path: '/planner', redirect: (_, _) => '/home'),
      GoRoute(
        path: '/planner/new',
        builder: (_, s) {
          final x = s.extra;
          if (x is ContentCalendar) {
            return CalendarGeneratorScreen(extendFrom: x);
          }
          if (x is Map) {
            return CalendarGeneratorScreen(
              extendFrom: x['extendFrom'] is ContentCalendar ? x['extendFrom'] as ContentCalendar : null,
              replaceFrom: x['replaceFrom'] is ContentCalendar ? x['replaceFrom'] as ContentCalendar : null,
            );
          }
          return const CalendarGeneratorScreen();
        },
      ),
      GoRoute(
        path: '/planner/script',
        builder: (_, s) {
          final x = _extra(s);
          final pieceExtra = x['piece'] is CalendarPiece ? x['piece'] as CalendarPiece : null;
          final calendarExtra = x['calendar'] is ContentCalendar ? x['calendar'] as ContentCalendar : null;
          final calendarId = _q(s, 'calendarId') ?? calendarExtra?.id;
          final pieceId = _q(s, 'pieceId') ?? pieceExtra?.id;

          if (pieceExtra != null) {
            return DetailedScriptScreen(piece: pieceExtra, calendar: calendarExtra);
          }
          if (calendarId != null && pieceId != null) {
            return Consumer(
              builder: (context, ref, _) {
                final calAsync = ref.watch(calendarDetailProvider(calendarId));
                return calAsync.when(
                  data: (cal) {
                    final p = cal.pieces.where((item) => item.id == pieceId).firstOrNull;
                    if (p == null) {
                      return Scaffold(
                        appBar: AppBar(title: const Text('Detailed script')),
                        body: const EmptyView(
                          icon: Icons.description_outlined,
                          title: 'Script piece not found',
                          message: 'This piece could not be found in the calendar.',
                        ),
                      );
                    }
                    return DetailedScriptScreen(piece: p, calendar: cal);
                  },
                  loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
                  error: (e, _) => Scaffold(
                    appBar: AppBar(title: const Text('Detailed script')),
                    body: ErrorView(error: e, onRetry: () => ref.invalidate(calendarDetailProvider(calendarId))),
                  ),
                );
              },
            );
          }
          return const Scaffold(body: Center(child: Text('Script piece not found')));
        },
      ),
      GoRoute(
        path: '/planner/:id',
        builder: (_, s) => CalendarDetailScreen(
          calendarId: s.pathParameters['id']!,
          initialPieceId: _q(s, 'pieceId'),
        ),
      ),
      GoRoute(path: '/inbox/:id', builder: (_, s) => ConversationScreen(conversationId: s.pathParameters['id']!)),
      GoRoute(
        path: '/camera',
        builder: (_, s) {
          final x = _extra(s);
          return CameraScreen(
            hook: _q(s, 'hook') ?? jStr(x['hook']),
            script: _q(s, 'script') ?? jStr(x['script']),
            projectId: _q(s, 'projectId') ?? jStr(x['projectId']),
            postId: _q(s, 'postId'),
            pieceId: _q(s, 'pieceId') ?? jStr(x['pieceId']),
            folderId: _q(s, 'folderId') ?? jStr(x['folderId']),
            folderName: _q(s, 'folderName') ?? jStr(x['folderName']),
            speed: double.tryParse(_q(s, 'speed') ?? '') ?? (x['speed'] as num?)?.toDouble() ?? 1.2,
            fontSize: double.tryParse(_q(s, 'fontSize') ?? '') ?? (x['fontSize'] as num?)?.toDouble() ?? 22.0,
          );
        },
      ),
      GoRoute(
        path: '/studio/session',
        builder: (_, s) {
          if (!StudioFeatureFlags.timelineEditor) {
            return const TimelineEditorComingSoonScreen();
          }
          final x = _extra(s);
          return studioSupported
              ? StudioSessionScreen(
                  sourcePath: jStr(x['sourcePath']),
                  sourcePaths: jStrList(x['sourcePaths']),
                  postId: _q(s, 'postId') ?? jStr(x['postId']),
                  projectId: _q(s, 'projectId') ?? jStr(x['projectId']),
                  pieceId: _q(s, 'pieceId') ?? jStr(x['pieceId']),
                  hook: jStr(x['hook']),
                  script: jStr(x['script']),
                  folderId: _q(s, 'folderId') ?? jStr(x['folderId']),
                  folderName: _q(s, 'folderName') ?? jStr(x['folderName']),
                  draftId: _q(s, 'draftId') ?? jStr(x['draftId']),
                  draft: x['draft'] is StudioDraft ? x['draft'] as StudioDraft : null,
                  autoPickGallery: x['autoPickGallery'] == true || _q(s, 'autoPick') == '1',
                )
              : StudioScreen();
        },
      ),
      GoRoute(path: '/oauth-callback', builder: (_, s) => OAuthCallbackScreen(query: s.uri.queryParameters)),
      GoRoute(path: '/oauth/callback', builder: (_, s) => OAuthCallbackScreen(query: s.uri.queryParameters)),
      GoRoute(path: '/callback', builder: (_, s) => OAuthCallbackScreen(query: s.uri.queryParameters)),
    ];
