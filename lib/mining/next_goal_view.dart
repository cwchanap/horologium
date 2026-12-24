import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_mining_layout.dart';

enum MiningGoalKind {
  commissionSite,
  surveySite,
  buildSite,
  researchSurveying,
  surveyPlanet,
  unlockPlanet,
  returnToFrontier,
  relaunch,
}

enum MiningGoalTargetKind { mineSite, technology, starMap, siteStep }

/// Where tapping the next-goal strip navigates. Navigation only: a target
/// never names a mutation. A `siteStep` target names the site whose survey
/// or build step the goal asks for; the world map consumes it to select the
/// pin, while the Site Deck and shell treat it as informational.
class MiningGoalTarget {
  const MiningGoalTarget.mineSite(MiningSiteId this.siteId)
    : kind = MiningGoalTargetKind.mineSite,
      track = null;
  const MiningGoalTarget.technology(TechnologyTrack this.track)
    : kind = MiningGoalTargetKind.technology,
      siteId = null;
  const MiningGoalTarget.starMap()
    : kind = MiningGoalTargetKind.starMap,
      siteId = null,
      track = null;
  const MiningGoalTarget.siteStep(MiningSiteId this.siteId)
    : kind = MiningGoalTargetKind.siteStep,
      track = null;

  final MiningGoalTargetKind kind;
  final MiningSiteId? siteId;
  final TechnologyTrack? track;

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
    this.rewardCash,
    this.accessibleAction,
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

  /// Authored completion reward attached to this goal; null when the goal
  /// carries none. Rendered as its own reserved label so the compact strip
  /// cannot truncate it away.
  final int? rewardCash;

  /// A screen-reader-only custom action that also reaches this goal. Only
  /// [semanticsLabel] names it; the visible [detail] never does.
  final String? accessibleAction;

  String? get rewardLabel =>
      rewardCash == null ? null : '+${formatMiningCash(rewardCash!)}';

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
    final pair = formatMiningCashPair(cash, cost);
    return '${pair.first} / ${pair.second}';
  }

  String get semanticsLabel {
    final cost = cashCost;
    final pair = cost == null ? null : formatMiningCashPair(cash, cost);
    final cashPart = pair == null
        ? ''
        : ' ${pair.first} of ${pair.second} cash.';
    final reward = rewardCash;
    final rewardPart = reward == null
        ? ''
        : ' Mastery pays ${formatMiningCash(reward)} cash.';
    final action = accessibleAction;
    final actionPart = action == null
        ? ''
        : ' Or use the "$action" action on a rig.';
    return 'Next goal: $title. $detail$actionPart$cashPart$rewardPart';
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

/// Whether a same-site long-press move can reach a needed mine now.
enum _DirectMoveState { none, cargoOnly, legal }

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
        target: const MiningGoalTarget.starMap(),
      );
    }
    final site = planet.sites.firstWhere(
      (site) => !commissioned.contains(site.id),
    );
    final progress = state.sites[site.id]!;
    if (progress.isBuilt) return _motherlode(site);
    if (progress.stage == MiningSiteStage.surveyed) {
      return _stepGoal(site, progress.stage);
    }
    if (state.technology.surveying < site.requiredSurveyingLevel) {
      return _surveying(neededFor: site.name);
    }
    return _stepGoal(site, progress.stage);
  }

  MiningNextGoalView nextPlanet(MiningPlanetId planetId) {
    final planet = content.planet(planetId);
    if (!state.surveyedPlanetIds.contains(planetId)) {
      return _cashGoal(
        kind: MiningGoalKind.surveyPlanet,
        title: 'Survey ${planet.name}',
        cost: planet.surveyCost,
        defaultDetail: 'Survey it from the Star map.',
        readyDetail: 'Ready on the Star map.',
        target: const MiningGoalTarget.starMap(),
      );
    }
    if (state.technology.surveying < planet.unlockRequiredSurveyingLevel) {
      return _surveying(neededFor: planet.name);
    }
    return _cashGoal(
      kind: MiningGoalKind.unlockPlanet,
      title: 'Unlock ${planet.name}',
      cost: planet.unlockCashCost,
      defaultDetail: 'Unlock it from the Star map.',
      readyDetail: 'Ready on the Star map.',
      target: const MiningGoalTarget.starMap(),
    );
  }

  MiningNextGoalView complete() => _plain(
    kind: MiningGoalKind.relaunch,
    title: 'Relaunch',
    // formatSaleMultiplier includes the × sign.
    detail:
        'Start again with sales '
        '${formatSaleMultiplier(MiningContentRegistry.saleMultiplier(state.relaunchCount + 1))}.',
    target: const MiningGoalTarget.starMap(),
  );

  /// The next non-built step for [site], shared by the ladder and by the
  /// defensive Surveying-gate fallback. Build is cash-only, so a surveyed site
  /// always asks to build, even before the Surveying check.
  MiningNextGoalView _stepGoal(
    MiningSiteDefinition site,
    MiningSiteStage stage,
  ) {
    if (stage == MiningSiteStage.surveyed) {
      return _cashGoal(
        kind: MiningGoalKind.buildSite,
        title: 'Build ${site.name}',
        cost: site.buildCost,
        defaultDetail: 'Build it next.',
        readyDetail: 'Ready to build.',
        target: MiningGoalTarget.siteStep(site.id),
      );
    }
    return _cashGoal(
      kind: MiningGoalKind.surveySite,
      title: 'Survey ${site.name}',
      cost: site.surveyCost,
      defaultDetail: 'Survey it next.',
      readyDetail: 'Ready to survey.',
      target: MiningGoalTarget.siteStep(site.id),
    );
  }

  /// The next step toward [site]'s Motherlode. A site advances only while a
  /// rig works a still-unexhausted finite mine in the prerequisite band; a
  /// rig on a lower or already-counted mine has to move first. Every move
  /// instruction uses the controller's own slot, capacity and exact-cargo
  /// rules, so the goal never names an action the player cannot take.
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
    final isFinalSite =
        planet.sites
            .where((candidate) => !commissioned.contains(candidate.id))
            .length ==
        1;
    // The reward is its own reserved strip suffix, never part of the sentence
    // the compact row ellipsizes.
    final rewardCash =
        motherlodeOpen && isFinalSite && planet.masteryRewardCash > 0
        ? planet.masteryRewardCash
        : null;

    if (motherlodeOpen) {
      final motherlodeIndex = site.deposits.indexWhere(
        (deposit) => bandForDeposit(deposit) == MiningBand.motherlode,
      );
      final canDeploy =
          hasDockRig && _canPlaceOn(site, progress, layout, motherlodeIndex);
      if (canDeploy) {
        return _plain(
          kind: MiningGoalKind.commissionSite,
          title: title,
          detail: 'Deploy a rig on the Motherlode.',
          target: target,
          rewardCash: rewardCash,
        );
      }
      final directMove = _directMoveState(site, progress, [motherlodeIndex]);
      if (directMove != _DirectMoveState.none) {
        return _plain(
          kind: MiningGoalKind.commissionSite,
          title: title,
          detail: directMove == _DirectMoveState.cargoOnly
              ? 'Sell cargo, then long-press a rig and drag it onto the '
                    'Motherlode.'
              : 'Long-press a rig and drag it onto the Motherlode.',
          // Only screen readers have the custom move action; sighted copy
          // never names it.
          accessibleAction: 'Move to Motherlode',
          target: target,
          rewardCash: rewardCash,
        );
      }
      if (progress.rigPlacements.isNotEmpty) {
        return _plain(
          kind: MiningGoalKind.commissionSite,
          title: title,
          detail: _recallOrSell(
            site: site,
            progress: progress,
            planetId: planetId,
            destination: 'the Motherlode',
            deferToAnotherSite: false,
          ),
          target: target,
          rewardCash: rewardCash,
        );
      }
      if (_otherHasMovableRig(planetId, site.id)) {
        return _plain(
          kind: MiningGoalKind.commissionSite,
          title: title,
          detail: _recallOrSell(
            site: site,
            progress: progress,
            planetId: planetId,
            destination: 'the Motherlode',
            deferToAnotherSite: true,
          ),
          target: target,
          rewardCash: rewardCash,
        );
      }
      return _spawnGoal(
        planet: planet,
        title: title,
        target: target,
        deployDetail: 'then deploy it on the Motherlode.',
        rewardCash: rewardCash,
      );
    }

    final lockedBand = MiningBand.values[layout.openBands];
    final previousBand = MiningBand.values[layout.openBands - 1];
    final remaining = (2 - layout.exhaustedCounts[previousBand]!).clamp(0, 2);
    final moreLabel = remaining == 1
        ? _singularBand(previousBand)
        : previousBand.label.toLowerCase();
    final digDetail =
        'Exhaust $remaining more $moreLabel '
        'to open the ${lockedBand.label.toLowerCase()}.';
    // Every non-digging move keeps the same count and names the needed band,
    // so a dock rig is never free to pick a pocket or an already-counted mine.
    String withCount(String action) =>
        'Exhaust $remaining more $moreLabel: $action';
    final needed = _neededMines(site, progress, previousBand);
    if (_isDigging(needed, progress, layout)) {
      final detail = _isStorageFull(site, progress, layout)
          // Full storage stops both yield and HP drain, so a bare exhaustion
          // wait would never finish.
          ? 'Exhaust $remaining more $moreLabel to open the '
                '${lockedBand.label.toLowerCase()}: sell cargo first.'
          : digDetail;
      return _plain(
        kind: MiningGoalKind.commissionSite,
        title: title,
        detail: detail,
        target: target,
        rewardCash: rewardCash,
      );
    }

    final canDeploy =
        hasDockRig &&
        needed.any((index) => _canPlaceOn(site, progress, layout, index));
    if (canDeploy) {
      return _plain(
        kind: MiningGoalKind.commissionSite,
        title: title,
        detail: withCount(
          'deploy a rig on an unexhausted ${_singularBand(previousBand)}.',
        ),
        target: target,
        rewardCash: rewardCash,
      );
    }
    final directMove = _directMoveState(site, progress, needed);
    if (directMove != _DirectMoveState.none) {
      return _plain(
        kind: MiningGoalKind.commissionSite,
        title: title,
        detail: withCount(
          _lowerFirst(
            _directMoveDetail(
              'an unexhausted ${_singularBand(previousBand)}',
              directMove,
            ),
          ),
        ),
        target: target,
        rewardCash: rewardCash,
      );
    }
    if (progress.rigPlacements.isNotEmpty) {
      return _plain(
        kind: MiningGoalKind.commissionSite,
        title: title,
        detail: withCount(
          _lowerFirst(
            _recallOrSell(
              site: site,
              progress: progress,
              planetId: planetId,
              destination: 'an unexhausted ${_singularBand(previousBand)}',
              deferToAnotherSite: false,
            ),
          ),
        ),
        target: target,
        rewardCash: rewardCash,
      );
    }
    if (_otherHasMovableRig(planetId, site.id)) {
      return _plain(
        kind: MiningGoalKind.commissionSite,
        title: title,
        detail: withCount(
          _lowerFirst(
            _recallOrSell(
              site: site,
              progress: progress,
              planetId: planetId,
              destination: 'an unexhausted ${_singularBand(previousBand)}',
              deferToAnotherSite: true,
            ),
          ),
        ),
        target: target,
        rewardCash: rewardCash,
      );
    }
    return _spawnGoal(
      planet: planet,
      title: title,
      target: target,
      prefix: 'Exhaust $remaining more $moreLabel: ',
      deployDetail:
          'then deploy it on an unexhausted ${_singularBand(previousBand)}.',
      sellDetail:
          'Exhaust $remaining more $moreLabel: sell cargo to spawn a rig, '
          'then deploy on an unexhausted ${_singularBand(previousBand)}.',
      rewardCash: rewardCash,
    );
  }

  /// Whether a same-site long-press move can reach one of [mineIndices] now,
  /// through the one shared evaluator and the authored perimeter cells. A
  /// same-deposit shuffle never counts as progress.
  _DirectMoveState _directMoveState(
    MiningSiteDefinition site,
    SiteProgress progress,
    Iterable<int> mineIndices,
  ) {
    var cargoOnly = false;
    for (final index in mineIndices) {
      final deposit = site.deposits[index];
      for (final cell in site.perimeterCellsByDeposit[deposit]!) {
        for (final placement in progress.rigPlacements) {
          if (uniqueAdjacentDeposit(
                deposits: site.deposits,
                cell: placement.cell,
              ) ==
              deposit) {
            continue;
          }
          final evaluation = evaluateRigMove(
            content: content,
            site: site,
            progress: progress,
            technology: state.technology,
            from: placement.cell,
            to: cell,
          );
          if (evaluation.isAllowed) return _DirectMoveState.legal;
          if (evaluation.cargoBlocked) cargoOnly = true;
        }
      }
    }
    return cargoOnly ? _DirectMoveState.cargoOnly : _DirectMoveState.none;
  }

  String _directMoveDetail(String destination, _DirectMoveState move) =>
      move == _DirectMoveState.cargoOnly
      ? 'Sell cargo, then long-press to move onto $destination.'
      : 'Long-press to move onto $destination.';

  bool _isStorageFull(
    MiningSiteDefinition site,
    SiteProgress progress,
    SiteMiningLayout layout,
  ) {
    final capacity = content.effectiveSiteCapacity(
      site.id,
      layout.rigContributions,
      state.technology.logistics,
    );
    return capacity > 0 &&
        (progress.cargoExceeds(capacity) || progress.storedAmount >= capacity);
  }

  String _lowerFirst(String text) =>
      text.isEmpty ? text : '${text[0].toLowerCase()}${text.substring(1)}';

  /// Exact finite mines in [band] that still need a distinct exhaustion.
  List<int> _neededMines(
    MiningSiteDefinition site,
    SiteProgress progress,
    MiningBand band,
  ) => [
    for (var index = 0; index < site.deposits.length; index++)
      if (bandForDeposit(site.deposits[index]) == band &&
          !progress.mines[index].everExhausted &&
          content.maxMineHp(site.id, index) != null)
        index,
  ];

  /// Whether any placed rig currently works one of [needed]'s mines.
  bool _isDigging(
    List<int> needed,
    SiteProgress progress,
    SiteMiningLayout layout,
  ) {
    for (var index = 0; index < progress.rigPlacements.length; index++) {
      final mineIndex = layout.rigMineIndex[index];
      if (needed.contains(mineIndex) && layout.isWorking(mineIndex)) {
        return true;
      }
    }
    return false;
  }

  /// Whether a dock rig can legally deploy onto [mineIndex] right now.
  bool _canPlaceOn(
    MiningSiteDefinition site,
    SiteProgress progress,
    SiteMiningLayout layout,
    int mineIndex,
  ) {
    if (mineIndex < 0 ||
        progress.rigPlacements.length >=
            MiningContentRegistry.maxDeployedRigsPerSite) {
      return false;
    }
    final deposit = site.deposits[mineIndex];
    final rigsOnMine = layout.rigMineIndex
        .where((index) => index == mineIndex)
        .length;
    if (rigsOnMine >= deposit.capacity) return false;
    return site.perimeterCellsByDeposit[deposit]!.any(
      (cell) => evaluateMiningPlacement(
        gridWidth: site.gridWidth,
        gridHeight: site.gridHeight,
        deposits: site.deposits,
        occupiedRigCells: progress.rigPlacements.map(
          (placement) => placement.cell,
        ),
        candidate: cell,
        openBands: layout.openBands,
        maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
      ).isAllowed,
    );
  }

  /// The exact controller rule for a recall: cargo may not exceed the
  /// post-recall weighted capacity of [site].
  bool _fitsAfterRecall(
    MiningSiteDefinition site,
    SiteProgress progress,
    MiningGridCell cell,
  ) => !progress.cargoExceeds(
    content.effectiveSiteCapacity(
      site.id,
      miningRigContributions(
        site: site,
        placements: progress.rigPlacements,
        excludingCell: cell,
      ),
      state.technology.logistics,
    ),
  );

  /// A lone rig on a live mine is not reliably recallable: accrual adds
  /// cargo before the controller re-checks the zero post-recall capacity.
  bool _hasRecallableRig(MiningSiteDefinition site, SiteProgress progress) {
    if (progress.rigPlacements.length == 1) {
      final layout = SiteMiningLayout.of(
        content: content,
        site: site,
        progress: progress,
      );
      final mineIndex = layout.rigMineIndex.single;
      if (mineIndex >= 0 && layout.isWorking(mineIndex)) return false;
    }
    return progress.rigPlacements.any(
      (placement) => _fitsAfterRecall(site, progress, placement.cell),
    );
  }

  /// Whether a sale makes a recall possible on the next tick, and whether
  /// that possibility expires when a dry finite mine refills. Any rig left
  /// behind keeps capacity, and a dry lone rig produces nothing until refill.
  /// A sale leaves no capacity at all for a lone rig on a live mine, and that
  /// mine produces again before the recall is processed.
  ({bool saleFrees, bool refillDeadline, bool storageFull}) _saleRecallState(
    MiningSiteDefinition site,
    SiteProgress progress,
  ) {
    if (progress.rigPlacements.length != 1) {
      return (
        saleFrees: progress.rigPlacements.isNotEmpty,
        refillDeadline: false,
        storageFull: false,
      );
    }
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    final mineIndex = layout.rigMineIndex.single;
    final dry = layout.isDry(mineIndex);
    return (
      saleFrees: dry,
      refillDeadline: dry && progress.mines[mineIndex].refillAtUtc != null,
      storageFull: _isStorageFull(site, progress, layout),
    );
  }

  ({bool saleFrees, bool refillDeadline, bool storageFull})
  _otherSaleRecallState(MiningPlanetId planetId, MiningSiteId except) {
    var deadlineOnly = false;
    var storageFull = false;
    for (final candidate in content.planet(planetId).sites) {
      if (candidate.id == except) continue;
      final progress = state.sites[candidate.id]!;
      if (progress.rigPlacements.isEmpty) continue;
      final recall = _saleRecallState(candidate, progress);
      if (!recall.saleFrees) {
        storageFull = storageFull || recall.storageFull;
        continue;
      }
      if (!recall.refillDeadline) {
        return (saleFrees: true, refillDeadline: false, storageFull: false);
      }
      deadlineOnly = true;
    }
    return (
      saleFrees: deadlineOnly,
      refillDeadline: deadlineOnly,
      storageFull: storageFull,
    );
  }

  bool _hasEmptyDockBay(MiningPlanetId planetId) =>
      state.docks[planetId]!.values.any((tier) => tier == null);

  /// Whether a rig on another site can be moved now or after the finite-mine
  /// wait/sale sequence the goal is allowed to name. A lone unlimited-mine rig
  /// never runs dry, so it is not such a rig.
  bool _canMoveRigEventually(MiningSiteDefinition site, SiteProgress progress) {
    if (progress.rigPlacements.isEmpty) return false;
    if (_hasRecallableRig(site, progress)) return true;
    if (progress.rigPlacements.length > 1) return true;
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    return layout.maxHp[layout.rigMineIndex.single] != null;
  }

  bool _otherHasMovableRig(MiningPlanetId planetId, MiningSiteId except) =>
      content
          .planet(planetId)
          .sites
          .any(
            (candidate) =>
                candidate.id != except &&
                _canMoveRigEventually(candidate, state.sites[candidate.id]!),
          );

  bool _otherHasRecallableRig(MiningPlanetId planetId, MiningSiteId except) {
    for (final candidate in content.planet(planetId).sites) {
      if (candidate.id == except) continue;
      final progress = state.sites[candidate.id]!;
      if (progress.rigPlacements.isNotEmpty &&
          _hasRecallableRig(candidate, progress)) {
        return true;
      }
    }
    return false;
  }

  /// One recall instruction, including the exact-cargo Sell block and a
  /// shared dock with no empty bay.
  String _recallOrSell({
    required MiningSiteDefinition site,
    required SiteProgress progress,
    required MiningPlanetId planetId,
    required String destination,
    required bool deferToAnotherSite,
  }) {
    final from = deferToAnotherSite ? ' from another site' : '';
    if (!_hasEmptyDockBay(planetId)) {
      // Do not demand a merge/deploy that may be impossible (unmergeable dock
      // tiers and every site slot occupied): state the actual block.
      return 'Dock is full; recall needs a free bay.';
    }
    final recallable = deferToAnotherSite
        ? _otherHasRecallableRig(planetId, site.id)
        : _hasRecallableRig(site, progress);
    if (recallable) {
      return deferToAnotherSite
          ? 'Recall a rig from another site and deploy it on $destination.'
          : 'Recall a rig and deploy it on $destination.';
    }
    // A lone live rig keeps producing after the sale, so the recall succeeds
    // only once that mine runs dry; never claim the sale alone is enough. A
    // dry finite rig refills on its deadline, so its sale/recall window is
    // urgent rather than open-ended.
    final recall = deferToAnotherSite
        ? _otherSaleRecallState(planetId, site.id)
        : _saleRecallState(site, progress);
    if (recall.saleFrees) {
      final beforeRefill = recall.refillDeadline
          ? ' before its mine refills'
          : '';
      return 'Sell cargo, then recall a rig$from to $destination'
          '$beforeRefill.';
    }
    if (recall.storageFull) {
      return 'Sell cargo first, keep storage below full until its mine is '
          'dry, then sell again and recall a rig$from to $destination '
          'before refill.';
    }
    return 'Wait until its mine is dry, sell cargo, then recall a rig$from '
        'to $destination before refill.';
  }

  String _singularBand(MiningBand band) => switch (band) {
    MiningBand.pockets => 'pocket',
    MiningBand.seams => 'seam',
    MiningBand.lodes => 'lode',
    MiningBand.motherlode => 'Motherlode',
  };

  MiningNextGoalView _spawnGoal({
    required MiningPlanetDefinition planet,
    required String title,
    required MiningGoalTarget target,
    required String deployDetail,
    required int? rewardCash,
    String prefix = '',
    String? sellDetail,
  }) {
    // The offer must match what a spawn actually buys on this planet: a T5
    // owned here raises the default purchase to T2.
    final cost = content.rigCost(
      planet.id,
      state.spawnTier(content, planet.id),
    );
    final spawnAction =
        'Spawn a rig for ${formatMiningCash(cost)} cash, $deployDetail';
    final spawnDetail = prefix.isEmpty
        ? spawnAction
        : '$prefix${_lowerFirst(spawnAction)}';
    return _cashGoal(
      kind: MiningGoalKind.commissionSite,
      title: title,
      cost: cost,
      defaultDetail: spawnDetail,
      readyDetail: spawnDetail,
      sellDetail: sellDetail,
      target: target,
      rewardCash: rewardCash,
    );
  }

  MiningNextGoalView _surveying({required String neededFor}) {
    final level = state.technology.surveying;
    final gate = MiningContentRegistry.technologySiteGates[level];
    // Unreachable with authored content (every gate precedes what it
    // unlocks); kept so an inconsistent state still names a valid step. A
    // non-built gate must never navigate to an unbuilt Mine Site.
    final gateProgress = state.sites[gate];
    if (gateProgress == null || !gateProgress.isBuilt) {
      return _stepGoal(
        content.site(gate),
        gateProgress?.stage ?? MiningSiteStage.prospect,
      );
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
    int? rewardCash,
    String? sellDetail,
  }) {
    final ready = state.cash >= cost;
    final sellWouldAfford = !ready && state.cash + sellableValue >= cost;
    return MiningNextGoalView(
      kind: kind,
      title: title,
      detail: ready
          ? readyDetail
          : sellWouldAfford
          ? sellDetail ?? 'Sell cargo to afford it.'
          : defaultDetail,
      target: target,
      cash: state.cash,
      cashCost: cost,
      sellWouldAfford: sellWouldAfford,
      rewardCash: rewardCash,
    );
  }

  MiningNextGoalView _plain({
    required MiningGoalKind kind,
    required String title,
    required String detail,
    required MiningGoalTarget target,
    int? rewardCash,
    String? accessibleAction,
  }) => MiningNextGoalView(
    kind: kind,
    title: title,
    detail: detail,
    target: target,
    cash: state.cash,
    rewardCash: rewardCash,
    accessibleAction: accessibleAction,
  );
}
