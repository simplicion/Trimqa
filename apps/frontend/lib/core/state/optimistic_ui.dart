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
    this.settled = false,
  });

  final int epoch;
  final T? item;
  final bool deleted;
  final bool settled;

  OptimisticPatch<T> copyWith({
    int? epoch,
    T? item,
    bool? deleted,
    bool? settled,
  }) =>
      OptimisticPatch<T>(
        epoch: epoch ?? this.epoch,
        item: item ?? this.item,
        deleted: deleted ?? this.deleted,
        settled: settled ?? this.settled,
      );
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
/// automatic rollback on failure without clobbering newer concurrent edits or
/// pinning stale snapshots over asynchronous server state transitions.
class OptimisticOverlayNotifier<T> extends StateNotifier<OptimisticOverlayState<T>> {
  OptimisticOverlayNotifier({
    required this.idOf,
    this.shouldYieldToServer,
  }) : super(OptimisticOverlayState<T>());

  final String Function(T item) idOf;

  /// Optional predicate returning `true` when [serverItem] is authoritatively
  /// fresher than [patchItem] (so [merge] yields to live server state instead
  /// of pinning an older optimistic/initial snapshot).
  final bool Function(T patchItem, T serverItem, bool settled)? shouldYieldToServer;

  int _nextEpoch = 1;

  int nextEpoch() => _nextEpoch++;

  /// Synchronously inserts or replaces an in-flight local item at the top of
  /// the merged list (and patches matching ID if already present).
  int applyUpsert(T item) {
    final epoch = nextEpoch();
    final id = idOf(item);
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)
      ..[id] = OptimisticPatch<T>(epoch: epoch, item: item, settled: false);
    final nextInserted = [
      item,
      ...state.inserted.where((e) => idOf(e) != id),
    ];
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
    return epoch;
  }

  /// Inserts a newly created authoritative server item into [inserted] without
  /// pinning a sticky entry in [patches]. The item stays immediately visible
  /// until the next list poll returns it in [serverItems], after which live
  /// server updates flow through uninhibited.
  void applyServerInsert(T item) {
    if (!mounted) return;
    final id = idOf(item);
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)..remove(id);
    final nextInserted = [
      item,
      ...state.inserted.where((e) => idOf(e) != id),
    ];
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
  }

  /// Synchronously applies a transformed replacement for [id].
  int applyPatch(String id, T replacement) {
    final epoch = nextEpoch();
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)
      ..[id] = OptimisticPatch<T>(epoch: epoch, item: replacement, settled: false);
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
      ..[id] = OptimisticPatch<T>(epoch: epoch, deleted: true, settled: false);
    final nextInserted = state.inserted.where((e) => idOf(e) != id).toList();
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
    return epoch;
  }

  /// Reconciles an entry after the background API succeeds, marking the patch
  /// settled so fresher server polls can cleanly supersede it.
  void commitSuccess(String id, int epoch, {T? serverItem}) {
    if (!mounted) return;
    final current = state.patches[id];
    if (current != null && current.epoch != epoch) return;
    if (current == null) return;
    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches)
      ..[id] = current.copyWith(
        item: serverItem ?? current.item,
        settled: true,
      );
    final nextInserted = serverItem != null
        ? state.inserted.map((e) => idOf(e) == id ? serverItem : e).toList()
        : state.inserted;
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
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

  /// Clears all settled patches & tombstones (preserving any still-in-flight
  /// mutations whose API requests have not returned yet).
  void clearSettled() {
    if (!mounted) return;
    if (state.patches.isEmpty && state.inserted.isEmpty) return;
    final nextPatches = <String, OptimisticPatch<T>>{
      for (final entry in state.patches.entries)
        if (!entry.value.settled) entry.key: entry.value,
    };
    final keepIds = nextPatches.keys.toSet();
    final nextInserted = state.inserted.where((e) => keepIds.contains(idOf(e))).toList();
    state = state.copyWith(patches: nextPatches, inserted: nextInserted);
  }

  /// Garbage-collects settled patches/inserts/tombstones that [serverItems] has
  /// already absorbed or superseded. Safe to call outside widget `build` after
  /// an upstream fetch completes.
  void pruneReconciled(List<T> serverItems) {
    if (!mounted) return;
    if (state.patches.isEmpty && state.inserted.isEmpty) return;

    final serverById = <String, T>{for (final item in serverItems) idOf(item): item};
    bool changed = false;

    final nextPatches = Map<String, OptimisticPatch<T>>.from(state.patches);
    for (final entry in state.patches.entries) {
      final id = entry.key;
      final patch = entry.value;
      if (!patch.settled) continue;

      final serverItem = serverById[id];
      if (patch.deleted) {
        if (serverItem == null) {
          nextPatches.remove(id);
          changed = true;
        }
      } else if (serverItem != null && patch.item != null) {
        final shouldYield = shouldYieldToServer?.call(patch.item as T, serverItem, true) ?? false;
        if (shouldYield) {
          nextPatches.remove(id);
          changed = true;
        }
      }
    }

    final nextInserted = state.inserted.where((e) => !serverById.containsKey(idOf(e))).toList();
    if (nextInserted.length != state.inserted.length) {
      changed = true;
    }

    if (changed) {
      state = state.copyWith(patches: nextPatches, inserted: nextInserted);
    }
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
      } else if (patch.item != null &&
          (shouldYieldToServer?.call(patch.item as T, item, patch.settled) ?? false)) {
        out.add(item);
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
