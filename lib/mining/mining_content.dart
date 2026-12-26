import 'package:flutter/material.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_grid.dart';

enum MiningPlanetId {
  homeworld,
  lunarFrontier,
  marsFrontier,
  ceresFrontier,
  ioFrontier,
}

enum MiningSiteId {
  landingBasin,
  carbonRidge,
  graniteCrater,
  frozenBasin,
  titaniumHighlands,
  heliumMare,
  ochreBasin,
  silicaDunes,
  cobaltChasm,
  nickelShoals,
  platinumRift,
  iridiumSpire,
  sulfurFlats,
  cinnabarVents,
  osmiumCaldera,
}

enum DockBayId { b1, b2, b3, b4 }

/// Progression-ordered mine bands. Each band's mines share one footprint and
/// one depth step; the label row is a full-width empty gutter above each band.
enum MiningBand {
  pockets(label: 'Pockets', labelRow: 18, footprint: 1),
  seams(label: 'Seams', labelRow: 13, footprint: 2),
  lodes(label: 'Lodes', labelRow: 7, footprint: 3),
  motherlode(label: 'Motherlode', labelRow: 0, footprint: 4);

  const MiningBand({
    required this.label,
    required this.labelRow,
    required this.footprint,
  });

  final String label;
  final int labelRow;
  final int footprint;
}

/// The band that authored footprint [MiningDepositDefinition.size] belongs to.
/// Footprints are unique per band, so no deposit needs a stored band field.
MiningBand bandForDeposit(MiningDepositDefinition deposit) =>
    switch (deposit.size) {
      1 => MiningBand.pockets,
      2 => MiningBand.seams,
      3 => MiningBand.lodes,
      4 => MiningBand.motherlode,
      _ => throw ArgumentError.value(deposit.size, 'deposit.size'),
    };

enum RigTier { t1, t2, t3, t4, t5 }

/// One deployed rig's contribution to its site: the tier and the size of the
/// unique adjacent deposit it mines. Weights are size/4, so a Motherlode
/// (size 4) rig contributes exactly the old tier-only rate and capacity.
typedef MiningRigContribution = ({RigTier tier, int depositSize});

/// A site's authored position on its body's world map: longitude and latitude
/// in degrees on the equirectangular art. Named fields keep the two ordered.
typedef MiningSiteLocation = ({double lon, double lat});

String? rigMergeFailure(RigTier source, RigTier target) {
  if (source != target) return 'Rigs must be the same tier.';
  if (source == RigTier.t5) return 'T5 rigs cannot merge.';
  return null;
}

enum TechnologyTrack { extraction, logistics, surveying }

class MiningSiteDefinition {
  MiningSiteDefinition({
    required this.id,
    required this.name,
    required this.resource,
    required this.surveyCost,
    required this.buildCost,
    required this.requiredSite,
    required this.requiredSurveyingLevel,
    required this.baseRatePerSecond,
    required this.baseCapacity,
    required this.gridWidth,
    required this.gridHeight,
    required List<MiningDepositDefinition> deposits,
    required this.cavernAsset,
    required this.depositAsset,
    required this.cardAsset,
    this.location,
    this.facilityName,
    this.discoveryText,
  }) : deposits = List.unmodifiable(deposits),
       perimeterCellsByDeposit = _perimeterCellsByDeposit(
         gridWidth: gridWidth,
         gridHeight: gridHeight,
         deposits: deposits,
       );

  final MiningSiteId id;
  final String name;
  final ResourceType resource;
  final int surveyCost;
  final int buildCost;
  final MiningSiteId? requiredSite;
  final int requiredSurveyingLevel;
  final double baseRatePerSecond;
  final double baseCapacity;
  final int gridWidth;
  final int gridHeight;
  final List<MiningDepositDefinition> deposits;
  final Map<MiningDepositDefinition, Set<MiningGridCell>>
  perimeterCellsByDeposit;
  final String cavernAsset;
  final String depositAsset;
  final String cardAsset;

  /// Authored longitude/latitude on the body's world map; required on every
  /// site of a planet that sets `mapAsset`.
  final MiningSiteLocation? location;
  final String? facilityName;
  final String? discoveryText;
}

/// Formats player-visible cash: thousands separators below one million
/// (`25000` -> `25,000`), then two truncated decimals with `M` or `B`
/// (`16000000` -> `16.00M`), so a shown amount never exceeds the real one.
String formatMiningCash(int amount) {
  if (amount >= 1000000000) return _compactAmount(amount, 1000000000, 'B');
  if (amount >= 1000000) return _compactAmount(amount, 1000000, 'M');
  return groupMiningThousands(amount);
}

/// Formats a cash pair, such as progress against a cost, in one number
/// family. Below a million on both sides it is [formatMiningCash]; once either
/// side reaches a million, whole thousands read `200.00K` too, so the pair
/// never mixes `30.00M` with `200,000`.
({String first, String second}) formatMiningCashPair(int first, int second) {
  if (first < 1000000 && second < 1000000) {
    return (first: formatMiningCash(first), second: formatMiningCash(second));
  }
  String format(int amount) => amount >= 1000 && amount < 1000000
      ? _compactAmount(amount, 1000, 'K')
      : formatMiningCash(amount);
  return (first: format(first), second: format(second));
}

/// Formats an amount for tight chrome such as mine HP labels and the dock's
/// buy buttons: separators below 10,000, then thousands as `K` with at most
/// one truncated decimal (`40000` -> `40K`, `12500` -> `12.5K`), and
/// [formatMiningCash] from one million. HUD cash, messages and Sell keep
/// [formatMiningCash] throughout.
String formatMiningCompact(int amount) {
  if (amount >= 1000000) return formatMiningCash(amount);
  if (amount < 10000) return groupMiningThousands(amount);
  if (amount >= 100000) return '${amount ~/ 1000}K';
  final tenths = amount ~/ 100;
  final fraction = tenths % 10;
  return '${tenths ~/ 10}${fraction == 0 ? '' : '.$fraction'}K';
}

/// Formats a sale [multiplier] with up to two decimals, trimming trailing
/// zeros (`×1.5`, `×1.75`, `×2`), so a tuned two-decimal multiplier never
/// rounds to `×1.8`.
String formatSaleMultiplier(double multiplier) =>
    '×${multiplier.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '')}';

/// Formats resource amounts: one truncated decimal below 1,000 (`90.0`),
/// whole units with separators from 1,000 (`12,960`), then the cash rule's
/// compact `M`/`B`.
///
/// [hpPrecision] is the shared HP/damage mode: zero is `0`, a positive loss
/// below one decimal is `<0.1`, whole values drop the decimal, and larger
/// values use the same grouped/`M`/`B` rule without a `K` suffix. The ore
/// default keeps its single decimal below 1,000.
///
/// [compact] switches amounts from 10,000 up to [formatMiningCompact], for
/// labels that must fit a small cell or button.
String formatMiningUnits(
  double amount, {
  bool hpPrecision = false,
  bool compact = false,
}) {
  if (compact && amount >= 10000) return formatMiningCompact(amount.floor());
  if (hpPrecision) {
    if (amount <= 0) return '0';
    if (amount < .1) return '<0.1';
    if (amount >= 1000) return formatMiningCash(amount.floor());
    return amount == amount.roundToDouble()
        ? amount.toStringAsFixed(0)
        : ((amount * 10 + 1e-9).floorToDouble() / 10).toStringAsFixed(1);
  }
  if (amount >= 1000) return formatMiningCash(amount.floor());
  // The epsilon keeps binary fractions such as 0.3 from truncating to 0.2.
  return ((amount * 10 + 1e-9).floorToDouble() / 10).toStringAsFixed(1);
}

({String label, String message}) _technologyGateTarget(
  MiningContentRegistry content,
  MiningSiteId gateSite,
  Set<MiningPlanetId> unlockedPlanetIds,
) {
  final planetId = content.planetForSite(gateSite);
  final planet = content.planets[planetId]!;
  final namesPlanet =
      planet.sites.first.id == gateSite &&
      !unlockedPlanetIds.contains(planetId);
  if (namesPlanet) {
    return (
      label: 'Unlock ${planet.name}',
      message: 'Unlock ${planet.name} first.',
    );
  }
  final siteName = content.site(gateSite).name;
  return (label: 'Build $siteName', message: 'Build the $siteName site first.');
}

/// Short target for a locked technology site gate, with its verb: a planet's
/// starter site has no separate step while its planet is locked, so this
/// names the planet instead.
String technologyGateLabel(
  MiningContentRegistry content,
  MiningSiteId gateSite,
  Set<MiningPlanetId> unlockedPlanetIds,
) => _technologyGateTarget(content, gateSite, unlockedPlanetIds).label;

/// Player copy for a locked technology site gate.
String technologyGateUnlockMessage(
  MiningContentRegistry content,
  MiningSiteId gateSite,
  Set<MiningPlanetId> unlockedPlanetIds,
) => _technologyGateTarget(content, gateSite, unlockedPlanetIds).message;

/// Formats a wait in whole minutes, rounding up so a nonzero wait never
/// reads as finished: `<1m`, `14m`, `1h 52m`, `24h 00m`.
String formatMiningDuration(Duration duration) {
  if (duration <= Duration.zero) return '0m';
  if (duration < const Duration(minutes: 1)) return '<1m';
  final quotient = duration.inMicroseconds ~/ Duration.microsecondsPerMinute;
  final remainder = duration.inMicroseconds % Duration.microsecondsPerMinute;
  final minutes = quotient + (remainder == 0 ? 0 : 1);
  if (minutes < 60) return '${minutes}m';
  return '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2, '0')}m';
}

String _compactAmount(int amount, int unit, String suffix) {
  final hundredths = amount ~/ (unit ~/ 100);
  final cents = (hundredths % 100).toString().padLeft(2, '0');
  return '${groupMiningThousands(hundredths ~/ 100)}.$cents$suffix';
}

/// Groups a whole number with thousands separators (`1000400` -> `1,000,400`).
String groupMiningThousands(int amount) => amount.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

const _ioUnlockCashCost = 85500000;
const _ioMasteryRewardCash = 90000000;

/// The one authored 12x22 layout shared by all fifteen sites.
const _mineBandGeometry = <MiningBand, List<({int x, int y, int size})>>{
  MiningBand.pockets: [
    (x: 0, y: 20, size: 1),
    (x: 2, y: 20, size: 1),
    (x: 4, y: 20, size: 1),
    (x: 7, y: 20, size: 1),
    (x: 9, y: 20, size: 1),
    (x: 11, y: 20, size: 1),
  ],
  MiningBand.seams: [
    (x: 0, y: 15, size: 2),
    (x: 3, y: 15, size: 2),
    (x: 7, y: 15, size: 2),
    (x: 10, y: 15, size: 2),
  ],
  MiningBand.lodes: [
    (x: 0, y: 9, size: 3),
    (x: 4, y: 9, size: 3),
    (x: 9, y: 9, size: 3),
  ],
  MiningBand.motherlode: [(x: 4, y: 2, size: 4)],
};

/// Finite HP multiples over a planet's pocket HP; seams x4.5 keeps each
/// band's total at its old 10-mine value. The Motherlode is absent because
/// it is unlimited.
const _mineHpMultiplierByBand = <MiningBand, double>{
  MiningBand.pockets: 1,
  MiningBand.seams: 4.5,
  MiningBand.lodes: 16,
};

Map<MiningDepositDefinition, Set<MiningGridCell>> _perimeterCellsByDeposit({
  required int gridWidth,
  required int gridHeight,
  required List<MiningDepositDefinition> deposits,
}) => Map.unmodifiable({
  for (final deposit in deposits)
    deposit: Set.unmodifiable(
      miningPerimeterCells(
        gridWidth: gridWidth,
        gridHeight: gridHeight,
        deposits: deposits,
        target: deposit,
      ),
    ),
});

List<MiningDepositDefinition> _bandedResourceField() => List.unmodifiable([
  for (final band in MiningBand.values)
    for (final mine in _mineBandGeometry[band]!)
      MiningDepositDefinition(x: mine.x, y: mine.y, size: mine.size),
]);

/// Built-in Material-icon silhouette for a resource: distinct icon, display
/// name, and color per [ResourceType], so no PNG assets are needed.
class ResourceSilhouette {
  const ResourceSilhouette({
    required this.icon,
    required this.name,
    required this.color,
  });

  final IconData icon;
  final String name;
  final Color color;
}

/// The world map's visible crop on the 2:1 equirectangular art: 78°N through
/// 58°S latitude and the normal ±180° longitude range. A planet with a
/// [MiningPlanetDefinition.mapAsset] must place every site inside it.
const worldMapMinLatitude = -58.0;
const worldMapMaxLatitude = 78.0;
const worldMapMinLongitude = -180.0;
const worldMapMaxLongitude = 180.0;

class MiningPlanetDefinition {
  MiningPlanetDefinition({
    required this.id,
    required this.name,
    required List<MiningSiteDefinition> sites,
    required this.unlockRequiredMasteryPlanetId,
    required this.unlockRequiredSurveyingLevel,
    required this.surveyCost,
    required this.unlockCashCost,
    required this.masteryRewardCash,
    required this.rigSpawnCost,
    required this.planetAsset,
    this.mapAsset,
    required this.mapPosition,
    required this.minePocketHp,
    required this.t1DamagePerSecond,
  }) : sites = List.unmodifiable(sites) {
    if (mapAsset != null) {
      for (final site in this.sites) {
        final location = site.location;
        assert(
          location != null &&
              location.lon >= worldMapMinLongitude &&
              location.lon <= worldMapMaxLongitude &&
              location.lat >= worldMapMinLatitude &&
              location.lat <= worldMapMaxLatitude,
          '${site.id.name} needs a world-map location inside the crop.',
        );
      }
    }
  }

  final MiningPlanetId id;
  final String name;
  final List<MiningSiteDefinition> sites;
  final MiningPlanetId? unlockRequiredMasteryPlanetId;
  final int unlockRequiredSurveyingLevel;
  final int surveyCost;
  final int unlockCashCost;
  final int masteryRewardCash;
  final int rigSpawnCost;
  final String planetAsset;

  /// Equirectangular world-map art for this body; when set, every site must
  /// carry an in-crop [MiningSiteDefinition.location].
  final String? mapAsset;

  /// Normalized map coordinates in the unit square, origin top-left.
  final Offset mapPosition;

  /// Authored pocket HP in the player-visible damage unit. Seams are x4.5
  /// and lodes x16; Motherlodes are unlimited.
  final double minePocketHp;

  /// Base T1 HP drained per second in the same unit at Extraction 0.
  final double t1DamagePerSecond;
}

class MiningContentRegistry {
  MiningContentRegistry._(
    Map<MiningPlanetId, MiningPlanetDefinition> planets, {
    Map<MiningSiteId, Map<int, double>>? maxMineHp,
  }) : planets = Map.unmodifiable(planets),
       _maxMineHp = Map.unmodifiable({
         for (final entry in (maxMineHp ?? _productionMineHp(planets)).entries)
           entry.key: Map<int, double>.unmodifiable({
             for (final hp in entry.value.entries)
               hp.key: _authoredDecimal(hp.value),
           }),
       });

  /// Authored finite HP per site: x1/x4.5/x16 over the planet's pocket HP
  /// for pockets/seams/lodes, with every Motherlode unlimited.
  static Map<MiningSiteId, Map<int, double>> _productionMineHp(
    Map<MiningPlanetId, MiningPlanetDefinition> planets,
  ) => {
    for (final planet in planets.values)
      for (final site in planet.sites)
        site.id: {
          for (final (index, deposit) in site.deposits.indexed)
            if (_mineHpMultiplierByBand[bandForDeposit(deposit)]
                case final multiplier?)
              index: planet.minePocketHp * multiplier,
        },
  };

  static const int mineGridWidth = 12;
  static const int mineGridHeight = 22;
  static const int maxTechnologyLevel = 5;
  static const int maxDeployedRigsPerSite = 4;

  /// The one deposit count shared by the authored band geometry, the pristine
  /// save value and the decoder's length check.
  static final int minesPerSite = _mineBandGeometry.values.fold(
    0,
    (total, band) => total + band.length,
  );

  /// Automatic refill after a finite mine reaches zero HP.
  static const mineRefillDuration = Duration(hours: 2);

  static const technologyCosts = <int>[300, 700, 1500, 300000, 750000];
  static const technologySiteGates = <MiningSiteId>[
    MiningSiteId.landingBasin,
    MiningSiteId.carbonRidge,
    MiningSiteId.graniteCrater,
    MiningSiteId.frozenBasin,
    MiningSiteId.titaniumHighlands,
  ];

  /// Clock safety net and offline progression horizon. Finite mines can stay
  /// unfilled across repeated two-hour refill cycles, so this also caps real
  /// production after 24 hours away.
  static const offlineAccrualCap = Duration(hours: 24);

  /// How long every site's storage holds at T1 with no technology: each
  /// site's `baseCapacity` is its base rate times this window.
  static const storageWindow = Duration(hours: 2);

  /// Sale-value growth per relaunch: every relaunch adds this fraction to
  /// the total sale multiplier.
  static const relaunchSaleBonus = 0.5;

  /// Total sale multiplier after [relaunchCount] relaunches.
  static double saleMultiplier(int relaunchCount) =>
      1 + relaunchSaleBonus * relaunchCount;

  /// Sale price of one unit of [resource], before the relaunch multiplier.
  static int saleValuePerUnit(ResourceType resource) => switch (resource) {
    ResourceType.gold => 4,
    ResourceType.coal => 3,
    ResourceType.stone => 5,
    ResourceType.waterIce => 6,
    ResourceType.titaniumOre => 12,
    ResourceType.helium3 => 30,
    ResourceType.ironOre => 32,
    ResourceType.silica => 55,
    ResourceType.cobaltOre => 110,
    ResourceType.nickelOre => 100,
    ResourceType.platinum => 180,
    ResourceType.iridium => 350,
    ResourceType.sulfur => 300,
    ResourceType.cinnabar => 550,
    ResourceType.osmium => 1050,
  };

  static const rateMultipliers = <double>[1.0, 1.5, 2.25, 3.25, 4.5];
  static const capacityMultipliers = <double>[1.0, 1.5, 2.0, 3.0, 4.0];
  static const extractionRateMultipliers = <double>[
    1.0,
    1.1,
    1.25,
    1.45,
    1.7,
    2.0,
  ];
  static const logisticsCapacityMultipliers = <double>[
    1.0,
    1.15,
    1.3,
    1.5,
    1.75,
    2.0,
  ];

  static const _routes = <(MiningPlanetId, MiningPlanetId)>[
    (MiningPlanetId.homeworld, MiningPlanetId.lunarFrontier),
    (MiningPlanetId.lunarFrontier, MiningPlanetId.marsFrontier),
    (MiningPlanetId.marsFrontier, MiningPlanetId.ceresFrontier),
    (MiningPlanetId.ceresFrontier, MiningPlanetId.ioFrontier),
  ];

  final Map<MiningPlanetId, MiningPlanetDefinition> planets;
  final Map<MiningSiteId, Map<int, double>> _maxMineHp;

  /// Authored undirected routes between Sol bodies.
  final List<(MiningPlanetId, MiningPlanetId)> routes = _routes;

  static const Map<ResourceType, ResourceSilhouette> resourceSilhouettes = {
    ResourceType.gold: ResourceSilhouette(
      icon: Icons.monetization_on,
      name: 'Gold',
      color: Colors.amberAccent,
    ),
    ResourceType.coal: ResourceSilhouette(
      icon: Icons.local_fire_department,
      name: 'Coal',
      color: Colors.blueGrey,
    ),
    ResourceType.stone: ResourceSilhouette(
      icon: Icons.landscape,
      name: 'Stone',
      color: Colors.grey,
    ),
    ResourceType.waterIce: ResourceSilhouette(
      icon: Icons.ac_unit,
      name: 'Water Ice',
      color: Colors.lightBlueAccent,
    ),
    ResourceType.titaniumOre: ResourceSilhouette(
      icon: Icons.diamond,
      name: 'Titanium Ore',
      color: Colors.deepOrangeAccent,
    ),
    ResourceType.helium3: ResourceSilhouette(
      icon: Icons.blur_on,
      name: 'Helium-3',
      color: Colors.cyanAccent,
    ),
    ResourceType.ironOre: ResourceSilhouette(
      icon: Icons.construction,
      name: 'Iron Ore',
      color: Colors.deepOrange,
    ),
    ResourceType.silica: ResourceSilhouette(
      icon: Icons.grain,
      name: 'Silica',
      color: Colors.amber,
    ),
    ResourceType.cobaltOre: ResourceSilhouette(
      icon: Icons.science,
      name: 'Cobalt Ore',
      color: Colors.blueAccent,
    ),
    ResourceType.nickelOre: ResourceSilhouette(
      icon: Icons.hexagon,
      name: 'Nickel Ore',
      color: Colors.lightGreenAccent,
    ),
    ResourceType.platinum: ResourceSilhouette(
      icon: Icons.auto_awesome,
      name: 'Platinum',
      color: Color(0xFFE5E4E2),
    ),
    ResourceType.iridium: ResourceSilhouette(
      icon: Icons.flare,
      name: 'Iridium',
      color: Colors.purpleAccent,
    ),
    ResourceType.sulfur: ResourceSilhouette(
      icon: Icons.volcano,
      name: 'Sulfur',
      color: Colors.yellowAccent,
    ),
    ResourceType.cinnabar: ResourceSilhouette(
      icon: Icons.opacity,
      name: 'Cinnabar',
      color: Colors.redAccent,
    ),
    ResourceType.osmium: ResourceSilhouette(
      icon: Icons.view_in_ar,
      name: 'Osmium',
      color: Color(0xFF9FB4C7),
    ),
  };

  static final MiningContentRegistry _stellar = _buildStellarMining();

  /// The shipped registry with production finite pocket/seam/lode HP.
  ///
  /// A non-null [maxMineHp] replaces the entire authored HP table, keyed by
  /// site and deposit index, so fixtures can stay unlimited (`const {}`) or
  /// declare their own finite mines. Fixture HP is in that planet's damage
  /// unit. Callers that want production numbers must omit the argument.
  factory MiningContentRegistry.stellarMining({
    Map<MiningSiteId, Map<int, double>>? maxMineHp,
  }) =>
      maxMineHp == null ? _stellar : _buildStellarMining(maxMineHp: maxMineHp);

  static MiningContentRegistry _buildStellarMining({
    Map<MiningSiteId, Map<int, double>>? maxMineHp,
  }) => MiningContentRegistry._({
    MiningPlanetId.homeworld: MiningPlanetDefinition(
      id: MiningPlanetId.homeworld,
      name: 'Homeworld',
      unlockRequiredMasteryPlanetId: null,
      unlockRequiredSurveyingLevel: 0,
      surveyCost: 0,
      unlockCashCost: 0,
      masteryRewardCash: 0,
      rigSpawnCost: 25,
      planetAsset: 'assets/images/mining/planets/homeworld.png',
      mapAsset: 'assets/images/mining/maps/earth.png',
      mapPosition: Offset(0, .92),
      minePocketHp: 600,
      t1DamagePerSecond: 10,
      sites: [
        MiningSiteDefinition(
          id: MiningSiteId.landingBasin,
          name: 'Landing Basin',
          resource: ResourceType.gold,
          surveyCost: 0,
          buildCost: 0,
          requiredSite: null,
          requiredSurveyingLevel: 0,
          baseRatePerSecond: 0.50,
          baseCapacity: 3600,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/gold.png',
          depositAsset: 'assets/images/mining/nodes/gold.png',
          cardAsset: 'assets/images/mining/sites/landing_basin.png',
          location: (lon: 64.6, lat: 41.5),
        ),
        MiningSiteDefinition(
          id: MiningSiteId.carbonRidge,
          name: 'Carbon Ridge',
          resource: ResourceType.coal,
          surveyCost: 40,
          buildCost: 210,
          requiredSite: MiningSiteId.landingBasin,
          requiredSurveyingLevel: 0,
          baseRatePerSecond: 0.75,
          baseCapacity: 5400,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/coal.png',
          depositAsset: 'assets/images/mining/nodes/coal.png',
          cardAsset: 'assets/images/mining/sites/carbon_ridge.png',
          location: (lon: 19.0, lat: 50.2),
        ),
        MiningSiteDefinition(
          id: MiningSiteId.graniteCrater,
          name: 'Granite Crater',
          resource: ResourceType.stone,
          surveyCost: 100,
          buildCost: 600,
          requiredSite: MiningSiteId.carbonRidge,
          requiredSurveyingLevel: 0,
          baseRatePerSecond: 0.60,
          baseCapacity: 4320,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/stone.png',
          depositAsset: 'assets/images/mining/nodes/stone.png',
          cardAsset: 'assets/images/mining/sites/granite_crater.png',
          location: (lon: 27.5, lat: -27.0),
        ),
      ],
    ),
    MiningPlanetId.lunarFrontier: MiningPlanetDefinition(
      id: MiningPlanetId.lunarFrontier,
      name: 'Lunar Frontier',
      unlockRequiredMasteryPlanetId: MiningPlanetId.homeworld,
      unlockRequiredSurveyingLevel: 3,
      surveyCost: 10000,
      unlockCashCost: 190000,
      masteryRewardCash: 0,
      rigSpawnCost: 40000,
      planetAsset: 'assets/images/mining/planets/lunar_frontier.png',
      mapPosition: Offset(.32, .36),
      minePocketHp: 480000,
      t1DamagePerSecond: 100,
      sites: [
        MiningSiteDefinition(
          id: MiningSiteId.frozenBasin,
          name: 'Frozen Basin',
          resource: ResourceType.waterIce,
          surveyCost: 0,
          buildCost: 0,
          requiredSite: null,
          requiredSurveyingLevel: 3,
          baseRatePerSecond: 1.00,
          baseCapacity: 7200,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/water_ice.png',
          depositAsset: 'assets/images/mining/nodes/water_ice.png',
          cardAsset: 'assets/images/mining/caverns/water_ice.png',
        ),
        MiningSiteDefinition(
          id: MiningSiteId.titaniumHighlands,
          name: 'Titanium Highlands',
          resource: ResourceType.titaniumOre,
          surveyCost: 40000,
          buildCost: 210000,
          requiredSite: MiningSiteId.frozenBasin,
          requiredSurveyingLevel: 4,
          baseRatePerSecond: 0.80,
          baseCapacity: 5760,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/titanium_ore.png',
          depositAsset: 'assets/images/mining/nodes/titanium_ore.png',
          cardAsset: 'assets/images/mining/caverns/titanium_ore.png',
        ),
        MiningSiteDefinition(
          id: MiningSiteId.heliumMare,
          name: 'Helium Mare',
          resource: ResourceType.helium3,
          surveyCost: 100000,
          buildCost: 550000,
          requiredSite: MiningSiteId.titaniumHighlands,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.55,
          baseCapacity: 3960,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/helium_3.png',
          depositAsset: 'assets/images/mining/nodes/helium_3.png',
          cardAsset: 'assets/images/mining/caverns/helium_3.png',
        ),
      ],
    ),
    MiningPlanetId.marsFrontier: MiningPlanetDefinition(
      id: MiningPlanetId.marsFrontier,
      name: 'Mars Frontier',
      unlockRequiredMasteryPlanetId: MiningPlanetId.lunarFrontier,
      unlockRequiredSurveyingLevel: 5,
      surveyCost: 500000,
      unlockCashCost: 9500000,
      masteryRewardCash: 0,
      rigSpawnCost: 1000000,
      planetAsset: 'assets/images/mining/planets/mars_frontier.png',
      mapPosition: Offset(.66, .92),
      minePocketHp: 4500000,
      t1DamagePerSecond: 1000,
      sites: [
        MiningSiteDefinition(
          id: MiningSiteId.ochreBasin,
          name: 'Ochre Basin',
          resource: ResourceType.ironOre,
          surveyCost: 0,
          buildCost: 0,
          requiredSite: null,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.75,
          baseCapacity: 5400,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/iron_ore.png',
          depositAsset: 'assets/images/mining/nodes/iron_ore.png',
          cardAsset: 'assets/images/mining/caverns/iron_ore.png',
          facilityName: 'Iron Rig',
          discoveryText:
              'iron-rich regolith supports the first heavy extraction rig.',
        ),
        MiningSiteDefinition(
          id: MiningSiteId.silicaDunes,
          name: 'Silica Dunes',
          resource: ResourceType.silica,
          surveyCost: 900000,
          buildCost: 5100000,
          requiredSite: MiningSiteId.ochreBasin,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.55,
          baseCapacity: 3960,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/silica.png',
          depositAsset: 'assets/images/mining/nodes/silica.png',
          cardAsset: 'assets/images/mining/caverns/silica.png',
          facilityName: 'Silica Extractor',
          discoveryText:
              'glassy dune deposits trade lower throughput for stronger sale value.',
        ),
        MiningSiteDefinition(
          id: MiningSiteId.cobaltChasm,
          name: 'Cobalt Chasm',
          resource: ResourceType.cobaltOre,
          surveyCost: 2000000,
          buildCost: 13000000,
          requiredSite: MiningSiteId.silicaDunes,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.35,
          baseCapacity: 2520,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/cobalt_ore.png',
          depositAsset: 'assets/images/mining/nodes/cobalt_ore.png',
          cardAsset: 'assets/images/mining/caverns/cobalt_ore.png',
          facilityName: 'Cobalt Drill',
          discoveryText:
              'deep cobalt seams are the final high-value Mars target.',
        ),
      ],
    ),
    MiningPlanetId.ceresFrontier: MiningPlanetDefinition(
      id: MiningPlanetId.ceresFrontier,
      name: 'Ceres Frontier',
      unlockRequiredMasteryPlanetId: MiningPlanetId.marsFrontier,
      unlockRequiredSurveyingLevel: 5,
      surveyCost: 1500000,
      unlockCashCost: 28500000,
      masteryRewardCash: 0,
      rigSpawnCost: 3000000,
      planetAsset: 'assets/images/mining/planets/ceres_frontier.png',
      mapPosition: Offset(1, .40),
      minePocketHp: 96000000,
      t1DamagePerSecond: 10000,
      sites: [
        MiningSiteDefinition(
          id: MiningSiteId.nickelShoals,
          name: 'Nickel Shoals',
          resource: ResourceType.nickelOre,
          surveyCost: 0,
          buildCost: 0,
          requiredSite: null,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.60,
          baseCapacity: 4320,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/nickel_ore.png',
          depositAsset: 'assets/images/mining/nodes/nickel_ore.png',
          cardAsset: 'assets/images/mining/caverns/nickel_ore.png',
          facilityName: 'Nickel Dredge',
          discoveryText: 'shallow nickel-iron shoals ring the crater floor.',
        ),
        MiningSiteDefinition(
          id: MiningSiteId.platinumRift,
          name: 'Platinum Rift',
          resource: ResourceType.platinum,
          surveyCost: 3000000,
          buildCost: 15000000,
          requiredSite: MiningSiteId.nickelShoals,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.45,
          baseCapacity: 3240,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/platinum.png',
          depositAsset: 'assets/images/mining/nodes/platinum.png',
          cardAsset: 'assets/images/mining/caverns/platinum.png',
          facilityName: 'Platinum Cutter',
          discoveryText:
              'a fractured rift exposes platinum seams under the salt crust.',
        ),
        MiningSiteDefinition(
          id: MiningSiteId.iridiumSpire,
          name: 'Iridium Spire',
          resource: ResourceType.iridium,
          surveyCost: 7000000,
          buildCost: 38000000,
          requiredSite: MiningSiteId.platinumRift,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.30,
          baseCapacity: 2160,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/iridium.png',
          depositAsset: 'assets/images/mining/nodes/iridium.png',
          cardAsset: 'assets/images/mining/caverns/iridium.png',
          facilityName: 'Iridium Lance',
          discoveryText:
              "the ice volcano's flank hides the belt's richest iridium.",
        ),
      ],
    ),
    MiningPlanetId.ioFrontier: MiningPlanetDefinition(
      id: MiningPlanetId.ioFrontier,
      name: 'Io Frontier',
      unlockRequiredMasteryPlanetId: MiningPlanetId.ceresFrontier,
      unlockRequiredSurveyingLevel: 5,
      surveyCost: 4500000,
      unlockCashCost: _ioUnlockCashCost,
      masteryRewardCash: _ioMasteryRewardCash,
      rigSpawnCost: 4000000,
      planetAsset: 'assets/images/mining/planets/io_frontier.png',
      mapPosition: Offset(.68, 0),
      minePocketHp: 2400000000,
      t1DamagePerSecond: 100000,
      sites: [
        MiningSiteDefinition(
          id: MiningSiteId.sulfurFlats,
          name: 'Sulfur Flats',
          resource: ResourceType.sulfur,
          surveyCost: 0,
          buildCost: 0,
          requiredSite: null,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.60,
          baseCapacity: 4320,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/sulfur.png',
          depositAsset: 'assets/images/mining/nodes/sulfur.png',
          cardAsset: 'assets/images/mining/caverns/sulfur.png',
          facilityName: 'Sulfur Skimmer',
          discoveryText: 'a yellow sulfur crust steams over a warm floor.',
        ),
        MiningSiteDefinition(
          id: MiningSiteId.cinnabarVents,
          name: 'Cinnabar Vents',
          resource: ResourceType.cinnabar,
          surveyCost: 8000000,
          buildCost: 47000000,
          requiredSite: MiningSiteId.sulfurFlats,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.45,
          baseCapacity: 3240,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/cinnabar.png',
          depositAsset: 'assets/images/mining/nodes/cinnabar.png',
          cardAsset: 'assets/images/mining/caverns/cinnabar.png',
          facilityName: 'Cinnabar Bore',
          discoveryText: 'red cinnabar veins wrap the cooled lava channels.',
        ),
        MiningSiteDefinition(
          id: MiningSiteId.osmiumCaldera,
          name: 'Osmium Caldera',
          resource: ResourceType.osmium,
          surveyCost: 20000000,
          buildCost: 115000000,
          requiredSite: MiningSiteId.cinnabarVents,
          requiredSurveyingLevel: 5,
          baseRatePerSecond: 0.30,
          baseCapacity: 2160,
          gridWidth: mineGridWidth,
          gridHeight: mineGridHeight,
          deposits: _bandedResourceField(),
          cavernAsset: 'assets/images/mining/caverns/osmium.png',
          depositAsset: 'assets/images/mining/nodes/osmium.png',
          cardAsset: 'assets/images/mining/caverns/osmium.png',
          facilityName: 'Osmium Drill',
          discoveryText: "the caldera floor hides the system's densest metal.",
        ),
      ],
    ),
  }, maxMineHp: maxMineHp);

  MiningPlanetDefinition planet(MiningPlanetId id) => planets[id]!;

  /// Authored finite mine HP; null means the mine is unlimited.
  double? maxMineHp(MiningSiteId siteId, int depositIndex) {
    assert(depositIndex >= 0 && depositIndex < site(siteId).deposits.length);
    final maxHp = _maxMineHp[siteId]?[depositIndex];
    assert(maxHp == null || (maxHp.isFinite && maxHp > 0));
    return maxHp;
  }

  /// HP drained per second by one rig on a finite mine on [planetId], in the
  /// same player-visible damage unit as the authored HP.
  double mineDrainPerSecond(
    MiningPlanetId planetId,
    RigTier tier,
    int extraction,
  ) => _authoredDecimal(
    planet(planetId).t1DamagePerSecond *
        rigRateMultiplier(tier) *
        extractionRateMultipliers[extraction],
  );

  MiningSiteDefinition site(MiningSiteId id) => planets.values
      .expand((planet) => planet.sites)
      .singleWhere((site) => site.id == id);

  MiningPlanetId planetForSite(MiningSiteId id) => planets.entries
      .singleWhere((entry) => entry.value.sites.any((site) => site.id == id))
      .key;

  /// Last authored planet; mastering it enables Relaunch.
  MiningPlanetId get finalPlanetId => MiningPlanetId.values.last;

  /// Unrounded exact sale value of [amount] units of [resource] under
  /// [relaunchCount]. Callers floor aggregates once, not this value.
  static MiningAmount resourceValue(
    ResourceType resource,
    MiningAmount amount,
    int relaunchCount,
  ) {
    final multiplier =
        MiningAmount.integer(1) +
        MiningAmount.decimal(relaunchSaleBonus) *
            MiningAmount.integer(relaunchCount);
    return amount *
        MiningAmount.integer(saleValuePerUnit(resource)) *
        multiplier;
  }

  /// Unrounded exact sale value of [amount] units stored at [site] under
  /// [relaunchCount]. Callers floor aggregates once, not this value.
  MiningAmount cargoValue(
    MiningSiteId site,
    MiningAmount amount,
    int relaunchCount,
  ) => resourceValue(this.site(site).resource, amount, relaunchCount);

  // Authored decimal coefficients are rounded back out of binary noise so
  // exact event arithmetic sees the intended decimal value, without altering
  // exact integers (such as 2^55) or overflowing finite extremes.
  static double _authoredDecimal(double value) {
    if (!value.isFinite || value == value.truncateToDouble()) {
      return value;
    }
    final rounded = double.parse(value.toStringAsPrecision(15));
    return rounded.isFinite ? rounded : value;
  }

  int rigCost(MiningPlanetId id, RigTier tier) =>
      planet(id).rigSpawnCost * (1 << tier.index);

  double rigRateMultiplier(RigTier tier) => rateMultipliers[tier.index];

  double rigCapacityMultiplier(RigTier tier) => capacityMultipliers[tier.index];

  /// Rate of [rigs] on [id]: base rate × Extraction × each rig's tier rate
  /// multiplier × its deposit-size weight (size/4). The single placement-aware
  /// calculation behind every runtime rate.
  double effectiveSiteRate(
    MiningSiteId id,
    Iterable<MiningRigContribution> rigs,
    int extraction,
  ) => _authoredDecimal(
    site(id).baseRatePerSecond *
        rigs.fold<double>(
          0,
          (sum, rig) => sum + rigRateMultiplier(rig.tier) * rig.depositSize / 4,
        ) *
        extractionRateMultipliers[extraction],
  );

  /// Capacity of [rigs] on [id]: base capacity × Logistics × each rig's tier
  /// capacity multiplier × its deposit-size weight (size/4). Dry rigs stay in
  /// this list; only rate callers drop them.
  double effectiveSiteCapacity(
    MiningSiteId id,
    Iterable<MiningRigContribution> rigs,
    int logistics,
  ) => _authoredDecimal(
    site(id).baseCapacity *
        rigs.fold<double>(
          0,
          (sum, rig) =>
              sum + rigCapacityMultiplier(rig.tier) * rig.depositSize / 4,
        ) *
        logisticsCapacityMultipliers[logistics],
  );

  /// Planet mastery: every site on [planetId] is commissioned. Takes only
  /// site ids so content never imports mining state.
  bool isPlanetMastered(
    MiningPlanetId planetId,
    Iterable<MiningSiteId> commissionedSiteIds,
  ) {
    final commissioned = commissionedSiteIds.toSet();
    return planet(
      planetId,
    ).sites.every((site) => commissioned.contains(site.id));
  }

  /// Whether [id] has an authored route to any body in [held]. Takes only
  /// ids so content never imports mining state.
  bool hasRouteToAny(MiningPlanetId id, Iterable<MiningPlanetId> held) {
    final heldIds = held.toSet();
    return routes.any(
      (route) =>
          (route.$1 == id && heldIds.contains(route.$2)) ||
          (route.$2 == id && heldIds.contains(route.$1)),
    );
  }
}
