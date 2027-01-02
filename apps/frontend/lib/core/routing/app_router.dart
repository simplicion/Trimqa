import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/auth_provider.dart';
import '../../features/auth/forgot_password_screen.dart';
import '../../features/auth/login_screen.dart';
import '../../features/auth/onboarding_screen.dart';
import '../../features/auth/setup_password_screen.dart';
import '../../features/auth/signup_screen.dart';
import '../../features/common/feature_lock_view.dart';
import '../../features/dashboard/studio_dashboard_screen.dart';
import '../../features/share/shared_showcase_screen.dart';
import '../../features/shell/app_shell.dart';
import '../../features/shell/extra_routes.dart';
import '../../features/video_agent/providers/video_agent_providers.dart';
import '../../features/video_agent/widgets/video_render_player_screen.dart';
import '../widgets/common.dart';

final _rootKey = GlobalKey<NavigatorState>();

/// Holds a deep-link or push notification destination captured while logged out or onboarding,
/// so the user lands directly on that screen once authentication/onboarding completes.
final pendingDeepLinkProvider = StateProvider<String?>((ref) => null);

/// Bridges the Riverpod session into go_router's refresh mechanism.
class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) {
    ref.listen(sessionProvider, (_, _) => notifyListeners());
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final listenable = _SessionListenable(ref);
  ref.onDispose(listenable.dispose);

  return GoRouter(
    navigatorKey: _rootKey,
    initialLocation: '/splash',
    refreshListenable: listenable,
    redirect: (context, state) {
      final uri = state.uri;
      // Handle custom scheme deep links (e.g. workspace180://oauth/callback?...)
      if (uri.scheme == 'workspace180' || uri.scheme == 'one80' || uri.scheme == '180social') {
        final path = [if (uri.host.isNotEmpty) uri.host, ...uri.pathSegments].join('/');
        final query = uri.hasQuery ? '?${uri.query}' : '';
        if (path.startsWith('oauth/callback') || path.startsWith('oauth-callback') || path.startsWith('callback')) {
          return '/oauth-callback$query';
        }
        return '/$path$query';
      }

      final loc = state.matchedLocation;
      if (loc.startsWith('/s/')) {
        final code = state.pathParameters['code'] ?? loc.substring(3);
        return '/watch/$code';
      }
      if (loc.startsWith('/watch/')) {
        return null; // Public / guest-accessible showcase player for shared viral links
      }
      if (loc == '/oauth-callback' || loc.startsWith('/oauth-callback') || loc.startsWith('/oauth/callback') || loc.startsWith('/callback')) {
        return null; // OAuth callback processing
      }
      const unauthAllowed = {'/login', '/signup', '/forgot-password'};
      final session = ref.read(sessionProvider);
      if (!session.hasValue) return loc == '/splash' ? null : '/splash';
      final s = session.value;
      if (s == null) return unauthAllowed.contains(loc) ? null : '/login';
      if (s.needsPasswordSetup) return loc == '/setup-password' ? null : '/setup-password';
      if (s.needsOnboarding) return loc == '/onboarding' ? null : '/onboarding';
      if (!s.entitlement.hasSocial) return loc == '/locked' ? null : '/locked';
      if (unauthAllowed.contains(loc) ||
          loc == '/setup-password' ||
          loc == '/onboarding' ||
          loc == '/splash' ||
          loc == '/locked') {
        return '/home';
      }
      return null;
    },
    onException: (context, state, router) {
      final uri = state.uri;
      final raw = uri.toString();
      final query = uri.hasQuery
          ? '?${uri.query}'
          : (uri.fragment.contains('?') ? '?${uri.fragment.substring(uri.fragment.indexOf('?') + 1)}' : '');
      final isOAuth = raw.contains('oauth') ||
          raw.contains('status=') ||
          raw.contains('accountId=') ||
          raw.contains('code=') ||
          raw.contains('error=');
      if (isOAuth) {
        router.go('/oauth-callback$query');
        return;
      }
      router.go('/home');
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/signup', builder: (_, _) => const SignupFlowScreen()),
      GoRoute(path: '/forgot-password', builder: (_, _) => const ForgotPasswordScreen()),
      GoRoute(path: '/setup-password', builder: (_, _) => const SetupPasswordScreen()),
      GoRoute(path: '/onboarding', builder: (_, _) => const OnboardingScreen()),
      GoRoute(path: '/locked', builder: (_, _) => FeatureLockView()),
      GoRoute(
        path: '/watch/:code',
        builder: (_, state) => SharedShowcaseViewerScreen(code: state.pathParameters['code'] ?? ''),
      ),
      GoRoute(
        path: '/s/:code',
        redirect: (_, state) => '/watch/${state.pathParameters['code'] ?? ''}',
      ),
      GoRoute(
        path: '/video-agent/:jobId',
        builder: (_, state) => _VideoAgentJobLoader(jobId: state.pathParameters['jobId'] ?? ''),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/home', builder: (_, _) => StudioDashboardScreen())]),
          ...shellBranches(),
        ],
      ),
      ...extraRoutes(),
    ],
  );
});

class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    return Scaffold(
      body: session.hasError
          ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              ErrorView(error: session.error!, onRetry: () => ref.read(sessionProvider.notifier).retryRestore()),
              TextButton(onPressed: () => ref.read(sessionProvider.notifier).logout(), child: Text('Sign out')),
            ])
          : LoadingView(label: 'Initializing Trimqa...'),
    );
  }
}

class _VideoAgentJobLoader extends ConsumerWidget {
  const _VideoAgentJobLoader({required this.jobId});
  final String jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder(
      future: ref.read(videoAgentApiProvider).getJob(jobId),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(body: LoadingView(label: 'Opening your AI video...'));
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return Scaffold(
            appBar: AppBar(title: const Text('AI Video')),
            body: Center(
              child: Text('Could not load render job: ${snapshot.error ?? "Not found"}'),
            ),
          );
        }
        return VideoRenderPlayerScreen(job: snapshot.data!);
      },
    );
  }
}
