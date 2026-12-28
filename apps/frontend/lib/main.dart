import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/media/asset_cache.dart';
import 'core/native_engine/media_engine_service.dart';
import 'core/providers.dart';
import 'core/routing/app_router.dart';
import 'core/services/active_tasks_service.dart';
import 'core/services/install_referrer_service.dart';
import 'core/services/push_notifications.dart';
import 'core/share/share_intake_service.dart';
import 'core/widgets/common.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'features/auth/auth_provider.dart';
import 'features/projects/project_provider.dart';
import 'features/shared_content/shared_content_popup.dart';
import 'features/shared_content/shared_content_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Shared cache of online media (stock B-roll, music, SFX): indexed once so the editor can use it synchronously.
  unawaited(AssetCache.instance.init());
  if (!kIsWeb && Platform.isAndroid) AssetCache.instance.videoFinalizer = MediaEngineService.makeSeekable;

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('[Trimqa] Flutter error: ${details.exception}');
  };
  ErrorWidget.builder = (details) {
    return Material(
      color: AppTheme.background,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.refresh_rounded, color: AppTheme.warning, size: 34),
                const SizedBox(height: 12),
                Text(
                  'Could not render this view',
                  style: TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  'Go back or switch tabs to continue.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[Trimqa] Uncaught async error: $error\n$stack');
    return true;
  };

  runApp(ProviderScope(child: SocialStudioApp()));
}

class SocialStudioApp extends ConsumerStatefulWidget {
  const SocialStudioApp({super.key});

  @override
  ConsumerState<SocialStudioApp> createState() => _SocialStudioAppState();
}

class _SocialStudioAppState extends ConsumerState<SocialStudioApp> with WidgetsBindingObserver {
  void _navigateOrDefer(String location) {
    final session = ref.read(sessionProvider).valueOrNull;
    final isPublicWatch = location.startsWith('/watch/') || location.startsWith('/s/');
    final isOAuth = location.startsWith('/oauth') || location.startsWith('/callback');
    final isAuthUnlocked = session != null && !session.needsPasswordSetup && !session.needsOnboarding && session.entitlement.hasSocial;
    if (!isPublicWatch && !isOAuth && !isAuthUnlocked) {
      ref.read(pendingDeepLinkProvider.notifier).state = location;
      return;
    }
    final router = ref.read(routerProvider);
    if (location.startsWith('/oauth') || location.startsWith('/home') || location.startsWith('/login')) {
      router.go(location);
    } else {
      router.push(location);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(deepLinksProvider).start(_navigateOrDefer);
      // Push: gated on Firebase config; a tapped notification opens the destination screen.
      unawaited(ref.read(pushServiceProvider.notifier).init(navigate: _navigateOrDefer).then((_) {
        if (ref.read(sessionProvider).valueOrNull != null) unawaited(ref.read(pushServiceProvider.notifier).enable());
      }));
      // Deferred Play Store install attribution (`trimqa_share=<code>`): opens shared video immediately on first install.
      unawaited(InstallReferrerService.consumePendingRoute().then((route) {
        if (route != null && mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _navigateOrDefer(route);
          });
        }
      }));
      // OS Share Sheet intake (LinkedIn, Instagram, YouTube, Facebook -> instant popup + Shared Content).
      unawaited(ref.read(shareIntakeProvider).start(
        onShareStarted: (shareSession) {
          final navCtx = ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
          if (navCtx != null && navCtx.mounted) {
            unawaited(showInstantSharedContentPopup(navCtx, shareSession));
          }
        },
        onIngested: (projectId, _) {
          ref.invalidate(sharedContentListProvider(projectId));
        },
      ));
    });
    // After each sign-in/onboarding, register FCM, flush shared intakes, and replay any pending deep link.
    ref.listenManual(sessionProvider, (prev, next) {
      final s = next.valueOrNull;
      if (prev?.valueOrNull == null && s != null) {
        unawaited(ref.read(pushServiceProvider.notifier).enable());
        unawaited(ref.read(shareIntakeProvider).flushPending());
      }
      if (s != null && !s.needsPasswordSetup && !s.needsOnboarding && s.entitlement.hasSocial) {
        final pending = ref.read(pendingDeepLinkProvider);
        if (pending != null && pending.isNotEmpty) {
          ref.read(pendingDeepLinkProvider.notifier).state = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) ref.read(routerProvider).push(pending);
          });
        }
      }
    });
    ref.listenManual(activeProjectProvider, (prev, next) {
      if (prev?.valueOrNull == null && next.valueOrNull != null) {
        unawaited(ref.read(shareIntakeProvider).flushPending());
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isForeground = state == AppLifecycleState.resumed;
    ref.read(apiClientProvider).setAppForeground(isForeground);
    if (isForeground) {
      // Immediately clear stale offline banner if OS Wi-Fi/Cellular is active, refresh live state,
      // and flush any pending writes seamlessly.
      unawaited(ref.read(outboxProvider).onAppResumed());
      unawaited(ref.read(sessionProvider.notifier).refreshEntitlement());
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    AppTheme.currentThemeMode = themeMode;

    return MaterialApp.router(
      title: 'Trimqa',
      scaffoldMessengerKey: appScaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) {
        // Keep static AppTheme tokens synchronized with the resolved Theme brightness inside every route/sheet.
        final brightness = Theme.of(context).brightness;
        AppTheme.currentThemeMode = brightness == Brightness.light ? ThemeMode.light : ThemeMode.dark;
        return ActiveTasksPoller(child: child ?? const SizedBox.shrink());
      },
    );
  }
}
