import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';

class TechnologyLevels {
  const TechnologyLevels({
    this.extraction = 0,
    this.logistics = 0,
    this.surveying = 0,
  });

  final int extraction;
  final int logistics;
  final int surveying;

  int levelFor(TechnologyTrack track) {
    switch (track) {
      case TechnologyTrack.extraction:
        return extraction;
      case TechnologyTrack.logistics:
        return logistics;
      case TechnologyTrack.surveying:
        return surveying;
    }
  }

  TechnologyLevels withLevel(TechnologyTrack track, int level) {
    switch (track) {
      case TechnologyTrack.extraction:
        return TechnologyLevels(
          extraction: level,
          logistics: logistics,
          surveying: surveying,
        );
      case TechnologyTrack.logistics:
        return TechnologyLevels(
          extraction: extraction,
          logistics: level,
          surveying: surveying,
        );
      case TechnologyTrack.surveying:
        return TechnologyLevels(
          extraction: extraction,
          logistics: logistics,
          surveying: level,
        );
    }
  }

  Map<String, Object?> toJson() => {
    'extraction': extraction,
    'logistics': logistics,
    'surveying': surveying,
  };

  @override
  bool operator ==(Object other) =>
      other is TechnologyLevels &&
      extraction == other.extraction &&
      logistics == other.logistics &&
      surveying == other.surveying;

  @override
  int get hashCode => Object.hash(extraction, logistics, surveying);
}

class MiningRigPlacement {
  const MiningRigPlacement({required this.tier, required this.cell});
  final RigTier tier;
  final MiningGridCell cell;

  Map<String, Object?> toJson() => {
    'tier': tier.name,
    'x': cell.x,
    'y': cell.y,
  };

  @override
  bool operator ==(Object other) =>
      other is MiningRigPlacement && tier == other.tier && cell == other.cell;

  @override
  int get hashCode => Object.hash(tier, cell);
}

const Object _unsetMineProgressField = Object();

/// Immutable per-deposit mine state, indexed exactly like the authored site's
/// deposit list. A null [remainingHp] is full or unlimited; a zero value is a
/// dry mine waiting for [refillAtUtc].
class MineProgress {
  const MineProgress({
    this.remainingHp,
    this.refillAtUtc,
    this.everExhausted = false,
    this.hpRemainder,
  });

  /// One shared full-or-unlimited value per authored deposit.
  static final List<MineProgress> pristineList =
      List<MineProgress>.unmodifiable([
        for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
          const MineProgress(),
      ]);

  final double? remainingHp;
  final DateTime? refillAtUtc;
  final bool everExhausted;
  final MiningAmount? hpRemainder;

  bool get isPristine =>
      remainingHp == null &&
      refillAtUtc == null &&
      !everExhausted &&
      hpRemainder == null;

  MineProgress copyWith({
    Object? remainingHp = _unsetMineProgressField,
    Object? refillAtUtc = _unsetMineProgressField,
    bool? everExhausted,
    MiningAmount? hpRemainder,
  }) => MineProgress(
    remainingHp: identical(remainingHp, _unsetMineProgressField)
        ? this.remainingHp
        : (remainingHp as num?)?.toDouble(),
    refillAtUtc: identical(refillAtUtc, _unsetMineProgressField)
        ? this.refillAtUtc
        : refillAtUtc as DateTime?,
    everExhausted: everExhausted ?? this.everExhausted,
    hpRemainder:
        hpRemainder ??
        (identical(remainingHp, _unsetMineProgressField)
            ? this.hpRemainder
            : null),
  );

  Map<String, Object?> toJson() => {
    'remainingHp': remainingHp,
    'refillAtUtc': refillAtUtc?.toUtc().toIso8601String(),
    'everExhausted': everExhausted,
  };

  @override
  bool operator ==(Object other) =>
      other is MineProgress &&
      remainingHp == other.remainingHp &&
      refillAtUtc == other.refillAtUtc &&
      everExhausted == other.everExhausted &&
      hpRemainder == other.hpRemainder;

  @override
  int get hashCode =>
      Object.hash(remainingHp, refillAtUtc, everExhausted, hpRemainder);
}

enum MiningSiteStage { prospect, surveyed, built }

class SiteProgress {
  factory SiteProgress({
    required MiningSiteStage stage,
    required bool commissioned,
    required double storedAmount,
    required List<MiningRigPlacement> rigPlacements,
    List<MineProgress>? mines,
    MiningAmount? cargoRemainder,
  }) => SiteProgress._(
    stage: stage,
    commissioned: commissioned,
    storedAmount: storedAmount,
    rigPlacements: rigPlacements,
    mines: _snapshotMines(mines),
    cargoRemainder: cargoRemainder,
  );

  SiteProgress._({
    required this.stage,
    required this.commissioned,
    required this.storedAmount,
    required List<MiningRigPlacement> rigPlacements,
    required this.mines,
    required this.cargoRemainder,
  }) : rigPlacements = List<MiningRigPlacement>.unmodifiable(rigPlacements);

  /// Reuses the shared pristine list, freezes newly supplied lists after
  /// enforcing the authored count, and never re-copies an owned list.
  static List<MineProgress> _snapshotMines(List<MineProgress>? mines) {
    if (mines == null || identical(mines, MineProgress.pristineList)) {
      return MineProgress.pristineList;
    }
    if (mines.length != MiningContentRegistry.minesPerSite) {
      throw ArgumentError.value(
        mines.length,
        'mines.length',
        'must be ${MiningContentRegistry.minesPerSite}',
      );
    }
    return List<MineProgress>.unmodifiable(mines);
  }

  final MiningSiteStage stage;
  final bool commissioned;
  final double storedAmount;

  bool get isBuilt => stage == MiningSiteStage.built;
  final List<MiningRigPlacement> rigPlacements;
  final List<MineProgress> mines;
  final MiningAmount? cargoRemainder;

  MiningAmount get exactStoredAmount {
    final value = MiningAmount.decimal(storedAmount);
    final remainder = cargoRemainder;
    return remainder == null ? value : value + remainder;
  }

  bool cargoExceeds(double capacity) => cargoRemainder == null
      ? storedAmount > capacity
      : MiningAmount.decimal(capacity) < exactStoredAmount;

  SiteProgress withAccruedCargo(MiningAmount exact, double capacity) {
    final projected = exact == MiningAmount.decimal(capacity)
        ? capacity
        : exact.projectBelow(capacity);
    final remainder = exact - MiningAmount.decimal(projected);
    return copyWith(
      storedAmount: projected,
      cargoRemainder: remainder.isZero ? null : remainder,
    );
  }

  SiteProgress copyWith({
    MiningSiteStage? stage,
    bool? commissioned,
    double? storedAmount,
    List<MiningRigPlacement>? rigPlacements,
    List<MineProgress>? mines,
    MiningAmount? cargoRemainder,
  }) => SiteProgress._(
    stage: stage ?? this.stage,
    commissioned: commissioned ?? this.commissioned,
    storedAmount: storedAmount ?? this.storedAmount,
    rigPlacements: rigPlacements ?? this.rigPlacements,
    mines: mines == null ? this.mines : _snapshotMines(mines),
    cargoRemainder:
        cargoRemainder ?? (storedAmount == null ? this.cargoRemainder : null),
  );

  Map<String, Object?>? _remaindersJson() {
    if (cargoRemainder == null && identical(mines, MineProgress.pristineList)) {
      return null;
    }
    final hp = <String, String>{
      for (var i = 0; i < mines.length; i++)
        if (mines[i].hpRemainder case final remainder?)
          '$i': remainder.toString(),
    };
    if (cargoRemainder == null && hp.isEmpty) return null;
    return {'cargo': cargoRemainder?.toString(), 'hp': hp};
  }

  Map<String, Object?> toJson() => {
    'stage': stage.name,
    'commissioned': commissioned,
    'storedAmount': storedAmount,
    'rigPlacements': rigPlacements
        .map((placement) => placement.toJson())
        .toList(),
    'mines': mines.map((mine) => mine.toJson()).toList(),
    'accrualRemainders': _remaindersJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is SiteProgress &&
      stage == other.stage &&
      commissioned == other.commissioned &&
      storedAmount == other.storedAmount &&
      cargoRemainder == other.cargoRemainder &&
      _listsEqual(rigPlacements, other.rigPlacements) &&
      _listsEqual(mines, other.mines);

  @override
  int get hashCode => Object.hash(
    stage,
    commissioned,
    storedAmount,
    cargoRemainder,
    Object.hashAll(rigPlacements),
    Object.hashAll(mines),
  );
}

enum PlanetBodyState { unknown, detected, surveyed, reached }

/// Derives a body's map state from the saved sets: reached first, then
/// surveyed, then detected by an authored route to a held body, else unknown.
PlanetBodyState planetBodyState(
  MiningContentRegistry content,
  Set<MiningPlanetId> unlockedPlanetIds,
  Set<MiningPlanetId> surveyedPlanetIds,
  MiningPlanetId id,
) {
  if (unlockedPlanetIds.contains(id)) return PlanetBodyState.reached;
  if (surveyedPlanetIds.contains(id)) return PlanetBodyState.surveyed;
  if (content.hasRouteToAny(id, unlockedPlanetIds)) {
    return PlanetBodyState.detected;
  }
  return PlanetBodyState.unknown;
}

class MiningSave {
  /// One shared all-zero stockpile and threshold per resource.
  static final Map<ResourceType, int> _zeroStock = Map.unmodifiable({
    for (final resource in ResourceType.values) resource: 0,
  });
  static final Map<ResourceType, int?> _zeroKeep = Map.unmodifiable({
    for (final resource in ResourceType.values) resource: 0,
  });

  MiningSave({
    required this.cash,
    required this.lastAccruedAtUtc,
    required this.technology,
    required Set<MiningPlanetId> unlockedPlanetIds,
    Set<MiningPlanetId> surveyedPlanetIds = const {},
    required this.activePlanetId,
    required Map<MiningPlanetId, Map<DockBayId, RigTier?>> docks,
    required Map<MiningSiteId, SiteProgress> sites,
    required this.relaunchCount,
    Map<ResourceType, int>? stock,
    Map<ResourceType, int?>? keep,
  }) : unlockedPlanetIds = Set.unmodifiable(unlockedPlanetIds),
       surveyedPlanetIds = Set.unmodifiable(surveyedPlanetIds),
       docks = _copyDocks(docks),
       sites = _copySites(sites),
       stock = _snapshotStock(stock),
       keep = _snapshotKeep(keep);

  static Map<ResourceType, int> _snapshotStock(Map<ResourceType, int>? stock) {
    if (stock == null || identical(stock, _zeroStock)) return _zeroStock;
    assert(
      stock.length == ResourceType.values.length &&
          ResourceType.values.every(stock.containsKey),
      'stock must cover every ResourceType',
    );
    return Map<ResourceType, int>.unmodifiable({
      for (final resource in ResourceType.values) resource: stock[resource]!,
    });
  }

  static Map<ResourceType, int?> _snapshotKeep(Map<ResourceType, int?>? keep) {
    if (keep == null || identical(keep, _zeroKeep)) return _zeroKeep;
    assert(
      keep.length == ResourceType.values.length &&
          ResourceType.values.every(keep.containsKey),
      'keep must cover every ResourceType',
    );
    return Map<ResourceType, int?>.unmodifiable({
      for (final resource in ResourceType.values) resource: keep[resource],
    });
  }

  final int cash;
  final DateTime lastAccruedAtUtc;
  final TechnologyLevels technology;
  final Set<MiningPlanetId> unlockedPlanetIds;
  final Set<MiningPlanetId> surveyedPlanetIds;
  final MiningPlanetId activePlanetId;
  final Map<MiningPlanetId, Map<DockBayId, RigTier?>> docks;
  final Map<MiningSiteId, SiteProgress> sites;
  final int relaunchCount;
  final Map<ResourceType, int> stock;
  final Map<ResourceType, int?> keep;

  factory MiningSave.initial({
    required DateTime nowUtc,
    int relaunchCount = 0,
  }) => MiningSave(
    cash: 100,
    lastAccruedAtUtc: nowUtc.toUtc(),
    technology: const TechnologyLevels(),
    unlockedPlanetIds: const {MiningPlanetId.homeworld},
    activePlanetId: MiningPlanetId.homeworld,
    docks: {
      for (final planet in MiningPlanetId.values)
        planet: {
          for (final bay in DockBayId.values)
            bay:
                planet == MiningPlanetId.homeworld &&
                    (bay == DockBayId.b1 || bay == DockBayId.b2)
                ? RigTier.t1
                : null,
        },
    },
    sites: {
      for (final id in MiningSiteId.values)
        id: SiteProgress(
          stage: id == MiningSiteId.landingBasin
              ? MiningSiteStage.built
              : MiningSiteStage.prospect,
          commissioned: false,
          storedAmount: 0,
          rigPlacements: const [],
        ),
    },
    relaunchCount: relaunchCount,
  );

  /// Floored cash value of selling every stored cargo on [planet]: sums
  /// unrounded exact per-site [MiningContentRegistry.cargoValue] over the
  /// planet's authored sites, then floors once.
  int saleValue(MiningContentRegistry content, MiningPlanetId planet) {
    var total = MiningAmount.zero;
    for (final definition in content.planet(planet).sites) {
      total += content.cargoValue(
        definition.id,
        sites[definition.id]!.exactStoredAmount,
        relaunchCount,
      );
    }
    return total.floor();
  }

  /// The planet-local default tier for a spawn without an explicit tier:
  /// T2 once any rig owned on [planet] — docked in one of its four bays or
  /// placed on any authored site, working, idle or on a dry mine — is a T5,
  /// otherwise T1. Pure read: never persisted.
  RigTier spawnTier(MiningContentRegistry content, MiningPlanetId planet) {
    if (docks[planet]!.containsValue(RigTier.t5)) return RigTier.t2;
    for (final definition in content.planet(planet).sites) {
      if (sites[definition.id]!.rigPlacements.any(
        (placement) => placement.tier == RigTier.t5,
      )) {
        return RigTier.t2;
      }
    }
    return RigTier.t1;
  }

  double storedCargo(MiningContentRegistry content, MiningPlanetId planet) {
    var total = 0.0;
    for (final definition in content.planet(planet).sites) {
      total += sites[definition.id]!.storedAmount;
    }
    return total;
  }

  double storedCargoAcrossUnlockedPlanets(MiningContentRegistry content) {
    var total = 0.0;
    for (final planet in MiningPlanetId.values) {
      if (unlockedPlanetIds.contains(planet)) {
        total += storedCargo(content, planet);
      }
    }
    return total;
  }

  MiningSave copyWith({
    int? cash,
    DateTime? lastAccruedAtUtc,
    TechnologyLevels? technology,
    Set<MiningPlanetId>? unlockedPlanetIds,
    Set<MiningPlanetId>? surveyedPlanetIds,
    MiningPlanetId? activePlanetId,
    Map<MiningPlanetId, Map<DockBayId, RigTier?>>? docks,
    Map<MiningSiteId, SiteProgress>? sites,
    int? relaunchCount,
    Map<ResourceType, int>? stock,
    Map<ResourceType, int?>? keep,
  }) => MiningSave(
    cash: cash ?? this.cash,
    lastAccruedAtUtc: lastAccruedAtUtc ?? this.lastAccruedAtUtc,
    technology: technology ?? this.technology,
    unlockedPlanetIds: unlockedPlanetIds ?? this.unlockedPlanetIds,
    surveyedPlanetIds: surveyedPlanetIds ?? this.surveyedPlanetIds,
    activePlanetId: activePlanetId ?? this.activePlanetId,
    docks: docks ?? this.docks,
    sites: sites ?? this.sites,
    relaunchCount: relaunchCount ?? this.relaunchCount,
    stock: stock ?? this.stock,
    keep: keep ?? this.keep,
  );

  Map<String, Object?> toJson() => {
    'cash': cash,
    'lastAccruedAtUtc': lastAccruedAtUtc.toUtc().toIso8601String(),
    'technology': technology.toJson(),
    'unlockedPlanetIds': MiningPlanetId.values
        .where(unlockedPlanetIds.contains)
        .map((id) => id.name)
        .toList(),
    'surveyedPlanetIds': MiningPlanetId.values
        .where(surveyedPlanetIds.contains)
        .map((id) => id.name)
        .toList(),
    'activePlanetId': activePlanetId.name,
    'docks': docks.map(
      (planetId, bays) => MapEntry(
        planetId.name,
        bays.map((bayId, tier) => MapEntry(bayId.name, tier?.name)),
      ),
    ),
    'sites': sites.map(
      (siteId, progress) => MapEntry(siteId.name, progress.toJson()),
    ),
    'relaunchCount': relaunchCount,
    'stockpile': {
      for (final resource in ResourceType.values)
        resource.name: {'held': stock[resource]!, 'keep': keep[resource]},
    },
  };

  @override
  bool operator ==(Object other) {
    if (other is! MiningSave ||
        cash != other.cash ||
        lastAccruedAtUtc != other.lastAccruedAtUtc ||
        technology != other.technology ||
        activePlanetId != other.activePlanetId ||
        relaunchCount != other.relaunchCount ||
        unlockedPlanetIds.length != other.unlockedPlanetIds.length ||
        surveyedPlanetIds.length != other.surveyedPlanetIds.length ||
        docks.length != other.docks.length ||
        sites.length != other.sites.length) {
      return false;
    }
    if (!unlockedPlanetIds.containsAll(other.unlockedPlanetIds) ||
        !surveyedPlanetIds.containsAll(other.surveyedPlanetIds) ||
        !_nestedMapsEqual(docks, other.docks) ||
        !_mapsEqual(sites, other.sites) ||
        !_mapsEqual(stock, other.stock) ||
        !_mapsEqual(keep, other.keep)) {
      return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    cash,
    lastAccruedAtUtc,
    technology,
    activePlanetId,
    relaunchCount,
    Object.hashAllUnordered(unlockedPlanetIds),
    Object.hashAllUnordered(surveyedPlanetIds),
    Object.hashAllUnordered(
      docks.entries.map(
        (entry) => Object.hash(
          entry.key,
          Object.hashAllUnordered(
            entry.value.entries.map((bay) => Object.hash(bay.key, bay.value)),
          ),
        ),
      ),
    ),
    Object.hashAllUnordered(
      sites.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
    Object.hashAllUnordered(
      stock.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
    Object.hashAllUnordered(
      keep.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}

Map<MiningPlanetId, Map<DockBayId, RigTier?>> _copyDocks(
  Map<MiningPlanetId, Map<DockBayId, RigTier?>> source,
) => Map<MiningPlanetId, Map<DockBayId, RigTier?>>.unmodifiable({
  for (final entry in source.entries)
    entry.key: Map<DockBayId, RigTier?>.unmodifiable(entry.value),
});

Map<MiningSiteId, SiteProgress> _copySites(
  Map<MiningSiteId, SiteProgress> source,
) => Map<MiningSiteId, SiteProgress>.unmodifiable({
  for (final entry in source.entries)
    entry.key: SiteProgress._(
      stage: entry.value.stage,
      commissioned: entry.value.commissioned,
      storedAmount: entry.value.storedAmount,
      rigPlacements: entry.value.rigPlacements,
      mines: entry.value.mines,
      cargoRemainder: entry.value.cargoRemainder,
    ),
});

bool _listsEqual<T>(List<T> first, List<T> second) {
  if (first.length != second.length) return false;
  for (var i = 0; i < first.length; i++) {
    if (first[i] != second[i]) return false;
  }
  return true;
}

bool _mapsEqual<K, V>(Map<K, V> first, Map<K, V> second) {
  if (first.length != second.length) return false;
  for (final entry in first.entries) {
    if (!second.containsKey(entry.key) || second[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

bool _nestedMapsEqual<K, L, V>(
  Map<K, Map<L, V>> first,
  Map<K, Map<L, V>> second,
) {
  if (first.length != second.length) return false;
  for (final entry in first.entries) {
    final other = second[entry.key];
    if (other == null || !_mapsEqual(entry.value, other)) return false;
  }
  return true;
}
