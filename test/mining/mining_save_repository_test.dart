import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_save_repository.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_mining_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../support/mining_content_fixtures.dart';
import '../support/mining_grid_fixtures.dart';
import '../support/rejecting_shared_preferences_store.dart';

final _content = MiningContentRegistry.stellarMining();
final _landingSite = _content.site(MiningSiteId.landingBasin);

/// A legal Surveying-0 Landing Basin deploy cell.
final _landingRigCell = firstPlayableCell(_landingSite);

/// A legal Landing Basin deploy cell on a different pocket than
/// [_landingRigCell], so both may hold one rig each.
final _secondPocketRigCell =
    _landingSite.perimeterCellsByDeposit[_landingSite.deposits[1]]!.first;

final _carbonRidgeRigCell = firstPlayableCell(
  _content.site(MiningSiteId.carbonRidge),
);
final _frozenBasinRigCell = firstPlayableCell(
  _content.site(MiningSiteId.frozenBasin),
);

/// Refilled exhaustion history for the first two authored mines of every band
/// shallower than [targetFootprint], so a fixture may legally place at that
/// depth. The Motherlode case is the shared open-Motherlode history.
List<MineProgress> minesOpenedThrough(int targetFootprint) {
  if (targetFootprint >= MiningBand.motherlode.footprint) {
    return openMotherlodeHistory(_landingSite);
  }
  final mines = [...MineProgress.pristineList];
  for (final band in MiningBand.values) {
    if (band.footprint >= targetFootprint) break;
    final indices = [
      for (var index = 0; index < _landingSite.deposits.length; index++)
        if (bandForDeposit(_landingSite.deposits[index]) == band) index,
    ];
    for (final index in indices.take(2)) {
      mines[index] = const MineProgress(everExhausted: true);
    }
  }
  return mines;
}

MiningSave _progressedState(DateTime now) {
  final initial = MiningSave.initial(nowUtc: now);
  final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{
    for (final entry in initial.docks.entries)
      entry.key: Map<DockBayId, RigTier?>.from(entry.value),
  };
  final sites = <MiningSiteId, SiteProgress>{
    for (final entry in initial.sites.entries)
      entry.key: entry.value.copyWith(
        rigPlacements: entry.value.rigPlacements.toList(),
      ),
  };

  docks[MiningPlanetId.homeworld]![DockBayId.b1] = RigTier.t3;
  docks[MiningPlanetId.homeworld]![DockBayId.b2] = null;
  docks[MiningPlanetId.lunarFrontier]![DockBayId.b1] = RigTier.t1;
  docks[MiningPlanetId.lunarFrontier]![DockBayId.b2] = RigTier.t2;

  sites[MiningSiteId.landingBasin] = sites[MiningSiteId.landingBasin]!.copyWith(
    commissioned: false,
    storedAmount: 80,
    rigPlacements: [
      MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell),
    ],
  );
  sites[MiningSiteId.carbonRidge] = sites[MiningSiteId.carbonRidge]!.copyWith(
    stage: MiningSiteStage.built,
    commissioned: false,
    storedAmount: 40,
    rigPlacements: [
      MiningRigPlacement(tier: RigTier.t1, cell: _carbonRidgeRigCell),
    ],
  );
  sites[MiningSiteId.frozenBasin] = sites[MiningSiteId.frozenBasin]!.copyWith(
    stage: MiningSiteStage.built,
    commissioned: false,
    storedAmount: 60,
    rigPlacements: [
      MiningRigPlacement(tier: RigTier.t2, cell: _frozenBasinRigCell),
    ],
  );

  return initial.copyWith(
    cash: 4321,
    lastAccruedAtUtc: now,
    technology: const TechnologyLevels(
      extraction: 2,
      logistics: 1,
      surveying: 3,
    ),
    unlockedPlanetIds: const {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
    },
    activePlanetId: MiningPlanetId.lunarFrontier,
    docks: docks,
    sites: sites,
    relaunchCount: 3,
  );
}

Map<String, Object?> _rawDocument({MiningSave? state, DateTime? nowUtc}) =>
    Map<String, Object?>.from(
      (state ?? MiningSave.initial(nowUtc: nowUtc ?? DateTime.utc(2026, 8, 27)))
          .toJson(),
    );

Map<String, Object?> _rawWithMine(
  Map<String, Object?> raw,
  Object? mine, {
  int index = 0,
  String siteId = 'landingBasin',
}) {
  final sites = Map<String, Object?>.from(
    raw['sites']! as Map<String, Object?>,
  );
  final site = Map<String, Object?>.from(
    sites[siteId]! as Map<String, Object?>,
  );
  final mines = List<Object?>.from(site['mines']! as List<Object?>);
  mines[index] = mine;
  site['mines'] = mines;
  sites[siteId] = site;
  return raw..['sites'] = sites;
}

const _pristineMineJson = <String, Object?>{
  'remainingHp': null,
  'refillAtUtc': null,
  'everExhausted': false,
};

List<Map<String, Object?>> _pristineMineJsonList() => [
  for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
    Map<String, Object?>.of(_pristineMineJson),
];

void main() {
  test('validates and preserves supplied exact accrual remainders', () async {
    final now = DateTime.utc(2026, 8, 27);
    final raw = _rawWithMine(_rawDocument(state: _progressedState(now)), {
      'remainingHp': 62.5,
      'refillAtUtc': null,
      'everExhausted': true,
    });
    final sites = raw['sites']! as Map<String, Object?>;
    final landing = sites['landingBasin']! as Map<String, Object?>;
    final repo = MiningSaveRepository(content: finiteMineContent);
    final valid = {
      'cargo': '1/1000000000000000000',
      'hp': {'0': '-1/1000000000000000000'},
    };
    for (final (remainder, recover) in <(Object?, bool)>[
      (valid, false),
      ({'cargo': '-100/1', 'hp': {}}, true),
      ({'cargo': '2/4', 'hp': {}}, true),
      ({'cargo': '0/1', 'hp': {}}, true),
      ({'cargo': '1/0', 'hp': {}}, true),
      ({'cargo': null, 'hp': {}}, true),
      (
        {
          'cargo': null,
          'hp': {'00': '-1/2'},
        },
        true,
      ),
      (
        {
          'cargo': null,
          'hp': {'13': '1/1000000000000000000'},
        },
        true,
      ),
      (
        {
          'cargo': null,
          'hp': {'14': '1/1000000000000000000'},
        },
        true,
      ),
      ({'cargo': '1/1', 'hp': {}}, true),
      (
        {
          'cargo': null,
          'hp': {'0': '-125/2'},
        },
        true,
      ),
      (
        {
          'cargo': null,
          'hp': {'0': '100/1'},
        },
        true,
      ),
    ]) {
      landing['accrualRemainders'] = remainder;
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });
      final result = await repo.load(nowUtc: now);
      expect(result.recoveredFromInvalidSave, recover, reason: '$remainder');
      if (!recover) {
        await repo.save(result.state);
        expect((await repo.load(nowUtc: now)).state.toJson(), raw);
      }
    }
  });
  test('requires a null precision field even on pristine sites', () async {
    final now = DateTime.utc(2026, 8, 27);
    final raw = _rawDocument(nowUtc: now);
    final sites = raw['sites']! as Map<String, Object?>;
    final locked =
        sites[MiningSiteId.carbonRidge.name]! as Map<String, Object?>;
    final repo = MiningSaveRepository();
    for (final Object? value in [
      {'cargo': '1/1000000000000000000', 'hp': {}},
      null,
    ]) {
      if (value == null) {
        locked.remove('accrualRemainders');
      } else {
        locked['accrualRemainders'] = value;
      }
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });
      expect((await repo.load(nowUtc: now)).recoveredFromInvalidSave, isTrue);
    }
  });
  final now = DateTime.utc(2026, 8, 27, 12);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('rejected platform writes stay out of the process cache', () {
    late RejectingSharedPreferencesStore store;

    setUp(() {
      store = RejectingSharedPreferencesStore();
      SharedPreferencesStorePlatform.instance = store;
    });

    String storedKey() => 'flutter.${MiningSaveRepository.saveKey}';

    Future<Object?> storedRaw() async => (await store.getAll())[storedKey()];

    /// Holds the next platform write open and reports the attempt that
    /// reached the store, so a test can interleave another writer with it.
    ({Completer<bool> gate, Completer<void> started}) holdNextWrite() {
      final gate = Completer<bool>();
      final started = Completer<void>();
      store
        ..rejectGate = gate
        ..onWrite = (_, _) {
          if (!started.isCompleted) started.complete();
        };
      return (gate: gate, started: started);
    }

    Future<(MiningSave, MiningSave)> seedPriorSave({
      required bool throwOnReject,
    }) async {
      final initial = MiningSave.initial(nowUtc: now);
      await MiningSaveRepository().save(initial);
      store
        ..rejectWrites = true
        ..rejectThrows = throwOnReject;
      return (initial, initial.copyWith(cash: 75));
    }

    test('a false rejection exposes the prior save to a later load', () async {
      final (initial, candidate) = await seedPriorSave(throwOnReject: false);

      await expectLater(
        MiningSaveRepository().save(candidate),
        throwsA(isA<StateError>()),
      );

      final loaded = await MiningSaveRepository().load(nowUtc: now);
      expect(loaded.wasMissing, isFalse);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, initial);
      expect(loaded.state.cash, 100);
    });

    test('a thrown rejection exposes the prior save to a later load', () async {
      final (initial, candidate) = await seedPriorSave(throwOnReject: true);

      await expectLater(
        MiningSaveRepository().save(candidate),
        throwsA(isA<StateError>()),
      );

      final loaded = await MiningSaveRepository().load(nowUtc: now);
      expect(loaded.wasMissing, isFalse);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, initial);
    });

    test('a rejected first save leaves the key missing', () async {
      store.rejectWrites = true;
      final initial = MiningSave.initial(nowUtc: now);

      await expectLater(
        MiningSaveRepository().save(initial),
        throwsA(isA<StateError>()),
      );

      final loaded = await MiningSaveRepository().load(nowUtc: now);
      expect(loaded.wasMissing, isTrue);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, initial);
    });

    test('a newer successful write survives an older rejected one', () async {
      final initial = MiningSave.initial(nowUtc: now);
      final olderRepository = MiningSaveRepository();
      await olderRepository.save(initial);

      final hold = holdNextWrite();
      final older = olderRepository.save(initial.copyWith(cash: 75));
      final olderRejected = expectLater(older, throwsA(isA<StateError>()));
      await hold.started.future;

      store
        ..rejectWrites = false
        ..rejectGate = null;
      final newer = initial.copyWith(cash: 50, relaunchCount: 2);
      final newerSave = MiningSaveRepository().save(newer);
      hold.gate.complete(false);
      await olderRejected;
      await newerSave;

      expect(await storedRaw(), jsonEncode(newer.toJson()));
      final loaded = await MiningSaveRepository().load(nowUtc: now);
      expect(loaded.state, newer);
    });

    test(
      'overlapping rejections leave the last accepted save everywhere',
      () async {
        final (initial, older) = await seedPriorSave(throwOnReject: false);
        final hold = holdNextWrite();
        final olderSave = MiningSaveRepository().save(older);
        final olderRejected = expectLater(
          olderSave,
          throwsA(isA<StateError>()),
        );
        await hold.started.future;
        // Both writes are rejected once the held attempt settles.
        final newerSave = MiningSaveRepository().save(
          initial.copyWith(cash: 50),
        );
        final newerRejected = expectLater(
          newerSave,
          throwsA(isA<StateError>()),
        );
        hold.gate.complete(false);
        await olderRejected;
        await newerRejected;

        expect(await storedRaw(), jsonEncode(initial.toJson()));
        final loaded = await MiningSaveRepository().load(nowUtc: now);
        expect(loaded.wasMissing, isFalse);
        expect(loaded.recoveredFromInvalidSave, isFalse);
        expect(loaded.state, initial);
      },
    );

    test('a byte-identical newer accepted write is not rolled back', () async {
      final (initial, candidate) = await seedPriorSave(throwOnReject: false);
      final hold = holdNextWrite();
      final olderSave = MiningSaveRepository().save(candidate);
      final olderRejected = expectLater(olderSave, throwsA(isA<StateError>()));
      await hold.started.future;

      store
        ..rejectWrites = false
        ..rejectGate = null;
      // The newer write persists the exact same bytes as the rejected one.
      final newerSave = MiningSaveRepository().save(candidate);
      await pumpEventQueue();
      hold.gate.complete(false);
      await olderRejected;
      await newerSave;

      expect(await storedRaw(), jsonEncode(candidate.toJson()));
      final loaded = await MiningSaveRepository().load(nowUtc: now);
      expect(loaded.state, candidate);
      expect(loaded.state.cash, 75);
    });

    test(
      'a rejection never overwrites an independent accepted write',
      () async {
        final (initial, candidate) = await seedPriorSave(throwOnReject: false);
        final external = initial.copyWith(cash: 200);
        final hold = holdNextWrite();
        final rejectedSave = MiningSaveRepository().save(candidate);
        final rejected = expectLater(rejectedSave, throwsA(isA<StateError>()));
        await hold.started.future;

        // Another writer sharing the platform store commits while this attempt
        // is still in flight; only the platform value may win.
        await store.writeExternally(storedKey(), jsonEncode(external.toJson()));
        store
          ..rejectWrites = false
          ..rejectGate = null;
        hold.gate.complete(false);
        await rejected;

        expect(await storedRaw(), jsonEncode(external.toJson()));
        final loaded = await MiningSaveRepository().load(nowUtc: now);
        expect(loaded.state, external);
      },
    );

    test('a load never reads an unconfirmed candidate', () async {
      final (initial, candidate) = await seedPriorSave(throwOnReject: false);
      final hold = holdNextWrite();
      final rejectedSave = MiningSaveRepository().save(candidate);
      final rejected = expectLater(rejectedSave, throwsA(isA<StateError>()));
      await hold.started.future;

      final load = MiningSaveRepository().load(nowUtc: now);
      hold.gate.complete(false);
      await rejected;

      expect((await load).state, initial);
    });

    test('a read between two writes never sees the pending one', () async {
      final (initial, candidate) = await seedPriorSave(throwOnReject: false);
      final firstGate = Completer<bool>();
      final secondGate = Completer<bool>();
      final firstStarted = Completer<void>();
      final secondStarted = Completer<void>();
      store
        ..rejectGate = firstGate
        ..onWrite = (_, _) {
          if (!firstStarted.isCompleted) {
            firstStarted.complete();
          } else if (!secondStarted.isCompleted) {
            // Keeping the second, unconfirmed write pending at the store is
            // what lets the reads prove they never observed it.
            store.rejectGate = secondGate;
            secondStarted.complete();
          }
        };
      final rejectedSave = MiningSaveRepository().save(candidate);
      final rejected = expectLater(rejectedSave, throwsA(isA<StateError>()));
      await firstStarted.future;

      store.rejectWrites = true;
      var loadCompleted = false;
      var hasSaveCompleted = false;
      final load = MiningSaveRepository().load(nowUtc: now).then((result) {
        loadCompleted = true;
        return result;
      });
      final hasSave = MiningSaveRepository().hasSave().then((result) {
        hasSaveCompleted = true;
        return result;
      });
      final pendingSave = MiningSaveRepository().save(
        initial.copyWith(cash: 50),
      );
      final pendingRejected = expectLater(
        pendingSave,
        throwsA(isA<StateError>()),
      );

      // The shared write chain stays wedged if a held gate escapes a failing
      // expectation, so release both on every path.
      try {
        await pumpEventQueue();
        expect(loadCompleted, isFalse);
        expect(hasSaveCompleted, isFalse);
        firstGate.complete(false);
        await rejected;
        await secondStarted.future;
        expect((await load).state, initial);
        expect(await hasSave, isTrue);
        expect(loadCompleted, isTrue);
        expect(hasSaveCompleted, isTrue);
        expect(secondGate.isCompleted, isFalse);
      } finally {
        if (!firstGate.isCompleted) firstGate.complete(false);
        if (!secondGate.isCompleted) secondGate.complete(false);
        await pendingRejected;
      }
    });

    test(
      'a rejected save is never confirmed by the store that kept it',
      () async {
        final (initial, candidate) = await seedPriorSave(throwOnReject: false);
        store
          ..publishBeforeCommit = true
          ..rejectWrites = true;

        await expectLater(
          MiningSaveRepository().save(candidate),
          throwsA(isA<StateError>()),
        );
        // The Android adapter keeps a failed commit in its in-memory map.
        expect(await storedRaw(), jsonEncode(candidate.toJson()));

        // The rejection's own read fails once, exactly like a reload that throws.
        store.failGetAllCount = 1;
        final duringFailure = await MiningSaveRepository().load(nowUtc: now);
        expect(duringFailure.wasMissing, isFalse);
        expect(duringFailure.state, initial);

        final recovered = await MiningSaveRepository().load(nowUtc: now);
        expect(recovered.recoveredFromInvalidSave, isFalse);
        expect(recovered.state, initial);
        expect(await MiningSaveRepository().hasSave(), isTrue);
      },
    );

    test('a rejected first save never reports a save', () async {
      store
        ..rejectWrites = true
        ..publishBeforeCommit = true;

      await expectLater(
        MiningSaveRepository().save(MiningSave.initial(nowUtc: now)),
        throwsA(isA<StateError>()),
      );
      expect(await storedRaw(), isNotNull);

      expect(await MiningSaveRepository().hasSave(), isFalse);
      expect(
        (await MiningSaveRepository().load(nowUtc: now)).wasMissing,
        isTrue,
      );
    });

    test(
      'a rejected write never hides an independent accepted write',
      () async {
        final (initial, candidate) = await seedPriorSave(throwOnReject: false);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('notifications.storageFullEnabled', false);
        final external = initial.copyWith(cash: 200);
        await store.writeExternally(storedKey(), jsonEncode(external.toJson()));
        store
          ..publishBeforeCommit = true
          ..rejectWrites = true;

        await expectLater(
          MiningSaveRepository().save(candidate),
          throwsA(isA<StateError>()),
        );

        expect(await storedRaw(), jsonEncode(candidate.toJson()));
        expect(
          (await MiningSaveRepository().load(nowUtc: now)).state,
          external,
        );
        expect(prefs.getBool('notifications.storageFullEnabled'), isFalse);
      },
    );

    test('a mixed second failure keeps every unconfirmed candidate', () async {
      final (initial, published) = await seedPriorSave(throwOnReject: false);
      store.publishBeforeCommit = true;
      await expectLater(
        MiningSaveRepository().save(published),
        throwsA(isA<StateError>()),
      );
      // The second rejection throws before publishing, so the store keeps
      // reporting the first rejected candidate.
      store
        ..publishBeforeCommit = false
        ..rejectThrows = true;
      await expectLater(
        MiningSaveRepository().save(initial.copyWith(cash: 50)),
        throwsA(isA<StateError>()),
      );

      expect(await storedRaw(), jsonEncode(published.toJson()));
      final loaded = await MiningSaveRepository().load(nowUtc: now);
      expect(loaded.wasMissing, isFalse);
      expect(loaded.state, initial);
    });

    test('an unknown baseline is unavailable, not a missing save', () async {
      store
        ..publishBeforeCommit = true
        ..rejectWrites = true
        // The pre-write snapshot fails, so no baseline is ever confirmed.
        ..failGetAllCount = 1;

      await expectLater(
        MiningSaveRepository().save(MiningSave.initial(nowUtc: now)),
        throwsA(isA<StateError>()),
      );

      // Only the rejected candidate is visible: the store has confirmed
      // nothing, which is unavailable storage rather than a missing save.
      await expectLater(
        MiningSaveRepository().load(nowUtc: now),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        MiningSaveRepository().hasSave(),
        throwsA(isA<StateError>()),
      );
    });

    test('a pre-write snapshot never confirms a kept rejection', () async {
      final initial = MiningSave.initial(nowUtc: now);
      await store.writeExternally(storedKey(), jsonEncode(initial.toJson()));

      // The first write's pre-write snapshot fails, so no baseline is
      // confirmed; its rejection still publishes 75 to the adapter's memory.
      store
        ..publishBeforeCommit = true
        ..rejectWrites = true
        ..failGetAllCount = 1;
      await expectLater(
        MiningSaveRepository().save(initial.copyWith(cash: 75)),
        throwsA(isA<StateError>()),
      );

      // The next attempt's pre-write snapshot observes that kept 75. A
      // snapshot of an unconfirmed candidate confirms nothing, and this
      // rejection publishes nothing.
      store
        ..publishBeforeCommit = false
        ..rejectThrows = true;
      await expectLater(
        MiningSaveRepository().save(initial.copyWith(cash: 50)),
        throwsA(isA<StateError>()),
      );
      expect(
        await storedRaw(),
        jsonEncode(initial.copyWith(cash: 75).toJson()),
      );

      // Unavailable, not the 75 the store kept or the 100 on disk.
      await expectLater(
        MiningSaveRepository().load(nowUtc: now),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        MiningSaveRepository().hasSave(),
        throwsA(isA<StateError>()),
      );

      // A confirmed observation resolves it.
      store
        ..rejectWrites = false
        ..rejectThrows = false;
      final confirmed = initial.copyWith(cash: 90);
      await MiningSaveRepository().save(confirmed);
      final loaded = await MiningSaveRepository().load(nowUtc: now);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, confirmed);
      expect(await MiningSaveRepository().hasSave(), isTrue);
    });

    test(
      'a malformed unrelated preference cannot break the mining load',
      () async {
        final initial = MiningSave.initial(nowUtc: now);
        await MiningSaveRepository().save(initial);

        // A fresh process finds a corrupt encoded string list under another
        // key, which the Android adapter fails to decode while answering a
        // whole-map read.
        final restarted = store.restart();
        await restarted.writeExternally(
          'flutter.someOtherPlugin.encodedList',
          '${RejectingSharedPreferencesStore.jsonListPrefix}{not a list',
        );
        SharedPreferencesStorePlatform.instance = restarted;

        final loaded = await MiningSaveRepository().load(nowUtc: now);
        expect(loaded.recoveredFromInvalidSave, isFalse);
        expect(loaded.state, initial);
        expect(await MiningSaveRepository().hasSave(), isTrue);
      },
    );

    test(
      'an unrelated whole-map commit is the documented restart boundary',
      () async {
        final (initial, candidate) = await seedPriorSave(throwOnReject: false);
        store
          ..publishBeforeCommit = true
          ..rejectWrites = true;
        await expectLater(
          MiningSaveRepository().save(candidate),
          throwsA(isA<StateError>()),
        );

        // StorageAlerts persists a setting on an accepted commit, which
        // writes the whole map the adapter kept the rejected candidate in.
        final prefs = await SharedPreferences.getInstance();
        store.rejectWrites = false;
        await prefs.setBool('notifications.storageFullEnabled', true);

        // Guaranteed: this process never reports the rejected candidate.
        expect((await MiningSaveRepository().load(nowUtc: now)).state, initial);
        expect(await storedRaw(), jsonEncode(candidate.toJson()));

        // Out of scope: the legacy store has no atomic per-key commit, so a
        // restarted process reads the committed candidate.
        SharedPreferencesStorePlatform.instance = store.restart();
        final restarted = await MiningSaveRepository().load(nowUtc: now);
        expect(restarted.recoveredFromInvalidSave, isFalse);
        expect(restarted.state, candidate);
      },
    );
  });

  group('invalid remainders are rejected before exact parsing', () {
    final huge = '${'9' * 100000}/1';

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      MiningAmount.debugRemainderParseCount = 0;
    });

    test('a locked-site remainder never reaches BigInt parsing', () async {
      final raw = _rawDocument(nowUtc: now);
      final sites = raw['sites']! as Map<String, Object?>;
      final locked =
          sites[MiningSiteId.carbonRidge.name]! as Map<String, Object?>;
      locked['accrualRemainders'] = {
        'cargo': huge,
        'hp': {'0': huge},
      };
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.recoveredFromInvalidSave, isTrue);
      expect(MiningAmount.debugRemainderParseCount, 0);
    });

    test('an unlimited-mine remainder never reaches BigInt parsing', () async {
      final raw = _rawDocument(nowUtc: now);
      final sites = raw['sites']! as Map<String, Object?>;
      final landing =
          sites[MiningSiteId.landingBasin.name]! as Map<String, Object?>;
      landing['accrualRemainders'] = {
        'cargo': null,
        // Authored Motherlode mines are the only unlimited ones.
        'hp': {'13': huge},
      };
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.recoveredFromInvalidSave, isTrue);
      expect(MiningAmount.debugRemainderParseCount, 0);
    });

    test(
      'a mixed cargo and unlimited-HP payload rejects before any parse',
      () async {
        final raw = _rawDocument(nowUtc: now);
        final sites = raw['sites']! as Map<String, Object?>;
        final landing =
            sites[MiningSiteId.landingBasin.name]! as Map<String, Object?>;
        landing['accrualRemainders'] = {
          'cargo': huge,
          'hp': {'13': huge},
        };
        SharedPreferences.setMockInitialValues({
          MiningSaveRepository.saveKey: jsonEncode(raw),
        });

        final result = await MiningSaveRepository().load(nowUtc: now);

        expect(result.recoveredFromInvalidSave, isTrue);
        expect(MiningAmount.debugRemainderParseCount, 0);
      },
    );

    test(
      'a zero-capacity cargo remainder never reaches BigInt parsing',
      () async {
        final raw = _rawDocument(nowUtc: now);
        final sites = raw['sites']! as Map<String, Object?>;
        final landing =
            sites[MiningSiteId.landingBasin.name]! as Map<String, Object?>;
        landing['accrualRemainders'] = {
          'cargo': huge,
          'hp': <String, Object?>{},
        };
        SharedPreferences.setMockInitialValues({
          MiningSaveRepository.saveKey: jsonEncode(raw),
        });

        final result = await MiningSaveRepository().load(nowUtc: now);

        expect(result.recoveredFromInvalidSave, isTrue);
        expect(MiningAmount.debugRemainderParseCount, 0);
      },
    );

    test('a present null HP remainder recovers before any parse', () async {
      final raw = _rawDocument(nowUtc: now);
      final sites = raw['sites']! as Map<String, Object?>;
      final landing =
          sites[MiningSiteId.landingBasin.name]! as Map<String, Object?>;
      landing['accrualRemainders'] = {
        'cargo': null,
        'hp': {'0': null},
      };
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });

      final result = await MiningSaveRepository(
        content: finiteMineContent,
      ).load(nowUtc: now);

      expect(result.recoveredFromInvalidSave, isTrue);
      expect(MiningAmount.debugRemainderParseCount, 0);
    });

    test('a non-string HP remainder recovers before any parse', () async {
      final raw = _rawDocument(nowUtc: now);
      final sites = raw['sites']! as Map<String, Object?>;
      final landing =
          sites[MiningSiteId.landingBasin.name]! as Map<String, Object?>;
      landing['accrualRemainders'] = {
        'cargo': null,
        'hp': {'0': 5},
      };
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });

      final result = await MiningSaveRepository(
        content: finiteMineContent,
      ).load(nowUtc: now);

      expect(result.recoveredFromInvalidSave, isTrue);
      expect(MiningAmount.debugRemainderParseCount, 0);
    });
  });

  group('depth and commissioning invariants', () {
    final seamCell =
        _landingSite.perimeterCellsByDeposit[_landingSite.deposits[6]]!.first;
    final motherlodeCell =
        _landingSite.perimeterCellsByDeposit[_landingSite.deposits[13]]!.first;

    MiningSave stateWithLanding(SiteProgress landing) {
      final initial = MiningSave.initial(nowUtc: now);
      return initial.copyWith(
        sites: {...initial.sites, MiningSiteId.landingBasin: landing},
      );
    }

    SiteProgress landing({
      MiningSiteStage stage = MiningSiteStage.built,
      bool commissioned = false,
      double storedAmount = 0,
      List<MiningRigPlacement> rigs = const [],
      List<MineProgress>? mines,
    }) => SiteProgress(
      stage: stage,
      commissioned: commissioned,
      storedAmount: storedAmount,
      rigPlacements: rigs,
      mines: mines,
    );

    Future<MiningLoadResult> load(MiningSave state) {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(state.toJson()),
      });
      return MiningSaveRepository().load(nowUtc: now);
    }

    test('uncommissioned staffed site round-trips unchanged', () async {
      final expected = stateWithLanding(
        landing(
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      );

      final loaded = await load(expected);

      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, expected);
    });

    test(
      'commissioned empty site with an open Motherlode round-trips',
      () async {
        final expected = stateWithLanding(
          landing(commissioned: true, mines: minesOpenedThrough(4)),
        );

        final loaded = await load(expected);

        expect(loaded.recoveredFromInvalidSave, isFalse);
        expect(loaded.state, expected);
        expect(
          SiteMiningLayout.of(
            content: _content,
            site: _landingSite,
            progress: loaded.state.sites[MiningSiteId.landingBasin]!,
          ).openBands,
          4,
        );
      },
    );

    test(
      'a legal Motherlode rig with deep finite HP and remainders round-trips',
      () async {
        final deadline = now.add(const Duration(hours: 2));
        final mines = minesOpenedThrough(4);
        // The first seam (index 6) is dry on a real refill deadline; the
        // third lode (index 12) carries partial finite HP plus an exact HP
        // remainder; the Motherlode (13) stays pristine.
        mines[6] = MineProgress(
          remainingHp: 0,
          refillAtUtc: deadline,
          everExhausted: true,
        );
        mines[12] = MineProgress(
          remainingHp: 1234.5,
          refillAtUtc: null,
          everExhausted: true,
          hpRemainder: MiningAmount.readRemainder('1/1000000000000000000'),
        );
        final progress =
            landing(
              commissioned: true,
              storedAmount: 900,
              rigs: [
                MiningRigPlacement(tier: RigTier.t1, cell: motherlodeCell),
              ],
              mines: mines,
            ).withAccruedCargo(
              MiningAmount.decimal(900) + MiningAmount.readRemainder('1/3'),
              3600,
            );
        final expected = stateWithLanding(progress);

        final loaded = await load(expected);

        expect(loaded.recoveredFromInvalidSave, isFalse);
        final loadedLanding = loaded.state.sites[MiningSiteId.landingBasin]!;
        expect(loadedLanding.mines, hasLength(14));
        expect(loadedLanding.mines[13], const MineProgress());
        expect(loadedLanding.mines[6].remainingHp, 0);
        expect(loadedLanding.mines[6].refillAtUtc, deadline);
        expect(loadedLanding.mines[6].everExhausted, isTrue);
        expect(loadedLanding.mines[12].remainingHp, 1234.5);
        expect(
          loadedLanding.mines[12].hpRemainder,
          MiningAmount.readRemainder('1/1000000000000000000'),
        );
        expect(loadedLanding.rigPlacements.single.cell, motherlodeCell);
        expect(
          loadedLanding.exactStoredAmount,
          MiningAmount.decimal(900) + MiningAmount.readRemainder('1/3'),
        );
        expect(loadedLanding.cargoRemainder, isNotNull);
      },
    );

    test('capacity is weighted over the decoded placement targets', () async {
      final mixed = stateWithLanding(
        landing(
          storedAmount: 2000,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell),
            MiningRigPlacement(tier: RigTier.t1, cell: seamCell),
          ],
          mines: minesOpenedThrough(2),
        ),
      );
      final loaded = await load(mixed);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state.sites[MiningSiteId.landingBasin]!.storedAmount, 2000);

      final over = await load(
        stateWithLanding(
          landing(
            storedAmount: 3000,
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell),
              MiningRigPlacement(tier: RigTier.t1, cell: seamCell),
            ],
            mines: minesOpenedThrough(2),
          ),
        ),
      );
      expect(over.recoveredFromInvalidSave, isFalse);
      expect(over.state.sites[MiningSiteId.landingBasin]!.storedAmount, 2700);
    });

    test('rejects a placement into a closed depth band', () async {
      final loaded = await load(
        stateWithLanding(
          landing(
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: seamCell)],
          ),
        ),
      );

      expect(loaded.recoveredFromInvalidSave, isTrue);
    });

    test('rejects history or partial HP in a closed band', () async {
      for (final closedSeam in [
        const MineProgress(everExhausted: true),
        const MineProgress(remainingHp: 100),
        const MineProgress(remainingHp: 3600, everExhausted: true),
      ]) {
        final loaded = await load(
          stateWithLanding(
            landing(mines: [...MineProgress.pristineList]..[6] = closedSeam),
          ),
        );

        expect(loaded.recoveredFromInvalidSave, isTrue, reason: '$closedSeam');
      }
    });

    test(
      'rejects numeric HP in a closed band even at the authored max',
      () async {
        for (final closedHp in [2700.0, 5400.0]) {
          final loaded = await load(
            stateWithLanding(
              landing(
                mines: [...MineProgress.pristineList]
                  ..[6] = MineProgress(remainingHp: closedHp),
              ),
            ),
          );

          expect(loaded.recoveredFromInvalidSave, isTrue, reason: '$closedHp');
        }
      },
    );

    test('rejects commissioning without an open Motherlode', () async {
      final loaded = await load(
        stateWithLanding(
          landing(
            commissioned: true,
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
          ),
        ),
      );

      expect(loaded.recoveredFromInvalidSave, isTrue);
    });

    test('rejects a Motherlode placement without commissioning', () async {
      final loaded = await load(
        stateWithLanding(
          landing(
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: motherlodeCell)],
            mines: minesOpenedThrough(4),
          ),
        ),
      );

      expect(loaded.recoveredFromInvalidSave, isTrue);
    });

    test('accepts a commissioned Motherlode placement', () async {
      final expected = stateWithLanding(
        landing(
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: motherlodeCell)],
          mines: minesOpenedThrough(4),
        ),
      );

      final loaded = await load(expected);

      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, expected);
    });

    test('rejects a closed-band history on a locked site', () async {
      final pristineRaw = _rawDocument(nowUtc: now);
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(pristineRaw),
      });
      final pristine = await MiningSaveRepository().load(nowUtc: now);
      expect(pristine.recoveredFromInvalidSave, isFalse);

      final raw = _rawDocument(nowUtc: now);
      final sites = raw['sites']! as Map<String, Object?>;
      final locked =
          sites[MiningSiteId.carbonRidge.name]! as Map<String, Object?>;
      final mines = List<Object?>.from(locked['mines']! as List<Object?>);
      mines[4] = const <String, Object?>{
        'remainingHp': null,
        'refillAtUtc': null,
        'everExhausted': true,
      };
      locked['mines'] = mines;

      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });
      final rejected = await MiningSaveRepository().load(nowUtc: now);
      expect(rejected.recoveredFromInvalidSave, isTrue);
    });

    test(
      'a fresh relaunch save keeps its count and no depth history',
      () async {
        final expected = MiningSave.initial(nowUtc: now, relaunchCount: 2);

        final loaded = await load(expected);

        expect(loaded.recoveredFromInvalidSave, isFalse);
        expect(loaded.state.relaunchCount, 2);
        expect(loaded.state, expected);
        expect(
          loaded.state.sites[MiningSiteId.landingBasin]!.mines,
          MineProgress.pristineList,
        );
      },
    );
  });

  group('hasSave presence', () {
    test('empty preferences report no mining save', () async {
      expect(await MiningSaveRepository().hasSave(), isFalse);
    });

    test('presence ignores retired mining key', () async {
      SharedPreferences.setMockInitialValues({'horologium.mining.save': '{}'});
      final repository = MiningSaveRepository();

      expect(MiningSaveRepository.saveKey, 'horologium.mergeMining.save');
      expect(await repository.hasSave(), isFalse);
    });

    test('presence of a valid merge-mining document reports a save', () async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(_rawDocument(nowUtc: now)),
      });

      expect(await MiningSaveRepository().hasSave(), isTrue);
    });

    test(
      'presence of a malformed merge-mining document still reports a save',
      () async {
        SharedPreferences.setMockInitialValues({
          MiningSaveRepository.saveKey: '{ malformed mining json',
        });

        expect(await MiningSaveRepository().hasSave(), isTrue);
      },
    );

    test('legacy city keys do not count as a mining save', () async {
      SharedPreferences.setMockInitialValues({
        'cash': 999999.0,
        'planet.earth.resources.cash': 888888.0,
        'buildings': <String>['1,1,Gold Mine'],
      });

      expect(await MiningSaveRepository().hasSave(), isFalse);
    });
  });

  group('load', () {
    test('missing save returns clean state without recovery warning', () async {
      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.state, MiningSave.initial(nowUtc: now));
      expect(result.recoveredFromInvalidSave, isFalse);
      expect(result.wasMissing, isTrue);
    });

    test('round-trips enum-keyed docks and flat sites', () async {
      final repository = MiningSaveRepository();
      final expected = _progressedState(now);

      await repository.save(expected);
      final loaded = await repository.load(nowUtc: now);

      expect(loaded.state, expected);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.wasMissing, isFalse);
    });

    test('round-trips a prospect, a surveyed and a built site', () async {
      final repository = MiningSaveRepository();
      final initial = MiningSave.initial(nowUtc: now);
      final expected = initial.copyWith(
        sites: {
          ...initial.sites,
          MiningSiteId.carbonRidge: initial.sites[MiningSiteId.carbonRidge]!
              .copyWith(stage: MiningSiteStage.surveyed),
        },
      );
      expect(
        expected.sites[MiningSiteId.landingBasin]!.stage,
        MiningSiteStage.built,
      );
      expect(
        expected.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.surveyed,
      );
      expect(
        expected.sites[MiningSiteId.graniteCrater]!.stage,
        MiningSiteStage.prospect,
      );

      await repository.save(expected);
      final loaded = await repository.load(nowUtc: now);

      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, expected);
      expect(
        loaded.state.sites[MiningSiteId.landingBasin]!.stage,
        MiningSiteStage.built,
      );
      expect(
        loaded.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.surveyed,
      );
      expect(
        loaded.state.sites[MiningSiteId.graniteCrater]!.stage,
        MiningSiteStage.prospect,
      );
    });

    test('round-trips a five-planet save with frontier progress', () async {
      final repository = MiningSaveRepository();
      final initial = MiningSave.initial(nowUtc: now);
      final nickel = _content.site(MiningSiteId.nickelShoals);
      final expected = initial.copyWith(
        cash: 30000000,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanetIds: MiningPlanetId.values.toSet(),
        activePlanetId: MiningPlanetId.ceresFrontier,
        docks: {
          ...initial.docks,
          MiningPlanetId.ceresFrontier: {
            DockBayId.b1: RigTier.t1,
            DockBayId.b2: null,
            DockBayId.b3: null,
            DockBayId.b4: null,
          },
        },
        sites: {
          ...initial.sites,
          MiningSiteId.frozenBasin: initial.sites[MiningSiteId.frozenBasin]!
              .copyWith(stage: MiningSiteStage.built),
          MiningSiteId.ochreBasin: initial.sites[MiningSiteId.ochreBasin]!
              .copyWith(stage: MiningSiteStage.built),
          MiningSiteId.nickelShoals: initial.sites[MiningSiteId.nickelShoals]!
              .copyWith(
                stage: MiningSiteStage.built,
                commissioned: false,
                storedAmount: 120,
                rigPlacements: [
                  MiningRigPlacement(
                    tier: RigTier.t2,
                    cell: firstPlayableCell(nickel),
                  ),
                ],
              ),
          MiningSiteId.sulfurFlats: initial.sites[MiningSiteId.sulfurFlats]!
              .copyWith(stage: MiningSiteStage.built),
        },
      );

      await repository.save(expected);
      final loaded = await repository.load(nowUtc: now);

      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, expected);
      expect(loaded.state.sites, hasLength(15));
      expect(loaded.state.docks, hasLength(5));
    });

    test('current save root has exactly the current keys', () async {
      final repository = MiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: now));

      final prefs = await SharedPreferences.getInstance();
      final decoded =
          jsonDecode(prefs.getString(MiningSaveRepository.saveKey)!)
              as Map<String, Object?>;

      expect(decoded.keys.toSet(), {
        'cash',
        'lastAccruedAtUtc',
        'technology',
        'unlockedPlanetIds',
        'surveyedPlanetIds',
        'activePlanetId',
        'docks',
        'sites',
        'relaunchCount',
        'stockpile',
      });
    });

    test('saved sites have exactly the current site keys', () async {
      final repository = MiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: now));

      final prefs = await SharedPreferences.getInstance();
      final decoded =
          jsonDecode(prefs.getString(MiningSaveRepository.saveKey)!)
              as Map<String, Object?>;
      final sites = decoded['sites']! as Map<String, Object?>;
      expect(
        sites.keys.toSet(),
        MiningSiteId.values.map((id) => id.name).toSet(),
      );
      for (final entry in sites.entries) {
        expect((entry.value! as Map<String, Object?>).keys.toSet(), const {
          'stage',
          'commissioned',
          'storedAmount',
          'rigPlacements',
          'mines',
          'accrualRemainders',
        }, reason: entry.key);
      }
    });

    test('retired sector schema resets through recovery', () async {
      final raw = _rawDocument(nowUtc: now)
        ..remove('docks')
        ..remove('sites')
        ..['sectors'] = <String, Object?>{};
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.recoveredFromInvalidSave, isTrue);
      expect(result.wasMissing, isFalse);
      expect(result.state, MiningSave.initial(nowUtc: now));
    });

    test('malformed JSON resets and reports recovery', () async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: '{not-json',
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.state, MiningSave.initial(nowUtc: now));
      expect(result.recoveredFromInvalidSave, isTrue);
      expect(result.wasMissing, isFalse);
    });

    test('non-String preference value resets and reports recovery', () async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: 123,
      });
      final repository = MiningSaveRepository();

      expect(await repository.hasSave(), isTrue);
      final result = await repository.load(nowUtc: now);

      expect(result.state, MiningSave.initial(nowUtc: now));
      expect(result.recoveredFromInvalidSave, isTrue);
      expect(result.wasMissing, isFalse);
    });

    test('legacy city keys are ignored', () async {
      SharedPreferences.setMockInitialValues({
        'cash': 999999.0,
        'planet.earth.resources.cash': 888888.0,
        'buildings': <String>['1,1,Gold Mine'],
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.state, MiningSave.initial(nowUtc: now));
      expect(result.wasMissing, isTrue);
    });

    test('decoded nested maps are unmodifiable', () async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(_rawDocument(nowUtc: now)),
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(
        () => result.state.unlockedPlanetIds.add(MiningPlanetId.lunarFrontier),
        throwsUnsupportedError,
      );
      expect(
        () =>
            result.state.docks[MiningPlanetId.homeworld]![DockBayId.b1] = null,
        throwsUnsupportedError,
      );
      expect(
        () => result.state.sites[MiningSiteId.landingBasin]!.rigPlacements.add(
          MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => result.state.stock[ResourceType.gold] = 1,
        throwsUnsupportedError,
      );
      expect(
        () => result.state.keep[ResourceType.gold] = 1,
        throwsUnsupportedError,
      );
    });
  });

  group('stockpile save shape', () {
    Map<ResourceType, int> fullStock([
      Map<ResourceType, int> values = const {},
    ]) => {
      for (final resource in ResourceType.values)
        resource: values[resource] ?? 0,
    };

    Map<ResourceType, int?> fullKeep([
      Map<ResourceType, int?> values = const {},
    ]) => {
      for (final resource in ResourceType.values)
        resource: values.containsKey(resource) ? values[resource] : 0,
    };

    Future<MiningLoadResult> loadRaw(Map<String, Object?> raw) async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });
      return MiningSaveRepository().load(nowUtc: now);
    }

    Future<void> expectRecovered(
      Map<String, Object?> raw, {
      String? reason,
    }) async {
      final result = await loadRaw(raw);
      expect(result.recoveredFromInvalidSave, isTrue, reason: reason);
      expect(result.wasMissing, isFalse, reason: reason);
      expect(result.state, MiningSave.initial(nowUtc: now), reason: reason);
    }

    Map<String, Object?> stockpileEntry(
      Map<String, Object?> raw,
      String resource,
    ) =>
        (raw['stockpile']! as Map<String, Object?>)[resource]!
            as Map<String, Object?>;

    test('round-trips stock, a numeric keep and an ALL keep', () async {
      final repository = MiningSaveRepository();
      final stock = {
        ...fullStock(),
        ResourceType.gold: 12,
        ResourceType.coal: 7,
      };
      final keep = fullKeep({ResourceType.gold: 5, ResourceType.coal: null});
      final expected = _progressedState(now).copyWith(stock: stock, keep: keep);

      await repository.save(expected);
      final loaded = await repository.load(nowUtc: now);

      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, expected);
      expect(loaded.state.stock, stock);
      expect(loaded.state.keep, keep);
      expect(loaded.state.keep[ResourceType.coal], isNull);
      final prefs = await SharedPreferences.getInstance();
      final stored =
          jsonDecode(prefs.getString(MiningSaveRepository.saveKey)!)
              as Map<String, Object?>;
      expect(
        (stored['stockpile']! as Map<String, Object?>).keys.toSet(),
        ResourceType.values.map((resource) => resource.name).toSet(),
      );
      expect(stockpileEntry(stored, 'gold'), {'held': 12, 'keep': 5});
      expect(stockpileEntry(stored, 'coal'), {'held': 7, 'keep': null});
      expect(stockpileEntry(stored, 'stone'), {'held': 0, 'keep': 0});
    });

    test('missing stockpile resets fresh with the recovered flag', () async {
      final raw = _rawDocument(nowUtc: now)..remove('stockpile');

      await expectRecovered(raw);
    });

    test('malformed stockpile entries reset through recovery', () async {
      Map<String, Object?> withStockpile(
        void Function(Map<String, Object?> stockpile) mutate,
      ) {
        final raw = _rawDocument(nowUtc: now);
        final stockpile = Map<String, Object?>.from(
          raw['stockpile']! as Map<String, Object?>,
        );
        mutate(stockpile);
        raw['stockpile'] = stockpile;
        return raw;
      }

      Map<String, Object?> editableEntry(
        Map<String, Object?> stockpile,
        String resource,
      ) => Map<String, Object?>.from(
        stockpile[resource]! as Map<String, Object?>,
      );

      final cases = <String, Map<String, Object?>>{
        'stockpile is not an object': _rawDocument(nowUtc: now)
          ..['stockpile'] = <Object?>[],
        'missing resource': withStockpile(
          (stockpile) => stockpile.remove('osmium'),
        ),
        'extra resource': withStockpile(
          (stockpile) => stockpile['unobtainium'] = {'held': 0, 'keep': 0},
        ),
        'resource entry is not an object': withStockpile(
          (stockpile) => stockpile['gold'] = 5,
        ),
        'missing held': withStockpile((stockpile) {
          final entry = editableEntry(stockpile, 'gold')..remove('held');
          stockpile['gold'] = entry;
        }),
        'missing keep': withStockpile((stockpile) {
          final entry = editableEntry(stockpile, 'gold')..remove('keep');
          stockpile['gold'] = entry;
        }),
        'extra entry key': withStockpile((stockpile) {
          final entry = editableEntry(stockpile, 'gold')..['extra'] = true;
          stockpile['gold'] = entry;
        }),
        'negative held': withStockpile(
          (stockpile) => stockpile['gold'] = {'held': -1, 'keep': 0},
        ),
        'non-int held': withStockpile(
          (stockpile) => stockpile['gold'] = {'held': 1.5, 'keep': 0},
        ),
        'string held': withStockpile(
          (stockpile) => stockpile['gold'] = {'held': '1', 'keep': 0},
        ),
        'negative keep': withStockpile(
          (stockpile) => stockpile['gold'] = {'held': 0, 'keep': -1},
        ),
        'non-int keep': withStockpile(
          (stockpile) => stockpile['gold'] = {'held': 0, 'keep': 1.5},
        ),
        'string keep': withStockpile(
          (stockpile) => stockpile['gold'] = {'held': 0, 'keep': '5'},
        ),
        'undiscovered held': withStockpile(
          (stockpile) => stockpile['stone'] = {'held': 1, 'keep': 0},
        ),
        'undiscovered keep': withStockpile(
          (stockpile) => stockpile['stone'] = {'held': 0, 'keep': 1},
        ),
        'undiscovered ALL keep': withStockpile(
          (stockpile) => stockpile['stone'] = {'held': 0, 'keep': null},
        ),
      };

      for (final entry in cases.entries) {
        await expectRecovered(entry.value, reason: entry.key);
      }
    });
  });

  group('capacity normalization', () {
    test('one pocket T1 cargo above 900 clamps without recovery', () async {
      final initial = MiningSave.initial(nowUtc: now);
      final state = initial.copyWith(
        technology: const TechnologyLevels(surveying: 3),
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
              .copyWith(
                storedAmount: 4000,
                rigPlacements: [
                  MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell),
                ],
              ),
        },
      );
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(state.toJson()),
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.recoveredFromInvalidSave, isFalse);
      expect(result.state.sites[MiningSiteId.landingBasin]!.storedAmount, 900);
    });

    test(
      'four deployed T1 pocket rigs preserve 3,599 and clamp above it',
      () async {
        for (final (stored, expected) in [
          (3599.0, 3599.0),
          (14399.0, 3600.0),
        ]) {
          final initial = MiningSave.initial(nowUtc: now);
          final state = initial.copyWith(
            technology: const TechnologyLevels(surveying: 3),
            sites: {
              ...initial.sites,
              MiningSiteId.landingBasin: initial
                  .sites[MiningSiteId.landingBasin]!
                  .copyWith(
                    storedAmount: stored,
                    rigPlacements: [
                      for (final cell in deployableMiningCells(
                        _landingSite,
                      ).take(4))
                        MiningRigPlacement(tier: RigTier.t1, cell: cell),
                    ],
                  ),
            },
          );
          SharedPreferences.setMockInitialValues({
            MiningSaveRepository.saveKey: jsonEncode(state.toJson()),
          });

          final result = await MiningSaveRepository().load(nowUtc: now);

          expect(result.recoveredFromInvalidSave, isFalse, reason: '$stored');
          expect(
            result.state.sites[MiningSiteId.landingBasin]!.storedAmount,
            expected,
            reason: '$stored',
          );
        }
      },
    );
  });

  group('mine progress decoding', () {
    MiningSaveRepository finiteRepository() =>
        MiningSaveRepository(content: finiteMineContent);

    Future<MiningLoadResult> loadRaw(
      Map<String, Object?> raw, {
      MiningSaveRepository? repository,
    }) async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });
      return (repository ?? finiteRepository()).load(nowUtc: now);
    }

    Future<void> expectRecovered(
      Map<String, Object?> raw, {
      MiningSaveRepository? repository,
    }) async {
      final result = await loadRaw(raw, repository: repository);
      expect(result.recoveredFromInvalidSave, isTrue);
      expect(result.state, MiningSave.initial(nowUtc: now));
      expect(
        result.state.sites[MiningSiteId.landingBasin]!.mines,
        MineProgress.pristineList,
      );
    }

    test(
      'round-trips canonical unlimited, partial, dry and refilled mines',
      () async {
        final deadline = now.add(const Duration(hours: 2));
        final initial = MiningSave.initial(nowUtc: now);
        final mines = [...MineProgress.pristineList];
        mines[0] = const MineProgress(remainingHp: 62.5, everExhausted: true);
        mines[1] = MineProgress(
          remainingHp: 0,
          refillAtUtc: deadline,
          everExhausted: true,
        );
        mines[2] = const MineProgress(everExhausted: true);
        final state = initial.copyWith(
          sites: {
            ...initial.sites,
            MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
                .copyWith(mines: mines),
          },
        );
        final repository = finiteRepository();

        await repository.save(state);
        final result = await repository.load(nowUtc: now);

        expect(result.recoveredFromInvalidSave, isFalse);
        final loaded = result.state.sites[MiningSiteId.landingBasin]!;
        expect(loaded.mines, mines);
        expect(loaded.mines, hasLength(MiningContentRegistry.minesPerSite));
        expect(loaded.mines[3], const MineProgress());
        expect(
          result.state.sites[MiningSiteId.carbonRidge]!.mines,
          everyElement(predicate<MineProgress>((mine) => mine.isPristine)),
        );
      },
    );

    test(
      'canonicalizes full and over-max HP to null preserving history',
      () async {
        final raw = _rawWithMine(
          _rawWithMine(
            _rawWithMine(_rawDocument(nowUtc: now), {
              'remainingHp': 100.0,
              'refillAtUtc': null,
              'everExhausted': true,
            }),
            {
              'remainingHp': 1000.0,
              'refillAtUtc': null,
              'everExhausted': false,
            },
            index: 1,
          ),
          {'remainingHp': 12.5, 'refillAtUtc': null, 'everExhausted': true},
          index: 2,
        );

        final result = await loadRaw(raw);

        expect(result.recoveredFromInvalidSave, isFalse);
        final mines = result.state.sites[MiningSiteId.landingBasin]!.mines;
        expect(mines[0], const MineProgress(everExhausted: true));
        expect(mines[1], const MineProgress());
        expect(
          mines[2],
          const MineProgress(remainingHp: 12.5, everExhausted: true),
        );
      },
    );

    test('accepts stale and far-future UTC refill deadlines', () async {
      final stale = now.subtract(const Duration(days: 1));
      final farFuture = DateTime.utc(2035, 1, 2, 3, 4, 5);
      for (final deadline in [stale, farFuture]) {
        final raw = _rawWithMine(_rawDocument(nowUtc: now), {
          'remainingHp': 0.0,
          'refillAtUtc': deadline.toIso8601String(),
          'everExhausted': true,
        }, index: 1);

        final result = await loadRaw(raw);

        expect(result.recoveredFromInvalidSave, isFalse, reason: '$deadline');
        expect(
          result.state.sites[MiningSiteId.landingBasin]!.mines[1],
          MineProgress(
            remainingHp: 0,
            refillAtUtc: deadline,
            everExhausted: true,
          ),
          reason: '$deadline',
        );
        expect(result.state.lastAccruedAtUtc, now, reason: '$deadline');
      }
    });

    test(
      'round-trips writer extended-year deadlines from an offset boundary',
      () async {
        final raw = _rawWithMine(_rawDocument(nowUtc: now), {
          'remainingHp': 0.0,
          'refillAtUtc': '9999-12-31T23:30:00-01:00',
          'everExhausted': true,
        }, index: 1);
        final repository = finiteRepository();
        SharedPreferences.setMockInitialValues({
          MiningSaveRepository.saveKey: jsonEncode(raw),
        });

        final first = await repository.load(nowUtc: now);
        final expected = DateTime.utc(10000, 1, 1, 0, 30);
        expect(first.recoveredFromInvalidSave, isFalse);
        expect(
          first.state.sites[MiningSiteId.landingBasin]!.mines[1].refillAtUtc,
          expected,
        );

        await repository.save(first.state);
        final second = await repository.load(nowUtc: now);

        expect(second.recoveredFromInvalidSave, isFalse);
        expect(second.state, first.state);
        expect(
          second.state.sites[MiningSiteId.landingBasin]!.mines[1].refillAtUtc,
          expected,
        );
      },
    );

    test('round-trips negative extended-year writer deadlines', () async {
      final deadline = DateTime.utc(-10000, 1, 1);
      final initial = MiningSave.initial(nowUtc: now);
      final mines = [...MineProgress.pristineList];
      mines[1] = MineProgress(
        remainingHp: 0,
        refillAtUtc: deadline,
        everExhausted: true,
      );
      final state = initial.copyWith(
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
              .copyWith(mines: mines),
        },
      );
      final repository = finiteRepository();

      await repository.save(state);
      final loaded = await repository.load(nowUtc: now);

      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, state);
      expect(
        loaded.state.sites[MiningSiteId.landingBasin]!.mines[1].refillAtUtc,
        deadline,
      );
    });

    test('round-trips the maximum UTC deadline', () async {
      final deadline = DateTime.utc(275760, 9, 13);
      final initial = MiningSave.initial(nowUtc: now);
      final mines = [...MineProgress.pristineList];
      mines[1] = MineProgress(
        remainingHp: 0,
        refillAtUtc: deadline,
        everExhausted: true,
      );
      final state = initial.copyWith(
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
              .copyWith(mines: mines),
        },
      );
      final repository = finiteRepository();

      await repository.save(state);
      final loaded = await repository.load(nowUtc: now);

      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, state);
      expect(
        loaded.state.sites[MiningSiteId.landingBasin]!.mines[1].refillAtUtc,
        deadline,
      );
    });

    test('rejects a deadline beyond the maximum UTC instant', () async {
      final raw = _rawWithMine(_rawDocument(nowUtc: now), {
        'remainingHp': 0.0,
        'refillAtUtc': '+275760-09-14T00:00:00.000Z',
        'everExhausted': true,
      }, index: 1);

      await expectRecovered(raw);
    });

    test('accepts sub-microsecond fractions at Dart precision', () async {
      final raw = _rawWithMine(_rawDocument(nowUtc: now), {
        'remainingHp': 0.0,
        'refillAtUtc': '2026-11-26T20:00:00.1234567Z',
        'everExhausted': true,
      }, index: 1);

      final result = await loadRaw(raw);

      expect(result.recoveredFromInvalidSave, isFalse);
      expect(
        result.state.sites[MiningSiteId.landingBasin]!.mines[1].refillAtUtc,
        DateTime.utc(2026, 11, 26, 20, 0, 0, 123, 456),
      );
    });

    test('accepts an unlocked no-rig dry mine', () async {
      final raw = _rawWithMine(_rawDocument(nowUtc: now), {
        'remainingHp': 0.0,
        'refillAtUtc': now.add(const Duration(hours: 1)).toIso8601String(),
        'everExhausted': true,
      }, index: 1);

      final result = await loadRaw(raw);

      expect(result.recoveredFromInvalidSave, isFalse);
      expect(
        result.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
      expect(
        result.state.sites[MiningSiteId.landingBasin]!.mines[1].remainingHp,
        0,
      );
    });

    test(
      'canonicalizes full large exact integer and double.maxFinite mine HP',
      () async {
        final content = MiningContentRegistry.stellarMining(
          maxMineHp: const {
            MiningSiteId.landingBasin: {
              0: 36028797018963968.0,
              1: double.maxFinite,
              2: 36028797018963968.0,
            },
          },
        );
        final repository = MiningSaveRepository(content: content);
        final raw = _rawWithMine(
          _rawWithMine(
            _rawWithMine(_rawDocument(nowUtc: now), {
              'remainingHp': 36028797018963968.0,
              'refillAtUtc': null,
              'everExhausted': false,
            }, index: 0),
            {
              'remainingHp': double.maxFinite,
              'refillAtUtc': null,
              'everExhausted': false,
            },
            index: 1,
          ),
          {
            'remainingHp': 18014398509481984.0,
            'refillAtUtc': null,
            'everExhausted': false,
          },
          index: 2,
        );

        final loaded = await loadRaw(raw, repository: repository);
        expect(loaded.recoveredFromInvalidSave, isFalse);
        final mines = loaded.state.sites[MiningSiteId.landingBasin]!.mines;
        expect(mines[0].remainingHp, isNull);
        expect(mines[1].remainingHp, isNull);
        expect(mines[2].remainingHp, 18014398509481984.0);

        await repository.save(loaded.state);
        final reloaded = await repository.load(nowUtc: now);
        expect(reloaded.recoveredFromInvalidSave, isFalse);
        expect(reloaded.state, loaded.state);
      },
    );

    test(
      'missing and pre-mines saves recover to a fresh pristine save',
      () async {
        final missingRepository = finiteRepository();
        final missing = await missingRepository.load(nowUtc: now);
        expect(missing.wasMissing, isTrue);
        expect(missing.recoveredFromInvalidSave, isFalse);
        expect(
          missing.state.sites[MiningSiteId.landingBasin]!.mines,
          MineProgress.pristineList,
        );

        final old = _rawDocument(nowUtc: now);
        final sites = Map<String, Object?>.from(
          old['sites']! as Map<String, Object?>,
        );
        final landing = Map<String, Object?>.from(
          sites['landingBasin']! as Map<String, Object?>,
        )..remove('mines');
        sites['landingBasin'] = landing;
        old['sites'] = sites;

        await expectRecovered(old);
      },
    );

    test('rejects malformed, negative and nonfinite mine values', () async {
      final base = _rawDocument(nowUtc: now);
      final missingMines = _rawDocument(nowUtc: now);
      final sites = Map<String, Object?>.from(
        missingMines['sites']! as Map<String, Object?>,
      );
      final landing = Map<String, Object?>.from(
        sites['landingBasin']! as Map<String, Object?>,
      )..remove('mines');
      sites['landingBasin'] = landing;
      missingMines['sites'] = sites;
      await expectRecovered(missingMines);

      await expectRecovered(
        _rawWithMine(base, const <String, Object?>{'remainingHp': null}),
      );
      await expectRecovered(
        _rawWithMine(base, {
          'remainingHp': null,
          'refillAtUtc': null,
          'everExhausted': false,
          'extra': 1,
        }),
      );
      await expectRecovered(
        _rawWithMine(_rawDocument(nowUtc: now), {
          'remainingHp': -1.0,
          'refillAtUtc': null,
          'everExhausted': false,
        }),
      );
      await expectRecovered(
        _rawWithMine(_rawDocument(nowUtc: now), {
          'remainingHp': 'twelve',
          'refillAtUtc': null,
          'everExhausted': false,
        }),
      );
      await expectRecovered(
        _rawWithMine(_rawDocument(nowUtc: now), {
          'remainingHp': 12.0,
          'refillAtUtc': 'not-a-date',
          'everExhausted': false,
        }),
      );
      await expectRecovered(
        _rawWithMine(_rawDocument(nowUtc: now), {
          'remainingHp': 12.0,
          'refillAtUtc': '2026-11-26T20:00:00',
          'everExhausted': false,
        }),
      );
      await expectRecovered(
        _rawWithMine(_rawDocument(nowUtc: now), {
          'remainingHp': 12.0,
          'refillAtUtc': null,
          'everExhausted': 'yes',
        }),
      );
      // A short Landing Basin list is invalid whatever the length: one short
      // of the current count, or a genuine old ten-entry document.
      for (final length in [MiningContentRegistry.minesPerSite - 1, 10]) {
        final short = _rawDocument(nowUtc: now);
        final shortSites = Map<String, Object?>.from(
          short['sites']! as Map<String, Object?>,
        );
        final shortMines = List<Object?>.from(
          (shortSites['landingBasin']! as Map<String, Object?>)['mines']!
              as List<Object?>,
        )..length = length;
        final shortLanding = Map<String, Object?>.from(
          shortSites['landingBasin']! as Map<String, Object?>,
        )..['mines'] = shortMines;
        shortSites['landingBasin'] = shortLanding;
        short['sites'] = shortSites;
        await expectRecovered(short);
      }

      final notList = _rawDocument(nowUtc: now);
      final notListSites = Map<String, Object?>.from(
        notList['sites']! as Map<String, Object?>,
      );
      final notListLanding = Map<String, Object?>.from(
        notListSites['landingBasin']! as Map<String, Object?>,
      )..['mines'] = <String, Object?>{};
      notListSites['landingBasin'] = notListLanding;
      notList['sites'] = notListSites;
      await expectRecovered(notList);

      final nonfinite = _rawWithMine(_rawDocument(nowUtc: now), {
        'remainingHp': '__nonfinite__',
        'refillAtUtc': null,
        'everExhausted': false,
      });
      final nonfiniteJson = jsonEncode(
        nonfinite,
      ).replaceFirst('"__nonfinite__"', '1e999');
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: nonfiniteJson,
      });
      final nonfiniteResult = await finiteRepository().load(nowUtc: now);
      expect(nonfiniteResult.recoveredFromInvalidSave, isTrue);
      expect(nonfiniteResult.state, MiningSave.initial(nowUtc: now));
    });

    test('rejects inconsistent deadlines and history', () async {
      final cases = <String, Map<String, Object?>>{
        'zero without a deadline': {
          'remainingHp': 0.0,
          'refillAtUtc': null,
          'everExhausted': true,
        },
        'zero without exhaustion history': {
          'remainingHp': 0.0,
          'refillAtUtc': now.add(const Duration(hours: 1)).toIso8601String(),
          'everExhausted': false,
        },
        'nonzero with a deadline': {
          'remainingHp': 4.0,
          'refillAtUtc': now.add(const Duration(hours: 1)).toIso8601String(),
          'everExhausted': false,
        },
        'null HP with a deadline': {
          'remainingHp': null,
          'refillAtUtc': now.add(const Duration(hours: 1)).toIso8601String(),
          'everExhausted': true,
        },
      };
      for (final entry in cases.entries) {
        await expectRecovered(
          _rawWithMine(_rawDocument(nowUtc: now), entry.value, index: 1),
          repository: finiteRepository(),
        );
      }
    });

    test(
      'rejects non-calendar refill timestamps on a valid dry mine',
      () async {
        for (final timestamp in [
          '2026-11-31T20:00:00.000Z',
          '2026-02-30T20:00:00.000Z',
          '2026-13-01T20:00:00.000Z',
          '2026-01-01T24:00:00.000Z',
          '2026-01-01T20:60:00.000Z',
          '2026-01-01T20:00:60.000Z',
        ]) {
          await expectRecovered(
            _rawWithMine(_rawDocument(nowUtc: now), {
              'remainingHp': 0.0,
              'refillAtUtc': timestamp,
              'everExhausted': true,
            }, index: 1),
            repository: finiteRepository(),
          );
        }
      },
    );

    test('rejects finite state on an unlimited authored mine', () async {
      final cases = <Map<String, Object?>>[
        {'remainingHp': 10.0, 'refillAtUtc': null, 'everExhausted': false},
        {
          'remainingHp': null,
          'refillAtUtc': now.add(const Duration(hours: 1)).toIso8601String(),
          'everExhausted': false,
        },
        {'remainingHp': null, 'refillAtUtc': null, 'everExhausted': true},
      ];
      for (final mine in cases) {
        await expectRecovered(
          _rawWithMine(_rawDocument(nowUtc: now), mine, index: 13),
          repository: MiningSaveRepository(),
        );
      }
    });
  });

  group('locked mines stay pristine', () {
    final deadline = now.add(const Duration(hours: 1));

    Map<String, Object?> lockedMineDocument(
      String siteId,
      Map<String, Object?> mine, {
      MiningSiteStage stage = MiningSiteStage.prospect,
    }) {
      final raw = _rawDocument(nowUtc: now);
      final sites = Map<String, Object?>.from(
        raw['sites']! as Map<String, Object?>,
      );
      final site = Map<String, Object?>.from(
        sites[siteId]! as Map<String, Object?>,
      )..['stage'] = stage.name;
      site['mines'] = [mine, ..._pristineMineJsonList().skip(1)];
      sites[siteId] = site;
      raw['sites'] = sites;
      return raw;
    }

    Future<void> expectLockedRecovered(Map<String, Object?> raw) async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });
      final result = await MiningSaveRepository(
        content: finiteMineContent,
      ).load(nowUtc: now);
      expect(result.recoveredFromInvalidSave, isTrue);
      expect(result.state, MiningSave.initial(nowUtc: now));
    }

    final mines = <String, Map<String, Object?>>{
      'numeric full HP': {
        'remainingHp': 100.0,
        'refillAtUtc': null,
        'everExhausted': false,
      },
      'partial HP': {
        'remainingHp': 40.0,
        'refillAtUtc': null,
        'everExhausted': true,
      },
      'dry deadline': {
        'remainingHp': 0.0,
        'refillAtUtc': deadline.toIso8601String(),
        'everExhausted': true,
      },
      'exhaustion history': {
        'remainingHp': null,
        'refillAtUtc': null,
        'everExhausted': true,
      },
    };

    test('a locked site rejects every non-pristine mine field', () async {
      for (final entry in mines.entries) {
        await expectLockedRecovered(
          lockedMineDocument('carbonRidge', entry.value),
        );
      }
    });

    test(
      'a site on a locked planet rejects every non-pristine mine field',
      () async {
        for (final entry in mines.entries) {
          await expectLockedRecovered(
            lockedMineDocument('frozenBasin', entry.value),
          );
        }
      },
    );

    test('locked-planet normalization cannot hide numeric full HP', () async {
      await expectLockedRecovered(
        lockedMineDocument('frozenBasin', {
          'remainingHp': 80.0,
          'refillAtUtc': null,
          'everExhausted': false,
        }, stage: MiningSiteStage.built),
      );
    });
  });

  group('invalid saves reset to initial with recovery flag', () {
    Future<void> expectRecovered(
      Map<String, Object?> raw, {
      String? reason,
    }) async {
      if (reason != null) {
        expect(
          () => MiningSaveRepository().decodeForTesting(jsonEncode(raw)),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains(reason),
            ),
          ),
        );
      }
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.state, MiningSave.initial(nowUtc: now));
      expect(result.recoveredFromInvalidSave, isTrue);
      expect(result.wasMissing, isFalse);
    }

    /// Edits one field of one site on a complete, exact-key document so the
    /// decoder reaches the rule under test instead of the site-key check.
    Map<String, Object?> withSite(
      Map<String, Object?> raw,
      String siteId,
      void Function(Map<String, Object?> site) mutate,
    ) {
      final sites = Map<String, Object?>.from(
        raw['sites']! as Map<String, Object?>,
      );
      final site = Map<String, Object?>.from(
        sites[siteId]! as Map<String, Object?>,
      );
      mutate(site);
      sites[siteId] = site;
      raw['sites'] = sites;
      return raw;
    }

    Map<String, Object?> withSiteStage(
      Map<String, Object?> raw,
      String siteId,
      String stage,
    ) => withSite(raw, siteId, (site) => site['stage'] = stage);

    test('root keys must be exact', () async {
      final missing = _rawDocument(nowUtc: now)..remove('sites');
      await expectRecovered(missing);

      final extra = _rawDocument(nowUtc: now)..['extra'] = true;
      await expectRecovered(extra);
    });

    test('surveyed planet ids round-trip empty and non-empty', () async {
      final repository = MiningSaveRepository();
      final empty = MiningSave.initial(nowUtc: now);
      await repository.save(empty);
      final loadedEmpty = await repository.load(nowUtc: now);
      expect(loadedEmpty.recoveredFromInvalidSave, isFalse);
      expect(loadedEmpty.state, empty);
      expect(loadedEmpty.state.surveyedPlanetIds, isEmpty);

      final surveyed = empty.copyWith(
        surveyedPlanetIds: {MiningPlanetId.lunarFrontier},
      );
      await repository.save(surveyed);
      final loaded = await repository.load(nowUtc: now);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, surveyed);
      expect(loaded.state.surveyedPlanetIds, {MiningPlanetId.lunarFrontier});
      expect(loaded.state.toJson()['surveyedPlanetIds'], ['lunarFrontier']);
    });

    test('surveyed planet ids must be strict', () async {
      await expectRecovered(
        _rawDocument(nowUtc: now)..remove('surveyedPlanetIds'),
        reason: 'surveyedPlanetIds',
      );
      await expectRecovered(
        _rawDocument(nowUtc: now)..['surveyedPlanetIds'] = 'lunarFrontier',
        reason: 'must be a list',
      );
      await expectRecovered(
        _rawDocument(nowUtc: now)..['surveyedPlanetIds'] = ['venus'],
        reason: 'unknown planet id',
      );
      await expectRecovered(
        _rawDocument(nowUtc: now)
          ..['surveyedPlanetIds'] = ['lunarFrontier', 'lunarFrontier'],
        reason: 'must not contain duplicates',
      );
      await expectRecovered(
        _rawDocument(nowUtc: now)..['surveyedPlanetIds'] = ['homeworld'],
        reason: 'cannot be both unlocked and surveyed',
      );
      await expectRecovered(
        _rawDocument(nowUtc: now)..['surveyedPlanetIds'] = ['ioFrontier'],
        reason: 'must have a route to a held planet',
      );
    });

    test('a surveyed successor beside a held body loads cleanly', () async {
      final raw = _rawDocument(nowUtc: now)
        ..['surveyedPlanetIds'] = ['lunarFrontier'];
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });
      final loaded = await MiningSaveRepository().load(nowUtc: now);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state.surveyedPlanetIds, {MiningPlanetId.lunarFrontier});
    });

    test('docks must use exact planet and bay enum names', () async {
      final missingPlanet = _rawDocument(nowUtc: now);
      (missingPlanet['docks']! as Map<String, Object?>).remove('marsFrontier');
      await expectRecovered(missingPlanet);

      final extraPlanet = _rawDocument(nowUtc: now);
      final extraPlanetDocks = Map<String, Object?>.from(
        extraPlanet['docks']! as Map<String, Object?>,
      );
      extraPlanetDocks['venus'] = <String, Object?>{};
      extraPlanet['docks'] = extraPlanetDocks;
      await expectRecovered(extraPlanet);

      final missingBay = _rawDocument(nowUtc: now);
      final missingBayHomeworld =
          (missingBay['docks']! as Map<String, Object?>)['homeworld']!
              as Map<String, Object?>;
      missingBayHomeworld.remove('b4');
      await expectRecovered(missingBay);

      final extraBay = _rawDocument(nowUtc: now);
      ((extraBay['docks']! as Map<String, Object?>)['homeworld']!
              as Map<String, Object?>)['b5'] =
          null;
      await expectRecovered(extraBay);

      final invalidDockTier = _rawDocument(nowUtc: now);
      ((invalidDockTier['docks']! as Map<String, Object?>)['homeworld']!
              as Map<String, Object?>)['b1'] =
          't6';
      await expectRecovered(invalidDockTier);
    });

    test(
      'sites use exact site enum names and strict placement entries',
      () async {
        final missingSite = _rawDocument(nowUtc: now);
        (missingSite['sites']! as Map<String, Object?>).remove('cobaltChasm');
        await expectRecovered(missingSite);

        final extraSite = _rawDocument(nowUtc: now);
        (extraSite['sites']! as Map<String, Object?>)['venus'] =
            <String, Object?>{};
        await expectRecovered(extraSite);

        final missingField = _rawDocument(nowUtc: now);
        ((missingField['sites']! as Map<String, Object?>)['landingBasin']!
                as Map<String, Object?>)
            .remove('commissioned');
        await expectRecovered(missingField);

        final extraField = _rawDocument(nowUtc: now);
        ((extraField['sites']! as Map<String, Object?>)['landingBasin']!
                as Map<String, Object?>)['extra'] =
            true;
        await expectRecovered(extraField);

        final missingPlacements = _rawDocument(nowUtc: now);
        ((missingPlacements['sites']! as Map<String, Object?>)['landingBasin']!
                as Map<String, Object?>)
            .remove('rigPlacements');
        await expectRecovered(missingPlacements);

        final nonListPlacements = _rawDocument(nowUtc: now);
        ((nonListPlacements['sites']! as Map<String, Object?>)['landingBasin']!
                as Map<String, Object?>)['rigPlacements'] =
            {};
        await expectRecovered(nonListPlacements);

        final extraPlacementField = _rawDocument(nowUtc: now);
        ((extraPlacementField['sites']!
                as Map<String, Object?>)['landingBasin']!
            as Map<String, Object?>)['rigPlacements'] = [
          {
            'tier': 't1',
            'x': _landingRigCell.x,
            'y': _landingRigCell.y,
            'extra': true,
          },
        ];
        await expectRecovered(extraPlacementField);
      },
    );

    final cases = <String, Map<String, Object?>>{
      'negative cash': _rawDocument(nowUtc: now)..['cash'] = -5,
      'non-int cash': _rawDocument(nowUtc: now)..['cash'] = 100.5,
      'missing root field relaunchCount': _rawDocument(nowUtc: now)
        ..remove('relaunchCount'),
      'negative relaunchCount': _rawDocument(nowUtc: now)
        ..['relaunchCount'] = -1,
      'non-int relaunchCount': _rawDocument(nowUtc: now)
        ..['relaunchCount'] = 1.5,
      'string relaunchCount': _rawDocument(nowUtc: now)
        ..['relaunchCount'] = '1',
      'missing root field lastAccruedAtUtc': _rawDocument(nowUtc: now)
        ..remove('lastAccruedAtUtc'),
      'malformed timestamp': _rawDocument(nowUtc: now)
        ..['lastAccruedAtUtc'] = 'not-a-date',
      'non-UTC timestamp': _rawDocument(nowUtc: now)
        ..['lastAccruedAtUtc'] = '2026-08-27T12:00:00',
      'missing technology field': _rawDocument(nowUtc: now)
        ..remove('technology'),
      'technology with unknown field': _rawDocument(nowUtc: now)
        ..['technology'] = {
          'extraction': 0,
          'logistics': 0,
          'surveying': 0,
          'unknown': 0,
        },
      'negative technology level': _rawDocument(nowUtc: now)
        ..['technology'] = {'extraction': -1, 'logistics': 0, 'surveying': 0},
      'non-int technology level': _rawDocument(
        nowUtc: now,
      )..['technology'] = {'extraction': 'one', 'logistics': 0, 'surveying': 0},
      'technology level above 5': _rawDocument(nowUtc: now)
        ..['technology'] = {'extraction': 6, 'logistics': 0, 'surveying': 0},
      'empty unlocked planet list': _rawDocument(nowUtc: now)
        ..['unlockedPlanetIds'] = <String>[],
      'duplicate unlocked planet': _rawDocument(nowUtc: now)
        ..['unlockedPlanetIds'] = ['homeworld', 'homeworld'],
      'unknown unlocked planet': _rawDocument(nowUtc: now)
        ..['unlockedPlanetIds'] = ['homeworld', 'bogus'],
      'unknown active planet': _rawDocument(nowUtc: now)
        ..['activePlanetId'] = 'bogus',
      'active planet not unlocked': _rawDocument(nowUtc: now)
        ..['activePlanetId'] = 'lunarFrontier',
      'Homeworld is not unlocked': _rawDocument(nowUtc: now)
        ..['unlockedPlanetIds'] = ['lunarFrontier']
        ..['activePlanetId'] = 'lunarFrontier',
      'unlocked planet prerequisite missing': _rawDocument(nowUtc: now)
        ..['unlockedPlanetIds'] = ['homeworld', 'marsFrontier']
        ..['activePlanetId'] = 'homeworld',
      'locked planet has a rig': _rawDocument(nowUtc: now)
        ..['docks'] = {
          ...(_rawDocument(nowUtc: now)['docks']! as Map<String, Object?>),
          'lunarFrontier': {'b1': 't1', 'b2': null, 'b3': null, 'b4': null},
        },
      'pre-Io twelve-site save': _rawDocument(nowUtc: now)
        ..['docks'] = {
          ...(_rawDocument(nowUtc: now)['docks']! as Map<String, Object?>),
        }
        ..['sites'] = {
          ...(_rawDocument(nowUtc: now)['sites']! as Map<String, Object?>),
        }
        ..update('docks', (docks) {
          (docks! as Map<String, Object?>).remove('ioFrontier');
          return docks;
        })
        ..update('sites', (sites) {
          (sites! as Map<String, Object?>)
            ..remove('sulfurFlats')
            ..remove('cinnabarVents')
            ..remove('osmiumCaldera');
          return sites;
        }),
      'Ceres unlocked without Mars': _rawDocument(nowUtc: now)
        ..['unlockedPlanetIds'] = [
          'homeworld',
          'lunarFrontier',
          'ceresFrontier',
        ]
        ..['activePlanetId'] = 'homeworld',
      'locked Ceres has a docked rig': _rawDocument(nowUtc: now)
        ..['docks'] = {
          ...(_rawDocument(nowUtc: now)['docks']! as Map<String, Object?>),
          'ceresFrontier': {'b1': 't1', 'b2': null, 'b3': null, 'b4': null},
        },
      'locked Io has a docked rig': _rawDocument(nowUtc: now)
        ..['docks'] = {
          ...(_rawDocument(nowUtc: now)['docks']! as Map<String, Object?>),
          'ioFrontier': {'b1': 't1', 'b2': null, 'b3': null, 'b4': null},
        },
      'negative cargo': withSite(
        _rawDocument(nowUtc: now),
        'landingBasin',
        (site) => site['storedAmount'] = -1,
      ),
      'non-numeric cargo': withSite(
        _rawDocument(nowUtc: now),
        'landingBasin',
        (site) => site['storedAmount'] = 'abc',
      ),
    };

    cases.forEach((name, raw) {
      test(name, () => expectRecovered(raw));
    });

    test('a locked planet rejects a built site for that reason', () async {
      for (final (siteId, planetName) in [
        ('nickelShoals', 'Ceres Frontier'),
        ('sulfurFlats', 'Io Frontier'),
      ]) {
        await expectRecovered(
          withSiteStage(_rawDocument(nowUtc: now), siteId, 'built'),
          reason:
              '$planetName sites must be prospect and pristine while the '
              'planet is locked',
        );
      }
    });

    test(
      'a locked planet rejects a non-pristine prospect for that reason',
      () async {
        await expectRecovered(
          withSite(
            _rawDocument(nowUtc: now),
            'frozenBasin',
            (site) => site['storedAmount'] = 1,
          ),
          reason: 'unbuilt site frozenBasin must be pristine',
        );
      },
    );

    test('a locked site rejects commissioning for that reason', () async {
      await expectRecovered(
        withSite(
          _rawDocument(nowUtc: now),
          'carbonRidge',
          (site) => site['commissioned'] = true,
        ),
        reason: 'unbuilt site carbonRidge must be pristine',
      );
    });

    test(
      'an unlocked planet rejects an unbuilt first site for that reason',
      () async {
        await expectRecovered(
          _rawDocument(nowUtc: now)
            ..['unlockedPlanetIds'] = ['homeworld', 'lunarFrontier']
            ..['activePlanetId'] = 'lunarFrontier',
          reason: 'Frozen Basin must be built with Lunar Frontier',
        );
      },
    );

    test('the old unlocked key clean-resets', () async {
      final raw = withSite(_rawDocument(nowUtc: now), 'landingBasin', (site) {
        site.remove('stage');
        site['unlocked'] = true;
      });
      await expectRecovered(
        raw,
        reason: 'site landingBasin keys must be exactly',
      );
    });

    test('an unknown stage string clean-resets', () async {
      await expectRecovered(
        withSiteStage(_rawDocument(nowUtc: now), 'carbonRidge', 'locked'),
        reason: 'site carbonRidge has unknown stage locked',
      );
    });

    test('a non-string stage clean-resets', () async {
      await expectRecovered(
        withSite(
          _rawDocument(nowUtc: now),
          'carbonRidge',
          (site) => site['stage'] = 1,
        ),
        reason: 'site carbonRidge stage must be a string',
      );
    });

    test('a surveyed site with cargo clean-resets', () async {
      await expectRecovered(
        withSite(
          _rawDocument(nowUtc: now),
          'carbonRidge',
          (site) => site
            ..['stage'] = 'surveyed'
            ..['storedAmount'] = 1,
        ),
        reason: 'unbuilt site carbonRidge must be pristine',
      );
    });

    test('a surveyed site with rigs clean-resets', () async {
      await expectRecovered(
        withSite(
          _rawDocument(nowUtc: now),
          'carbonRidge',
          (site) => site
            ..['stage'] = 'surveyed'
            ..['rigPlacements'] = [
              {
                'tier': 't1',
                'x': _carbonRidgeRigCell.x,
                'y': _carbonRidgeRigCell.y,
              },
            ],
        ),
        reason: 'unbuilt site carbonRidge must be pristine',
      );
    });

    test('a surveyed site on a locked planet clean-resets', () async {
      await expectRecovered(
        withSiteStage(_rawDocument(nowUtc: now), 'nickelShoals', 'surveyed'),
        reason:
            'Ceres Frontier sites must be prospect and pristine while the '
            'planet is locked',
      );
    });

    test('a commissioned site that is not built clean-resets', () async {
      await expectRecovered(
        withSite(
          _rawDocument(nowUtc: now),
          'carbonRidge',
          (site) => site
            ..['stage'] = 'surveyed'
            ..['commissioned'] = true,
        ),
        reason: 'unbuilt site carbonRidge must be pristine',
      );
    });

    test('a surveyed or built site requires its previous site built', () async {
      for (final graniteStage in ['surveyed', 'built']) {
        await expectRecovered(
          withSiteStage(
            _rawDocument(nowUtc: now),
            'graniteCrater',
            graniteStage,
          ),
          reason: 'Granite Crater requires Carbon Ridge',
        );
      }
    });

    test('a built previous site satisfies the prerequisite', () async {
      for (final graniteStage in ['surveyed', 'built']) {
        final raw = withSiteStage(
          withSiteStage(_rawDocument(nowUtc: now), 'carbonRidge', 'built'),
          'graniteCrater',
          graniteStage,
        );
        SharedPreferences.setMockInitialValues({
          MiningSaveRepository.saveKey: jsonEncode(raw),
        });

        final result = await MiningSaveRepository().load(nowUtc: now);

        expect(result.recoveredFromInvalidSave, isFalse, reason: graniteStage);
        expect(
          result.state.sites[MiningSiteId.graniteCrater]!.stage.name,
          graniteStage,
        );
      }
    });
  });

  group('rig placement decoding', () {
    Map<String, Object?> rawWithLandingPlacements(
      List<Object?> placements, {
      int surveying = 5,
    }) {
      final raw = _rawDocument(nowUtc: now);
      final technology = Map<String, Object?>.from(
        raw['technology']! as Map<String, Object?>,
      )..['surveying'] = surveying;
      final sites = Map<String, Object?>.from(
        raw['sites']! as Map<String, Object?>,
      );
      final landing =
          Map<String, Object?>.from(
              sites[MiningSiteId.landingBasin.name]! as Map<String, Object?>,
            )
            ..['stage'] = 'built'
            ..['commissioned'] = false
            ..['rigPlacements'] = placements;
      sites[MiningSiteId.landingBasin.name] = landing;
      raw['technology'] = technology;
      raw['sites'] = sites;
      return raw;
    }

    Future<void> expectRecovered(Map<String, Object?> raw) async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });
      final result = await MiningSaveRepository().load(nowUtc: now);
      expect(result.recoveredFromInvalidSave, isTrue);
      expect(result.state, MiningSave.initial(nowUtc: now));
    }

    test(
      'invalid rig placements recover through the strict boundary',
      () async {
        final surveyedCells = deployableMiningCells(_landingSite, openBands: 2);
        final invalid = <Map<String, Object?>>[
          rawWithLandingPlacements([
            {'tier': 't1', 'x': _landingRigCell.x, 'y': _landingRigCell.y},
            {'tier': 't2', 'x': _landingRigCell.x, 'y': _landingRigCell.y},
          ]),
          rawWithLandingPlacements([
            {'tier': 't1', 'x': -1, 'y': 0},
          ]),
          // A structurally legal deeper-band placement still decodes here;
          // the derived-depth/history rejection lives in the next step.

          rawWithLandingPlacements([
            for (final cell in surveyedCells.take(5))
              {'tier': 't1', 'x': cell.x, 'y': cell.y},
          ], surveying: 2),
          rawWithLandingPlacements([
            {'tier': 't9', 'x': _landingRigCell.x, 'y': _landingRigCell.y},
          ]),
          rawWithLandingPlacements([
            {'tier': 't1', 'x': _landingRigCell.x + .5, 'y': _landingRigCell.y},
          ]),
        ];

        for (final raw in invalid) {
          await expectRecovered(raw);
        }
      },
    );

    test('legacy rigByNode site shape recovers as incompatible', () async {
      final raw = _rawDocument(nowUtc: now);
      final sites = Map<String, Object?>.from(
        raw['sites']! as Map<String, Object?>,
      );
      final landing =
          Map<String, Object?>.from(
              sites[MiningSiteId.landingBasin.name]! as Map<String, Object?>,
            )
            ..remove('rigPlacements')
            ..['rigByNode'] = {'n1': 't1', 'n2': null, 'n3': null, 'n4': null};
      sites[MiningSiteId.landingBasin.name] = landing;
      raw['sites'] = sites;

      await expectRecovered(raw);
    });

    test('round-trips two rigs sharing one seam at its width cap', () async {
      final site = _content.site(MiningSiteId.landingBasin);
      final target = site.deposits.firstWhere((deposit) => deposit.size == 2);
      final cells = site.perimeterCellsByDeposit[target]!.toList();
      expect(cells.length, greaterThanOrEqualTo(2));
      final initial = MiningSave.initial(nowUtc: now);
      final state = initial.copyWith(
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
              .copyWith(
                commissioned: false,
                mines: minesOpenedThrough(2),
                rigPlacements: [
                  MiningRigPlacement(tier: RigTier.t1, cell: cells[0]),
                  MiningRigPlacement(tier: RigTier.t2, cell: cells[1]),
                ],
              ),
        },
      );
      final repository = MiningSaveRepository();

      await repository.save(state);
      final loaded = await repository.load(nowUtc: now);

      expect(loaded.state, state);
      expect(loaded.recoveredFromInvalidSave, isFalse);
      final loadedLanding = loaded.state.sites[MiningSiteId.landingBasin]!;
      expect(
        SiteMiningLayout.of(
          content: _content,
          site: site,
          progress: loadedLanding,
        ).openBands,
        greaterThanOrEqualTo(2),
      );
      final placement = loadedLanding.rigPlacements.first;
      expect(
        uniqueAdjacentDeposit(deposits: site.deposits, cell: placement.cell),
        target,
      );
    });

    test('rejects a second rig on a one-cell pocket', () async {
      final target = _landingSite.deposits.first;
      final cells = _landingSite.perimeterCellsByDeposit[target]!.toList();
      final raw = rawWithLandingPlacements([
        {'tier': 't1', 'x': cells[0].x, 'y': cells[0].y},
        {'tier': 't1', 'x': cells[1].x, 'y': cells[1].y},
      ]);

      await expectRecovered(raw);
    });

    test('rejects a third rig on a two-cell seam', () async {
      final target = _landingSite.deposits.firstWhere(
        (deposit) => deposit.size == 2,
      );
      final cells = _landingSite.perimeterCellsByDeposit[target]!.toList();
      expect(cells.length, greaterThanOrEqualTo(3));
      final raw = rawWithLandingPlacements([
        for (final cell in cells.take(3))
          {'tier': 't1', 'x': cell.x, 'y': cell.y},
      ]);

      await expectRecovered(raw);
    });

    test('structurally valid deeper-band placements round-trip', () async {
      final initial = MiningSave.initial(nowUtc: now);
      for (final size in [2, 3]) {
        final target = _landingSite.deposits.firstWhere(
          (deposit) => deposit.size == size,
        );
        final cell = _landingSite.perimeterCellsByDeposit[target]!.first;
        final state = initial.copyWith(
          sites: {
            ...initial.sites,
            MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
                .copyWith(
                  commissioned: false,
                  mines: minesOpenedThrough(size),
                  rigPlacements: [
                    MiningRigPlacement(tier: RigTier.t1, cell: cell),
                  ],
                ),
          },
        );
        final repository = MiningSaveRepository();

        await repository.save(state);
        final loaded = await repository.load(nowUtc: now);

        expect(loaded.recoveredFromInvalidSave, isFalse, reason: 'size $size');
        expect(loaded.state, state, reason: 'size $size');
        expect(
          SiteMiningLayout.of(
            content: _content,
            site: _landingSite,
            progress: loaded.state.sites[MiningSiteId.landingBasin]!,
          ).openBands,
          greaterThanOrEqualTo(size),
          reason: 'size $size target band must be open',
        );
      }
    });

    test('valid placements decode in order into an immutable list', () async {
      final cells = [_landingRigCell, _secondPocketRigCell];
      final raw = rawWithLandingPlacements([
        {'tier': 't1', 'x': cells[0].x, 'y': cells[0].y},
        {'tier': 't2', 'x': cells[1].x, 'y': cells[1].y},
      ]);
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(raw),
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.recoveredFromInvalidSave, isFalse);
      final landing = result.state.sites[MiningSiteId.landingBasin]!;
      expect(landing.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: cells[0]),
        MiningRigPlacement(tier: RigTier.t2, cell: cells[1]),
      ]);
      expect(
        () => landing.rigPlacements.add(
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: const MiningGridCell(5, 10),
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('obsolete Landing Basin placement outside the 12x22 map '
        'resets the whole document', () async {
      // The pre-compact-era placement (16,2) is outside the 12-column
      // compact map, so strict decoding clean-resets the whole document.
      final progressed = _progressedState(now);
      final obsolete = progressed.copyWith(
        sites: {
          ...progressed.sites,
          MiningSiteId.landingBasin: progressed
              .sites[MiningSiteId.landingBasin]!
              .copyWith(
                rigPlacements: const [
                  MiningRigPlacement(
                    tier: RigTier.t1,
                    cell: MiningGridCell(16, 2),
                  ),
                ],
              ),
        },
      );
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: jsonEncode(obsolete.toJson()),
      });

      final result = await MiningSaveRepository().load(nowUtc: now);

      expect(result.recoveredFromInvalidSave, isTrue);
      expect(result.state, MiningSave.initial(nowUtc: now));
    });
  });

  test(
    'save writes only the new mining key and leaves retired keys untouched',
    () async {
      SharedPreferences.setMockInitialValues({
        'horologium.mining.save': 'retired',
        'cash': 999999.0,
        'buildings': <String>['1,1,Gold Mine'],
      });
      await MiningSaveRepository().save(MiningSave.initial(nowUtc: now));

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((k) => k.startsWith('horologium.')).toSet(),
        <String>{MiningSaveRepository.saveKey, 'horologium.mining.save'},
      );
      expect(prefs.getString('horologium.mining.save'), 'retired');
      expect(prefs.getDouble('cash'), 999999.0);
      expect(prefs.getStringList('buildings'), <String>['1,1,Gold Mine']);
    },
  );
}
