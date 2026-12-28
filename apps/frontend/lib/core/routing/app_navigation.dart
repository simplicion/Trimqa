import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/library/vault_provider.dart';

/// Top-level bottom navigation shell branches managed by StatefulShellRoute.
const Set<String> kShellTabRoutes = <String>{
  '/home',
  '/planner',
  '/engagement',
  '/library',
  '/studio',
};

/// Returns true when [route] targets one of the top-level shell tabs, which must
/// be visited with `GoRouter.go` rather than `GoRouter.push`.
bool isShellTabRoute(String route) {
  final parsed = Uri.tryParse(route.trim());
  final path = parsed?.path ?? route.trim();
  return kShellTabRoutes.contains(path);
}

/// Navigates using a pre-captured [GoRouter] instance (safe across async gaps).
void navigateToRouter(
  GoRouter router,
  String route, {
  Object? extra,
}) {
  final trimmed = route.trim();
  if (trimmed.isEmpty) return;
  if (isShellTabRoute(trimmed)) {
    router.go(trimmed);
  } else {
    router.push(trimmed, extra: extra);
  }
}

/// Navigates to [route] safely, using `go` for shell branches and `push` for detail routes.
void navigateToAppRoute(
  BuildContext context,
  String route, {
  Object? extra,
  GoRouter? router,
}) {
  final r = router ?? GoRouter.maybeOf(context);
  if (r == null) return;
  navigateToRouter(r, route, extra: extra);
}

/// Navigates to `/library` and pre-selects [folderId] when provided.
void navigateToLibraryFolder(
  BuildContext context,
  WidgetRef ref, {
  String? folderId,
  GoRouter? router,
}) {
  final cleanId = folderId?.trim();
  if (cleanId != null && cleanId.isNotEmpty) {
    ref.read(pendingLibraryTargetProvider.notifier).state =
        LibraryNavigationTarget(folderId: cleanId);
  } else {
    ref.read(pendingLibraryTargetProvider.notifier).state = null;
  }
  (router ?? GoRouter.maybeOf(context))?.go('/library');
}
