import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/util/json.dart';
import '../../data/models/creator_billing.dart';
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
  Timer? _expiryTimer;

  @override
  Future<Session?> build() async {
    final api = ref.read(apiClientProvider);
    api.onSessionExpired = _onExpired;
    api.onAccessLocked = lockFromError;
    ref.onDispose(() => _expiryTimer?.cancel());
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
          final s = _fromMe(cached, _offlineEntitlementFromCache(cached), offline: true);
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
          final s = _fromMe(cached, _offlineEntitlementFromCache(cached), offline: true);
          _publishUser(s);
          return s;
        }
        await tokens.clearSession();
        return null;
      }
      rethrow;
    }
  }

  Entitlement _offlineEntitlementFromCache(Json cached) {
    final rawBilling = jMapOrNull(cached['billingStatus']);
    if (rawBilling == null) return Entitlement.unknown;
    final billing = CreatorBillingStatus.fromJson(rawBilling);
    final isExpired = !billing.canAccess ||
        (billing.isTrial && !billing.isTrialLiveActive) ||
        (billing.hasActivePlan && !billing.isPassLiveActive);
    if (isExpired) {
      return Entitlement(
        lockReason: LockReason.subscriptionExpired,
        isPaidPlan: false,
        enabledApps: const [],
        creatorBilling: billing,
        message: billing.message ?? 'Your 3-day free trial has expired. Subscribe or recharge to unlock Trimqa.',
      );
    }
    return Entitlement(
      lockReason: null,
      isPaidPlan: billing.hasActivePlan,
      enabledApps: const [AppConfig.socialAppId],
      creatorBilling: billing,
      message: billing.message,
    );
  }

  Session _fromMe(Json me, Entitlement ent, {bool offline = false}) => Session(
        user: SessionUser.fromJson(jMap(me['user'] ?? me)),
        entitlement: ent,
        offline: offline,
      );

  Future<Session> _establish(Json me) async {
    final ent = await _repo.entitlement(me);
    await ref.read(tokenStoreProvider).saveProfile({
      'user': me['user'] ?? me,
      if (ent.creatorBilling != null) 'billingStatus': ent.creatorBilling!.toCacheJson(),
    });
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
    _scheduleExpiryRefresh(s.entitlement);
    ref.read(outboxProvider).resumeAfterAuth();
  }

  void _scheduleExpiryRefresh(Entitlement ent) {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final billing = ent.creatorBilling;
    if (!ent.hasSocial || billing == null || !billing.canAccess) return;
    final DateTime? target = billing.isTrial
        ? billing.trialEndDate
        : (billing.hasActivePlan ? billing.subscriptionEndDate : null);
    if (target == null) return;
    final remaining = target.difference(billing.effectiveNow);
    if (remaining > Duration.zero && remaining <= const Duration(hours: 24)) {
      _expiryTimer = Timer(remaining + const Duration(seconds: 1), () {
        unawaited(refreshEntitlement());
      });
    }
  }

  void _syncTrialNotification(Entitlement ent) {
    final billing = ent.creatorBilling;
    final current = ref.read(serverNotificationsProvider);
    final isTrialActive = billing?.isTrial == true &&
        ((billing?.isTrialLiveActive == true) ||
            (billing?.trialEndDate == null && (billing?.trialDaysRemaining ?? 0) > 0));
    if (isTrialActive && billing != null) {
      final rem = billing.remainingTrialDuration();
      final label = billing.trialEndDate != null && rem != null
          ? CreatorBillingStatus.formatCompactRemaining(rem)
          : (billing.remainingLabel ?? '${billing.trialDaysRemaining}d left');
      final title = '3-Day Free Trial Active ($label)';
      final msg = billing.message ??
          'You are currently on the 3-day free trial plan with full access ($label).';
      final existingIdx = current.indexWhere((n) => n.id == 'local_trial_active');
      final hasServerTrial = current.any((n) => n.type == 'trial_active' && n.id != 'local_trial_active');
      if (!hasServerTrial) {
        final nextItem = ServerNotificationItem(
          id: 'local_trial_active',
          type: 'trial_active',
          title: title,
          message: msg,
          isRead: false,
          createdAt: DateTime.now(),
          link: '/billing',
        );
        if (existingIdx == -1) {
          ref.read(serverNotificationsProvider.notifier).state = [nextItem, ...current];
        } else if (current[existingIdx].title != title) {
          final updated = [...current];
          updated[existingIdx] = nextItem;
          ref.read(serverNotificationsProvider.notifier).state = updated;
        }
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
        _scheduleExpiryRefresh(ent);
        final tokens = ref.read(tokenStoreProvider);
        final cached = await tokens.cachedProfile;
        if (cached != null && ent.creatorBilling != null) {
          await tokens.saveProfile({
            ...cached,
            'billingStatus': ent.creatorBilling!.toCacheJson(),
          });
        }
        state = AsyncData(current.copyWith(entitlement: ent));
      }
    } catch (e) {
      debugPrint('[refreshEntitlement] notice: $e');
    }
  }

  void lockFromError(ApiException e) {
    final current = state.valueOrNull;
    if (current == null) return;
    CreatorBillingStatus? lockedBilling;
    if (e.data is Map) {
      final bs = (e.data as Map)['billingStatus'];
      if (bs is Map) {
        lockedBilling = CreatorBillingStatus.fromJson(bs.cast<String, dynamic>());
      }
    }
    final nextEnt = Entitlement(
      lockReason: AuthRepository.lockFor(e),
      message: e.message,
      creatorBilling: lockedBilling ?? current.entitlement.creatorBilling,
    );
    _syncTrialNotification(nextEnt);
    _expiryTimer?.cancel();
    state = AsyncData(current.copyWith(entitlement: nextEnt));
    unawaited(refreshEntitlement());
  }

  void _onExpired() {
    if (state.valueOrNull == null) return;
    _expiryTimer?.cancel();
    ref.invalidate(welcomeTourProvider);
    state = const AsyncData(null);
  }

  Future<void> logout() async {
    _expiryTimer?.cancel();
    await ref.read(deviceRegistrationProvider).revoke();
    await clearNativeGoogleSession();
    await _repo.logout();
    ref.read(currentUserIdProvider.notifier).state = null;
    ref.invalidate(welcomeTourProvider);
    state = const AsyncData(null);
  }
}
