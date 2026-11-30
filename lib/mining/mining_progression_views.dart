import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_deck_view.dart';

class TechnologyTrackView {
  const TechnologyTrackView({
    required this.track,
    required this.name,
    required this.level,
    required this.currentEffect,
    required this.nextEffect,
    required this.cost,
    required this.gateSiteName,
    required this.isGateSatisfied,
    required this.isAffordable,
    required this.isMaxLevel,
    required this.disabledReason,
    this.isBusy = false,
  });

  final TechnologyTrack track;
  final String name;
  final int level;
  final String currentEffect;
  final String? nextEffect;
  final int? cost;
  final String? gateSiteName;
  final bool isGateSatisfied;
  final bool isAffordable;
  final bool isMaxLevel;
  final String? disabledReason;
  final bool isBusy;

  bool get canPurchase =>
      !isBusy && !isMaxLevel && isGateSatisfied && isAffordable;
}

class TechnologySheetView {
  const TechnologySheetView({required this.tracks});

  final List<TechnologyTrackView> tracks;

  TechnologyTrackView track(TechnologyTrack track) =>
      tracks.singleWhere((view) => view.track == track);

  static TechnologySheetView from({
    required MiningSave state,
    required MiningContentRegistry content,
    bool isBusy = false,
  }) => TechnologySheetView(
    tracks: List<TechnologyTrackView>.unmodifiable([
      for (final track in TechnologyTrack.values)
        _trackView(state, content, track, isBusy: isBusy),
    ]),
  );

  static TechnologyTrackView _trackView(
    MiningSave state,
    MiningContentRegistry content,
    TechnologyTrack track, {
    bool isBusy = false,
  }) {
    final level = state.technology.levelFor(track);
    final name = _trackName(track);

    if (level >= MiningContentRegistry.maxTechnologyLevel) {
      return TechnologyTrackView(
        track: track,
        name: name,
        level: level,
        currentEffect: _effect(state, content, track, level, isNext: false),
        nextEffect: null,
        cost: null,
        gateSiteName: null,
        isGateSatisfied: true,
        isAffordable: true,
        isMaxLevel: true,
        disabledReason: 'Technology is at max level.',
        isBusy: isBusy,
      );
    }

    final gateSite = MiningContentRegistry.technologySiteGates[level];
    final gateSatisfied = state.sites[gateSite]?.commissioned == true;
    final cost = MiningContentRegistry.technologyCosts[level];
    final affordable = state.cash >= cost;

    return TechnologyTrackView(
      track: track,
      name: name,
      level: level,
      currentEffect: _effect(state, content, track, level, isNext: false),
      nextEffect: _effect(state, content, track, level + 1, isNext: true),
      cost: cost,
      gateSiteName: content.site(gateSite).name,
      isGateSatisfied: gateSatisfied,
      isAffordable: affordable,
      isMaxLevel: false,
      disabledReason: isBusy
          ? 'Finishing previous action…'
          : !gateSatisfied
          ? 'Commission the ${content.site(gateSite).name} site first.'
          : !affordable
          ? 'Need ${formatMiningCash(cost)} cash.'
          : null,
      isBusy: isBusy,
    );
  }

  static String _trackName(TechnologyTrack track) =>
      '${track.name[0].toUpperCase()}${track.name.substring(1)}';

  static String _effect(
    MiningSave state,
    MiningContentRegistry content,
    TechnologyTrack track,
    int level, {
    required bool isNext,
  }) {
    switch (track) {
      case TechnologyTrack.extraction:
        return 'Mining rate ×'
            '${MiningContentRegistry.extractionRateMultipliers[level].toStringAsFixed(2)}';
      case TechnologyTrack.logistics:
        final storage =
            MiningContentRegistry.logisticsCapacityMultipliers[level];
        final rate = MiningContentRegistry
            .extractionRateMultipliers[state.technology.extraction];
        final window = Duration(
          microseconds:
              (MiningContentRegistry.storageWindow.inMicroseconds *
                      storage /
                      rate)
                  .round(),
        );
        return 'Storage ×${storage.toStringAsFixed(2)}'
            ' · fills in ${formatMiningDuration(window)} at T1';
      case TechnologyTrack.surveying:
        final planet = content.planet(state.activePlanetId);
        final sites = <String>[
          for (final site in planet.sites)
            if (site.requiredSurveyingLevel == level &&
                state.sites[site.id]?.unlocked != true)
              site.name,
        ];
        final deposits = planet.sites
            .expand((site) => site.deposits)
            .where((deposit) => deposit.requiredSurveyingLevel == level)
            .length;
        MiningPlanetDefinition? frontier;
        for (final candidate in content.planets.values) {
          if (!state.unlockedPlanetIds.contains(candidate.id) &&
              candidate.unlockRequiredSurveyingLevel == level) {
            frontier = candidate;
            break;
          }
        }
        if (isNext) {
          return [
            for (final name in sites) 'Reveals $name',
            if (deposits > 0)
              'Surveys $deposits new ${planet.name} '
                  '${deposits == 1 ? 'deposit' : 'deposits'}',
            if (frontier != null) 'Needed for ${frontier.name}',
            if (sites.isEmpty && deposits == 0 && frontier == null)
              'No new ${planet.name} deposits',
          ].join(' · ');
        }
        return [
          for (final name in sites) '$name revealed',
          if (deposits > 0)
            'Surveys $deposits ${planet.name} '
                '${deposits == 1 ? 'deposit' : 'deposits'}',
          if (frontier != null) 'Permits ${frontier.name}',
          if (sites.isEmpty && deposits == 0 && frontier == null)
            'No ${planet.name} deposits',
        ].join(' · ');
    }
  }
}

enum StellarMapRequirementKind { mastery, surveying, cash }

class StellarMapRequirementView {
  const StellarMapRequirementView({
    required this.label,
    required this.isSatisfied,
    this.currentValue,
    this.kind,
  });

  final String label;
  final bool isSatisfied;

  /// Live display value beside the authored threshold (current Surveying
  /// level or cash). Null for requirements without a numeric current value.
  final String? currentValue;
  final StellarMapRequirementKind? kind;

  bool get satisfied => isSatisfied;
}

class StellarMapSiteIndicatorView {
  const StellarMapSiteIndicatorView({
    required this.id,
    required this.name,
    required this.state,
    required this.isUnlocked,
    required this.isCommissioned,
    required this.cargo,
    required this.capacity,
    required this.rate,
    required this.projectedValue,
  });

  final MiningSiteId id;
  final String name;
  final MiningSiteCardState state;
  final bool isUnlocked;
  final bool isCommissioned;
  final double cargo;
  final double capacity;
  final double rate;
  final int projectedValue;

  double get storedAmount => cargo;
  bool get isOperational => state == MiningSiteCardState.operational;
}

class StellarMapPlanetView {
  const StellarMapPlanetView({
    required this.id,
    required this.name,
    required this.isUnlocked,
    required this.isActive,
    required this.sitesCommissioned,
    required this.siteTotal,
    required this.requiredMasteryPlanetId,
    required this.hasRequiredMastery,
    required this.requiredSurveyingLevel,
    required this.hasSurveying,
    required this.unlockCashCost,
    required this.hasCash,
    this.cargo = 0,
    this.capacity = 0,
    this.rate = 0,
    this.projectedValue = 0,
    this.siteIndicators = const [],
    this.requirements = const [],
    this.isBusy = false,
  });

  final MiningPlanetId id;
  final String name;
  final bool isUnlocked;
  final bool isActive;
  final int sitesCommissioned;
  final int siteTotal;
  final MiningPlanetId? requiredMasteryPlanetId;
  final bool hasRequiredMastery;
  final int requiredSurveyingLevel;
  final bool hasSurveying;
  final int unlockCashCost;
  final bool hasCash;
  final double cargo;
  final double capacity;
  final double rate;
  final int projectedValue;
  final List<StellarMapSiteIndicatorView> siteIndicators;
  final List<StellarMapRequirementView> requirements;
  final bool isBusy;

  /// Kept as source-compatible aliases while Stellar Map presentation moves.
  int get commissionedCount => sitesCommissioned;
  int get totalSites => siteTotal;
  double get totalCargo => cargo;
  double get totalCapacity => capacity;
  double get productionRate => rate;
  int get projectedSale => projectedValue;
  List<StellarMapSiteIndicatorView> get indicators => siteIndicators;

  StellarMapSiteIndicatorView siteIndicator(MiningSiteId id) =>
      siteIndicators.singleWhere((indicator) => indicator.id == id);

  List<StellarMapRequirementView> get requirementIndicators => requirements;

  bool get canUnlock =>
      !isUnlocked &&
      requiredMasteryPlanetId != null &&
      hasRequiredMastery &&
      hasSurveying &&
      hasCash;
}

class StellarMapView {
  const StellarMapView({
    required this.planets,
    required this.relaunchCount,
    required this.isRelaunchUnlocked,
    required this.canRelaunch,
    required this.nextSaleMultiplier,
  });

  final List<StellarMapPlanetView> planets;

  /// Derived read-model values for the Relaunch card, computed from the
  /// display state; none of them are saved flags.
  final int relaunchCount;
  final bool isRelaunchUnlocked;
  final bool canRelaunch;
  final double nextSaleMultiplier;

  StellarMapPlanetView planet(MiningPlanetId id) =>
      planets.singleWhere((view) => view.id == id);

  static StellarMapView from({
    required MiningSave state,
    required MiningContentRegistry content,
    bool isBusy = false,
  }) {
    final unlockedPlanetIds = state.unlockedPlanetIds;
    final commissionedSiteIds = state.sites.entries
        .where((entry) => entry.value.commissioned)
        .map((entry) => entry.key);
    final isRelaunchUnlocked = content.isPlanetMastered(
      content.finalPlanetId,
      commissionedSiteIds,
    );

    return StellarMapView(
      planets: List<StellarMapPlanetView>.unmodifiable([
        for (final definition in content.planets.values)
          if (_isVisible(definition, unlockedPlanetIds))
            _planetView(
              state,
              content,
              definition,
              commissionedSiteIds,
              isBusy: isBusy,
            ),
      ]),
      relaunchCount: state.relaunchCount,
      isRelaunchUnlocked: isRelaunchUnlocked,
      canRelaunch: isRelaunchUnlocked && !isBusy,
      nextSaleMultiplier: MiningContentRegistry.saleMultiplier(
        state.relaunchCount + 1,
      ),
    );
  }

  static bool _isVisible(
    MiningPlanetDefinition definition,
    Set<MiningPlanetId> unlockedPlanetIds,
  ) {
    final requiredMasteryPlanetId = definition.unlockRequiredMasteryPlanetId;
    return definition.id == MiningPlanetId.homeworld ||
        unlockedPlanetIds.contains(definition.id) ||
        (requiredMasteryPlanetId != null &&
            unlockedPlanetIds.contains(requiredMasteryPlanetId));
  }

  static StellarMapPlanetView _planetView(
    MiningSave state,
    MiningContentRegistry content,
    MiningPlanetDefinition definition,
    Iterable<MiningSiteId> commissionedSiteIds, {
    required bool isBusy,
  }) {
    final requiredMasteryPlanetId = definition.unlockRequiredMasteryPlanetId;
    final isUnlocked = state.unlockedPlanetIds.contains(definition.id);
    final hasRequiredMastery =
        requiredMasteryPlanetId == null ||
        content.isPlanetMastered(requiredMasteryPlanetId, commissionedSiteIds);
    final sitesCommissioned = definition.sites
        .where((site) => state.sites[site.id]?.commissioned == true)
        .length;
    final indicators = <StellarMapSiteIndicatorView>[];
    var capacity = 0.0;
    var rate = 0.0;
    for (final site in definition.sites) {
      final progress = state.sites[site.id]!;
      final metrics = SiteMetrics.of(
        content: content,
        site: site,
        progress: progress,
        technology: state.technology,
      );
      indicators.add(
        StellarMapSiteIndicatorView(
          id: site.id,
          name: site.name,
          state: metrics.cardState,
          isUnlocked: progress.unlocked,
          isCommissioned: progress.commissioned,
          cargo: progress.storedAmount,
          capacity: metrics.capacity,
          rate: metrics.rate,
          projectedValue: content
              .cargoValue(
                site.id,
                progress.exactStoredAmount,
                state.relaunchCount,
              )
              .floor(),
        ),
      );
      capacity += metrics.capacity;
      rate += metrics.rate;
    }
    final requirements = <StellarMapRequirementView>[];
    if (requiredMasteryPlanetId != null) {
      final requiredPlanet = content.planet(requiredMasteryPlanetId);
      final requiredCommissioned = requiredPlanet.sites
          .where((site) => state.sites[site.id]?.commissioned == true)
          .length;
      requirements.add(
        StellarMapRequirementView(
          label:
              '${requiredPlanet.name} sites '
              '$requiredCommissioned/${requiredPlanet.sites.length}',
          isSatisfied: hasRequiredMastery,
          kind: StellarMapRequirementKind.mastery,
        ),
      );
      requirements.add(
        StellarMapRequirementView(
          label: 'Surveying ${definition.unlockRequiredSurveyingLevel}',
          isSatisfied:
              state.technology.surveying >=
              definition.unlockRequiredSurveyingLevel,
          currentValue: 'now LV ${state.technology.surveying}',
          kind: StellarMapRequirementKind.surveying,
        ),
      );
    }
    if (requiredMasteryPlanetId != null && definition.unlockCashCost > 0) {
      requirements.add(
        StellarMapRequirementView(
          label: '${formatMiningCash(definition.unlockCashCost)} cash',
          isSatisfied: isUnlocked || state.cash >= definition.unlockCashCost,
          currentValue: formatMiningCash(state.cash),
          kind: StellarMapRequirementKind.cash,
        ),
      );
    }

    return StellarMapPlanetView(
      id: definition.id,
      name: definition.name,
      isUnlocked: isUnlocked,
      isActive: state.activePlanetId == definition.id,
      sitesCommissioned: sitesCommissioned,
      siteTotal: definition.sites.length,
      requiredMasteryPlanetId: requiredMasteryPlanetId,
      hasRequiredMastery: hasRequiredMastery,
      requiredSurveyingLevel: definition.unlockRequiredSurveyingLevel,
      hasSurveying:
          state.technology.surveying >= definition.unlockRequiredSurveyingLevel,
      unlockCashCost: definition.unlockCashCost,
      hasCash: isUnlocked || state.cash >= definition.unlockCashCost,
      cargo: state.storedCargo(content, definition.id),
      capacity: capacity,
      rate: rate,
      projectedValue: state.saleValue(content, definition.id),
      siteIndicators: List<StellarMapSiteIndicatorView>.unmodifiable(
        indicators,
      ),
      requirements: List<StellarMapRequirementView>.unmodifiable(requirements),
      isBusy: isBusy,
    );
  }
}
