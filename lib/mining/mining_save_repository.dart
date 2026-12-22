import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/game/serial_task_queue.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/site_mining_layout.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// One write chain shared by every repository instance, so saves land in call
/// order and a rejection can never repair its cache under a newer write.
/// Reads wait for pending writes through the same chain.
final _writeQueue = SerialTaskQueue(
  (Object error) => debugPrint('Mining save storage operation failed: $error'),
);

/// The mining key as the platform store holds it. The legacy plugin prefixes
/// every preference with `flutter.`, and the app never calls `setPrefix`.
const _storeKeyPrefix = 'flutter.';
const _storeKey = '$_storeKeyPrefix${MiningSaveRepository.saveKey}';

/// The value the backend last confirmed, every candidate a write did not get
/// confirmed, and the store those confirmations describe. Shared by every
/// repository instance with [_writeQueue], so only a queued operation reads or
/// writes them.
///
/// Guarantee: a running process never reports a value its backend did not
/// confirm. The legacy store has no atomic per-key write — every successful
/// write, including an unrelated preference, commits the adapter's whole map —
/// so a rejected candidate the Android adapter published to memory can reach
/// disk through a later unrelated commit, and a process restarted after that
/// commit reads the candidate. There is deliberately no compensating write:
/// rewriting the mining key could clobber an independently accepted save.
Object? _confirmedRaw;
bool _confirmedKnown = false;
final _unconfirmedRaws = <Object>{};
SharedPreferencesStorePlatform? _confirmedStore;

class MiningLoadResult {
  const MiningLoadResult({
    required this.state,
    required this.recoveredFromInvalidSave,
    required this.wasMissing,
  });
  final MiningSave state;
  final bool recoveredFromInvalidSave;

  /// True when no mining save key existed in preferences. The controller uses
  /// this to persist the freshly constructed initial state during
  /// initialization so a quick enter-and-back does not race the menu's
  /// save-presence check against the unawaited dispose checkpoint.
  final bool wasMissing;
}

bool hasExactKeys(Map<String, Object?> map, Set<String> expected) =>
    map.keys.toSet().length == expected.length &&
    map.keys.toSet().containsAll(expected);

class MiningSaveRepository {
  static const saveKey = 'horologium.mergeMining.save';
  static final RegExp _utcDeadlinePattern = RegExp(
    r'^((?:[+-]\d{6})|(?:-?\d{4}))-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})'
    r'(?:\.(\d+))?(Z|[+-]\d{2}:\d{2})$',
  );

  MiningSaveRepository({MiningContentRegistry? content})
    : content = content ?? MiningContentRegistry.stellarMining();

  final MiningContentRegistry content;

  Future<bool> hasSave() =>
      _writeQueue.enqueue(() async => await _readConfirmedRaw() != null);

  Future<MiningLoadResult> load({required DateTime nowUtc}) {
    return _writeQueue.enqueue(() async {
      final raw = await _readConfirmedRaw();
      if (raw == null) {
        return MiningLoadResult(
          state: MiningSave.initial(nowUtc: nowUtc),
          recoveredFromInvalidSave: false,
          wasMissing: true,
        );
      }

      try {
        // Read the value generically: a non-String (e.g. an int left by a
        // corrupted or migrated preference) must route through the recovery
        // boundary rather than letting a cast escape and brick initialization.
        if (raw is! String) {
          throw const FormatException('mining save must be a JSON string');
        }
        return MiningLoadResult(
          state: _decode(jsonDecode(raw)),
          recoveredFromInvalidSave: false,
          wasMissing: false,
        );
      } catch (_) {
        return MiningLoadResult(
          state: MiningSave.initial(nowUtc: nowUtc),
          recoveredFromInvalidSave: true,
          wasMissing: false,
        );
      }
    });
  }

  /// Exposes the strict decoder [load] uses so tests can assert which rule
  /// rejected a malformed save document.
  @visibleForTesting
  MiningSave decodeForTesting(String raw) => _decode(jsonDecode(raw));

  Future<void> save(MiningSave state) {
    final encoded = jsonEncode(state.toJson());
    return _writeQueue.enqueue(() async {
      final store = SharedPreferencesStorePlatform.instance;
      _trackStore(store);
      await _rememberStoredRaw(store);
      bool saved;
      try {
        // Write through the same platform store the reads use. The legacy
        // SharedPreferences cache would first read the whole map, which a
        // malformed unrelated preference can fail, blocking gameplay writes.
        saved = await store.setValue('String', _storeKey, encoded);
      } catch (_) {
        _unconfirmedRaws.add(encoded);
        rethrow;
      }
      if (!saved) {
        _unconfirmedRaws.add(encoded);
        throw StateError('Mining save was rejected by SharedPreferences.');
      }
      _confirmedRaw = encoded;
      _confirmedKnown = true;
      _unconfirmedRaws.clear();
    });
  }

  /// The mining value the backend reports. The legacy in-process cache is not
  /// consulted: it records a candidate before the backend accepts it and keeps
  /// it after a rejection. A store that still reports a candidate no write
  /// confirmed (the Android adapter publishes a failed commit to its memory)
  /// has confirmed nothing, so the last confirmed value stands. Every rejected
  /// candidate stays ambiguous until a confirmed observation resolves it, so a
  /// later failure cannot expose an earlier one.
  Future<Object?> _readConfirmedRaw() async {
    final store = SharedPreferencesStorePlatform.instance;
    _trackStore(store);
    Object? raw;
    try {
      raw = await _readStoredRaw(store);
    } catch (_) {
      // A store that cannot answer a read cannot confirm a rejection either.
      if (_confirmedKnown) return _confirmedRaw;
      rethrow;
    }
    if (_observeStoredRaw(raw)) return raw;
    // With no baseline to fall back on the store has confirmed nothing,
    // which is unavailable storage, not a missing save.
    if (_confirmedKnown) return _confirmedRaw;
    throw StateError('Mining save storage is unavailable.');
  }

  /// Records [raw] as confirmed unless a write did not get it confirmed. Reads
  /// and the pre-write snapshot both answer through this rule, so neither can
  /// confirm a rejection the store kept.
  bool _observeStoredRaw(Object? raw) {
    if (_unconfirmedRaws.contains(raw)) return false;
    _confirmedRaw = raw;
    _confirmedKnown = true;
    _unconfirmedRaws.clear();
    return true;
  }

  /// The mining key as the store reports it, read with a key allowlist so that
  /// decoding an unrelated (or malformed) preference cannot break the load.
  Future<Object?> _readStoredRaw(SharedPreferencesStorePlatform store) async {
    Map<String, Object> values;
    try {
      values = await store.getAllWithParameters(
        GetAllParameters(
          filter: PreferencesFilter(
            prefix: _storeKeyPrefix,
            allowList: const {_storeKey},
          ),
        ),
      );
    } on UnimplementedError {
      // An adapter without the scoped API can still answer the whole map.
      values = await store.getAll();
    }
    return values[_storeKey];
  }

  /// Records what the backend held before the first write of this process, so
  /// a rejected first write still reports the real save presence. A store that
  /// still reports a candidate no write confirmed confirms nothing.
  Future<void> _rememberStoredRaw(SharedPreferencesStorePlatform store) async {
    try {
      _observeStoredRaw(await _readStoredRaw(store));
    } catch (_) {
      // Nothing to confirm; the write still reports its own outcome.
    }
  }

  /// A replacement store (tests reinstall one, as `setMockInitialValues` does)
  /// describes a different backend, so earlier confirmations no longer apply.
  void _trackStore(SharedPreferencesStorePlatform store) {
    if (identical(store, _confirmedStore)) return;
    _confirmedStore = store;
    _confirmedRaw = null;
    _confirmedKnown = false;
    _unconfirmedRaws.clear();
  }

  MiningSave _decode(Object? raw) {
    if (raw is! Map<String, Object?>) {
      throw const FormatException('root must be an object');
    }
    if (!hasExactKeys(raw, const {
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
    })) {
      throw const FormatException(
        'root keys must be exactly '
        'cash, lastAccruedAtUtc, technology, unlockedPlanetIds, '
        'surveyedPlanetIds, activePlanetId, docks, sites, relaunchCount, '
        'stockpile',
      );
    }

    final cash = raw['cash'];
    if (cash is! int || cash < 0) {
      throw const FormatException('cash must be a non-negative integer');
    }

    final relaunchCount = raw['relaunchCount'];
    if (relaunchCount is! int || relaunchCount < 0) {
      throw const FormatException(
        'relaunchCount must be a non-negative integer',
      );
    }

    final timestampRaw = raw['lastAccruedAtUtc'];
    if (timestampRaw is! String) {
      throw const FormatException('lastAccruedAtUtc must be a string');
    }
    final timestamp = DateTime.tryParse(timestampRaw);
    if (timestamp == null || !timestamp.isUtc) {
      throw const FormatException('lastAccruedAtUtc must be a UTC timestamp');
    }

    final technology = _decodeTechnology(raw['technology']);
    final unlockedPlanetIds = Set.unmodifiable(
      _decodeUnlockedPlanets(raw['unlockedPlanetIds']),
    );
    final surveyedPlanetIds = Set.unmodifiable(
      _decodeSurveyedPlanets(raw['surveyedPlanetIds']),
    );
    final activePlanetId = _decodePlanetId(raw['activePlanetId']);
    final docks = _decodeDocks(raw['docks']);
    final sites = _decodeSites(raw['sites'], technology, unlockedPlanetIds);
    final stockpile = _decodeStockpile(
      raw['stockpile'],
      discoveredResources(content, sites),
    );
    _validateInvariants(
      activePlanetId: activePlanetId,
      unlockedPlanetIds: unlockedPlanetIds,
      surveyedPlanetIds: surveyedPlanetIds,
      technology: technology,
      docks: docks,
      sites: sites,
    );

    return MiningSave(
      cash: cash,
      lastAccruedAtUtc: timestamp,
      technology: technology,
      unlockedPlanetIds: unlockedPlanetIds,
      surveyedPlanetIds: surveyedPlanetIds,
      activePlanetId: activePlanetId,
      docks: docks,
      sites: sites,
      relaunchCount: relaunchCount,
      stock: stockpile.stock,
      keep: stockpile.keep,
    );
  }

  TechnologyLevels _decodeTechnology(Object? raw) {
    if (raw is! Map<String, Object?>) {
      throw const FormatException('technology must be an object');
    }
    if (!hasExactKeys(raw, const {'extraction', 'logistics', 'surveying'})) {
      throw const FormatException(
        'technology keys must be exactly extraction, logistics, surveying',
      );
    }
    var extraction = 0;
    var logistics = 0;
    var surveying = 0;
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! int ||
          value < 0 ||
          value > MiningContentRegistry.maxTechnologyLevel) {
        throw FormatException(
          'technology ${entry.key} must be an integer in '
          '0..${MiningContentRegistry.maxTechnologyLevel}',
        );
      }
      switch (entry.key) {
        case 'extraction':
          extraction = value;
        case 'logistics':
          logistics = value;
        case 'surveying':
          surveying = value;
      }
    }
    return TechnologyLevels(
      extraction: extraction,
      logistics: logistics,
      surveying: surveying,
    );
  }

  Set<MiningPlanetId> _decodeUnlockedPlanets(Object? raw) {
    if (raw is! List<Object?> || raw.isEmpty) {
      throw const FormatException('unlockedPlanetIds must be a non-empty list');
    }
    final ids = <MiningPlanetId>{};
    for (final item in raw) {
      final id = _decodePlanetId(item);
      if (!ids.add(id)) {
        throw const FormatException(
          'unlockedPlanetIds must not contain duplicates',
        );
      }
    }
    return ids;
  }

  Set<MiningPlanetId> _decodeSurveyedPlanets(Object? raw) {
    if (raw is! List<Object?>) {
      throw const FormatException('surveyedPlanetIds must be a list');
    }
    final ids = <MiningPlanetId>{};
    for (final item in raw) {
      final id = _decodePlanetId(item);
      if (!ids.add(id)) {
        throw const FormatException(
          'surveyedPlanetIds must not contain duplicates',
        );
      }
    }
    return ids;
  }

  MiningPlanetId _decodePlanetId(Object? raw) {
    if (raw is! String) {
      throw const FormatException('planet id must be a string');
    }
    final id = MiningPlanetId.values.asNameMap()[raw];
    if (id == null) {
      throw FormatException('unknown planet id $raw');
    }
    return id;
  }

  Map<MiningPlanetId, Map<DockBayId, RigTier?>> _decodeDocks(Object? raw) {
    if (raw is! Map<String, Object?>) {
      throw const FormatException('docks must be an object');
    }
    final expectedPlanetKeys = MiningPlanetId.values
        .map((id) => id.name)
        .toSet();
    if (!hasExactKeys(raw, expectedPlanetKeys)) {
      throw const FormatException(
        'dock keys must be exactly the authored planet set',
      );
    }

    final expectedBayKeys = DockBayId.values.map((id) => id.name).toSet();
    final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{};
    for (final planetId in MiningPlanetId.values) {
      final planetRaw = raw[planetId.name];
      if (planetRaw is! Map<String, Object?>) {
        throw FormatException('docks ${planetId.name} must be an object');
      }
      if (!hasExactKeys(planetRaw, expectedBayKeys)) {
        throw FormatException(
          'docks ${planetId.name} keys must be exactly b1, b2, b3, b4',
        );
      }
      docks[planetId] = Map.unmodifiable({
        for (final bayId in DockBayId.values)
          bayId: _decodeRigTier(planetRaw[bayId.name]),
      });
    }
    return docks;
  }

  ({Map<ResourceType, int> stock, Map<ResourceType, int?> keep})
  _decodeStockpile(Object? raw, Iterable<ResourceType> discovered) {
    if (raw is! Map<String, Object?>) {
      throw const FormatException('stockpile must be an object');
    }
    final expectedKeys = ResourceType.values
        .map((resource) => resource.name)
        .toSet();
    if (!hasExactKeys(raw, expectedKeys)) {
      throw const FormatException(
        'stockpile keys must be exactly the authored resource set',
      );
    }
    final discoveredSet = discovered.toSet();
    final stock = <ResourceType, int>{};
    final keep = <ResourceType, int?>{};
    for (final resource in ResourceType.values) {
      final entryRaw = raw[resource.name];
      if (entryRaw is! Map<String, Object?>) {
        throw FormatException('stockpile ${resource.name} must be an object');
      }
      if (!hasExactKeys(entryRaw, const {'held', 'keep'})) {
        throw FormatException(
          'stockpile ${resource.name} keys must be exactly held, keep',
        );
      }
      final held = entryRaw['held'];
      if (held is! int || held < 0) {
        throw FormatException(
          'stockpile ${resource.name} held must be a non-negative integer',
        );
      }
      final keepRaw = entryRaw['keep'];
      if (keepRaw != null && (keepRaw is! int || keepRaw < 0)) {
        throw FormatException(
          'stockpile ${resource.name} keep must be null or a non-negative '
          'integer',
        );
      }
      if (!discoveredSet.contains(resource) && (held != 0 || keepRaw != 0)) {
        throw FormatException(
          'undiscovered resource ${resource.name} must have empty stock and '
          'keep 0',
        );
      }
      stock[resource] = held;
      keep[resource] = keepRaw as int?;
    }
    return (stock: stock, keep: keep);
  }

  Map<MiningSiteId, SiteProgress> _decodeSites(
    Object? raw,
    TechnologyLevels technology,
    Set<MiningPlanetId> unlockedPlanetIds,
  ) {
    if (raw is! Map<String, Object?>) {
      throw const FormatException('sites must be an object');
    }
    final expectedSiteKeys = MiningSiteId.values.map((id) => id.name).toSet();
    if (!hasExactKeys(raw, expectedSiteKeys)) {
      throw const FormatException(
        'site keys must be exactly the authored site set',
      );
    }

    final logistics = technology.levelFor(TechnologyTrack.logistics);
    final sites = <MiningSiteId, SiteProgress>{};
    for (final id in MiningSiteId.values) {
      final siteRaw = raw[id.name];
      if (siteRaw is! Map<String, Object?>) {
        throw FormatException('site ${id.name} must be an object');
      }
      if (!hasExactKeys(siteRaw, const {
        'stage',
        'commissioned',
        'storedAmount',
        'rigPlacements',
        'mines',
        'accrualRemainders',
      })) {
        throw FormatException(
          'site ${id.name} keys must be exactly stage, commissioned, '
          'storedAmount, rigPlacements, mines, accrualRemainders',
        );
      }
      final stageRaw = siteRaw['stage'];
      if (stageRaw is! String) {
        throw FormatException('site ${id.name} stage must be a string');
      }
      final stage = MiningSiteStage.values.asNameMap()[stageRaw];
      if (stage == null) {
        throw FormatException('site ${id.name} has unknown stage $stageRaw');
      }
      final isBuilt = stage == MiningSiteStage.built;
      final commissioned = siteRaw['commissioned'];
      if (commissioned is! bool) {
        throw FormatException('site ${id.name} commissioned must be a bool');
      }
      final storedAmount = siteRaw['storedAmount'];
      if (storedAmount is! num || !storedAmount.isFinite || storedAmount < 0) {
        throw FormatException(
          'site ${id.name} storedAmount must be a non-negative number',
        );
      }
      final definition = content.site(id);
      final planetUnlocked = unlockedPlanetIds.contains(
        content.planetForSite(id),
      );
      final remaindersRaw = siteRaw['accrualRemainders'];
      // A non-built site is pristine by contract, so any remainder payload is
      // already invalid: reject it before parsing the exact rationals.
      if (remaindersRaw != null && (!isBuilt || !planetUnlocked)) {
        throw FormatException('unbuilt site ${id.name} cannot have remainders');
      }
      final decodedPlacements = _decodeRigPlacements(
        siteRaw['rigPlacements'],
        definition,
      );
      final rigPlacements = decodedPlacements.placements;
      final contributions = decodedPlacements.contributions;
      final capacity = content.effectiveSiteCapacity(
        id,
        contributions,
        logistics,
      );
      final remainders = _decodeRemainders(
        remaindersRaw,
        definition,
        cargoAllowed: capacity > 0,
      );
      final decodedMines = _decodeMines(
        siteRaw['mines'],
        definition,
        mustBePristine: !isBuilt || !planetUnlocked,
        hpRemainders: remainders?.hp,
      );
      final mines = decodedMines.mines;
      if (!isBuilt &&
          (commissioned ||
              storedAmount != 0 ||
              rigPlacements.isNotEmpty ||
              mines.any((mine) => !mine.isPristine))) {
        throw FormatException('unbuilt site ${id.name} must be pristine');
      }

      final normalizedStored = math.min(storedAmount.toDouble(), capacity);
      final cargoRemainder = remainders?.cargo;
      if (cargoRemainder != null) {
        final projected = storedAmount.toDouble();
        final exact = MiningAmount.decimal(projected) + cargoRemainder;
        if (!exact.isPositive ||
            !(exact < MiningAmount.decimal(capacity)) ||
            exact.projectBelow(capacity) != projected) {
          throw FormatException(
            'site ${id.name} has an invalid cargo remainder',
          );
        }
      }
      final progress = SiteProgress(
        stage: stage,
        commissioned: commissioned,
        storedAmount: normalizedStored,
        rigPlacements: rigPlacements,
        mines: mines,
        cargoRemainder: cargoRemainder,
      );
      // Depth comes from the decoded exhaustion history. The validated
      // placement targets are reused for both checks, so no second spatial
      // evaluation runs here.
      final openBands = SiteMiningLayout.openBandsOf(
        site: definition,
        progress: progress,
      );
      for (final contribution in contributions) {
        if (!isMiningBandOpen(
          footprint: contribution.depositSize,
          openBands: openBands,
        )) {
          throw FormatException(
            'site ${id.name} has a placement in a closed depth band',
          );
        }
        if (contribution.depositSize == MiningBand.motherlode.footprint &&
            !commissioned) {
          throw FormatException(
            'site ${id.name} has a Motherlode placement without commissioning',
          );
        }
      }
      for (var index = 0; index < definition.deposits.length; index++) {
        if (!isMiningBandOpen(
              footprint: definition.deposits[index].size,
              openBands: openBands,
            ) &&
            !decodedMines.pristine[index]) {
          throw FormatException(
            'site ${id.name} mine $index is closed but not pristine',
          );
        }
      }
      if (commissioned &&
          !isMiningBandOpen(
            footprint: MiningBand.motherlode.footprint,
            openBands: openBands,
          )) {
        throw FormatException(
          'site ${id.name} cannot be commissioned without an open Motherlode',
        );
      }
      sites[id] = progress;
    }
    return sites;
  }

  ({MiningAmount? cargo, Map<int, MiningAmount> hp})? _decodeRemainders(
    Object? raw,
    MiningSiteDefinition definition, {
    required bool cargoAllowed,
  }) {
    if (raw == null) return null;
    if (raw is! Map<String, Object?> ||
        !hasExactKeys(raw, const {'cargo', 'hp'}) ||
        raw['hp'] is! Map<String, Object?>) {
      throw const FormatException('invalid accrual remainders object');
    }
    // Validate every HP key, its authored eligibility and its payload type for
    // the whole site before any rational is parsed, so a mixed payload rejects
    // structurally even when its cargo field is crafted.
    final hpRaw = raw['hp']! as Map<String, Object?>;
    final hpTokens = <int, String>{};
    for (final entry in hpRaw.entries) {
      final index = int.tryParse(entry.key);
      if (index == null ||
          index < 0 ||
          index >= MiningContentRegistry.minesPerSite ||
          '$index' != entry.key) {
        throw const FormatException('invalid HP remainder index');
      }
      if (content.maxMineHp(definition.id, index) == null) {
        throw FormatException(
          'site ${definition.id.name} mine $index is unlimited and cannot '
          'have an HP remainder',
        );
      }
      final value = entry.value;
      if (value is! String) {
        throw FormatException(
          'site ${definition.id.name} mine $index HP remainder must be a '
          'rational string',
        );
      }
      hpTokens[index] = value;
    }
    final cargoRaw = raw['cargo'];
    if (!cargoAllowed && cargoRaw != null) {
      throw FormatException(
        'site ${definition.id.name} cannot have a cargo remainder without '
        'cargo capacity',
      );
    }
    final cargo = cargoRaw == null
        ? null
        : MiningAmount.readRemainder(cargoRaw);
    final hp = <int, MiningAmount>{
      for (final entry in hpTokens.entries)
        entry.key: MiningAmount.readRemainder(entry.value),
    };
    if (cargo == null && hp.isEmpty) {
      throw const FormatException('empty accrual remainders must be null');
    }
    return (cargo: cargo, hp: hp);
  }

  ({List<MineProgress> mines, List<bool> pristine}) _decodeMines(
    Object? raw,
    MiningSiteDefinition definition, {
    required bool mustBePristine,
    Map<int, MiningAmount>? hpRemainders,
  }) {
    if (raw is! List<Object?>) {
      throw FormatException('site ${definition.id.name} mines must be a list');
    }
    if (raw.length != MiningContentRegistry.minesPerSite) {
      throw FormatException(
        'site ${definition.id.name} mines must have exactly '
        '${MiningContentRegistry.minesPerSite} entries',
      );
    }

    final decoded = <MineProgress>[];
    final pristine = <bool>[];
    for (var index = 0; index < raw.length; index++) {
      final mine = _decodeMine(
        raw[index],
        definition,
        index,
      ).copyWith(hpRemainder: hpRemainders?[index]);
      if (mustBePristine && !mine.isPristine) {
        throw FormatException(
          'site ${definition.id.name} mine $index must be pristine while '
          'not built',
        );
      }
      // Captured before normalization: closed bands accept only the canonical
      // null-HP pristine form, exactly like MineProgress.isPristine.
      pristine.add(mine.isPristine);
      decoded.add(_normalizeMine(mine, definition, index));
    }
    return (
      mines: List<MineProgress>.unmodifiable(decoded),
      pristine: pristine,
    );
  }

  MineProgress _decodeMine(
    Object? raw,
    MiningSiteDefinition definition,
    int index,
  ) {
    final label = 'site ${definition.id.name} mine $index';
    if (raw is! Map<String, Object?>) {
      throw FormatException('$label must be an object');
    }
    if (!hasExactKeys(raw, const {
      'remainingHp',
      'refillAtUtc',
      'everExhausted',
    })) {
      throw FormatException(
        '$label keys must be exactly remainingHp, refillAtUtc, everExhausted',
      );
    }

    final remainingRaw = raw['remainingHp'];
    double? remainingHp;
    if (remainingRaw != null) {
      if (remainingRaw is! num || !remainingRaw.isFinite || remainingRaw < 0) {
        throw FormatException(
          '$label remainingHp must be null or a finite non-negative number',
        );
      }
      remainingHp = remainingRaw.toDouble();
    }

    final refillRaw = raw['refillAtUtc'];
    DateTime? refillAtUtc;
    if (refillRaw != null) {
      if (refillRaw is! String) {
        throw FormatException('$label refillAtUtc must be null or a string');
      }
      final parsed = _parseUtcDeadline(refillRaw);
      if (parsed == null) {
        throw FormatException('$label refillAtUtc must be a UTC timestamp');
      }
      refillAtUtc = parsed;
    }

    final everExhausted = raw['everExhausted'];
    if (everExhausted is! bool) {
      throw FormatException('$label everExhausted must be a bool');
    }

    return MineProgress(
      remainingHp: remainingHp,
      refillAtUtc: refillAtUtc,
      everExhausted: everExhausted,
    );
  }

  /// Parses an ISO-8601 UTC timestamp without accepting calendar rollover.
  /// DateTime.tryParse normalizes e.g. November 31 to December 1, which would
  /// silently turn an invalid save into a valid one.
  DateTime? _parseUtcDeadline(String raw) {
    final match = _utcDeadlinePattern.firstMatch(raw);
    if (match == null) return null;

    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6)!);
    if (month < 1 || month > 12) return null;
    if (day < 1 || day > _daysInMonth(year, month)) return null;
    if (hour > 23 || minute > 59 || second > 59) return null;

    final zone = match.group(8)!;
    if (zone != 'Z') {
      final offsetHours = int.parse(zone.substring(1, 3));
      final offsetMinutes = int.parse(zone.substring(4, 6));
      if (offsetHours > 23 || offsetMinutes > 59) return null;
    }

    // The components are checked above, so tryParse cannot normalize an
    // invalid calendar date. It also handles Dart's full DateTime range,
    // including +275760-09-13 (the maximum UTC instant), without constructing
    // an out-of-range intermediate date.
    final parsed = DateTime.tryParse(raw);
    if (parsed == null || !parsed.isUtc) return null;
    return parsed;
  }

  int _daysInMonth(int year, int month) => switch (month) {
    2 => (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28,
    4 || 6 || 9 || 11 => 30,
    _ => 31,
  };

  MineProgress _normalizeMine(
    MineProgress mine,
    MiningSiteDefinition definition,
    int index,
  ) {
    final label = 'site ${definition.id.name} mine $index';
    final maxHp = content.maxMineHp(definition.id, index);
    if (maxHp != null && (!maxHp.isFinite || maxHp <= 0)) {
      throw FormatException(
        '$label authored max HP must be positive and finite',
      );
    }
    if (maxHp == null) {
      if (!mine.isPristine) {
        throw FormatException('$label is unlimited and must stay pristine');
      }
      return mine;
    }

    final remainingHp = mine.remainingHp;
    final remainder = mine.hpRemainder;
    if (remainder != null) {
      if (remainingHp == null || remainingHp == 0 || mine.refillAtUtc != null) {
        throw FormatException('$label cannot have an HP remainder');
      }
      final exact = MiningAmount.decimal(remainingHp) + remainder;
      if (!exact.isPositive ||
          !(exact < MiningAmount.decimal(maxHp)) ||
          exact.projectBelow(maxHp) != remainingHp) {
        throw FormatException('$label has an invalid HP remainder');
      }
      return mine;
    }
    if (remainingHp == null) {
      if (mine.refillAtUtc != null) {
        throw FormatException('$label full mine must have no refill deadline');
      }
      return mine;
    }
    if (remainingHp == 0) {
      if (mine.refillAtUtc == null) {
        throw FormatException('$label dry mine needs a refill deadline');
      }
      if (!mine.everExhausted) {
        throw FormatException('$label dry mine needs exhaustion history');
      }
      return mine;
    }
    if (mine.refillAtUtc != null) {
      throw FormatException('$label working mine must have no refill deadline');
    }
    if (remainingHp >= maxHp) {
      return MineProgress(everExhausted: mine.everExhausted);
    }
    return mine;
  }

  ({
    List<MiningRigPlacement> placements,
    List<MiningRigContribution> contributions,
  })
  _decodeRigPlacements(Object? raw, MiningSiteDefinition definition) {
    if (raw is! List<Object?>) {
      throw FormatException(
        'site ${definition.id.name} rigPlacements must be a list',
      );
    }
    if (raw.length > MiningContentRegistry.maxDeployedRigsPerSite) {
      throw FormatException(
        'site ${definition.id.name} deploys more than '
        '${MiningContentRegistry.maxDeployedRigsPerSite} rigs',
      );
    }
    final decoded = <MiningRigPlacement>[];
    final contributions = <MiningRigContribution>[];
    for (final entryRaw in raw) {
      if (entryRaw is! Map<String, Object?>) {
        throw FormatException(
          'site ${definition.id.name} rig placement must be an object',
        );
      }
      if (!hasExactKeys(entryRaw, const {'tier', 'x', 'y'})) {
        throw FormatException(
          'site ${definition.id.name} rig placement keys must be exactly '
          'tier, x, y',
        );
      }
      final tierRaw = entryRaw['tier'];
      if (tierRaw is! String) {
        throw FormatException(
          'site ${definition.id.name} rig placement tier must be a string',
        );
      }
      final tier = RigTier.values.asNameMap()[tierRaw];
      if (tier == null) {
        throw FormatException('unknown rig tier $tierRaw');
      }
      final x = entryRaw['x'];
      final y = entryRaw['y'];
      if (x is! int || y is! int) {
        throw FormatException(
          'site ${definition.id.name} rig placement x/y must be integers',
        );
      }
      final cell = MiningGridCell(x, y);
      final result = evaluateMiningPlacement(
        gridWidth: definition.gridWidth,
        gridHeight: definition.gridHeight,
        deposits: definition.deposits,
        occupiedRigCells: decoded.map((placement) => placement.cell),
        candidate: cell,
        // Structural validation always sees every band; the depth/history
        // rules decode the derived openBands next.
        openBands: MiningBand.values.length,
        maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
      );
      if (!result.isAllowed) {
        throw FormatException(
          'Invalid rig placement for ${definition.id.name}: ${result.rejection}',
        );
      }
      decoded.add(MiningRigPlacement(tier: tier, cell: cell));
      // Reuse the validated target for weighted capacity and the depth check.
      contributions.add((tier: tier, depositSize: result.target!.size));
    }
    return (placements: decoded, contributions: contributions);
  }

  RigTier? _decodeRigTier(Object? raw) {
    if (raw == null) {
      return null;
    }
    if (raw is! String) {
      throw const FormatException('rig tier must be null or a string');
    }
    final tier = RigTier.values.asNameMap()[raw];
    if (tier == null) {
      throw FormatException('unknown rig tier $raw');
    }
    return tier;
  }

  void _validateInvariants({
    required MiningPlanetId activePlanetId,
    required Set<MiningPlanetId> unlockedPlanetIds,
    required Set<MiningPlanetId> surveyedPlanetIds,
    required TechnologyLevels technology,
    required Map<MiningPlanetId, Map<DockBayId, RigTier?>> docks,
    required Map<MiningSiteId, SiteProgress> sites,
  }) {
    if (!unlockedPlanetIds.contains(activePlanetId)) {
      throw const FormatException(
        'activePlanetId must be one of unlockedPlanetIds',
      );
    }
    if (!unlockedPlanetIds.contains(MiningPlanetId.homeworld)) {
      throw const FormatException('Homeworld must always be unlocked');
    }
    for (final id in surveyedPlanetIds) {
      if (unlockedPlanetIds.contains(id)) {
        throw FormatException(
          '${content.planet(id).name} cannot be both unlocked and surveyed',
        );
      }
      if (!content.hasRouteToAny(id, unlockedPlanetIds)) {
        throw FormatException(
          '${content.planet(id).name} must have a route to a held planet',
        );
      }
    }

    for (final planet in content.planets.values) {
      final planetUnlocked = unlockedPlanetIds.contains(planet.id);
      final planetDocks = docks[planet.id]!;
      if (!planetUnlocked && planetDocks.values.any((tier) => tier != null)) {
        throw FormatException(
          '${planet.name} docks must be empty while the planet is locked',
        );
      }
      final firstSite = planet.sites.first;
      if (planetUnlocked && !sites[firstSite.id]!.isBuilt) {
        throw FormatException(
          '${firstSite.name} must be built with ${planet.name}',
        );
      }
      final requiredPlanet = planet.unlockRequiredMasteryPlanetId;
      if (planetUnlocked &&
          requiredPlanet != null &&
          !unlockedPlanetIds.contains(requiredPlanet)) {
        throw FormatException(
          '${planet.name} requires ${content.planet(requiredPlanet).name}',
        );
      }

      for (final definition in planet.sites) {
        final progress = sites[definition.id]!;
        if (!planetUnlocked &&
            (progress.stage != MiningSiteStage.prospect ||
                progress.commissioned ||
                progress.storedAmount != 0 ||
                progress.rigPlacements.isNotEmpty ||
                progress.mines.any((mine) => !mine.isPristine))) {
          throw FormatException(
            '${planet.name} sites must be prospect and pristine while the '
            'planet is locked',
          );
        }
        final requiredSite = definition.requiredSite;
        if (progress.stage != MiningSiteStage.prospect &&
            requiredSite != null &&
            !sites[requiredSite]!.isBuilt) {
          throw FormatException(
            '${definition.name} requires ${content.site(requiredSite).name}',
          );
        }
      }
    }
  }
}
