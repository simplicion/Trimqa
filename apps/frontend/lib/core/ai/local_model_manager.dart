import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show CancelToken, DownloadCancelledException;
import 'package:permission_handler/permission_handler.dart';

import '../native_engine/media_engine_service.dart';
import '../storage/key_value_store.dart';
import 'device_capability_service.dart';
import 'local_litert_engine.dart';
import 'local_model_catalog.dart';

enum LocalModelInstallState {
  idle,
  downloading,
  ready,
  error,
}

class LocalModelState {
  const LocalModelState({
    this.eligibility,
    this.checkingEligibility = false,
    this.installed = const [],
    this.selectedTier,
    this.installState = LocalModelInstallState.idle,
    this.downloadingTier,
    this.downloadPercent = 0,
    this.errorMessage,
    this.exportBusy = false,
    this.preStagedTiers = const {},
  });

  final DeviceEligibilityReport? eligibility;
  final bool checkingEligibility;
  final List<InstalledLocalModel> installed;
  final LocalModelTier? selectedTier;
  final LocalModelInstallState installState;
  final LocalModelTier? downloadingTier;
  final int downloadPercent;
  final String? errorMessage;
  final bool exportBusy;
  final Set<LocalModelTier> preStagedTiers;

  InstalledLocalModel? get activeInstalled {
    if (installed.isEmpty) return null;
    if (selectedTier != null) {
      final match = installed.where((m) => m.spec.tier == selectedTier).firstOrNull;
      if (match != null) return match;
    }
    return installed.where((m) => m.isActive).firstOrNull ?? installed.first;
  }

  bool isTierInstalled(LocalModelTier tier) =>
      installed.any((m) => m.spec.tier == tier);

  bool isTierPreStaged(LocalModelTier tier) => preStagedTiers.contains(tier);

  bool get hasUsableLocalModel => activeInstalled != null && activeInstalled!.isActive && !exportBusy;

  LocalModelState copyWith({
    DeviceEligibilityReport? eligibility,
    bool? checkingEligibility,
    List<InstalledLocalModel>? installed,
    LocalModelTier? selectedTier,
    bool clearSelectedTier = false,
    LocalModelInstallState? installState,
    LocalModelTier? downloadingTier,
    bool clearDownloadingTier = false,
    int? downloadPercent,
    String? errorMessage,
    bool clearError = false,
    bool? exportBusy,
    Set<LocalModelTier>? preStagedTiers,
  }) {
    return LocalModelState(
      eligibility: eligibility ?? this.eligibility,
      checkingEligibility: checkingEligibility ?? this.checkingEligibility,
      installed: installed ?? this.installed,
      selectedTier: clearSelectedTier ? null : (selectedTier ?? this.selectedTier),
      installState: installState ?? this.installState,
      downloadingTier: clearDownloadingTier ? null : (downloadingTier ?? this.downloadingTier),
      downloadPercent: downloadPercent ?? this.downloadPercent,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      exportBusy: exportBusy ?? this.exportBusy,
      preStagedTiers: preStagedTiers ?? this.preStagedTiers,
    );
  }
}

/// Manages device eligibility, model download/activation/deletion, and Media3 RAM handoff.
class LocalModelManager extends ChangeNotifier {
  LocalModelManager({
    required DeviceCapabilityService capabilityService,
    required LocalLlmBackend backend,
    required KeyValueStore store,
  })  : _capabilityService = capabilityService,
        _backend = backend,
        _store = store;

  static const _onboardingPromptedKey = 'local_ai_onboarding_prompted_v1';
  static const _selectedTierKey = 'local_ai_selected_tier_v1';

  final DeviceCapabilityService _capabilityService;
  final LocalLlmBackend _backend;
  final KeyValueStore _store;

  LocalModelState _state = const LocalModelState();
  LocalModelState get state => _state;

  CancelToken? _cancelToken;
  bool _initialized = false;
  Future<void>? _refreshInFlight;

  void _setState(LocalModelState next) {
    _state = next;
    notifyListeners();
  }

  Future<void> ensureReady() async {
    if (_initialized) return;
    final inFlight = _refreshInFlight;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    await refresh();
  }

  Future<void> refresh({bool forceEligibility = false}) {
    if (_refreshInFlight != null && !forceEligibility) {
      return _refreshInFlight!;
    }
    final fut = _doRefresh(forceEligibility: forceEligibility);
    _refreshInFlight = fut;
    fut.whenComplete(() {
      if (identical(_refreshInFlight, fut)) _refreshInFlight = null;
    });
    return fut;
  }

  Future<void> _doRefresh({bool forceEligibility = false}) async {
    if (_state.checkingEligibility && !forceEligibility) return;
    _setState(_state.copyWith(checkingEligibility: true, clearError: true));
    try {
      final report = await _capabilityService
          .evaluate()
          .timeout(const Duration(seconds: 8));
      List<InstalledLocalModel> installed = const [];
      try {
        installed = await _backend
            .listInstalled()
            .timeout(const Duration(seconds: 8));
      } catch (e) {
        debugPrint('[LocalModelManager] listInstalled skipped: $e');
      }
      final savedTierRaw = await _store.read(_selectedTierKey);
      final savedTier = savedTierRaw == LocalModelTier.proDirector.name
          ? LocalModelTier.proDirector
          : savedTierRaw == LocalModelTier.fastCreator.name
              ? LocalModelTier.fastCreator
              : null;
      var activeTier = pickPreferredInstalledTier(installed, preferred: savedTier);

      // Auto-activate an installed model if FlutterEdgeAi lost its active pointer on restart.
      if (installed.isNotEmpty && !installed.any((m) => m.isActive) && activeTier != null) {
        final toActivate = installed.where((m) => m.spec.tier == activeTier).firstOrNull ?? installed.first;
        try {
          await _backend.activate(toActivate.installationId);
          installed = await _backend.listInstalled();
          activeTier = pickPreferredInstalledTier(installed, preferred: savedTier);
        } catch (e) {
          debugPrint('[LocalModelManager] auto-activate notice: $e');
        }
      }

      final preStaged = <LocalModelTier>{};
      if (_backend is PreStagedLocalLlmBackend) {
        final staging = _backend as PreStagedLocalLlmBackend;
        for (final spec in LocalModelCatalog.all) {
          if (installed.any((m) => m.spec.tier == spec.tier)) continue;
          try {
            if (await staging.hasPreStaged(spec).timeout(const Duration(seconds: 3))) {
              preStaged.add(spec.tier);
            }
          } catch (_) {}
        }
      }

      _setState(_state.copyWith(
        eligibility: report,
        checkingEligibility: false,
        installed: installed,
        preStagedTiers: preStaged,
        selectedTier: activeTier,
        clearSelectedTier: activeTier == null,
        installState: installed.isNotEmpty
            ? LocalModelInstallState.ready
            : (_state.installState == LocalModelInstallState.downloading
                ? LocalModelInstallState.downloading
                : LocalModelInstallState.idle),
      ));
      _initialized = true;
    } catch (e) {
      _setState(_state.copyWith(
        checkingEligibility: false,
        errorMessage: 'Failed to check device eligibility: $e',
      ));
    }
  }

  Future<bool> shouldShowPostInstallPopup() async {
    final alreadyPrompted = await _store.read(_onboardingPromptedKey);
    if (alreadyPrompted == '1') return false;
    if (!_initialized || _state.eligibility == null) {
      await refresh();
    }
    if (_state.installed.isNotEmpty) {
      await markOnboardingPrompted();
      return false;
    }
    return _state.eligibility?.hasAnyEligibleTier ?? false;
  }

  Future<void> markOnboardingPrompted() => _store.write(_onboardingPromptedKey, '1');

  Future<void> downloadAndActivate(LocalModelTier tier) async {
    if (_state.installState == LocalModelInstallState.downloading) return;
    final report = _state.eligibility ?? await _capabilityService.evaluate();
    final elig = report.forTier(tier);
    if (!elig.eligible) {
      _setState(_state.copyWith(
        eligibility: report,
        installState: LocalModelInstallState.error,
        errorMessage: elig.reason ?? 'This device is not eligible for ${LocalModelCatalog.byTier(tier).modelLabel}.',
      ));
      return;
    }

    final spec = LocalModelCatalog.byTier(tier);
    final isPreStaged = _state.isTierPreStaged(tier);
    final actionVerb = isPreStaged ? 'Importing' : 'Downloading';
    final token = CancelToken();
    _cancelToken = token;
    _setState(_state.copyWith(
      eligibility: report,
      installState: LocalModelInstallState.downloading,
      downloadingTier: tier,
      downloadPercent: 0,
      clearError: true,
    ));

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final notif = await Permission.notification.status;
        if (!notif.isGranted) {
          await Permission.notification.request();
        }
      } catch (_) {}
      unawaited(MediaEngineService.showTaskProgressNotification(
        title: '$actionVerb ${spec.modelLabel}',
        text: '${spec.title} (${spec.downloadSizeLabel}) · 0%',
        progressPercent: 0,
      ));
    }

    var lastNotifiedPct = 0;
    try {
      await _backend.install(
        spec,
        cancelToken: token,
        onProgress: (p) {
          final clamped = p.clamp(0, 100);
          if (clamped != _state.downloadPercent ||
              _state.installState != LocalModelInstallState.downloading) {
            _setState(_state.copyWith(
              downloadPercent: clamped,
            ));
            if (!kIsWeb &&
                Platform.isAndroid &&
                (clamped >= lastNotifiedPct + 2 || clamped >= 97)) {
              lastNotifiedPct = clamped;
              unawaited(MediaEngineService.showTaskProgressNotification(
                title: '$actionVerb ${spec.modelLabel}',
                text: clamped >= 97
                    ? 'Verifying ${spec.modelLabel} on device...'
                    : '${spec.title} (${spec.downloadSizeLabel}) · $clamped%',
                progressPercent: clamped,
              ));
            }
          }
        },
      );
      await _store.write(_selectedTierKey, tier.name);
      await markOnboardingPrompted();
      var installed = await _backend.listInstalled();
      if (installed.isNotEmpty && !installed.any((m) => m.isActive)) {
        final match = installed.where((m) => m.spec.tier == tier).firstOrNull ?? installed.first;
        await _backend.activate(match.installationId);
        installed = await _backend.listInstalled();
      }
      _initialized = true;
      _cancelToken = null;
      final remainingPreStaged = Set<LocalModelTier>.from(_state.preStagedTiers)..remove(tier);
      _setState(_state.copyWith(
        installed: installed,
        preStagedTiers: remainingPreStaged,
        selectedTier: tier,
        installState: LocalModelInstallState.ready,
        clearDownloadingTier: true,
        downloadPercent: 100,
        clearError: true,
      ));
      unawaited(MediaEngineService.notifyTaskCompleteNotification(
        title: '${spec.modelLabel} Ready',
        text: '${spec.title} is installed and active for offline AI.',
        isError: false,
      ));
    } on DownloadCancelledException {
      _cancelToken = null;
      _setState(_state.copyWith(
        installState: _state.installed.isNotEmpty
            ? LocalModelInstallState.ready
            : LocalModelInstallState.idle,
        clearDownloadingTier: true,
        downloadPercent: 0,
      ));
      unawaited(MediaEngineService.notifyTaskCompleteNotification(
        title: '${spec.modelLabel} Download Paused',
        text: 'Partial download saved. Resume anytime from Settings.',
        isError: false,
      ));
    } catch (e) {
      _cancelToken = null;
      final friendly = _friendlyInstallError(e);
      _setState(_state.copyWith(
        installState: LocalModelInstallState.error,
        clearDownloadingTier: true,
        errorMessage: friendly,
      ));
      unawaited(MediaEngineService.notifyTaskCompleteNotification(
        title: '${spec.modelLabel} Download Failed',
        text: friendly,
        isError: true,
      ));
    }
  }

  void cancelDownload() {
    _cancelToken?.cancel('Cancelled by user');
    _cancelToken = null;
  }

  Future<void> switchActiveTier(LocalModelTier tier) async {
    final match = _state.installed.where((m) => m.spec.tier == tier).firstOrNull;
    if (match == null) return;
    await _backend.activate(match.installationId);
    await _store.write(_selectedTierKey, tier.name);
    final installed = await _backend.listInstalled();
    _setState(_state.copyWith(
      installed: installed,
      selectedTier: tier,
      installState: LocalModelInstallState.ready,
      clearError: true,
    ));
  }

  Future<void> uninstallTier(LocalModelTier tier) async {
    final match = _state.installed.where((m) => m.spec.tier == tier).firstOrNull;
    if (match == null) return;
    await _backend.uninstall(match.installationId);
    final installed = await _backend.listInstalled();
    final nextTier = pickPreferredInstalledTier(installed);
    if (nextTier == null) {
      await _store.delete(_selectedTierKey);
    } else {
      await _store.write(_selectedTierKey, nextTier.name);
    }
    _setState(_state.copyWith(
      installed: installed,
      selectedTier: nextTier,
      clearSelectedTier: nextTier == null,
      installState: installed.isNotEmpty
          ? LocalModelInstallState.ready
          : LocalModelInstallState.idle,
    ));
  }

  /// Releases native LLM RAM before Media3 Transformer begins a heavy video render.
  Future<void> unloadForExport() async {
    _setState(_state.copyWith(exportBusy: true));
    await _backend.unloadModel();
  }

  void markExportFinished() {
    if (_state.exportBusy) {
      _setState(_state.copyWith(exportBusy: false));
    }
  }

  Future<void> handleMemoryPressure() => _backend.unloadModel();

  Future<String> generate({
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
  }) async {
    if (_state.exportBusy) {
      throw StateError('Video export is using device memory; local LLM paused.');
    }
    final active = _state.activeInstalled;
    if (active == null) {
      throw StateError('No local Gemma 4 model installed.');
    }
    try {
      return await _backend.generateText(
        spec: active.spec,
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        jsonSchema: jsonSchema,
        temperature: temperature,
        maxOutputTokens: maxOutputTokens,
      );
    } on LocalModelNotActiveException {
      unawaited(refresh());
      rethrow;
    } catch (e) {
      if ('$e'.contains('No active inference model') || '$e'.contains('installModel')) {
        unawaited(refresh());
        throw const LocalModelNotActiveException();
      }
      rethrow;
    }
  }

  static String _friendlyInstallError(Object e) {
    final msg = '$e';
    if (msg.contains('SocketException') || msg.contains('NetworkError')) {
      return 'Network error while downloading model. Check Wi-Fi/internet and retry.';
    }
    if (msg.contains('No space') || msg.contains('ENOSPC')) {
      return 'Not enough free storage space to store the model file.';
    }
    return msg;
  }
}
