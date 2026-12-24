import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_simulation.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/site_mining_layout.dart';

enum MiningSiteCardState { locked, available, idle, operational }

class MiningSiteCardView {
  const MiningSiteCardView({
    required this.id,
    required this.definition,
    required this.metrics,
    required this.stage,
    required this.isCommissioned,
    required this.cargo,
    required this.projectedValue,
    required this.canEnter,
    required this.stepCost,
    required this.canStep,
    required this.stepBlockedReason,
    required this.waitsForSite,
    required this.waitsForSurveyingLevel,
    required this.revealedYield,
    required this.unitSaleValue,
    required this.isBusy,
    required this.timeToFull,
  });

  final MiningSiteId id;
  final MiningSiteDefinition definition;
  final SiteMetrics metrics;
  final MiningSiteStage stage;
  final bool isCommissioned;
  final double cargo;
  final int projectedValue;
  final bool canEnter;
  final int stepCost;
  final bool canStep;
  final String? stepBlockedReason;
  final MiningSiteId? waitsForSite;
  final int? waitsForSurveyingLevel;
  final double? revealedYield;
  final double unitSaleValue;
  final bool isBusy;

  /// One forward projection per card, computed from the saved anchor. Null
  /// when the card is not operational, storage is full, or no actual fill
  /// lands inside the shared 24h horizon.
  final Duration? timeToFull;

  bool get isBuilt => stage == MiningSiteStage.built;
  MiningSiteCardState get state => metrics.cardState;
  List<RigTier> get deployedRigs => metrics.deployedRigs;
  double get capacity => metrics.capacity;
  double get rate => metrics.rate;
  int get dryMineCount => metrics.dryMineCount;
  int get idleRigCount => metrics.idleRigCount;
  int get openBands => metrics.openBands;
  Map<MiningBand, int> get exhaustedCounts => metrics.exhaustedCounts;

  String get name => definition.name;
  String get cardAsset => definition.cardAsset;
  bool get isOperational => state == MiningSiteCardState.operational;
  bool get isCargoFull => isOperational && capacity > 0 && cargo >= capacity;

  MiningSiteId? get requiredSite => definition.requiredSite;
  int get requiredSurveyingLevel => definition.requiredSurveyingLevel;
}

/// Shared per-site economy metrics derived from a [SiteProgress] under a
/// [TechnologyLevels]. Site Deck, Mine Site, and Star map projections all
/// route deployed rigs, capacity, rate, and the four-way card state through
/// this so the derivations cannot drift apart.
class SiteMetrics {
  const SiteMetrics({
    required this.deployedRigs,
    required this.capacity,
    required this.rate,
    required this.dryMineCount,
    required this.idleRigCount,
    required this.cardState,
    required this.openBands,
    required this.exhaustedCounts,
  });

  /// Every deployed rig, in placement order.
  final List<RigTier> deployedRigs;
  final double capacity;

  /// Nominal rate of the rigs whose mine can currently work (unlimited or
  /// positive HP), in placement order. Full storage keeps this nominal rate.
  final double rate;

  /// Authored finite mines at zero HP, including mines with no rigs.
  final int dryMineCount;

  /// Deployed rigs parked on a dry mine; full storage is not idleness.
  final int idleRigCount;
  final MiningSiteCardState cardState;

  /// Derived sequential depth from the same layout pass: 0 for a locked site,
  /// then 1-4. Cards never build a second layout for this.
  final int openBands;

  /// Distinct mines with exhaustion history per band, from the same layout.
  final Map<MiningBand, int> exhaustedCounts;

  bool get hasRigs => deployedRigs.isNotEmpty;

  static SiteMetrics of({
    required MiningContentRegistry content,
    required MiningSiteDefinition site,
    required SiteProgress progress,
    required TechnologyLevels technology,
  }) {
    final deployedRigs = progress.rigPlacements
        .map((placement) => placement.tier)
        .toList();
    final hasRigs = deployedRigs.isNotEmpty;
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    final workingContributions = <MiningRigContribution>[
      for (var index = 0; index < deployedRigs.length; index++)
        if (layout.rigMineIndex[index] >= 0 &&
            layout.isWorking(layout.rigMineIndex[index]))
          layout.rigContributions[index],
    ];
    final capacity = hasRigs
        ? content.effectiveSiteCapacity(
            site.id,
            layout.rigContributions,
            technology.logistics,
          )
        : 0.0;
    final rate = workingContributions.isEmpty
        ? 0.0
        : content.effectiveSiteRate(
            site.id,
            workingContributions,
            technology.extraction,
          );
    // Staffed sites produce regardless of commissioning; a site only idles
    // once it is commissioned and every rig is gone.
    final cardState = !progress.isBuilt
        ? MiningSiteCardState.locked
        : hasRigs
        ? MiningSiteCardState.operational
        : progress.commissioned
        ? MiningSiteCardState.idle
        : MiningSiteCardState.available;
    return SiteMetrics(
      deployedRigs: deployedRigs,
      capacity: capacity,
      rate: rate,
      dryMineCount: layout.remainingHp.where((hp) => hp == 0).length,
      idleRigCount: layout.rigMineIndex
          .where((index) => index >= 0 && layout.isDry(index))
          .length,
      cardState: cardState,
      openBands: layout.openBands,
      exhaustedCounts: layout.exhaustedCounts,
    );
  }
}

/// Earliest projected storage-full instant across every unlocked planet, or
/// `null` when no operational site is producing toward non-full storage.
/// Pure projection anchored at [MiningSave.lastAccruedAtUtc]: no clock
/// parameter, no accrual, mutation, or persistence. The shell calls this only
/// after the queued lifecycle checkpoint completes.
({MiningSiteId site, DateTime atUtc})? nextStorageFull(
  MiningContentRegistry content,
  MiningSave state,
) {
  final anchor = state.lastAccruedAtUtc.toUtc();
  final simulation = MiningSimulation(content);
  ({MiningSiteId site, DateTime atUtc})? next;
  for (final entry in content.planets.entries) {
    if (!state.unlockedPlanetIds.contains(entry.key)) continue;
    for (final definition in entry.value.sites) {
      final progress = state.sites[definition.id]!;
      final metrics = SiteMetrics.of(
        content: content,
        site: definition,
        progress: progress,
        technology: state.technology,
      );
      if (metrics.cardState != MiningSiteCardState.operational) continue;
      final timeToFull = simulation.projectTimeToFull(
        site: definition,
        progress: progress,
        technology: state.technology,
        anchorUtc: anchor,
      );
      if (timeToFull == null) continue;
      final atUtc = anchor.add(timeToFull);
      if (next == null || atUtc.isBefore(next.atUtc)) {
        next = (site: definition.id, atUtc: atUtc);
      }
    }
  }
  return next;
}

/// Instantaneous active-planet HUD totals: cargo, capacity and floored sale
/// value. Surfaces that show no Site Deck cards use this instead of building
/// [SiteDeckView], so they never run a forward time-to-full projection.
({double cargo, double capacity, int projectedValue}) activePlanetTotals(
  MiningContentRegistry content,
  MiningSave state,
) {
  var capacity = 0.0;
  for (final definition in content.planet(state.activePlanetId).sites) {
    final progress = state.sites[definition.id]!;
    capacity += SiteMetrics.of(
      content: content,
      site: definition,
      progress: progress,
      technology: state.technology,
    ).capacity;
  }
  return (
    cargo: state.storedCargo(content, state.activePlanetId),
    capacity: capacity,
    projectedValue: state.saleValue(content, state.activePlanetId),
  );
}

class MiningSaleAffordance {
  const MiningSaleAffordance._({
    required this.canSell,
    required this.projectedValue,
    required this.label,
    required this.kept,
    required this.soldFromStock,
  });

  factory MiningSaleAffordance.from({
    required bool isBusy,
    required MiningSalePlan plan,
  }) {
    final canSell = !isBusy && !plan.isEmpty;
    final label = isBusy
        ? 'Finishing previous action…'
        : !canSell
        ? 'No cargo to sell.'
        : plan.kept.isEmpty && plan.soldFromStock.isEmpty
        ? 'Sell all cargo for ${formatMiningCash(plan.revenue)} cash.'
        : _planLabel(plan);
    return MiningSaleAffordance._(
      canSell: canSell,
      projectedValue: plan.revenue,
      label: label,
      kept: plan.kept,
      soldFromStock: plan.soldFromStock,
    );
  }

  static String _planLabel(MiningSalePlan plan) {
    final parts = <String>[
      'Sell for ${formatMiningCash(plan.revenue)} cash',
      for (final entry in plan.soldFromStock.entries)
        '${formatMiningCash(entry.value)} '
            '${MiningContentRegistry.resourceSilhouettes[entry.key]!.name} '
            'from stock',
      for (final entry in plan.kept.entries)
        'keep ${formatMiningCash(entry.value)} '
            '${MiningContentRegistry.resourceSilhouettes[entry.key]!.name}',
    ];
    return '${parts.join(', ')}.';
  }

  final bool canSell;
  final int projectedValue;
  final String label;

  /// Units this tap moves from cargo into stock, in authored order.
  final Map<ResourceType, int> kept;

  /// Excess stock sold by this tap, in authored order.
  final Map<ResourceType, int> soldFromStock;
}

/// Presentation projection for the active planet's Site Deck.
class SiteDeckView {
  const SiteDeckView({
    required this.activePlanetId,
    required this.planetName,
    required this.planetAsset,
    this.mapAsset,
    required this.sites,
    required this.cards,
    required this.commissionedCount,
    required this.siteCount,
    required this.totalCargo,
    required this.totalCapacity,
    required this.totalRate,
    required this.projectedValue,
    required this.sale,
    required this.isBusy,
  });

  final MiningPlanetId activePlanetId;
  final String planetName;
  final String planetAsset;

  /// The active body's world-map art; null when the body has no map. Both
  /// home surfaces read [hasMap] to decide on the view toggle.
  final String? mapAsset;
  final List<MiningSiteCardView> sites;
  final Map<MiningSiteId, MiningSiteCardView> cards;
  final int commissionedCount;
  final int siteCount;
  final double totalCargo;
  final double totalCapacity;
  final double totalRate;
  final int projectedValue;
  final MiningSaleAffordance sale;
  final bool isBusy;

  MiningPlanetId get planetId => activePlanetId;
  int get totalSites => siteCount;
  int get commissionedSites => commissionedCount;
  double get cargo => totalCargo;
  double get capacity => totalCapacity;
  double get rate => totalRate;
  int get projectedSale => projectedValue;
  bool get hasMap => mapAsset != null;

  MiningSiteCardView card(MiningSiteId id) => cards[id]!;

  /// [projectTimeToFull] is false only while a scene sheet fully covers the
  /// deck; cards then carry null FULL IN values until the cover closes, so a
  /// hidden deck never runs a forward projection on every tick.
  static SiteDeckView from({
    required MiningSave state,
    required MiningContentRegistry content,
    required bool isBusy,
    bool projectTimeToFull = true,
  }) {
    final planet = content.planet(state.activePlanetId);
    final simulation = projectTimeToFull ? MiningSimulation(content) : null;
    final anchor = state.lastAccruedAtUtc.toUtc();
    final cardList = <MiningSiteCardView>[];
    var commissionedCount = 0;
    var totalCapacity = 0.0;
    var totalRate = 0.0;

    for (final definition in planet.sites) {
      final progress = state.sites[definition.id]!;
      final metrics = SiteMetrics.of(
        content: content,
        site: definition,
        progress: progress,
        technology: state.technology,
      );
      final timeToFull =
          simulation != null &&
              metrics.cardState == MiningSiteCardState.operational
          ? simulation.projectTimeToFull(
              site: definition,
              progress: progress,
              technology: state.technology,
              anchorUtc: anchor,
            )
          : null;
      final siteProjectedValue = content
          .cargoValue(
            definition.id,
            progress.exactStoredAmount,
            state.relaunchCount,
          )
          .floor();
      final isBuilt = progress.isBuilt;
      final stage = progress.stage;
      final stepCost = switch (stage) {
        MiningSiteStage.prospect => definition.surveyCost,
        MiningSiteStage.surveyed => definition.buildCost,
        MiningSiteStage.built => 0,
      };
      final requiredSite = definition.requiredSite;
      // Build is cash-only: only a prospect is gated by its previous site and
      // Surveying. A surveyed card waits for busy and then cash.
      final isProspect = stage == MiningSiteStage.prospect;
      final waitsForSite =
          isProspect &&
              requiredSite != null &&
              !state.sites[requiredSite]!.isBuilt
          ? requiredSite
          : null;
      final waitsForSurveyingLevel =
          isProspect &&
              waitsForSite == null &&
              state.technology.surveying < definition.requiredSurveyingLevel
          ? definition.requiredSurveyingLevel
          : null;
      final stepBlockedReason = isBuilt
          ? null
          : isBusy
          ? 'Finishing previous action…'
          : waitsForSite != null
          ? 'Build ${content.site(waitsForSite).name} first.'
          : waitsForSurveyingLevel != null
          ? 'Requires Surveying $waitsForSurveyingLevel.'
          : state.cash < stepCost
          ? 'Need ${formatMiningCash(stepCost)} cash.'
          : null;
      if (progress.commissioned) commissionedCount++;
      totalCapacity += metrics.capacity;
      totalRate += metrics.rate;
      cardList.add(
        MiningSiteCardView(
          id: definition.id,
          definition: definition,
          metrics: metrics,
          stage: stage,
          isCommissioned: progress.commissioned,
          cargo: progress.storedAmount,
          projectedValue: siteProjectedValue,
          canEnter: isBuilt,
          stepCost: stepCost,
          canStep: !isBuilt && stepBlockedReason == null,
          stepBlockedReason: stepBlockedReason,
          waitsForSite: waitsForSite,
          waitsForSurveyingLevel: waitsForSurveyingLevel,
          revealedYield: stage == MiningSiteStage.prospect
              ? null
              : definition.baseRatePerSecond,
          unitSaleValue: MiningContentRegistry.resourceValue(
            definition.resource,
            MiningAmount.integer(1),
            state.relaunchCount,
          ).toDouble(),
          isBusy: isBusy,
          timeToFull: timeToFull,
        ),
      );
    }

    final cards = <MiningSiteId, MiningSiteCardView>{
      for (final card in cardList) card.id: card,
    };
    return SiteDeckView(
      activePlanetId: state.activePlanetId,
      planetName: planet.name,
      planetAsset: planet.planetAsset,
      mapAsset: planet.mapAsset,
      sites: List<MiningSiteCardView>.unmodifiable(cardList),
      cards: Map<MiningSiteId, MiningSiteCardView>.unmodifiable(cards),
      commissionedCount: commissionedCount,
      siteCount: planet.sites.length,
      totalCargo: state.storedCargo(content, planet.id),
      totalCapacity: totalCapacity,
      totalRate: totalRate,
      projectedValue: state.saleValue(content, state.activePlanetId),
      sale: MiningSaleAffordance.from(
        isBusy: isBusy,
        plan: MiningSalePlan.of(content, state),
      ),
      isBusy: isBusy,
    );
  }
}
