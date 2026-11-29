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

  /// An independent accepted write straight to the backing store, as another
  /// plugin sharing the same localStorage/storage would do without updating
  /// this process's [SharedPreferences] cache.
  Future<bool> writeExternally(String key, Object value) =>
      _backing.setValue('String', key, value);

  @override
  Future<Map<String, Object>> getAll() => _backing.getAll();

  @override
  Future<bool> remove(String key) => _backing.remove(key);

  @override
  Future<bool> clear() => _backing.clear();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    onWrite?.call(key, value);
    final gate = rejectGate;
    if (gate != null) {
      return await gate.future
          ? _backing.setValue(valueType, key, value)
          : false;
    }
    if (!rejectWrites) {
      return _backing.setValue(valueType, key, value);
    }
    if (rejectThrows) throw StateError('platform rejected $key');
    return false;
  }
}
