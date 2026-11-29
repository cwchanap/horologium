import 'dart:async';

import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// A real [SharedPreferencesStorePlatform] boundary whose backing store is an
/// in-memory map, so `SharedPreferences.setString` runs its normal
/// cache-then-backend path. Rejected writes return false (or throw) exactly
/// like a failing platform channel, and [rejectGate] holds one write open for
/// concurrency ordering tests.
class RejectingSharedPreferencesStore extends SharedPreferencesStorePlatform {
  RejectingSharedPreferencesStore({
    this.rejectThrows = false,
    Map<String, Object> initial = const {},
  }) : _backing = InMemorySharedPreferencesStore.withData(initial);

  final InMemorySharedPreferencesStore _backing;
  bool rejectWrites = false;
  bool rejectThrows;

  /// Holds the next write open; completing it with false rejects that write
  /// and leaves the backing store untouched, true accepts it.
  Completer<bool>? rejectGate;

  /// Called as every write reaches the store, so a test can wait for one
  /// specific attempt before releasing it or writing externally.
  void Function(String key, Object value)? onWrite;

  /// Models the legacy Android adapter, which publishes a write to its
  /// in-memory map before the disk commit that can still fail.
  bool publishBeforeCommit = false;

  /// Fails this many [getAll] calls, modelling a store that cannot answer a
  /// read.
  int failGetAllCount = 0;

  /// Delays the next [getAll] answer, keeping the snapshot taken before the
  /// delay so a test can accept a write while that snapshot is in flight.
  Completer<void>? getAllGate;

  /// An independent accepted write straight to the backing store, as another
  /// plugin sharing the same localStorage/storage would do without updating
  /// this process's [SharedPreferences] cache.
  Future<bool> writeExternally(String key, Object value) =>
      _backing.setValue('String', key, value);

  @override
  Future<Map<String, Object>> getAll() async {
    if (failGetAllCount > 0) {
      failGetAllCount--;
      throw StateError('platform store cannot answer a read');
    }
    final snapshot = await _backing.getAll();
    await getAllGate?.future;
    return snapshot;
  }

  @override
  Future<bool> remove(String key) => _backing.remove(key);

  @override
  Future<bool> clear() => _backing.clear();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    onWrite?.call(key, value);
    final gate = rejectGate;
    final accepted = gate != null ? await gate.future : !rejectWrites;
    if (publishBeforeCommit) {
      await _backing.setValue(valueType, key, value);
      if (accepted) return true;
      if (rejectThrows) throw StateError('platform rejected $key');
      return false;
    }
    if (accepted) return _backing.setValue(valueType, key, value);
    if (rejectThrows) throw StateError('platform rejected $key');
    return false;
  }
}
