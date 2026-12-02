import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_mining_layout.dart';

enum MiningGoalKind {
  commissionSite,
  unlockSite,
  researchSurveying,
  unlockPlanet,
  returnToFrontier,
  relaunch,
}

enum MiningGoalTargetKind { mineSite, technology, stellarMap, none }

/// Where tapping the next-goal strip navigates. Navigation only: a target
/// never names a mutation.
class MiningGoalTarget {
  const MiningGoalTarget.mineSite(MiningSiteId this.siteId)
    : kind = MiningGoalTargetKind.mineSite,
      track = null;
  const MiningGoalTarget.technology(TechnologyTrack this.track)
    : kind = MiningGoalTargetKind.technology,
      siteId = null;
  const MiningGoalTarget.stellarMap()
    : kind = MiningGoalTargetKind.stellarMap,
      siteId = null,
      track = null;
  const MiningGoalTarget.none()
    : kind = MiningGoalTargetKind.none,
      siteId = null,
      track = null;

  final MiningGoalTargetKind kind;
  final MiningSiteId? siteId;
  final TechnologyTrack? track;

  bool get isNavigable => kind != MiningGoalTargetKind.none;

  @override
  bool operator ==(Object other) =>
      other is MiningGoalTarget &&
      kind == other.kind &&
      siteId == other.siteId &&
      track == other.track;

  @override
  int get hashCode => Object.hash(kind, siteId, track);

  @override
  String toString() =>
      'MiningGoalTarget(${kind.name}, ${siteId?.name}, ${track?.name})';
}

/// Stateless projection of the one next progression step, walked along the
/// authored Homeworld -> Lunar Frontier -> Mars Frontier -> Ceres Frontier ->
/// Io Frontier order in the same guard order as [MiningController]'s unlock,
/// research, and planet actions.
class MiningNextGoalView {
  const MiningNextGoalView({
    required this.kind,
    required this.title,
    required this.detail,
    required this.target,
    required this.cash,
    this.cashCost,
    this.sellWouldAfford = false,
  });

  final MiningGoalKind kind;
  final String title;
  final String detail;
  final MiningGoalTarget target;
  final int cash;

  /// Cash the goal still needs in total, or null when the goal is not
  /// cash-gated.
  final int? cashCost;

  /// Selling every unlocked planet's cargo would cover [cashCost].
  final bool sellWouldAfford;

  bool get isCashGated => cashCost != null;

  bool get isReady => cashCost != null && cash >= cashCost!;

  double? get progress {
    final cost = cashCost;
    if (cost == null) return null;
    if (cost <= 0) return 1;
    return (cash / cost).clamp(0.0, 1.0).toDouble();
  }

  String? get cashLabel {
    final cost = cashCost;
    if (cost == null) return null;
    return '${formatMiningCash(cash)} / ${formatMiningCash(cost)}';
  }

  String get semanticsLabel {
    final cost = cashCost;
    final cashPart = cost == null
        ? ''
        : ' ${formatMiningCash(cash)} of ${formatMiningCash(cost)} cash.';
    return 'Next goal: $title. $detail$cashPart';
  }

  /// [sellableValue] is the floored sale value across all unlocked planets
  /// ([SiteDeckView.sale.projectedValue]), so the sell hint never disagrees
  /// with the Sell button.
  static MiningNextGoalView from({
    required MiningSave state,
    required MiningContentRegistry content,
    required int sellableValue,
  }) {
    final ladder = _GoalLadder(state, content, sellableValue);
    for (final planetId in MiningPlanetId.values) {
      if (state.unlockedPlanetIds.contains(planetId) &&
          !ladder.isMastered(planetId)) {
        return ladder.frontier(planetId);
      }
    }
    for (final planetId in MiningPlanetId.values) {
      if (!state.unlockedPlanetIds.contains(planetId)) {
        return ladder.nextPlanet(planetId);
      }
    }
    return ladder.complete();
  }
}

class _GoalLadder {
  _GoalLadder(this.state, this.content, this.sellableValue)
    : commissioned = {
        for (final entry in state.sites.entries)
          if (entry.value.commissioned) entry.key,
      };

  final MiningSave state;
  final MiningContentRegistry content;
  final int sellableValue;
  final Set<MiningSiteId> commissioned;

  bool isMastered(MiningPlanetId id) =>
      content.isPlanetMastered(id, commissioned);

  MiningNextGoalView frontier(MiningPlanetId planetId) {
    final planet = content.planet(planetId);
    if (planetId != state.activePlanetId) {
      final done = planet.sites
          .where((site) => commissioned.contains(site.id))
          .length;
      return _plain(
        kind: MiningGoalKind.returnToFrontier,
        title: 'Return to ${planet.name}',
        detail: '$done/${planet.sites.length} sites commissioned.',
        target: const MiningGoalTarget.stellarMap(),
      );
    }
    final site = planet.sites.firstWhere(
      (site) => !commissioned.contains(site.id),
    );
    if (state.sites[site.id]!.unlocked) return _motherlode(site);
    if (state.technology.surveying < site.requiredSurveyingLevel) {
      return _surveying(neededFor: site.name);
    }
    return _unlockSite(site);
  }

  MiningNextGoalView nextPlanet(MiningPlanetId planetId) {
    final planet = content.planet(planetId);
    if (state.technology.surveying < planet.unlockRequiredSurveyingLevel) {
      return _surveying(neededFor: planet.name);
    }
    return _cashGoal(
      kind: MiningGoalKind.unlockPlanet,
      title: 'Unlock ${planet.name}',
      cost: planet.unlockCashCost,
      defaultDetail: 'Unlock it from the Stellar Map.',
      readyDetail: 'Ready on the Stellar Map.',
      target: const MiningGoalTarget.stellarMap(),
    );
  }

  MiningNextGoalView complete() => _plain(
    kind: MiningGoalKind.relaunch,
    title: 'Relaunch',
    // formatSaleMultiplier includes the × sign.
    detail:
        'Start again with sales '
        '${formatSaleMultiplier(MiningContentRegistry.saleMultiplier(state.relaunchCount + 1))}.',
    target: const MiningGoalTarget.stellarMap(),
  );

  /// The existing unlock-site step, shared by the ladder and by the defensive
  /// Surveying-gate fallback.
  MiningNextGoalView _unlockSite(MiningSiteDefinition site) => _cashGoal(
    kind: MiningGoalKind.unlockSite,
    title: 'Unlock ${site.name}',
    cost: site.unlockCost,
    defaultDetail: 'Unlock it on its site card.',
    readyDetail: 'Ready: unlock it on its site card.',
    target: const MiningGoalTarget.none(),
  );

  /// The next step toward [site]'s Motherlode. A spent site keeps digging
  /// with its own crew even when the dock is empty; only a planet with no
  /// rigs left at all falls back to a spawn cost.
  MiningNextGoalView _motherlode(MiningSiteDefinition site) {
    final planetId = content.planetForSite(site.id);
    final planet = content.planet(planetId);
    final progress = state.sites[site.id]!;
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    final title = 'Reach the ${site.name} Motherlode';
    final target = MiningGoalTarget.mineSite(site.id);
    final motherlodeOpen = layout.openBands == MiningBand.values.length;
    final hasDockRig = state.docks[planetId]!.values.any(
      (tier) => tier != null,
    );
    final siteStaffed = progress.rigPlacements.isNotEmpty;
    final planetStaffed = planet.sites.any(
      (candidate) => state.sites[candidate.id]!.rigPlacements.isNotEmpty,
    );
    final isFinalSite =
        planet.sites
            .where((candidate) => !commissioned.contains(candidate.id))
            .length ==
        1;
    // The reward is never the next action: keep it beside the instruction.
    final reward = motherlodeOpen && isFinalSite && planet.masteryRewardCash > 0
        ? ' Last ${planet.name} site: mastery pays '
              '+${formatMiningCash(planet.masteryRewardCash)} cash.'
        : '';

    if (motherlodeOpen) {
      if (hasDockRig) {
        return _plain(
          kind: MiningGoalKind.commissionSite,
          title: title,
          detail: 'Deploy a rig on the Motherlode.$reward',
          target: target,
        );
      }
      if (planetStaffed) {
        return _plain(
          kind: MiningGoalKind.commissionSite,
          title: title,
          detail: 'Recall a rig and deploy it on the Motherlode.$reward',
          target: target,
        );
      }
      final spawnDetail =
          'Spawn a rig for ${formatMiningCash(planet.rigSpawnCost)} cash, '
          'then deploy it on the Motherlode.$reward';
      return _cashGoal(
        kind: MiningGoalKind.commissionSite,
        title: title,
        cost: planet.rigSpawnCost,
        defaultDetail: spawnDetail,
        readyDetail: spawnDetail,
        target: target,
      );
    }

    final lockedBand = MiningBand.values[layout.openBands];
    final previousBand = MiningBand.values[layout.openBands - 1];
    final remaining = (2 - layout.exhaustedCounts[previousBand]!).clamp(0, 2);
    final digDetail =
        'Exhaust $remaining more ${previousBand.label.toLowerCase()} '
        'to open the ${lockedBand.label.toLowerCase()}.';
    if (siteStaffed) {
      return _plain(
        kind: MiningGoalKind.commissionSite,
        title: title,
        detail: digDetail,
        target: target,
      );
    }
    if (hasDockRig) {
      return _plain(
        kind: MiningGoalKind.commissionSite,
        title: title,
        detail: 'Deploy a rig beside a resource.',
        target: target,
      );
    }
    if (planetStaffed) {
      return _plain(
        kind: MiningGoalKind.commissionSite,
        title: title,
        detail: 'Recall a rig from another site and deploy it here.',
        target: target,
      );
    }
    final spawnDetail =
        'Spawn a rig for ${formatMiningCash(planet.rigSpawnCost)} cash, '
        'then deploy it.';
    return _cashGoal(
      kind: MiningGoalKind.commissionSite,
      title: title,
      cost: planet.rigSpawnCost,
      defaultDetail: spawnDetail,
      readyDetail: spawnDetail,
      target: target,
    );
  }

  MiningNextGoalView _surveying({required String neededFor}) {
    final level = state.technology.surveying;
    final gate = MiningContentRegistry.technologySiteGates[level];
    // Unreachable with authored content (every gate precedes what it
    // unlocks); kept so an inconsistent state still names a valid step. A
    // locked gate must never navigate to a locked Mine Site.
    if (state.sites[gate]?.unlocked != true) {
      return _unlockSite(content.site(gate));
    }
    return _cashGoal(
      kind: MiningGoalKind.researchSurveying,
      title: 'Research Surveying ${level + 1}',
      cost: MiningContentRegistry.technologyCosts[level],
      defaultDetail: 'Needed for $neededFor.',
      readyDetail: 'Ready in Technology.',
      target: const MiningGoalTarget.technology(TechnologyTrack.surveying),
    );
  }

  MiningNextGoalView _cashGoal({
    required MiningGoalKind kind,
    required String title,
    required int cost,
    required String defaultDetail,
    required String readyDetail,
    required MiningGoalTarget target,
  }) {
    final ready = state.cash >= cost;
    final sellWouldAfford = !ready && state.cash + sellableValue >= cost;
    return MiningNextGoalView(
      kind: kind,
      title: title,
      detail: ready
          ? readyDetail
          : sellWouldAfford
          ? 'Sell cargo to afford it.'
          : defaultDetail,
      target: target,
      cash: state.cash,
      cashCost: cost,
      sellWouldAfford: sellWouldAfford,
    );
  }

  MiningNextGoalView _plain({
    required MiningGoalKind kind,
    required String title,
    required String detail,
    required MiningGoalTarget target,
  }) => MiningNextGoalView(
    kind: kind,
    title: title,
    detail: detail,
    target: target,
    cash: state.cash,
  );
}
