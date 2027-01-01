import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/network/social_api_client.dart';
import 'package:social_studio_mobile/core/offline/outbox.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/core/util/json.dart';
import 'package:social_studio_mobile/data/models/project.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/auth/auth_provider.dart';
import 'package:social_studio_mobile/features/auth/auth_repository.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/library/vault_storage_service.dart';
import 'package:social_studio_mobile/features/projects/project_provider.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_job_status_card.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/video_job_actions.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('ActiveTasksNotifier and notification filters isolate projects strictly', () {
    final notifier = ActiveTasksNotifier();
    notifier.upsert(
      ActiveTaskItem(
        id: 'video:jobA',
        kind: 'video_export',
        projectId: 'proj_A',
        title: 'Alpha Render',
        stage: 'Rendering scenes',
        progress: 45,
        status: ActiveTaskStatus.running,
        updatedAt: DateTime.now(),
      ),
      notify: false,
    );
    notifier.upsert(
      ActiveTaskItem(
        id: 'shared:itemB',
        kind: 'shared_content',
        projectId: 'proj_B',
        title: 'Beta Shared Reel',
        stage: 'Analyzing',
        progress: 70,
        status: ActiveTaskStatus.running,
        updatedAt: DateTime.now(),
      ),
      notify: false,
    );

    final tasksForA = notifier.forProject('proj_A');
    expect(tasksForA.map((t) => t.id), ['video:jobA']);

    final tasksForB = notifier.forProject('proj_B');
    expect(tasksForB.map((t) => t.id), ['shared:itemB']);

    final notifications = [
      ServerNotificationItem(
        id: 'n_a',
        type: 'auto_post_published',
        projectId: 'proj_A',
        title: 'Alpha Posted',
        message: 'Live on IG',
        isRead: false,
        createdAt: DateTime.now(),
      ),
      ServerNotificationItem(
        id: 'n_untagged',
        type: 'auto_post_published',
        projectId: null,
        title: 'Legacy Noise',
        message: 'Should be excluded when project is active',
        isRead: false,
        createdAt: DateTime.now(),
      ),
      ServerNotificationItem(
        id: 'n_trial',
        type: 'trial_active',
        projectId: null,
        title: '3-Day Free Trial Active',
        message: 'Account billing',
        isRead: false,
        createdAt: DateTime.now(),
      ),
    ];

    final filteredB = filterNotificationsForProject(notifications, 'proj_B');
    expect(filteredB.map((n) => n.id), ['n_trial']);
  });

  testWidgets('LiveTasksAppBarButton & ActiveTasksSheet hide Project A tasks/notifications inside Project B',
      (tester) async {
    final activeProjState = StateProvider<Project?>((ref) => Project(id: 'proj_B', name: 'Beta'));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeProjectProvider.overrideWith((ref) => AsyncValue.data(ref.watch(activeProjState))),
          projectDashboardProvider.overrideWith((ref, projectId) async => ProjectDashboard.fromJson(const {})),
          serverNotificationsProvider.overrideWith((ref) => [
                ServerNotificationItem(
                  id: 'n_projA',
                  type: 'auto_post_published',
                  projectId: 'proj_A',
                  title: 'ALPHA_SECRET_POST',
                  message: 'Should never appear in Beta',
                  isRead: false,
                  createdAt: DateTime.now(),
                ),
                ServerNotificationItem(
                  id: 'n_projB',
                  type: 'auto_post_published',
                  projectId: 'proj_B',
                  title: 'BETA_VISIBLE_POST',
                  message: 'Visible in Beta',
                  isRead: false,
                  createdAt: DateTime.now(),
                ),
                ServerNotificationItem(
                  id: 'n_trial',
                  type: 'trial_active',
                  projectId: null,
                  title: '3-Day Free Trial Active',
                  message: 'Account notice',
                  isRead: false,
                  createdAt: DateTime.now(),
                ),
              ]),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            return MaterialApp(
              theme: AppTheme.darkTheme,
              home: Scaffold(
                appBar: AppBar(actions: const [LiveTasksAppBarButton()]),
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      ref.read(activeTasksProvider.notifier).upsert(
                            ActiveTaskItem(
                              id: 'shared:leak',
                              kind: 'shared_content',
                              projectId: 'proj_A',
                              title: 'ALPHA_RUNNING_TASK',
                              stage: 'Running in A',
                              progress: 55,
                              status: ActiveTaskStatus.running,
                              updatedAt: DateTime.now(),
                            ),
                            notify: false,
                          );
                    },
                    child: const Text('Seed Alpha Task'),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('Seed Alpha Task'));
    await tester.pump();

    // Since proj_B is active, pill must show notification count ("2 new"), NOT proj_A's running task "55%".
    expect(find.text('55%'), findsNothing);
    expect(find.text('2 new'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tasks.appBarPill')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('BETA_VISIBLE_POST'), findsOneWidget);
    expect(find.text('3-Day Free Trial Active'), findsOneWidget);
    expect(find.text('ALPHA_SECRET_POST'), findsNothing);
    expect(find.text('ALPHA_RUNNING_TASK'), findsNothing);
  });

  test('VaultStorageService keeps folders isolated strictly per userId + projectId', () async {
    final storage = VaultStorageService();
    await storage.saveFolders(
      [VaultFolder(id: 'f1', name: 'Alpha Clips')],
      userId: 'user_1',
      projectId: 'proj_A',
    );

    final foldersA = await storage.loadFolders(userId: 'user_1', projectId: 'proj_A');
    final foldersB = await storage.loadFolders(userId: 'user_1', projectId: 'proj_B');
    final foldersOtherUser = await storage.loadFolders(userId: 'user_2', projectId: 'proj_A');
    final foldersGlobal = await storage.loadFolders(userId: 'user_1', projectId: null);

    expect(foldersA.map((f) => f.name), ['Alpha Clips']);
    expect(foldersB, isEmpty);
    expect(foldersOtherUser, isEmpty);
    expect(foldersGlobal, isEmpty);
  });

  testWidgets('Cancelling a pending video opens confirmation bottom sheet before cancelling', (tester) async {
    var cancelApiCalls = 0;
    final pendingJob = VideoRenderJob(
      id: 'opt_render_pending_1',
      projectId: 'proj_A',
      provider: VideoAgentProvider.devin,
      prompt: 'Explain compounding creator systems in 30 seconds',
      status: 'QUEUED',
      progressPercent: 0,
      progressMessage: 'Pending (#1) — waiting for current video in this project...',
      queuedAt: DateTime.now(),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => RenderJobStatusCard(
                job: pendingJob,
                onCancel: () async {
                  final ok = await confirmAndCancelVideoJobOptimistically(context, ref, pendingJob);
                  if (ok) cancelApiCalls++;
                },
              ),
            ),
          ),
        ),
      ),
    );

    // Tap card twice rapidly -> opens StudioVideoActionsSheet cleanly
    await tester.tap(find.byKey(const Key('studio.renderCard.opt_render_pending_1')));
    await tester.tap(find.byKey(const Key('studio.renderCard.opt_render_pending_1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byKey(const Key('studioVideoActions.cancel')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Cancel Pending Video?'), findsOneWidget);
    expect(find.byKey(const Key('videoJob.keepBuildingBtn')), findsOneWidget);
    expect(find.byKey(const Key('videoJob.confirmCancelBtn')), findsOneWidget);

    // Dismissing via Keep Building does NOT cancel
    await tester.tap(find.byKey(const Key('videoJob.keepBuildingBtn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(cancelApiCalls, 0);

    // Opening card -> Cancel Render -> Yes, Cancel confirms & proceeds
    await tester.tap(find.byKey(const Key('studio.renderCard.opt_render_pending_1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('studioVideoActions.cancel')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('videoJob.confirmCancelBtn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(cancelApiCalls, 1);
  });

  test('VaultFoldersNotifier never pulls unscoped, isolates P1/P2 folders cleanly, and prevents duplicate Required Assets', () async {
    final fakeApi = _FakeLibraryIsolationApi();
    final activeProj = StateProvider<Project?>((ref) => null);
    final kv = InMemoryKeyValueStore();
    final session = Session(
      user: SessionUser(id: 'u_multi', name: 'Prince', email: 'prince@180workspace.com'),
      entitlement: Entitlement(
        isPaidPlan: true,
        enabledApps: const ['social-media'],
      ),
    );

    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        outboxStorageProvider.overrideWithValue(MemoryOutboxStorage()),
        socialApiProvider.overrideWithValue(fakeApi),
        sessionProvider.overrideWith(() => _StaticSessionController(session)),
        allProjectsProvider.overrideWith((ref) async => [
              Project(id: 'proj_1', name: 'Prince Gupta'),
              Project(id: 'proj_2', name: 'Dr.Abhishek'),
            ]),
        activeProjectProvider.overrideWith((ref) {
          final p = ref.watch(activeProj);
          return AsyncValue.data(p);
        }),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(vaultFoldersProvider, (_, _) {});
    addTearDown(sub.close);

    // 1. Before active project resolves (projectId == null): must NEVER hit /library/sync unscoped!
    await container.read(sessionProvider.future);
    final unresolved = await container.read(vaultFoldersProvider.future);
    expect(unresolved, isEmpty);
    expect(fakeApi.pullCalls, isEmpty);

    // 2. Select Project 1 -> loads Project 1 Required Assets + Shoot 12/29
    container.read(activeProj.notifier).state = Project(id: 'proj_1', name: 'Prince Gupta');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final foldersP1 = container.read(vaultFoldersProvider).valueOrNull ?? const <VaultFolder>[];
    expect(foldersP1.map((f) => f.id).toSet(), {'req_p1', 'shoot_p1'});
    expect(fakeApi.pullCalls, ['proj_1']);

    // Simulate user entered folder in Project 1
    container.read(activeFolderIdProvider.notifier).state = 'shoot_p1';

    // 3. Switch to newly created Project 2 -> activeFolderId resets, ONLY Project 2 Required Assets shows (never P1's!)
    container.read(activeProj.notifier).state = Project(id: 'proj_2', name: 'Dr.Abhishek');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final foldersP2 = container.read(vaultFoldersProvider).valueOrNull ?? const <VaultFolder>[];
    expect(container.read(activeFolderIdProvider), isNull);
    expect(foldersP2.map((f) => f.id).toList(), ['req_p2']);
    expect(foldersP2.where((f) => f.name == 'Required Assets').length, 1);
    expect(fakeApi.pushedFolderIds, isEmpty);
  });
}

class _StaticSessionController extends SessionController {
  _StaticSessionController(this._session);
  final Session _session;
  @override
  Future<Session?> build() async => _session;
}

class _FakeLibraryIsolationApi extends SocialApi {
  _FakeLibraryIsolationApi()
      : super(ApiClient(tokens: TokenStore(InMemoryKeyValueStore())));

  final List<String?> pullCalls = <String?>[];
  final List<String> pushedFolderIds = <String>[];

  @override
  Future<({List<Json> folders, List<Json> items, Json? storage})> pullStudioLibrary({
    String? projectId,
    String? since,
  }) async {
    pullCalls.add(projectId);
    if (projectId == 'proj_1') {
      return (
        folders: <Json>[
          {'id': 'req_p1', 'name': 'Required Assets', 'kind': 'required_assets', 'isProtected': true},
          {'id': 'shoot_p1', 'name': 'Shoot · 12/29', 'isProtected': false},
        ],
        items: <Json>[],
        storage: null,
      );
    }
    if (projectId == 'proj_2') {
      return (
        folders: <Json>[
          {'id': 'req_p2', 'name': 'Required Assets', 'kind': 'required_assets', 'isProtected': true},
        ],
        items: <Json>[],
        storage: null,
      );
    }
    throw StateError('pullStudioLibrary called unscoped!');
  }

  @override
  Future<MutationOutcome> pushStudioLibrary(Json body) async {
    final folders = (body['folders'] as List?) ?? const [];
    for (final f in folders.whereType<Map>()) {
      pushedFolderIds.add(f['id'].toString());
    }
    return MutationOutcome.applied({'success': true});
  }
}
