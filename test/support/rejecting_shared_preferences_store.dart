import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// A real [SharedPreferencesStorePlatform] boundary that models the legacy
/// plugin on Android: reads answer from the adapter's in-memory map, and every
/// successful write commits that whole map to disk.
///
/// A rejected write may still publish to memory ([publishBeforeCommit], as the
/// Android adapter does before a disk commit that can fail), and a later
/// unrelated commit then persists whatever memory holds.
class RejectingSharedPreferencesStore extends SharedPreferencesStorePlatform {
  RejectingSharedPreferencesStore({
    this.rejectThrows = false,
    Map<String, Object> initial = const {},
  }) : _memory = Map<String, Object>.from(initial),
       _disk = Map<String, Object>.from(initial);

  /// The Android adapter's encoded-list prefix; a malformed encoded list makes
  /// it throw while building a whole-map read answer.
  static const String jsonListPrefix =
      'VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu!';

  /// What reads answer, including a failed commit that still published.
  final Map<String, Object> _memory;

  /// What a restarted process finds: the last committed whole map.
  final Map<String, Object> _disk;

  bool rejectWrites = false;
  bool rejectThrows;

  /// Holds the next write open; completing it with false rejects that write,
  /// true accepts it.
  Completer<bool>? rejectGate;

  /// Called as every write reaches the store, so a test can wait for one
  /// specific attempt before releasing it or writing externally.
  void Function(String key, Object value)? onWrite;

  /// Models the legacy Android adapter, which publishes a write to its
  /// in-memory map before the disk commit that can still fail.
  bool publishBeforeCommit = false;

  /// Fails this many read answers, modelling a store that cannot be read.
  int failGetAllCount = 0;

  /// Delays the next read answer, keeping the snapshot taken before the
  /// delay so a test can accept a write while that snapshot is in flight.
  Completer<void>? getAllGate;

  /// A new adapter instance over the committed disk contents, which is what a
  /// process restart provides.
  RejectingSharedPreferencesStore restart() =>
      RejectingSharedPreferencesStore(initial: Map<String, Object>.from(_disk));

  /// An independent accepted write straight to the backing store, as another
  /// plugin sharing the same storage would do without updating this process's
  /// [SharedPreferences] cache.
  Future<bool> writeExternally(String key, Object value) async {
    _memory[key] = value;
    _disk[key] = value;
    return true;
  }

  @override
  Future<Map<String, Object>> getAll() => getAllWithParameters(
    GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')),
  );

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    if (failGetAllCount > 0) {
      failGetAllCount--;
      throw StateError('platform store cannot answer a read');
    }
    final snapshot = Map<String, Object>.from(_memory);
    await getAllGate?.future;
    final filter = parameters.filter;
    snapshot.removeWhere(
      (key, _) =>
          !key.startsWith(filter.prefix) ||
          (filter.allowList != null && !filter.allowList!.contains(key)),
    );
    // The Android adapter decodes every encoded string list in its answer, so
    // a malformed unrelated list fails that whole-map read.
    snapshot.updateAll((key, value) {
      if (value is String && value.startsWith(jsonListPrefix)) {
        return (jsonDecode(value.substring(jsonListPrefix.length))
                as List<Object?>)
            .cast<String>()
            .toList();
      }
      return value;
    });
    return snapshot;
  }

  @override
  Future<bool> remove(String key) async {
    _memory.remove(key);
    _commitWholeMap();
    return true;
  }

  @override
  Future<bool> clear() async {
    _memory.clear();
    _commitWholeMap();
    return true;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    onWrite?.call(key, value);
    final gate = rejectGate;
    final accepted = gate != null ? await gate.future : !rejectWrites;
    if (publishBeforeCommit) _memory[key] = value;
    if (!accepted) {
      if (rejectThrows) throw StateError('platform rejected $key');
      return false;
    }
    _memory[key] = value;
    _commitWholeMap();
    return true;
  }

  void _commitWholeMap() {
    _disk
      ..clear()
      ..addAll(_memory);
  }
}
