import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tracks currently running mutating action keys so rapid repeat taps on any
/// button (Resume, Retry, Cancel, Delete, Toggle, Publish) are deduplicated
/// synchronously before any `await`.
class InFlightActionsNotifier extends StateNotifier<Set<String>> {
  InFlightActionsNotifier() : super(const <String>{});

  bool isActive(String key) => state.contains(key);

  /// Runs [action] exclusively for [key]. If [key] is already active, returns `null`
  /// immediately without firing a duplicate request.
  Future<T?> runExclusive<T>(
    String key,
    Future<T> Function() action, {
    bool haptic = true,
  }) async {
    if (state.contains(key)) return null;
    if (haptic) {
      HapticFeedback.selectionClick();
    }
    state = {...state, key};
    try {
      return await action();
    } finally {
      if (mounted) {
        final next = {...state}..remove(key);
        state = next;
      }
    }
  }
}

final inFlightActionsProvider =
    StateNotifierProvider<InFlightActionsNotifier, Set<String>>(
  (ref) => InFlightActionsNotifier(),
);

/// Watches whether a single action [key] is currently executing.
final isActionInFlightProvider = Provider.family<bool, String>((ref, key) {
  return ref.watch(inFlightActionsProvider.select((keys) => keys.contains(key)));
});

/// Represents an instant, epoch-guarded UI mutation layered atop server data.
class OptimisticPatch<T> {
  const OptimisticPatch({
    required this.epoch,
    this.item,
    this.deleted = false,
  });

  final int epoch;
  final T? item;
  final bool deleted;
}

/// Overlay state holding optimistic updates, insertions, and deletions by ID.
class OptimisticOverlayState<T> {
  const OptimisticOverlayState({
    this.patches = const {},
    this.inserted = const [],
  });

  final Map<String, OptimisticPatch<T>> patches;
  final List<T> inserted;

  bool isDeleted(String id) => patches[id]?.deleted == true;

  OptimisticOverlayState<T> copyWith({
    Map<String, OptimisticPatch<T>>? patches,
    List<T>? inserted,
  }) =>
      OptimisticOverlayState<T>(
        patches: patches ?? this.patches,
        inserted: inserted ?? this.inserted,
      );
}

/// Coordinates optimistic patches, background server reconciliation, and clean
/// automatic rollback on failure without clobbering newer concurrent edits.
class OptimisticOverlayNotifier<T> extends StateNotifier<OptimisticOverlayState<T>> {
  OptimisticOverlayNotifier({required this.idOf}) : super(OptimisticOverlayState<T>());

  final String Function(T item) idOf;
  int _nextEpoch = 1;

  int nextEpoch() => _nextEpoch++;

  /// Synchronously inserts or replaces an item at the top of the merged list.
  int applyUpsert(T item) {
    final epoch = nextEpoch();
    final id = idOf(item);
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)
      ..[id] = OptimisticPatch<T>(epoch: epoch, item: item);
    final nextInserted = [
      item,
      ...state.inserted.where((e) => idOf(e) != id),
    ];
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
    return epoch;
  }

  /// Synchronously applies a transformed replacement for [id].
  int applyPatch(String id, T replacement) {
    final epoch = nextEpoch();
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)
      ..[id] = OptimisticPatch<T>(epoch: epoch, item: replacement);
    final nextInserted = state.inserted
        .map((e) => idOf(e) == id ? replacement : e)
        .toList();
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
    return epoch;
  }

  /// Synchronously hides [id] (tombstone) until server confirmation completes.
  int markDeleted(String id) {
    final epoch = nextEpoch();
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)
      ..[id] = OptimisticPatch<T>(epoch: epoch, deleted: true);
    final nextInserted = state.inserted.where((e) => idOf(e) != id).toList();
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
    return epoch;
  }

  /// Reconciles an entry after the background API succeeds. Updates the patch
  /// with authoritative server state (if supplied) so stale polling responses
  /// cannot overwrite fresh UI state, or retains deletion until server catches up.
  void commitSuccess(String id, int epoch, {T? serverItem}) {
    if (!mounted) return;
    final current = state.patches[id];
    if (current != null && current.epoch != epoch) return;
    if (serverItem != null) {
      final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)
        ..[id] = OptimisticPatch<T>(epoch: epoch, item: serverItem);
      final nextInserted = state.inserted
          .map((e) => idOf(e) == id ? serverItem : e)
          .toList();
      state = state.copyWith(patches: nextPatches, inserted: nextInserted);
    }
  }

  /// Clears a settled patch once upstream provider refresh has delivered matching state.
  void clearIfEpoch(String id, int epoch) {
    if (!mounted) return;
    final current = state.patches[id];
    if (current == null || current.epoch != epoch) return;
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)..remove(id);
    final nextInserted = state.inserted.where((e) => idOf(e) != id).toList();
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
  }

  /// Reverts a failed optimistic mutation if no newer edit has superseded [epoch].
  void rollback(String id, int epoch) {
    if (!mounted) return;
    final current = state.patches[id];
    if (current == null || current.epoch != epoch) return;
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)..remove(id);
    final nextInserted = state.inserted.where((e) => idOf(e) != id).toList();
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
  }

  /// Merges the optimistic overlay cleanly onto a server-fetched list.
  List<T> merge(List<T> serverItems) {
    if (state.patches.isEmpty && state.inserted.isEmpty) return serverItems;

    final out = <T>[];
    final seen = <String>{};

    // Pending newly created items not yet present in serverItems stay visible first.
    final serverIds = {for (final item in serverItems) idOf(item)};
    for (final ins in state.inserted) {
      final id = idOf(ins);
      final patch = state.patches[id];
      if (patch?.deleted == true || serverIds.contains(id) || !seen.add(id)) {
        continue;
      }
      out.add(patch?.item ?? ins);
    }

    for (final item in serverItems) {
      final id = idOf(item);
      if (!seen.add(id)) continue;
      final patch = state.patches[id];
      if (patch == null) {
        out.add(item);
      } else if (patch.deleted) {
        continue;
      } else {
        out.add(patch.item ?? item);
      }
    }

    return out;
  }
}

/// Immediate epoch-guarded optimistic boolean override map (e.g. Auto-DM switches).
class OptimisticBoolMapNotifier extends StateNotifier<Map<String, bool>> {
  OptimisticBoolMapNotifier() : super(const <String, bool>{});

  final Map<String, int> _epochs = {};
  int _counter = 1;

  int setOptimistic(String key, bool value) {
    HapticFeedback.selectionClick();
    final epoch = _counter++;
    _epochs[key] = epoch;
    state = {...state, key: value};
    return epoch;
  }

  void clearIfCurrent(String key, int epoch) {
    if (!mounted || _epochs[key] != epoch) return;
    _epochs.remove(key);
    final next = {...state}..remove(key);
    state = next;
  }
}

final optimisticBoolMapProvider =
    StateNotifierProvider<OptimisticBoolMapNotifier, Map<String, bool>>(
  (ref) => OptimisticBoolMapNotifier(),
);
