import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/util/json.dart';
import '../welcome_tour/welcome_tour_controller.dart';
import 'auth_repository.dart';
import 'google_auth_helper.dart';

class Session {
  Session({required this.user, required this.entitlement, this.offline = false});
  final SessionUser user;
  final Entitlement entitlement;

  /// Restored from the cached profile because the server was unreachable at launch.
  final bool offline;

  bool get needsPasswordSetup => user.needsPasswordSetup;
  bool get needsOnboarding => user.needsOnboarding;

  Session copyWith({SessionUser? user, Entitlement? entitlement, bool? offline}) => Session(
        user: user ?? this.user,
        entitlement: entitlement ?? this.entitlement,
        offline: offline ?? this.offline,
      );
}

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(ref.watch(apiClientProvider)));

/// `AsyncValue<Session?>`: loading while restoring, `null` when signed out.
final sessionProvider = AsyncNotifierProvider<SessionController, Session?>(SessionController.new);

class SessionController extends AsyncNotifier<Session?> {
  AuthRepository get _repo => ref.read(authRepositoryProvider);
  final Map<String, Future<LoginResult>> _inFlightGoogleCodeExchanges = {};

  @override
  Future<Session?> build() async {
    final api = ref.read(apiClientProvider);
    api.onSessionExpired = _onExpired;
    api.onAccessLocked = lockFromError;
    return _restore();
  }

  Future<Session?> _restore() async {
    final tokens = ref.read(tokenStoreProvider);
    final refresh = await tokens.refreshToken;
    final access = await tokens.accessToken;
    if ((refresh == null || refresh.isEmpty) && (access == null || access.isEmpty)) return null;
    try {
      final me = await _repo.fetchMe();
      return await _establish(me);
    } on ApiException catch (e) {
      if (e.isNetwork || e.statusCode == 503 || (e.statusCode != null && e.statusCode! >= 500)) {
        final cached = await tokens.cachedProfile;
        if (cached != null) {
          final s = _fromMe(cached, Entitlement.unknown, offline: true);
          _publishUser(s);
          return s;
        }
        final s = Session(
          user: SessionUser(id: 'creator_offline', name: 'Workspace User', email: ''),
          entitlement: Entitlement.unknown,
          offline: true,
        );
        _publishUser(s);
        return s;
      }
      if (e.kind == ApiErrorKind.unauthorized) {
        final stillHasRefresh = await tokens.refreshToken;
        if (stillHasRefresh == null || stillHasRefresh.isEmpty) {
          await tokens.clearSession();
          return null;
        }
        final cached = await tokens.cachedProfile;
        if (cached != null) {
          final s = _fromMe(cached, Entitlement.unknown, offline: true);
          _publishUser(s);
          return s;
        }
        await tokens.clearSession();
        return null;
      }
      rethrow;
    }
  }

  Session _fromMe(Json me, Entitlement ent, {bool offline = false}) => Session(
        user: SessionUser.fromJson(jMap(me['user'] ?? me)),
        entitlement: ent,
        offline: offline,
      );

  Future<Session> _establish(Json me) async {
    final ent = await _repo.entitlement(me);
    await ref.read(tokenStoreProvider).saveProfile({'user': me['user'] ?? me});
    final s = _fromMe(me, ent);
    _publishUser(s);
    // Device token for the media routes; failures surface when those routes are used.
    unawaited(ref.read(deviceRegistrationProvider).ensureToken().then((_) {}, onError: (Object e) {
      debugPrint('[refreshEntitlement] notice: $e');
    }));
    return s;
  }

  void _publishUser(Session s) {
    ref.read(currentUserIdProvider.notifier).state = s.user.id;
    _syncTrialNotification(s.entitlement);
    ref.read(outboxProvider).resumeAfterAuth();
  }

  void _syncTrialNotification(Entitlement ent) {
    final billing = ent.creatorBilling;
    final current = ref.read(serverNotificationsProvider);
    if (billing?.isTrial == true && (billing?.trialDaysRemaining ?? 0) > 0) {
      if (!current.any((n) => n.type == 'trial_active')) {
        ref.read(serverNotificationsProvider.notifier).state = [
          ServerNotificationItem(
            id: 'local_trial_active',
            type: 'trial_active',
            title: '3-Day Free Trial Active (${billing!.trialDaysRemaining}d left)',
            message: 'You are currently on the 3-day free trial plan with full access to all Trimqa features.',
            isRead: false,
            createdAt: DateTime.now(),
            link: '/billing',
          ),
          ...current,
        ];
      }
    } else if (current.any((n) => n.id == 'local_trial_active')) {
      ref.read(serverNotificationsProvider.notifier).state =
          current.where((n) => n.id != 'local_trial_active').toList();
    }
  }

  Future<LoginResult> login({required String email, required String password, String? mfaToken}) async {
    final result = await _repo.login(email: email, password: password, mfaToken: mfaToken);
    if (result is LoginSuccess) state = AsyncData(await _establish(result.me));
    return result;
  }

  Future<LoginResult> completeEmailSignup({
    required String signupToken,
    required String password,
    String? name,
  }) async {
    final result = await _repo.completeEmailSignup(
      signupToken: signupToken,
      password: password,
      name: name,
    );
    if (result is LoginSuccess) state = AsyncData(await _establish(result.me));
    return result;
  }

  Future<LoginResult> loginWithGoogle(String idToken) async {
    final result = await _repo.loginWithGoogle(idToken);
    if (result is LoginSuccess) state = AsyncData(await _establish(result.me));
    return result;
  }

  Future<LoginResult> exchangeGoogleAuthCode(String googleAuthCode) {
    final code = googleAuthCode.trim();
    final existing = _inFlightGoogleCodeExchanges[code];
    if (existing != null) return existing;

    final future = () async {
      final result = await _repo.exchangeGoogleAuthCode(code);
      if (result is LoginSuccess) state = AsyncData(await _establish(result.me));
      return result;
    }();
    _inFlightGoogleCodeExchanges[code] = future;
    return future.whenComplete(() => _inFlightGoogleCodeExchanges.remove(code));
  }

  Future<void> setupPassword({required String password, String? name}) async {
    final updatedUser = await _repo.setupPassword(password: password, name: name);
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData(current.copyWith(user: updatedUser));
    } else {
      await retryRestore();
    }
  }

  Future<void> completeProfileOnboarding({
    required String name,
    String? username,
    String? phone,
    String? bio,
    String? city,
    String? country,
    bool onboardingCompleted = true,
  }) async {
    final updatedUser = await _repo.updateProfile(
      name: name,
      username: username,
      phone: phone,
      bio: bio,
      city: city,
      country: country,
      onboardingCompleted: onboardingCompleted,
    );
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData(current.copyWith(user: updatedUser));
    } else {
      await retryRestore();
    }
  }

  Future<void> retryRestore() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_restore);
  }

  Future<void> establishFromData(Json me) async {
    state = AsyncData(await _establish(me));
  }

  /// Re-checks subscription and feature flags (on app resume and from the lock screen).
  Future<void> refreshEntitlement() async {
    final current = state.valueOrNull;
    if (current == null) return;
    try {
      final ent = await _repo.checkDedicatedBilling();
      if (ent != null) {
        _syncTrialNotification(ent);
        state = AsyncData(current.copyWith(entitlement: ent));
      }
    } catch (e) {
      debugPrint('[refreshEntitlement] notice: $e');
    }
  }

  void lockFromError(ApiException e) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(
      entitlement: Entitlement(lockReason: AuthRepository.lockFor(e), message: e.message),
    ));
  }

  void _onExpired() {
    if (state.valueOrNull == null) return;
    ref.invalidate(welcomeTourProvider);
    state = const AsyncData(null);
  }

  Future<void> logout() async {
    await ref.read(deviceRegistrationProvider).revoke();
    await clearNativeGoogleSession();
    await _repo.logout();
    ref.read(currentUserIdProvider.notifier).state = null;
    ref.invalidate(welcomeTourProvider);
    state = const AsyncData(null);
  }
}
